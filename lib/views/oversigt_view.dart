// Auto-split (del af biblioteket padel_app)
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
part of '../main.dart';

/// Holdene en aktivitet gælder. Nye rækker bruger group_ids (flere hold);
/// gamle rækker falder tilbage til det enkelte group_id. Tom = alle hold.
/// Gælder både begivenheder og afstemninger — de har samme to kolonner.
List<String> _trainingGroupIds(Map<String, dynamic> t) {
  final arr = t['group_ids'];
  if (arr is List && arr.isNotEmpty) {
    return arr.map((e) => e.toString()).toList();
  }
  final single = t['group_id'] as String?;
  return (single == null || single.isEmpty) ? const [] : [single];
}

/// Samme regel for afstemninger — eget navn, så kaldstederne læses rigtigt.
List<String> _pollGroupIds(Map<String, dynamic> p) => _trainingGroupIds(p);

class OversigtTab extends StatefulWidget {
  /// Kun Holdleder-overblikket, uden feedet nedenunder. Bruges af
  /// Holdleder-fanen, som er startskærm for dem med et ansvar.
  final bool kunDashboard;

  /// Staff (admin ELLER træner): ser skjulte begivenheder og må administrere.
  final bool isAdmin;
  /// Kun rigtige admins: må slå hold-filteret over på hele klubben.
  /// Trænere er bevidst udenfor — de skal kun se deres egne hold.
  final bool isFullAdmin;
  const OversigtTab({
    super.key,
    required this.isAdmin,
    this.isFullAdmin = false,
    this.kunDashboard = false,
  });
  @override
  State<OversigtTab> createState() => _OversigtTabState();
}

/// Klassificer en begivenhed ud fra titlen.
/// Returnerer (isTraining, isKamp). Hvis begge er false → "anden" type
/// (vises i begge under-faner).
({bool training, bool kamp}) _classifyEvent(String titel) {
  final t = titel.toLowerCase();
  final isTraining = t.contains('træning') || t.contains('øvelse');
  final isKamp     = t.contains('kamp'); // dækker også "hjemmekamp", "udekamp"
  return (training: isTraining, kamp: isKamp);
}

bool _showInTrainingTab(String titel) {
  final c = _classifyEvent(titel);
  // TRÆNINGER-fane = matcher træning ELLER er "anden" (ingen kategori)
  return c.training || (!c.training && !c.kamp);
}

bool _showInKampTab(String titel) {
  final c = _classifyEvent(titel);
  return c.kamp || (!c.training && !c.kamp);
}

class _OversigtTabState extends State<OversigtTab>
    with HoldFilterKilde<OversigtTab> {
  List<_FeedItem> _items = const [];
  bool _loading = true;
  String? _error;
  final int _activeView = 0; // 0 = AKTIVITETER, 1 = AFSTEMNINGER
  int _activitySubview = 0;  // 0 = Alle, 1 = Træninger, 2 = Kampe
  bool _showHistory = false; // når true: arkiverede begivenheder (>24t efter start)
  bool _historyLoaded = false; // lazy: historik (90 dage) hentes først ved behov
  List<Map<String, dynamic>> _groups = const []; // grupper brugeren er på
  Set<String> _myGroupIds = {};   // brugerens gruppe-id'er

  /// Hold hvor jeg selv er træner. Adskilt fra rollen 'træner', som er
  /// klub-bred — her handler det om det enkelte hold.
  Set<String> _myTrainerGroupIds = {};

  /// gid → spillere på holdet (trænere ikke talt med). Bruges til at regne
  /// ud hvor mange der mangler at svare.
  Map<String, Set<String>> _playersPerGroup = const {};
  Set<String> _myStatusIds = {};  // begivenheder jeg selv er sat på
  Set<String> _myCaptainGroupIds = {}; // hold hvor brugeren er kaptajn
  String? _switcherGroupId;       // valgt hold i switcheren (null = alle mine)
  bool _allTeams = false;         // admin: vis hele klubben, ikke kun mine hold

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// [stille] springer skelet-skærmen over.
  ///
  /// Uden den satte en tilmelding `_loading = true`, og så erstattede `build`
  /// hele listen med skelettet. Listen blev dermed revet ud af widget-træet,
  /// og scroll-positionen fandtes ikke længere når den kom tilbage — man
  /// røg til toppen og skulle scrolle ned igen. Ved en handling MIDT i
  /// listen beholder vi derfor det der står på skærmen og skifter bare
  /// indholdet ud under fødderne på brugeren.
  // ── Træner-dashboard ─────────────────────────────────────────────────────
  //
  // Et kompakt overblik øverst i Oversigten for dem der har et ansvar. En
  // almindelig spiller ser det ikke — deres feed skal være enkelt.
  //
  // To visuelle kanaler, bevidst adskilt: HOLDET vises som en farvestribe i
  // venstre kant, HJEMME/UDE som et mærkat. Holdfarverne fra databasen er
  // nemlig præcis appens orange og blå (T1 = #E8622C, T2 = #3DA9FC), så
  // farvede mærkater til begge dele ville gøre "T1 + HJEMME" og
  // "T2 + UDE" umulige at skelne.

  /// Bane-status fra automations-broen, training_id → status.
  ///
  /// Tom betyder "broen svarede ikke" — ikke "ingen baner". De to må ikke
  /// forveksles, og derfor vises der INTET når den er tom.
  Map<String, BaneStatus> _baneStatus = const {};

  /// Hvilke kampe der sidst BLEV spurgt om, og hvornår vi sidst fejlede.
  ///
  /// Et enkelt "er vi færdige"-flag var forkert: det blev sat før listen
  /// af kampe overhovedet var hentet, så det allerførste kald ramte nul
  /// kampe og alle senere blev sprunget over. Derfor en signatur i stedet
  /// — den ændrer sig når kampene gør, og den sættes kun når broen
  /// faktisk har svaret.
  String _baneSignatur = '';
  DateTime? _baneFejlTid;
  bool _baneIGang = false;
  bool _broTavs = false;

  /// Spørger broen om banerne. Fejler den, sker der ingenting synligt:
  /// broen kører kun på den maskine den er startet på.
  Future<void> _hentBaneStatus() async {
    if (_baneIGang || !BridgeService.erOpsat) return;
    final hjemme = _items
        .whereType<_TrainingFeedItem>()
        .where((t) => erHjemmekamp(t.training['titel'] as String))
        .where((t) => DateTime.parse(t.training['start_tid'] as String)
            .isAfter(DateTime.now()))
        .map((t) => t.training)
        .toList();
    // Ingen kampe endnu — listen er ikke hentet. Prøv igen ved næste tegn.
    if (hjemme.isEmpty) return;

    final sig = hjemme.map((t) => t['id']).join(',');
    if (sig == _baneSignatur) return;
    // Efter en fejl: vent et minut. Broen er typisk slukket, og et kald
    // per gentegning ville låse fladen fast i timeouts.
    final fejl = _baneFejlTid;
    if (fejl != null && DateTime.now().difference(fejl).inSeconds < 60) return;

    _baneIGang = true;
    try {
      final svar = await BridgeService.validerBaner(hjemme);
      if (!mounted) return;
      if (svar == null) {
        _baneFejlTid = DateTime.now();
        if (!_broTavs) setState(() => _broTavs = true);
        return;
      }
      _baneSignatur = sig;
      _baneFejlTid = null;
      final kort = {for (final b in svar) b.trainingId: b};
      // Deles med feedkortet og PC-tabellen, som ikke selv spørger broen.
      BaneFacit.saet(kort);
      setState(() {
        _broTavs = false;
        _baneStatus = kort;
      });
    } finally {
      _baneIGang = false;
    }
  }

  /// Tvinger et nyt banetjek — bruges når man trykker på linjen.
  void _genhentBaner() {
    _baneSignatur = '';
    _baneFejlTid = null;
    setState(() => _broTavs = false);
    unawaited(_hentBaneStatus());
  }

  /// Dashboardets fane. Kampe er standard: de er det der kræver
  /// forberedelse — baner, opstilling, transport — hvor en træning kører
  /// af sig selv hver uge.
  bool _dashKampe = true;

  /// Valgt hold i dashboardet. null = alle.
  ///
  /// Startværdien kommer fra brugerens egen indstilling, så den der kun
  /// følger ét hold slipper for at vælge det hver gang.
  String? _dashHold;

  /// Har brugeren selv rørt holdvælgeren i denne omgang? Indtil da følger
  /// Dashboardet indstillingen fra profilen.
  bool _dashHoldValgtAfBruger = false;

  /// Henter standardholdet fra profilens indstilling.
  ///
  /// Der låses IKKE efter første forsøg. Første build sker typisk før
  /// holdene er hentet, og så ville et gemt hold blive afvist og aldrig
  /// prøvet igen — det var grunden til at indstillingen ikke slog igennem.
  /// Nu gælder den indtil brugeren selv vælger noget andet, hvilket også
  /// betyder at en ændring i profilen slår igennem med det samme.
  void _sikrStandardHold() {
    if (_dashHoldValgtAfBruger) return;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    final gemt = Indstillinger.dashboardHold(uid);
    if (gemt == null) {
      _dashHold = null;
      return;
    }
    // Kun hvis holdet stadig findes og man stadig har ansvar for det.
    if (_mineAnsvarsHold.any((g) => g['id'] == gemt)) _dashHold = gemt;
  }

  /// Modstanderen ud fra titlen. "Hjemmekamp: Gug Padel 7" → "Gug Padel 7".
  /// Uden kolon bruges hele titlen.
  static String _modstander(String titel) {
    final i = titel.indexOf(':');
    if (i < 0 || i + 1 >= titel.length) return titel.trim();
    return titel.substring(i + 1).trim();
  }

  static bool _erKamp(String titel) => _classifyEvent(titel).kamp;

  /// Kort holdnavn til den trange plads: "Talentløse 1" → "T1",
  /// "Talentløse Damer" → "DA".
  static String _holdKort(String navn) {
    final tal = RegExp(r'(\d+)').firstMatch(navn);
    if (tal != null) return 'T${tal.group(1)}';
    final ord = navn.trim().split(RegExp(r'\s+'));
    final sidste = ord.isEmpty ? navn : ord.last;
    return sidste.length <= 2
        ? sidste.toUpperCase()
        : sidste.substring(0, 2).toUpperCase();
  }

  Map<String, dynamic>? _holdAf(Map<String, dynamic> t) {
    final gids = _trainingGroupIds(t);
    for (final g in _groups) {
      if (gids.contains(g['id'])) return g;
    }
    return null;
  }

  /// Hold jeg har ansvar for. Admin ser alle; øvrige kun egne.
  List<Map<String, dynamic>> get _mineAnsvarsHold {
    if (widget.isAdmin) return _groups;
    final mine = {..._myCaptainGroupIds, ..._myTrainerGroupIds};
    return _groups.where((g) => mine.contains(g['id'])).toList();
  }

  /// Har jeg et ansvar et sted? Admin og klub-træner gælder overalt;
  /// holdtræner og kaptajn kun på deres egne hold.
  bool get _harAnsvar =>
      widget.isAdmin ||
      _myTrainerGroupIds.isNotEmpty ||
      _myCaptainGroupIds.isNotEmpty;

  /// Må jeg se tal for denne begivenhed? Samme regel som at måtte styre den.
  bool _minBegivenhed(Map<String, dynamic> t) => _canManageTraining(t);

  /// Ja / nej / ikke svaret for en begivenhed.
  ///
  /// "Ikke svaret" er holdets spillere minus dem der har svaret. Trænere
  /// tæller ikke med — de er ikke svar-pligtige.
  ({int ja, int nej, int mangler, int? pladser}) _svarTal(_TrainingFeedItem t) {
    final ja = t.tilmeldte.length + t.venteliste.length;
    final nej = t.afmeldte.length;
    final gids = _trainingGroupIds(t.training);
    final spillere = <String>{};
    for (final g in gids) {
      spillere.addAll(_playersPerGroup[g] ?? const <String>{});
    }
    final mangler = spillere.isEmpty ? 0 : (spillere.length - ja - nej);
    return (
      ja: ja,
      nej: nej,
      mangler: mangler < 0 ? 0 : mangler,
      pladser: t.training['max_deltagere'] as int?,
    );
  }

  /// Begivenhederne jeg har ansvar for, i den valgte fane og for det valgte
  /// hold.
  ///
  /// Kampe får INTET tidsvindue. De ligger spredt over hele sæsonen — der er
  /// 2 inden for 14 dage, men 14 fremover — så et vindue ville skjule de
  /// fleste. Træninger kører derimod hver uge, og dér giver 14 dage mening.
  List<_TrainingFeedItem> get _kommendeForMig {
    final nu = DateTime.now();
    final graense = nu.add(const Duration(days: 14));
    final ud = _items
        .whereType<_TrainingFeedItem>()
        .where((t) => _minBegivenhed(t.training))
        .where((t) {
          final titel = t.training['titel'] as String;
          return _dashKampe ? _erKamp(titel) : _showInTrainingTab(titel);
        })
        .where((t) =>
            _dashHold == null ||
            _trainingGroupIds(t.training).contains(_dashHold))
        .where((t) {
          final s = DateTime.parse(t.training['start_tid'] as String).toLocal();
          if (!s.isAfter(nu)) return false;
          return _dashKampe || s.isBefore(graense);
        })
        .toList();
    ud.sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return ud;
  }

  /// Rykkeren sender rigtige beskeder til rigtige mennesker, så der spørges
  /// først — knappen sidder tæt på resten i en smal liste.
  Future<void> _bekraeftRykker(_TrainingFeedItem t) async {
    final s = _svarTal(t);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => fastDialog(
        ctx,
        AlertDialog(
          title: const Text('Send rykker?'),
          content: Text(
              '${s.mangler} ${s.mangler == 1 ? "spiller" : "spillere"} '
              'mangler at svare på "${t.training['titel']}".\n\n'
              'De får en besked i appen, og push hvis de har slået det til.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annullér')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Send')),
          ],
        ),
      ),
    );
    if (ok == true && mounted) await _sendRykker(t);
  }

  Future<void> _sendRykker(_TrainingFeedItem t) async {
    try {
      final antal = await supabase.rpc('send_training_reminders', params: {
        'p_training_id': t.training['id'],
        'p_exclude': <String>[],
      });
      if (!mounted) return;
      _snack(
          context,
          antal == 0
              ? 'Alle har svaret — ingen rykker sendt'
              : 'Rykker sendt til $antal ${antal == 1 ? "spiller" : "spillere"}',
          antal == 0 ? _gold : _success);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  // ── Små byggesten ────────────────────────────────────────────────────────

  /// HJEMME / UDE. Orange og blå, som de eneste farvede mærkater i rækken.
  Widget _hjemmeUdeBadge(bool hjemme, {bool lille = false}) {
    final f = hjemme ? _neon : _info;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: lille ? 6 : 8, vertical: lille ? 1.5 : 3),
      decoration: BoxDecoration(
        color: f.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(hjemme ? 'HJEMME' : 'UDE',
          style: _body(
              size: lille ? 8.5 : 9.5,
              weight: FontWeight.w800,
              color: f,
              spacing: 0.3)),
    );
  }

  /// Holdets kortnavn i holdets egen farve. Står altid lige efter striben,
  /// så farve og navn læses sammen.
  Widget _holdMaerke(Map<String, dynamic>? hold, {bool lille = false}) {
    if (hold == null) return const SizedBox.shrink();
    final f = holdFarve(hold['farve']);
    return Text(_holdKort(hold['navn'] as String),
        style: _body(
            size: lille ? 10 : 11, weight: FontWeight.w800, color: f));
  }

  /// Tallene i fast bredde, så et langt modstandernavn ikke kan skubbe dem
  /// ud af skærmen. Det var den værste af de gamle fejl på mobil.
  Widget _taelleBlok(({int ja, int nej, int mangler, int? pladser}) s,
      {bool pc = false}) {
    final tal = pc ? 19.0 : 15.0;
    final skraa = pc ? 15.0 : 12.0;
    return SizedBox(
      width: pc ? 106 : 84,
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Text('${s.ja}',
            style: _body(size: tal, weight: FontWeight.w800, color: _success)),
        Text(' / ', style: _body(size: skraa, color: _textMuted)),
        Text('${s.nej}',
            style: _body(size: tal, weight: FontWeight.w800, color: _danger)),
        Text(' / ', style: _body(size: skraa, color: _textMuted)),
        Text('${s.mangler}',
            style: _body(
                size: tal,
                weight: FontWeight.w800,
                color: s.mangler > 0 ? _gold : _textMuted)),
      ]),
    );
  }


  /// Farvestriben i venstre kant — holdets identitet.
  /// Farvestriben. Uden højde strækker den sig over hele rækken —
  /// også når bane-linjen gør den to linjer høj.
  Widget _holdStribe(Map<String, dynamic>? hold, {double? hoejde = 34}) =>
      Container(
        width: 3,
        height: hoejde,
        decoration: BoxDecoration(
          color: hold == null ? _borderSubtle : holdFarve(hold['farve']),
          borderRadius: BorderRadius.circular(999),
        ),
      );

  // ── Listen ───────────────────────────────────────────────────────────────

  Widget _programLinje(_TrainingFeedItem t, bool foerste) {
    // PC har plads. Mobilen er lige blevet stemt af og røres ikke — alt
    // herunder er enten det mobile mål eller et større PC-mål.
    final pc = isDesktop(context);
    final tr = t.training;
    final start = DateTime.parse(tr['start_tid'] as String).toLocal();
    final s = _svarTal(t);
    final erKamp = _erKamp(tr['titel'] as String);
    final hjemme = erHjemmekamp(tr['titel'] as String);
    final hold = _holdAf(tr);

    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EventDetailScreen(
            training: tr, isStaff: widget.isAdmin, canManage: true),
      )).then((_) => reload(stille: true)),
      child: Container(
        padding: EdgeInsets.symmetric(vertical: pc ? 18 : 11),
        decoration: BoxDecoration(
          border: foerste
              ? null
              : const Border(top: BorderSide(color: _borderSubtle)),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _holdStribe(hold, hoejde: null),
              SizedBox(width: pc ? 13 : 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: [
                      SizedBox(
                        width: pc ? 34 : 26,
                        child: _holdMaerke(hold, lille: true),
                      ),
                      SizedBox(
                        width: pc ? 70 : 54,
                        child: Text(
                            '${start.day}. ${_shortMonths[start.month - 1]}',
                            style: _body(
                                size: pc ? 16.5 : 13,
                                weight: FontWeight.w800,
                                color: _textMuted)),
                      ),
                      if (erKamp) ...[
                        _hjemmeUdeBadge(hjemme, lille: !pc),
                        SizedBox(width: pc ? 10 : 7),
                      ],
                      // Expanded + ellipsis: et langt holdnavn må aldrig
                      // kunne skubbe tallene ud af skærmen.
                      Expanded(
                        child: Text(
                            erKamp
                                ? _modstander(tr['titel'] as String)
                                : tr['titel'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _body(
                                size: pc ? 19 : 15, weight: FontWeight.w700)),
                      ),
                      SizedBox(width: pc ? 12 : 8),
                      _taelleBlok(s, pc: pc),
                      // Fast plads, også når den er tom, så tallene står
                      // på linje ned gennem hele listen. Rykkeren sad før
                      // kun på det fremhævede topkort — den skal ikke
                      // forsvinde med det.
                      SizedBox(
                        width: pc ? 38 : 30,
                        child: s.mangler > 0
                            ? IconButton(
                                onPressed: () => _bekraeftRykker(t),
                                icon: Icon(Icons.campaign_outlined,
                                    size: pc ? 24 : 19, color: _gold),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Ryk dem der mangler at svare',
                              )
                            : null,
                      ),
                    ]),
                    // Banerne får HELE bredden på deres egen linje. Klemt
                    // ind efter holdnavnet var der kun plads til et
                    // advarselstegn på en telefon, og så kunne man ikke se
                    // hvad der var galt — kun at noget var det.
                    if (hjemme) ...[
                      SizedBox(height: pc ? 10 : 7),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: BookliBadge(training: tr, stor: pc),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Samlet svar på "er der styr på banerne?".
  ///
  /// Tegnes kun når broen FAKTISK har svaret. Uden svar vises intet — et
  /// "0 mangler" fordi broen var slukket ville være den værste slags
  /// beroligelse.
  Widget _baneOverblik() {
    if (!BridgeService.erOpsat) {
      // Uden bro kan appen ikke vide noget om baner. At tegne INTET var
      // det der forvirrede: en tom liste uden grønne mærker ligner
      // "ingenting er booket", selv om appen slet ikke har spurgt.
      //
      // Kun til admins — de øvrige holdledere kan ikke sætte broen op,
      // og en besked de ikke kan handle på er bare støj.
      if (!widget.isFullAdmin) return const SizedBox.shrink();
      return _overblikRamme(
        farve: _textMuted,
        ikon: Icons.link_off_rounded,
        titel: 'Banetjek ikke sat op',
        under: 'Indsæt bro-adresse under Dashboard → Automations-bro',
      );
    }
    if (_baneStatus.isEmpty) {
      // Ingen svar. At tegne INTET var det der forvirrede: så ligner en
      // slukket bro og "alt er fint" hinanden. Sig det som det er.
      if (!_broTavs) return const SizedBox.shrink();
      return _overblikRamme(
        farve: _textMuted,
        ikon: Icons.cloud_off_rounded,
        titel: 'Banetjek utilgængeligt',
        under: 'Broen svarer ikke — tryk for at prøve igen',
        onTryk: _genhentBaner,
      );
    }

    // Kun de hjemmekampe der er med i den viste liste, så tallet passer
    // til det man har for øjnene.
    final synlige = _kommendeForMig
        .where((t) => _baneStatus.containsKey(t.training['id']))
        .toList();
    if (synlige.isEmpty) return const SizedBox.shrink();

    // Delvis dækning tælles for sig. Slås den sammen med "mangler
    // bane", forsvinder pointen: der ER baner, tiden er bare for kort,
    // og det rettes et andet sted i Bookli end en ny booking.
    final udenBane = synlige
        .where((t) => _baneStatus[t.training['id']]!.status == 'MANGLER_BANE')
        .toList();
    final delvis = synlige
        .where((t) => _baneStatus[t.training['id']]!.delvis)
        .toList();
    final mangler = [...udenBane, ...delvis];
    final alleOk = mangler.isEmpty;

    return _overblikRamme(
      farve: alleOk ? _success : _gold,
      ikon: alleOk ? Icons.check_circle : Icons.warning_amber_rounded,
      titel: alleOk
          ? 'Baner i orden på alle ${synlige.length} hjemmekampe'
          // Er der kun én slags problem, er der plads til at sige hvor
          // mange kampe det er ud af. Er der to, ville det blive en
          // sætning ingen læser færdig.
          : udenBane.isEmpty
              ? '${delvis.length} af ${synlige.length} hjemmekampe '
                  'har for kort banetid'
              : delvis.isEmpty
                  ? '${udenBane.length} af ${synlige.length} hjemmekampe '
                      'mangler baner'
                  : '${udenBane.length} mangler baner · '
                      '${delvis.length} har for kort tid',
      under: alleOk
          ? 'Hentet fra Bookli'
          : '${mangler.take(3).map((t) => _fmtDate(DateTime.parse(
                  t.training['start_tid'] as String).toLocal())).join(' · ')}'
              '${mangler.length > 3 ? ' …' : ''}',
      // Åbnes synkront i trykket, ellers blokerer browseren det.
      handling: alleOk ? null : 'Åbn Bookli',
      onHandling: alleOk ? null : () => aabnBookli(context),
      onTryk: _genhentBaner,
    );
  }

  /// Fælles ramme for overbliks-linjen, så "alt er booket", "der mangler"
  /// og "broen svarer ikke" ser ud som samme sted på skærmen.
  Widget _overblikRamme({
    required Color farve,
    required IconData ikon,
    required String titel,
    required String under,
    String? handling,
    VoidCallback? onHandling,
    VoidCallback? onTryk,
  }) {
    final pc = isDesktop(context);
    return Container(
      margin: EdgeInsets.only(bottom: pc ? 14 : 10),
      decoration: BoxDecoration(
        color: farve.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: farve.withValues(alpha: 0.45)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTryk,
          borderRadius: BorderRadius.circular(11),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: pc ? 15 : 11, vertical: pc ? 13 : 9),
            child: Row(children: [
              Icon(ikon, size: pc ? 21 : 16, color: farve),
              SizedBox(width: pc ? 12 : 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(titel,
                        style: _body(
                            size: pc ? 16 : 12.5,
                            weight: FontWeight.w700,
                            color: farve)),
                    Text(under,
                        style: _body(
                            size: pc ? 13 : 10.5, color: _textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              if (handling != null)
                TextButton(
                  onPressed: onHandling,
                  style: TextButton.styleFrom(
                    foregroundColor: farve,
                    textStyle: _body(
                        size: pc ? 14 : 11.5, weight: FontWeight.w700),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(handling),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Bookli-svaret: grønt med banenumre, eller gult når der mangler.
  Widget _dashFane(String tekst, bool kampe) {
    final aktiv = _dashKampe == kampe;
    return GestureDetector(
      onTap: () => setState(() => _dashKampe = kampe),
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: isDesktop(context) ? 16 : 12,
            vertical: isDesktop(context) ? 9 : 6),
        decoration: BoxDecoration(
          color: aktiv ? _neon : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: aktiv ? _neon : _borderSubtle),
        ),
        child: Text(tekst,
            style: _body(
                size: isDesktop(context) ? 14 : 11.5,
                weight: FontWeight.w700,
                color: aktiv ? Colors.white : _textSecondary)),
      ),
    );
  }

  /// Holdvælgeren. Vises kun når man har mere end ét hold — ellers ville den
  /// være en række med ét valg.
  Widget _holdVaelger() {
    final hold = _mineAnsvarsHold;
    if (hold.length < 2) return const SizedBox.shrink();
    Widget pille(String? id, String tekst, Color farve) {
      final aktiv = _dashHold == id;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GestureDetector(
          onTap: () => setState(() {
            _dashHold = id;
            _dashHoldValgtAfBruger = true;
          }),
          child: Container(
            padding: EdgeInsets.symmetric(
                horizontal: isDesktop(context) ? 14 : 10,
                vertical: isDesktop(context) ? 8 : 5),
            decoration: BoxDecoration(
              color: aktiv ? farve.withValues(alpha: 0.20) : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                  color: aktiv ? farve : _borderSubtle),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (id != null) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration:
                      BoxDecoration(color: farve, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
              ],
              Text(tekst,
                  style: _body(
                      size: isDesktop(context) ? 13.5 : 11,
                      weight: FontWeight.w700,
                      color: aktiv ? _textPrimary : _textSecondary)),
            ]),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          pille(null, 'Alle hold', _neon),
          for (final g in hold)
            pille(g['id'] as String, _holdKort(g['navn'] as String),
                holdFarve(g['farve'])),
        ]),
      ),
    );
  }

  /// Hele dashboardet. Returnerer tomt for dem uden ansvar.
  Widget _traenerDashboard() {
    if (!_harAnsvar) return const SizedBox.shrink();
    _sikrStandardHold();
    // Fire and forget: tegner videre uanset om broen svarer.
    unawaited(_hentBaneStatus());
    final kommende = _kommendeForMig;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(11, 11, 11, 9),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.speed_outlined, size: 15, color: _neon),
            const SizedBox(width: 8),
            Text('DIT OVERBLIK',
                style: _cond(size: 16, weight: FontWeight.w800)),
            const Spacer(),
            _dashFane('🏆', true),
            const SizedBox(width: 6),
            _dashFane('🏋️', false),
          ]),
          const SizedBox(height: 10),
          _holdVaelger(),
          // Samlet bane-status, når broen har svaret.
          _baneOverblik(),
          // Tegnes ALTID — også når der ingenting er — så det ikke ligner at
          // dashboardet er gået i stykker.
          if (kommende.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                  _dashKampe
                      ? 'Ingen kommende kampe'
                      : 'Ingen træninger de næste 14 dage',
                  textAlign: TextAlign.center,
                  style: _body(size: 12.5, color: _textSecondary)),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 3, left: 2),
              child: Row(children: [
                Expanded(
                  child: Text(
                      _dashKampe ? 'KOMMENDE KAMPE' : 'DE NÆSTE 14 DAGE',
                      style: _body(
                          size: isDesktop(context) ? 13 : 11,
                          weight: FontWeight.w700,
                          spacing: 0.8,
                          color: _textMuted)),
                ),
                // Bredden følger _taelleBlok + rykkerknappen, så
                // overskriften står præcis over de tal den navngiver.
                SizedBox(
                  width: isDesktop(context) ? 106 + 38 : 84 + 30,
                  child: Text('ja / nej / mangler',
                      textAlign: TextAlign.center,
                      style: _body(
                          size: isDesktop(context) ? 12.5 : 10,
                          color: _textMuted)),
                ),
              ]),
            ),
            // ÉN ensartet liste — ingen fremhævet første kamp. Det store
            // topkort gjorde den næste kamp nemmere at se, men resten
            // sværere at skimme, og skærmen skal kunne overskues på én gang.
            for (final (i, t) in kommende.indexed) _programLinje(t, i == 0),
          ],
        ],
      ),
    );
  }


  /// Dagens træning — en træning der er i gang eller lige om lidt (±3 timer),
  /// og som man selv må styre. Giver genvejen til tavlen øverst i feedet.
  _TrainingFeedItem? get _dagensTraening {
    final nu = DateTime.now();
    _TrainingFeedItem? bedst;
    for (final t in _items.whereType<_TrainingFeedItem>()) {
      if (!_showInTrainingTab(t.training['titel'] as String)) continue;
      if (!_canManageTraining(t.training)) continue;
      final start = DateTime.parse(t.training['start_tid'] as String).toLocal();
      if (start.difference(nu).abs() > const Duration(hours: 3)) continue;
      if (bedst == null ||
          start.isBefore(
              DateTime.parse(bedst.training['start_tid'] as String).toLocal())) {
        bedst = t;
      }
    }
    return bedst;
  }

  /// Spillerens egen genvej: træningen jeg er tilmeldt lige nu, og som jeg
  /// IKKE selv styrer — dem der styrer har deres egen knap ovenfor.
  _TrainingFeedItem? get _minTavleTraening {
    final nu = DateTime.now();
    for (final t in _items.whereType<_TrainingFeedItem>()) {
      if (!_showInTrainingTab(t.training['titel'] as String)) continue;
      if (_canManageTraining(t.training)) continue;
      if (t.myStatus != 'tilmeldt') continue;
      final start = DateTime.parse(t.training['start_tid'] as String).toLocal();
      if (start.difference(nu).abs() > const Duration(hours: 3)) continue;
      return t;
    }
    return null;
  }

  /// training_id → højeste rundenummer. Tom indtil der er spurgt.
  Map<String, int> _aktiveTavler = const {};
  String? _tavleTjekket;

  /// Spørger ÉN gang pr. træning om der er en tavle i gang. Kaldet er
  /// "fire and forget": kan det ikke lade sig gøre, vises genvejen bare
  /// ikke — feedet må ikke vente på det.
  void _tjekAktivTavle() {
    final t = _minTavleTraening;
    if (t == null) return;
    final id = t.training['id'] as String;
    if (_tavleTjekket == id) return;
    _tavleTjekket = id;
    unawaited(() async {
      final svar = await TavleService.hentAktiveTavler([id]);
      if (!mounted || svar.isEmpty) return;
      setState(() => _aktiveTavler = svar);
    }());
  }

  /// "Se min bane" — kun når træneren faktisk har sat en runde i gang.
  Widget _minBaneKnap(_TrainingFeedItem t, int runde) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Material(
          color: _neon.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => TavleSpillerSkaerm(training: t.training))),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _neon.withValues(alpha: 0.5)),
              ),
              child: Row(children: [
                const Text('🎾', style: TextStyle(fontSize: 19)),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Se min bane',
                          style: _body(size: 13.5, weight: FontWeight.w700)),
                      Text('Runde $runde er i gang',
                          style: _body(size: 11.5, color: _textSecondary)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: _textMuted),
              ]),
            ),
          ),
        ),
      );

  /// Genvejen. Tegnes kun når der FAKTISK er en træning lige nu — ellers
  /// ville den stå som en død knap 364 dage om året.
  Widget _dagensTavleKnap(_TrainingFeedItem t) {
    final start = DateTime.parse(t.training['start_tid'] as String).toLocal();
    final igang = DateTime.now().isAfter(start);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: _neon.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: () => _aabnDagensTavle(t),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _neon.withValues(alpha: 0.5)),
            ),
            child: Row(children: [
              const Text('🎯', style: TextStyle(fontSize: 19)),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Åbn dagens tavle',
                        style: _body(size: 13.5, weight: FontWeight.w700)),
                    Text(
                        igang
                            ? 'Træningen er i gang · ${t.signedUpCount} tilmeldte'
                            : 'Starter ${_fmtTime(start)} · ${t.signedUpCount} tilmeldte',
                        style: _body(size: 11.5, color: _textSecondary)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: _neon),
            ]),
          ),
        ),
      ),
    );
  }

  /// Åbner tavlen direkte fra feedet.
  ///
  /// Går gennem den fælles indgang, så dashboardet og begivenhedsdetaljen
  /// viser PRÆCIS de samme deltagere. Før hentede de hver sit, og kun den
  /// ene tog afløsere med.
  Future<void> _aabnDagensTavle(_TrainingFeedItem t) async {
    try {
      await aabnTavle(context, t.training);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  /// Cachenøgle pr. bruger — feedet indeholder ens eget svar på hver
  /// begivenhed, så to brugere på samme enhed må ikke se hinandens.
  String get _feedNoegle => 'feed_${supabase.auth.currentUser?.id ?? "-"}';

  /// Tegner det man så sidst, med det samme. Returnerer true hvis der var
  /// noget at vise, så skelettet kan springes over.
  bool _visFraCache() {
    final raa = CacheService.getList(_feedNoegle);
    if (raa == null || raa.isEmpty) return false;
    final items = raa.map(feedItemFraJson).whereType<_FeedItem>().toList();
    if (items.isEmpty) return false;
    items.sort((a, b) => a.sortKey.compareTo(b.sortKey));
    setState(() {
      _items = items;
      _loading = false;
      _error = null;
    });
    return true;
  }

  Future<void> reload({bool? includeHistory, bool stille = false}) async {
    final withHistory = includeHistory ?? _historyLoaded;
    if (!stille) {
      // Vis det gamle feed i stedet for et skelet, og hent friske data
      // bagved. Er der intet cachet, falder vi tilbage til skelettet.
      final havde = _visFraCache();
      if (!havde) {
        setState(() { _loading = true; _error = null; });
      }
    }
    try {
      final userId = supabase.auth.currentUser!.id;
      // Lazy loading: ved opstart hentes KUN aktive (fra 24t tilbage).
      // Historik (90 dage) hentes først når brugeren trykker på Historik.
      final sinceIso = DateTime.now()
          .subtract(withHistory ? const Duration(days: 90) : const Duration(hours: 24))
          .toUtc().toIso8601String();

      final results = await Future.wait([
        // Træninger 90 dage tilbage og frem
        supabase.from('trainings')
            .select('id, titel, beskrivelse, max_deltagere, start_tid, slut_tid, adresse, tilmeldings_deadline, group_id, group_ids, synlig_fra, created_by, series_id, bane_booket')
            .gte('start_tid', sinceIso).order('start_tid', ascending: true),
        // Polls (alle — lukkede filtreres client-side)
        supabase.from('polls')
            // 'type' SKAL med: uden den tror kortet at en tekstafstemning
            // er en datoafstemning og forsøger at læse et klokkeslæt der
            // ikke findes. Afstemnings-fanen hentede den; feedet gjorde
            // ikke, og derfor var det kun her det gik galt.
            .select('id, titel, beskrivelse, type, lukket_at, created_at, '
                'group_id, group_ids, created_by')
            .order('created_at', ascending: false),
        // Profiles for count
        supabase.from('profiles').select('id'),
        // Grupper + mit medlemskab (til hold-filtrering)
        supabase.from('groups').select('id, navn, type, farve, sort').order('sort', ascending: true),
        supabase.from('group_members').select('group_id, is_captain').eq('user_id', userId),
        // Alle medlemskaber (uden trænere) → bruges til "X af Y har svaret"
        // på afstemninger. Trænere tæller ikke med som svar-pligtige.
        supabase.from('group_members').select('group_id, user_id, is_trainer'),
      ]);

      final trainingsRaw = List<Map<String, dynamic>>.from(results[0] as List);
      // Synlighed: spillere ser kun aktiviteter der er "åbnet" (synlig_fra er
      // null eller passeret). Staff (admin/træner) ser altid alt.
      final nowVis = DateTime.now();
      final trainings = widget.isAdmin
          ? trainingsRaw
          : trainingsRaw.where((t) {
              final sf = t['synlig_fra'] as String?;
              if (sf == null) return true;
              return !DateTime.parse(sf).toLocal().isAfter(nowVis);
            }).toList();
      final pollsAll    = List<Map<String, dynamic>>.from(results[1] as List);
      final profileRows = List<Map<String, dynamic>>.from(results[2] as List);
      final groups      = List<Map<String, dynamic>>.from(results[3] as List);
      final myGmRows    = List<Map<String, dynamic>>.from(results[4] as List);
      final myGroupIds  = myGmRows.map((r) => r['group_id'] as String).toSet();
      final myCaptainGroupIds = myGmRows
          .where((r) => r['is_captain'] == true)
          .map((r) => r['group_id'] as String)
          .toSet();

      // Hvem er træner for hvilke hold? Bruges to steder: til at afgøre om en
      // deltager optager en spillerplads, og til at tælle svar-pligtige på
      // afstemninger. En person kan være træner på ét hold og spiller på et
      // andet, så det afgøres pr. hold — ikke på profil-rollen.
      final allGmRows = List<Map<String, dynamic>>.from(results[5] as List);
      final trainerGroupsOf = <String, Set<String>>{};
      final playersPerGroup = <String, Set<String>>{};
      for (final r in allGmRows) {
        final uid = r['user_id'] as String;
        final gid = r['group_id'] as String;
        if (r['is_trainer'] == true) {
          (trainerGroupsOf[uid] ??= {}).add(gid);
        } else {
          (playersPerGroup[gid] ??= {}).add(uid);
        }
      }

      // Filtrér åbne polls
      final polls = pollsAll.where((p) {
        final l = p['lukket_at'] as String?;
        if (l == null) return true;
        return DateTime.parse(l).isAfter(DateTime.now());
      }).toList();

      // Hent participants og poll-data parallelt (med eksplicit FK for at undgå PGRST201)
      final trainingIds = trainings.map((t) => t['id'] as String).toList();
      final pollIds = polls.map((p) => p['id'] as String).toList();

      final tpFuture = trainingIds.isEmpty
          ? Future.value(const <Map<String, dynamic>>[])
          : supabase.from('training_participants')
              .select('training_id, user_id, status, updated_at, '
                      'profiles!training_participants_user_id_fkey(navn, rolle)')
              .inFilter('training_id', trainingIds)
              .order('updated_at', ascending: true);

      final optionsFuture = pollIds.isEmpty
          ? Future.value(const <Map<String, dynamic>>[])
          : supabase.from('poll_options')
              .select('id, poll_id, option_tid, beskrivelse, heldags')
              .inFilter('poll_id', pollIds)
              // Ældste dato først (klienten sorterer faldende som standard).
              .order('option_tid', ascending: true);

      final dataResults = await Future.wait([tpFuture, optionsFuture]);
      final allTp      = List<Map<String, dynamic>>.from(dataResults[0] as List);
      final allOptions = List<Map<String, dynamic>>.from(dataResults[1] as List);

      // Hent alle poll_responses (med navne) for disse options
      final optionIds = allOptions.map((o) => o['id'] as String).toList();
      final allPr = optionIds.isEmpty
          ? const <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(await supabase
              .from('poll_responses')
              .select('poll_option_id, user_id, svar, '
                      'profiles!poll_responses_user_id_fkey(navn)')
              .inFilter('poll_option_id', optionIds) as List);

      // Hold pr. begivenhed — afgør hvem der deltager som træner.
      final trainingGroups = <String, Set<String>>{
        for (final t in trainings)
          t['id'] as String: _trainingGroupIds(t).toSet()
      };

      /// Deltager personen som træner på netop denne begivenhed? Er der hold
      /// på begivenheden, tæller kun træner-flaget for dét/de hold. Er den
      /// klub-bred (uden hold), tæller det at være træner for et hold i det
      /// hele taget.
      bool trainerHere(String uid, String tid) {
        final mine = trainerGroupsOf[uid];
        if (mine == null || mine.isEmpty) return false;
        final gids = trainingGroups[tid] ?? const <String>{};
        if (gids.isEmpty) return true;
        return gids.any(mine.contains);
      }

      // Aggregér: deltagere pr. træning/status. Trænere tælles separat
      // og optager ikke en spillerplads.
      final tpGrouped = <String, Map<String, List<_Participant>>>{};
      final myStatusMap = <String, String>{};
      for (final r in allTp) {
        final tid    = r['training_id'] as String;
        final uid    = r['user_id']     as String;
        final status = r['status']      as String;
        final profile = r['profiles'] as Map<String, dynamic>?;
        final navn   = profile?['navn'] as String? ?? '(ukendt)';
        final isTrainer = trainerHere(uid, tid);
        final updatedAt = DateTime.parse(r['updated_at'] as String);

        tpGrouped.putIfAbsent(tid, () => {
          'tilmeldt':   <_Participant>[],
          'venteliste': <_Participant>[],
          'afmeldt':    <_Participant>[],
          'træner':     <_Participant>[],
        });

        final participant = _Participant(
          navn: navn, updatedAt: updatedAt, isTrainer: isTrainer);

        if (isTrainer && status == 'tilmeldt') {
          // Træner-spot — optager ikke en spillerplads
          tpGrouped[tid]!['træner']!.add(participant);
        } else {
          tpGrouped[tid]![status]?.add(participant);
        }
        if (uid == userId) myStatusMap[tid] = status;
      }

      // Aggregér: stemmere pr. option
      final votersGrouped = <String, ({List<String> yes, List<String> no})>{};
      final myVotes = <String, bool>{};
      for (final r in allPr) {
        final oid  = r['poll_option_id'] as String;
        final uid  = r['user_id']        as String;
        final svar = r['svar']           as bool;
        final navn = (r['profiles'] as Map<String, dynamic>?)?['navn']
                     as String? ?? '(ukendt)';
        votersGrouped.putIfAbsent(oid, () => (yes: <String>[], no: <String>[]));
        if (svar) {
          votersGrouped[oid]!.yes.add(navn);
        } else {
          votersGrouped[oid]!.no.add(navn);
        }
        if (uid == userId) myVotes[oid] = svar;
      }

      // Gæster/afløsere pr. træning (tæller med i "tilmeldt X/Y").
      final guestCounts = <String, int>{};
      if (trainingIds.isNotEmpty) {
        try {
          final gRows = await supabase
              .from('training_guests')
              .select('training_id')
              .inFilter('training_id', trainingIds);
          for (final r in List<Map<String, dynamic>>.from(gRows as List)) {
            final tid = r['training_id'] as String;
            guestCounts[tid] = (guestCounts[tid] ?? 0) + 1;
          }
        } catch (_) {}
      }

      final items = <_FeedItem>[];

      for (final t in trainings) {
        final tid = t['id'] as String;
        final g = tpGrouped[tid] ?? {
          'tilmeldt':   <_Participant>[],
          'venteliste': <_Participant>[],
          'afmeldt':    <_Participant>[],
          'træner':     <_Participant>[],
        };
        items.add(_TrainingFeedItem(
          training: t,
          myStatus: myStatusMap[tid],
          signedUpCount: g['tilmeldt']!.length + (guestCounts[tid] ?? 0),
          tilmeldte:  g['tilmeldt']!,
          venteliste: g['venteliste']!,
          afmeldte:   g['afmeldt']!,
          trainere:   g['træner']!,
        ));
      }

      for (final p in polls) {
        final pollId = p['id'] as String;
        final options = allOptions.where((o) => o['poll_id'] == pollId).toList();
        final optIds = options.map((o) => o['id'] as String).toSet();
        final respondents = <String>{};
        final voters = <String, _OptionVoters>{};
        for (final oid in optIds) {
          final v = votersGrouped[oid];
          voters[oid] = _OptionVoters(
            yes: v?.yes ?? const [],
            no:  v?.no  ?? const [],
          );
        }
        for (final r in allPr) {
          if (optIds.contains(r['poll_option_id'])) {
            respondents.add(r['user_id'] as String);
          }
        }
        // "X af Y har svaret": Y er afstemningens hold uden trænere. Gælder
        // den flere hold, tælles spillerne på tværs (uden dubletter).
        // (Tidligere blev ALLE klubbens profiler talt med, også folk der slet
        // ikke var på holdet — så tallet var altid for højt.)
        final pollGids = _pollGroupIds(p);
        final totalMembers = pollGids.isEmpty
            ? profileRows.length
            : {
                for (final gid in pollGids)
                  ...(playersPerGroup[gid] ?? const <String>{})
              }.length;
        items.add(_PollFeedItem(
          poll: p,
          options: options,
          myVotes: myVotes,
          respondedCount: respondents.length,
          totalMembers: totalMembers,
          votersByOption: voters,
        ));
      }

      items.sort((a, b) => a.sortKey.compareTo(b.sortKey));

      // Kun det almindelige feed caches. Historik-visningen er et andet og
      // meget større udsnit, og den skal ikke overskrive det man ser først.
      if (!withHistory) {
        CacheService.put(
            _feedNoegle,
            items
                .map(feedItemTilJson)
                .whereType<Map<String, dynamic>>()
                .toList());
      }

      setState(() {
        _items = items;
        _groups = groups;
        _myGroupIds = myGroupIds;
        _myStatusIds = myStatusMap.keys.toSet();
        _myCaptainGroupIds = myCaptainGroupIds;
        _myTrainerGroupIds = trainerGroupsOf[userId] ?? const {};
        _playersPerGroup = playersPerGroup;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // Ved en stille genindlæsning står der allerede en brugbar liste på
      // skærmen. En kortvarig netværksfejl må ikke bytte den ud med en
      // fejlskærm — handlingen viser selv sin egen besked.
      if (stille) {
        setState(() => _loading = false);
        return;
      }
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _signUp(_TrainingFeedItem item) async {
    try {
      final status = await supabase.rpc('register_for_training',
          params: {'p_training_id': item.training['id']});
      if (!mounted) return;
      _snack(context,
          status == 'tilmeldt' ? 'Du er tilmeldt' : 'Du er på venteliste',
          status == 'tilmeldt' ? Colors.green.shade400 : Colors.orange.shade400);
      await reload(stille: true);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, Colors.red.shade400);
    }
  }

  /// AFBUD — sætter status='afmeldt'. Efter fristen advares der om at det kan
  /// koste en udeblivelses-bøde (4a); selve afbud+bøde sker server-side.
  Future<void> _decline(_TrainingFeedItem item) async {
    final deadline =
        DateTime.parse(item.training['tilmeldings_deadline'] as String).toLocal();
    final late = DateTime.now().isAfter(deadline);
    final wasSignedUp =
        item.myStatus == 'tilmeldt' || item.myStatus == 'venteliste';

    if (late && wasSignedUp) {
      final cfg = await ClubConfig.fetchNoShowConfig();
      final willFine = cfg.autoEnabled && cfg.fineTypeId != null;
      final kr = _fmtKr(cfg.belobOere ?? 0);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(children: [
            const Icon(Icons.warning_amber_rounded, color: _gold),
            const SizedBox(width: 8),
            const Expanded(child: Text('Fristen er overskredet')),
          ]),
          content: Text(willFine
              ? 'Melder du afbud nu, koster det en udeblivelses-bøde på $kr.'
              : 'Tilmeldingsfristen er overskredet. Vil du melde afbud alligevel?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Behold min tilmelding')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: _danger),
              child: Text(willFine ? 'Meld afbud · $kr' : 'Meld afbud'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      try {
        final oere = await supabase.rpc('late_cancel_training',
            params: {'p_training_id': item.training['id']});
        if (!mounted) return;
        final fined = (oere is num) && oere > 0;
        _snack(
            context,
            fined
                ? 'Afbud sendt — bøde på ${_fmtKr((oere).toInt())} tilføjet'
                : 'Afbud sendt',
            fined ? _gold : _textSecondary);
        await reload(stille: true);
      } on PostgrestException catch (e) {
        if (mounted) _snack(context, e.message, Colors.red.shade400);
      }
      return;
    }

    try {
      await supabase.from('training_participants').upsert({
        'training_id': item.training['id'],
        'user_id':     supabase.auth.currentUser!.id,
        'status':      'afmeldt',
      }, onConflict: 'training_id,user_id');
      if (!mounted) return;
      _snack(context, 'Afbud sendt', _textSecondary);
      await reload(stille: true);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, Colors.red.shade400);
    }
  }

  Future<bool> _confirmDelete(String hvad, String navn) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Slet $hvad?'),
        content: Text('"$navn" fjernes permanent for alle. Det kan ikke fortrydes.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annullér')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: _danger),
            child: const Text('Slet'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteTraining(_TrainingFeedItem item) async {
    final id = item.training['id'] as String;
    final titel = item.training['titel'] as String;
    if (!await _confirmDelete('begivenhed', titel)) return;
    try {
      // Fjern tilmeldinger først (hvis FK ikke sletter dem automatisk).
      await supabase.from('training_participants').delete().eq('training_id', id);
      final deleted = await supabase.from('trainings').delete().eq('id', id).select();
      if (!mounted) return;
      _snack(
        context,
        (deleted as List).isEmpty
            ? 'Kunne ikke slette — mangler du rettigheder?'
            : 'Begivenhed slettet',
        (deleted).isEmpty ? _danger : _textSecondary,
      );
      await reload(stille: true);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
      await reload(stille: true);
    }
  }

  /// Må den aktuelle bruger redigere/slette denne aktivitet? (staff, opretter
  /// eller kaptajn for et af aktivitetens hold)
  bool _canManageTraining(Map<String, dynamic> t) {
    if (widget.isAdmin) return true;
    if (t['created_by'] == supabase.auth.currentUser?.id) return true;
    return _trainingGroupIds(t).any(_myCaptainGroupIds.contains);
  }

  bool _canManagePoll(Map<String, dynamic> p) {
    if (widget.isAdmin) return true;
    if (p['created_by'] == supabase.auth.currentUser?.id) return true;
    // Kaptajn for mindst ét af afstemningens hold.
    return _pollGroupIds(p).any(_myCaptainGroupIds.contains);
  }

  /// Navne på de hold en aktivitet gælder (tom = alle hold → vis intet).
  List<String> _groupNamesFor(Map<String, dynamic> t) {
    return _trainingGroupIds(t)
        .map((id) {
          final g = _groups.firstWhere((e) => e['id'] == id,
              orElse: () => const <String, dynamic>{});
          return g['navn'] as String?;
        })
        .whereType<String>()
        .toList();
  }

  Future<void> _publishTraining(_TrainingFeedItem item) async {
    final id = item.training['id'] as String;
    try {
      // synlig_fra = null → straks synlig for alle (overstyrer det planlagte tidspunkt).
      final updated = await supabase.from('trainings')
          .update({'synlig_fra': null}).eq('id', id).select();
      if (!mounted) return;
      _snack(
        context,
        (updated as List).isEmpty
            ? 'Kunne ikke udgive — mangler du rettigheder?'
            : 'Udgivet — nu synlig for spillerne',
        (updated).isEmpty ? _danger : _success,
      );
      await reload(stille: true);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  Future<void> _deletePoll(_PollFeedItem item) async {
    final id = item.poll['id'] as String;
    final titel = item.poll['titel'] as String;
    if (!await _confirmDelete('afstemning', titel)) return;
    try {
      final opts = await supabase.from('poll_options').select('id').eq('poll_id', id);
      final optIds = (opts as List).map((o) => o['id'] as String).toList();
      if (optIds.isNotEmpty) {
        await supabase.from('poll_responses').delete().inFilter('poll_option_id', optIds);
      }
      await supabase.from('poll_options').delete().eq('poll_id', id);
      final deleted = await supabase.from('polls').delete().eq('id', id).select();
      if (!mounted) return;
      _snack(
        context,
        (deleted as List).isEmpty
            ? 'Kunne ikke slette — mangler du rettigheder?'
            : 'Afstemning slettet',
        (deleted).isEmpty ? _danger : _textSecondary,
      );
      await reload(stille: true);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
      await reload(stille: true);
    }
  }


  Future<void> _vote(_PollFeedItem item, String optionId, bool svar) async {
    final originalVote = item.myVotes[optionId];
    setState(() {
      final updated = {...item.myVotes, optionId: svar};
      final idx = _items.indexOf(item);
      if (idx >= 0) {
        _items = [..._items]..[idx] = _PollFeedItem(
          poll: item.poll,
          options: item.options,
          myVotes: updated,
          respondedCount: item.respondedCount,
          totalMembers: item.totalMembers,
          votersByOption: item.votersByOption,
        );
      }
    });
    try {
      await supabase.from('poll_responses').upsert({
        'poll_option_id': optionId,
        'user_id':        supabase.auth.currentUser!.id,
        'svar':           svar,
      }, onConflict: 'poll_option_id,user_id');
      // Reload for at få voter-lister opdateret
      await reload(stille: true);
    } on PostgrestException catch (e) {
      // Rul tilbage
      setState(() {
        final updated = {...item.myVotes};
        if (originalVote == null) {
          updated.remove(optionId);
        } else {
          updated[optionId] = originalVote;
        }
        final idx = _items.indexWhere((it) =>
            it is _PollFeedItem && (it).poll['id'] == item.poll['id']);
        if (idx >= 0) {
          _items = [..._items]..[idx] = _PollFeedItem(
            poll: item.poll,
            options: item.options,
            myVotes: updated,
            respondedCount: item.respondedCount,
            totalMembers: item.totalMembers,
            votersByOption: item.votersByOption,
          );
        }
      });
      if (mounted) _snack(context, e.message, Colors.red.shade400);
    }
  }

  /// Rund filter-chip (Alle / Træninger / Kampe) — accent-fyldt når aktiv.
  Widget _feedFilterChip(String label, int value) {
    final active = _activitySubview == value;
    return GestureDetector(
      onTap: () => setState(() => _activitySubview = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? _neon : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? _neon : _borderSubtle),
        ),
        child: Text(label,
            style: _body(
                size: 12.5,
                weight: FontWeight.w700,
                color: active ? Colors.white : _textSecondary)),
      ),
    );
  }

  /// Er der et aktivt hold-filter (bruges af tragt-badgen i app-headeren)?
  bool get holdFilterActive => _switcherGroupId != null || _allTeams;

  /// Samme valgmuligheder som mobilens tragt-sheet, men som data PC-sidebaren
  /// kan tegne. State'en er den samme (`_switcherGroupId` / `_allTeams`), så
  /// de to indgange kan ikke komme ud af trit.
  HoldFilterModel? get holdFilter {
    final mine = _groups.where((g) => _myGroupIds.contains(g['id'])).toList();
    final andre =
        _groups.where((g) => !_myGroupIds.contains(g['id'])).toList();
    final canSeeAll = widget.isFullAdmin;
    if (mine.isEmpty && !canSeeAll) return null;

    HoldFilterEntry af(Map<String, dynamic> g) => HoldFilterEntry(
          id: g['id'] as String,
          navn: g['navn'] as String,
          farve: holdFarve(g['farve']),
        );

    return HoldFilterModel(
      mine: [
        if (mine.isNotEmpty)
          const HoldFilterEntry(id: null, navn: 'Alle mine hold', farve: _neon),
        ...mine.map(af),
      ],
      klub: canSeeAll
          ? [
              const HoldFilterEntry(
                  id: null, navn: 'Alle klubbens hold', farve: _gold),
              ...andre.map(af),
            ]
          : const [],
      erValgt: (id, {required klub}) =>
          _switcherGroupId == id && _allTeams == klub,
      vaelg: (id, {required klub}) => setState(() {
        _switcherGroupId = id;
        _allTeams = klub;
      }),
    );
  }

  /// Åbner hold-filteret som bundsheet — kaldes af tragt-ikonet i app-headeren.
  Future<void> showHoldFilterSheet() async {
    final myGroups =
        _groups.where((g) => _myGroupIds.contains(g['id'])).toList();
    // Admin kan slå over på hele klubben; alle andre ser kun deres egne hold.
    final canSeeAll = widget.isFullAdmin;
    if (myGroups.isEmpty && !canSeeAll) {
      _snack(context, 'Du er ikke på noget hold endnu', _textSecondary);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        // id == null → "alle" på det aktuelle niveau (mine hold / hele klubben)
        Widget option(String? id, String label, Color dot, {bool all = false}) {
          final selected = _switcherGroupId == id && _allTeams == all;
          return InkWell(
            onTap: () {
              setState(() {
                _switcherGroupId = id;
                _allTeams = all;
              });
              Navigator.of(ctx).pop();
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: selected
                    ? _neon.withValues(alpha: 0.14)
                    : _surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: selected ? _neon : _borderSubtle),
              ),
              child: Row(children: [
                Container(
                  width: 11, height: 11,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(label,
                      style: _body(
                          size: 14,
                          weight: FontWeight.w600,
                          color: selected ? _neon : _textPrimary)),
                ),
                if (selected)
                  const Icon(Icons.check, size: 18, color: _neon),
              ]),
            ),
          );
        }

        Color hex(String? h) {
          if (h == null || h.isEmpty) return _textSecondary;
          return Color(int.parse(h.replaceFirst('#', ''), radix: 16) | 0xFF000000);
        }

        final otherGroups = _groups
            .where((g) => !_myGroupIds.contains(g['id']))
            .toList();
        return SafeArea(
          top: false,
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.8),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _borderSubtle),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('VÆLG HOLD',
                      style: _cond(size: 20, weight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                      canSeeAll
                          ? 'Filtrér begivenhederne — dine egne hold, hele '
                              'klubben, eller ét bestemt hold.'
                          : 'Filtrér begivenhederne til ét af dine hold.',
                      style: _body(size: 12.5, color: _textSecondary)),
                  const SizedBox(height: 14),
                  if (myGroups.isNotEmpty) option(null, 'Alle mine hold', _neon),
                  for (final g in myGroups)
                    option(g['id'] as String, g['navn'] as String,
                        hex(g['farve'] as String?)),
                  if (canSeeAll) ...[
                    const SizedBox(height: 10),
                    Text('HELE KLUBBEN',
                        style: _body(
                            size: 11.5,
                            weight: FontWeight.w700,
                            color: _textMuted,
                            spacing: 1)),
                    const SizedBox(height: 8),
                    option(null, 'Alle klubbens hold', _gold, all: true),
                    for (final g in otherGroups)
                      option(g['id'] as String, g['navn'] as String,
                          hex(g['farve'] as String?), all: true),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // Ét kort i feedet (træning/kamp/historik/afstemning).
  Widget _feedCard(_FeedItem item) {
    final showingTrainings = _activeView == 0;
    return switch (item) {
      _TrainingFeedItem t => (showingTrainings && _showHistory)
          ? _HistoryTrainingCard(item: t)
          : _FeedTrainingCard(
              item: t,
              isAdmin: widget.isAdmin,
              canManage: _canManageTraining(t.training),
              groupNames: _groupNamesFor(t.training),
              onSignUp: () => _signUp(t),
              onDecline: () => _decline(t),
              onDelete:
                  _canManageTraining(t.training) ? () => _deleteTraining(t) : null,
              onPublish:
                  _canManageTraining(t.training) ? () => _publishTraining(t) : null,
            ),
      _PollFeedItem p => _FeedPollCard(
          item: p,
          isAdmin: widget.isAdmin,
          groupNames: _groupNamesFor(p.poll),
          onVote: (optionId, svar) => _vote(p, optionId, svar),
          onDelete: _canManagePoll(p.poll) ? () => _deletePoll(p) : null,
          onOpenSynergy: widget.isAdmin
              ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FavoritePairsScreen(poll: p.poll),
                    ),
                  )
              : null,
        ),
    };
  }

  static const _months = [
    'JANUAR', 'FEBRUAR', 'MARTS', 'APRIL', 'MAJ', 'JUNI',
    'JULI', 'AUGUST', 'SEPTEMBER', 'OKTOBER', 'NOVEMBER', 'DECEMBER'
  ];
  String _monthLabel(DateTime d) {
    final m = _months[d.month - 1];
    return d.year == DateTime.now().year ? m : '$m ${d.year}';
  }

  Widget _monthDivider(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 12, top: 2),
        child: Row(children: [
          Text(label,
              style: _body(
                  size: 11, weight: FontWeight.w700, spacing: 0.6,
                  color: _textMuted)),
          const SizedBox(width: 10),
          Expanded(child: Container(height: 1, color: _borderSubtle)),
        ]),
      );

  // Interleaver måneds-dividers mellem kort (kun kommende aktiviteter).
  List<Widget> _interleaveMonths(List<_FeedItem> items) {
    final out = <Widget>[];
    String? last;
    for (final item in items) {
      if (item is _TrainingFeedItem) {
        final dt = DateTime.parse(item.training['start_tid'] as String).toLocal();
        final m = _monthLabel(dt);
        if (m != last) {
          last = m;
          out.add(_monthDivider(m));
        }
      }
      out.add(RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _feedCard(item),
        ),
      ));
    }
    return out;
  }

  // ── PC-visning ─────────────────────────────────────────────────────────
  //
  // Samme kort, samme data, samme handlinger som på mobilen — kun opstillingen
  // er anderledes. Mobilen rammer aldrig disse metoder.

  /// Begivenhederne som kompakt tabel med månedsskillere. Ét kort pr. linje
  /// var uoverskueligt når 24 træninger ligner hinanden — her bliver
  /// gentagelserne til kolonner man kan skimme.
  List<Widget> _maanedsTabel(List<_FeedItem> items) {
    final kanStyre = items.whereType<_TrainingFeedItem>()
        .any((t) => _canManageTraining(t.training));
    final out = <Widget>[_tabelHoved(kanStyre: kanStyre)];
    final buffer = <_FeedItem>[];

    void tomBuffer() {
      if (buffer.isEmpty) return;
      final linjer = <Widget>[];
      for (var i = 0; i < buffer.length; i++) {
        final item = buffer[i];
        if (item is! _TrainingFeedItem) {
          // Ikke-træninger (fx afstemninger) beholder deres kort.
          linjer.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: _feedCard(item),
          ));
          continue;
        }
        linjer.add(_FeedTrainingRow(
          item: item,
          isAdmin: widget.isAdmin,
          canManage: _canManageTraining(item.training),
          groupNames: _groupNamesFor(item.training),
          foerste: i == 0,
          visMenuKolonne: kanStyre,
          onSignUp: () => _signUp(item),
          onDecline: () => _decline(item),
          onDelete: _canManageTraining(item.training)
              ? () => _deleteTraining(item)
              : null,
          onPublish: _canManageTraining(item.training)
              ? () => _publishTraining(item)
              : null,
        ));
      }
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Container(
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _borderSubtle),
          ),
          child: Column(children: linjer),
        ),
      ));
      buffer.clear();
    }

    String? sidste;
    for (final item in items) {
      if (item is _TrainingFeedItem) {
        final m = _monthLabel(
            DateTime.parse(item.training['start_tid'] as String).toLocal());
        if (m != sidste) {
          tomBuffer();
          sidste = m;
          out.add(_monthDivider(m));
        }
      }
      buffer.add(item);
    }
    tomBuffer();
    return out;
  }

  /// På PC lægges feedet i venstre spalte med et sidepanel til højre.
  /// Er det ikke PC, returneres indholdet fuldstændig uændret.
  Widget _pcRamme(bool pc, List<_PollFeedItem> polls, Widget indhold) {
    if (!pc) return indhold;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: indhold),
        const SizedBox(width: 24),
        SizedBox(width: 360, child: _pcSidepanel(polls)),
      ],
    );
  }

  /// Højrespalten: afstemninger man mangler at forholde sig til, og hvilke
  /// hold man kigger på. På mobilen er der ikke plads — her er der.
  Widget _pcSidepanel(List<_PollFeedItem> polls) {
    Widget overskrift(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(t,
              style: _body(
                  size: 11,
                  weight: FontWeight.w700,
                  spacing: 0.6,
                  color: _textMuted)),
        );

    final mine = _groups.where((g) => _myGroupIds.contains(g['id'])).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        overskrift('ÅBNE AFSTEMNINGER'),
        // Tegnes altid — også når der ingen er — så det ikke ligner at
        // afstemninger mangler på PC'en.
        if (polls.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _borderSubtle),
            ),
            child: Row(children: [
              const Icon(Icons.how_to_vote_outlined,
                  size: 20, color: _textMuted),
              const SizedBox(width: 11),
              Expanded(
                child: Text('Ingen åbne afstemninger lige nu',
                    style: _body(size: 12.5, color: _textSecondary)),
              ),
            ]),
          )
        else
          for (final p in polls)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: RepaintBoundary(child: _feedCard(p)),
            ),
        const SizedBox(height: 22),
        overskrift(_allTeams ? 'KLUBBENS HOLD' : 'MINE HOLD'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderSubtle),
          ),
          child: Column(
            children: [
              if ((_allTeams ? _groups : mine).isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text('Du er ikke på noget hold endnu',
                      style: _body(size: 12.5, color: _textSecondary)),
                ),
              for (final g in (_allTeams ? _groups : mine))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                          color: holdFarve(g['farve']), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(g['navn'] as String,
                          overflow: TextOverflow.ellipsis,
                          style: _body(size: 13, weight: FontWeight.w600)),
                    ),
                    if (_switcherGroupId == g['id'])
                      const Icon(Icons.filter_list, size: 14, color: _neon),
                  ]),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Meld filteret til PC-sidebaren. Sker før alle tidlige returns, så
    // filteret ikke forsvinder mens der loades eller er tomt.
    meldHoldFilter(holdFilter);
    final theme = Theme.of(context);
    if (_loading) return _loadingSkeleton();
    if (_error != null) return _ErrorView(error: _error!, onRetry: reload);

    // Hold-filtrering: vis kun begivenheder/afstemninger for hold jeg er på
    // (eller fælles uden hold). Switcheren filtrerer yderligere til ét hold.
    // Afstemninger hører til ét hold; aktiviteter kan høre til flere.
    // Flere hold: tom liste = alle. Synlig hvis mindst ét hold er mit; switcheren
    // kræver at det valgte hold er blandt aktivitetens hold. Gælder både
    // begivenheder og afstemninger.
    // _allTeams (kun admin) løfter "kun mine hold"-begrænsningen, så hele
    // klubbens indhold kan ses.
    bool visibleGroups(List<String> gids) {
      if (gids.isEmpty) return true; // fælles for alle
      if (!_allTeams && !gids.any(_myGroupIds.contains)) return false;
      if (_switcherGroupId != null && !gids.contains(_switcherGroupId)) {
        return false;
      }
      return true;
    }
    final polls = _items
        .whereType<_PollFeedItem>()
        .where((p) => visibleGroups(_pollGroupIds(p.poll)))
        .toList();
    // Er man selv sat på begivenheden — fx som afløser for et andet hold —
    // skal man kunne se den, også selvom man ikke er på holdet. Et aktivt
    // hold-filter i tragten går dog stadig forud.
    bool visibleToMe(_TrainingFeedItem t) =>
        (_switcherGroupId == null &&
                _myStatusIds.contains(t.training['id'] as String)) ||
        visibleGroups(_trainingGroupIds(t.training));
    final allTrainings =
        _items.whereType<_TrainingFeedItem>().where(visibleToMe).toList();

    // Arkivering: en begivenhed bliver "historik" 24 timer efter start_tid
    final archiveCutoff = DateTime.now().subtract(const Duration(hours: 24));
    final activeTrainings   = allTrainings.where((t) =>
        DateTime.parse(t.training['start_tid'] as String).isAfter(archiveCutoff))
        .toList();
    final archivedTrainings = allTrainings.where((t) =>
        !DateTime.parse(t.training['start_tid'] as String).isAfter(archiveCutoff))
        .toList()
        // Historik vises nyeste først
        ..sort((a, b) => b.sortKey.compareTo(a.sortKey));

    // Kategorisering af træninger vs kampe
    final source = _showHistory ? archivedTrainings : activeTrainings;
    final trainingItems = source.where((t) =>
        _showInTrainingTab(t.training['titel'] as String)).toList();
    final kampItems = source.where((t) =>
        _showInKampTab(t.training['titel'] as String)).toList();

    final showingTrainings = _activeView == 0;
    final pc = isDesktop(context);

    // Holdleder-fanen: kun overblikket, ingen feed nedenunder.
    if (widget.kunDashboard) {
      return RefreshIndicator(
        onRefresh: () => reload(stille: true),
        child: ListView(
          padding: pc
              ? const EdgeInsets.fromLTRB(22, 18, 22, 40)
              : const EdgeInsets.fromLTRB(14, 14, 14, 90),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: _harAnsvar
                    ? _traenerDashboard()
                    : const Padding(
                        padding: EdgeInsets.all(40),
                        child: _EmptyState(
                          icon: Icons.speed_outlined,
                          title: 'Intet overblik',
                          subtitle: 'Du har ikke ansvar for et hold',
                        ),
                      ),
              ),
            ),
          ],
        ),
      );
    }

    final List<_FeedItem> visible;
    if (showingTrainings) {
      visible = switch (_activitySubview) {
        1 => trainingItems.cast<_FeedItem>(),
        2 => kampItems.cast<_FeedItem>(),
        _ => source.cast<_FeedItem>(), // 0 = Alle
      };
    } else {
      visible = polls.cast<_FeedItem>();
    }

    return RefreshIndicator(
      // RefreshIndicator viser sin egen spinner; skelettet ville bare
      // smide scroll-positionen væk.
      onRefresh: () => reload(stille: true),
      child: ListView(
        padding: pc
            ? const EdgeInsets.fromLTRB(22, 18, 22, 40)
            : const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: pc ? 1800 : 760),
              child: _pcRamme(
                pc,
                polls,
                Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Genvej til dagens tavle — kun når der faktisk er en
                  // træning inden for tre timer, som man må styre.
                  if (showingTrainings && !_showHistory)
                    Builder(builder: (_) {
                      final t = _dagensTraening;
                      return t == null
                          ? const SizedBox.shrink()
                          : _dagensTavleKnap(t);
                    }),
                  // Spillerens egen genvej. Vises kun når træneren har
                  // sat en runde i gang — ellers ville den love noget
                  // der ikke er der endnu.
                  if (showingTrainings && !_showHistory)
                    Builder(builder: (_) {
                      _tjekAktivTavle();
                      final t = _minTavleTraening;
                      final runde = t == null
                          ? null
                          : _aktiveTavler[t.training['id'] as String];
                      return (t == null || runde == null)
                          ? const SizedBox.shrink()
                          : _minBaneKnap(t, runde);
                    }),
                  // Push kan ikke slås til for folk — de skal selv trykke ja.
                  // Banneret tegner sig selv væk når de har gjort det.
                  const _PushBanner(),
                  // Ingen in-body titel: app-headeren viser "DE TALENTLØSE
                  // HJØRRING" + tragt (hold-filter). Vi starter direkte på
                  // Kommende/Historik som i prototypen.
                  // Kommende / Historik + antal begivenheder (matcher prototypen)
                  if (showingTrainings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Row(children: [
                        _KommendeHistorikToggle(
                          showHistory: _showHistory,
                          onChanged: (show) {
                            setState(() => _showHistory = show);
                            if (show && !_historyLoaded) {
                              _historyLoaded = true;
                              reload(includeHistory: true);
                            }
                          },
                        ),
                        const Spacer(),
                        Text('${source.length} begivenheder',
                            style: _body(size: 12.5, color: _textMuted)),
                      ]),
                    ),
                  // Filter-chips Alle / Træninger / Kampe — som prototypen
                  // (kun på kommende aktiviteter; historik viser sæson-overblik)
                  if (showingTrainings && !_showHistory)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Row(children: [
                        _feedFilterChip('Alle', 0),
                        const SizedBox(width: 8),
                        _feedFilterChip('Træninger', 1),
                        const SizedBox(width: 8),
                        _feedFilterChip('Kampe', 2),
                      ]),
                    )
                  else
                    const SizedBox(height: 12),
                  if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(40),
                      child: Column(
                        children: [
                          Icon(
                            showingTrainings
                                ? (_showHistory ? Icons.history : Icons.event_busy)
                                : Icons.how_to_vote_outlined,
                            size: 72, color: _textMuted),
                          const SizedBox(height: 16),
                          Text(
                              showingTrainings
                                  ? (_showHistory
                                      ? 'Ingen arkiverede begivenheder'
                                      : switch (_activitySubview) {
                                          1 => 'Ingen kommende træninger',
                                          2 => 'Ingen kommende kampe',
                                          _ => 'Ingen kommende begivenheder',
                                        })
                                  : 'Ingen aktive afstemninger',
                              style: theme.textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(
                              _showHistory
                                  ? 'Historik fyldes når begivenheder bliver 24 timer gamle'
                                  : (widget.isAdmin
                                      ? 'Tryk Ctrl+K → "opret" for at komme i gang'
                                      : 'Holdet får besked når noget kommer i kalenderen'),
                              style: theme.textTheme.bodySmall,
                              textAlign: TextAlign.center),
                        ],
                      ),
                    )
                  else ...[
                    // Sæson-oversigtskort øverst i Historik-visningen
                    if (showingTrainings && _showHistory)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _SeasonSummaryCard(
                          trainings: visible.cast<_TrainingFeedItem>(),
                        ),
                      ),
                    // Web/bred skærm: sæson-matrix (spiller × dato)
                    if (showingTrainings && _showHistory &&
                        MediaQuery.of(context).size.width >= 700)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: _SeasonMatrix(
                          trainings: visible.cast<_TrainingFeedItem>(),
                        ),
                      ),
                    // "Næste på programmet"-hero — kun den næste kommende aktivitet
                    if (showingTrainings && !_showHistory)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => EventDetailScreen(
                                training: (visible.first as _TrainingFeedItem).training,
                                isStaff: widget.isAdmin,
                                canManage: _canManageTraining(
                                    (visible.first as _TrainingFeedItem).training),
                              ),
                            ),
                          ).then((_) => reload(stille: true)),
                          child: _NextUpHero(
                            item: visible.first as _TrainingFeedItem,
                            isAdmin: widget.isAdmin,
                            onSignUp:  () => _signUp(visible.first as _TrainingFeedItem),
                            onDecline: () => _decline(visible.first as _TrainingFeedItem),
                          ),
                        ),
                      ),
                    // På bred skærm i historik erstattes kort-listen af matrixen.
                    // Kommende aktiviteter grupperes med måneds-dividers (prototype).
                    if (!(showingTrainings && _showHistory &&
                        MediaQuery.of(context).size.width >= 700))
                      ...(showingTrainings && !_showHistory
                          ? (pc
                              ? _maanedsTabel(visible.skip(1).toList())
                              : _interleaveMonths(visible.skip(1).toList()))
                          : visible.map((item) => RepaintBoundary(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: _feedCard(item),
                              )))),
                  ],
                ],
              ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Banner der beder om push — men kun til dem der ikke har det.
///
/// Prompten kan ikke slås til for folk: browseren og telefonen kræver at
/// personen selv trykker ja. Knappen lå kun inde i Profil-fanen, og 17 ud af
/// 22 havde derfor aldrig fundet den. Her ligger den hvor folk kigger.
///
/// Tegner INTET når man allerede har push, eller har lukket banneret.
class _PushBanner extends StatefulWidget {
  const _PushBanner();
  @override
  State<_PushBanner> createState() => _PushBannerState();
}

class _PushBannerState extends State<_PushBanner> {
  static const _skjultNoegle = 'push_banner_skjult';

  /// null = ved det ikke endnu (så tegner vi ingenting frem for at blinke).
  bool? _harPush;
  bool _busy = false;
  bool _skjult = false;

  @override
  void initState() {
    super.initState();
    _skjult = platformStorageGet(_skjultNoegle) == '1';
    if (!_skjult) _tjek();
  }

  Future<void> _tjek() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final row = await supabase
          .from('profiles')
          .select('onesignal_id')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      setState(() => _harPush = row?['onesignal_id'] != null);
    } catch (_) {
      // Kan vi ikke slå det op, tier vi hellere end at tigge uden grund.
      if (mounted) setState(() => _harPush = true);
    }
  }

  void _luk() {
    platformStorageSet(_skjultNoegle, '1');
    setState(() => _skjult = true);
  }

  Future<void> _slaaTil() async {
    setState(() => _busy = true);
    final result = await NotificationService.requestPermissionAndSaveToken();
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case PushResult.saved:
        setState(() => _harPush = true);
        _snack(context, 'Notifikationer aktiveret 🎾', _success);
      case PushResult.denied:
        _snack(
            context,
            'Tilladelse blev ikke givet. Tjek browserens eller telefonens '
            'notifikations-indstillinger og prøv igen.',
            _gold);
      case PushResult.notConfigured:
        _snack(context, 'Notifikationer er ikke sat op endnu.', _gold);
      case PushResult.noUser:
        _snack(context, 'Du skal være logget ind.', _gold);
      case PushResult.error:
        _snack(context, 'Noget gik galt. Prøv igen senere.', _danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_skjult || _harPush != false) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: _neon.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _neon.withValues(alpha: 0.45)),
        ),
        child: Row(children: [
          const Icon(Icons.notifications_active_outlined,
              size: 20, color: _neon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Slå notifikationer til',
                    style: _body(size: 13.5, weight: FontWeight.w700)),
                Text(
                    'Så får du besked om nye kampe, ændringer og rykkere — '
                    'også når appen er lukket.',
                    style: _body(size: 12, color: _textSecondary)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _busy ? null : _slaaTil,
            style: FilledButton.styleFrom(
              backgroundColor: _neon,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              textStyle: _body(size: 13, weight: FontWeight.w700),
            ),
            child: _busy
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Slå til'),
          ),
          IconButton(
            onPressed: _luk,
            icon: const Icon(Icons.close, size: 17, color: _textMuted),
            tooltip: 'Ikke nu',
            visualDensity: VisualDensity.compact,
          ),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bookli — banebooking
//
// En flyttet hjemmekamp betyder at banerne skal flyttes i Bookli, og det er
// præcis det der bliver glemt. Herunder ligger påmindelsen og genvejen.
// ─────────────────────────────────────────────────────────────────────────────

/// Åbner roteringstavlen for en træning.
///
/// Én indgang. Før fandtes to næsten ens, og de var ikke enige: feedets
/// hentede kun profiler, mens begivenhedsdetaljens også havde afløserne
/// med. Samme skærm kunne derfor vise forskellige deltagere alt efter
/// hvor man kom fra.
Future<void> aabnTavle(
  BuildContext context,
  Map<String, dynamic> training, {
  List<TavleSpiller>? kendte,
}) async {
  final d = await TavleService.hentDeltagere(training, kendte: kendte);
  if (!context.mounted) return;
  if (d.spillere.isEmpty) {
    _snack(context, 'Ingen er tilmeldt endnu', _gold);
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => RotationScreen(
      training: training,
      spillere: d.spillere,
      holdAf: d.holdAf,
    ),
  ));
}

/// Er det en hjemmekamp? Kun dem har vi baner til — en udekamp spilles hos
/// modstanderen, og en træning er en fast ugentlig tid.
bool erHjemmekamp(String titel) =>
    titel.toLowerCase().contains('hjemmekamp');

/// Åbner Bookli. SKAL kaldes uden et forudgående await — ellers har
/// browseren mistet brugerens aktivering og blokerer vinduet uden fejl.
/// Samme fælde som MobilePay-knappen.
void aabnBookli(BuildContext context) {
  final url = ClubConfig.bookliUrl;
  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).then((ok) {
    if (!ok && context.mounted) {
      _snack(context, 'Kunne ikke åbne Bookli', _danger);
    }
  });
}

/// Sætter bane_booket på en begivenhed.
Future<bool> saetBaneBooket(BuildContext context, String trainingId,
    {required bool booket}) async {
  try {
    await supabase
        .from('trainings')
        .update({'bane_booket': booket})
        .eq('id', trainingId);
    return true;
  } on PostgrestException catch (e) {
    if (context.mounted) _snack(context, e.message, _danger);
    return false;
  }
}

/// Påmindelsen efter oprettelse eller flytning af en hjemmekamp.
///
/// Returnerer true hvis banerne blev markeret som booket, så kalderen kan
/// opdatere sin visning.
Future<bool> huskBookliDialog(BuildContext context, String trainingId) async {
  final svar = await showDialog<String>(
    context: context,
    builder: (ctx) => fastDialog(
      ctx,
      AlertDialog(
        title: const Text('⚠️ Husk banerne'),
        content: const Text(
            'Husk at flytte eller booke banerne i Bookli!\n\n'
            'Appen kan ikke se Bookli, så den ved kun hvad du fortæller den.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'senere'),
            child: const Text('Senere'),
          ),
          TextButton.icon(
            // Lukker IKKE dialogen: man skal kunne åbne Bookli, ordne det,
            // og komme tilbage og markere det.
            onPressed: () => aabnBookli(ctx),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Åbn Bookli'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'booket'),
            style: FilledButton.styleFrom(backgroundColor: _success,
                foregroundColor: _onSuccess),
            child: const Text('Markér som booket'),
          ),
        ],
      ),
    ),
  );
  if (svar != 'booket' || !context.mounted) return false;
  return saetBaneBooket(context, trainingId, booket: true);
}

/// Forklaringen på en delvis dækket kamp.
///
/// "Mangler 16.30–18.00" fortalte kun halvdelen: man kunne ikke se om
/// det var bookingen der lå forkert, eller kampen der var oprettet på
/// et andet tidspunkt end aftalt. Begge tidsrum skrives derfor ud, med
/// kilden på hver.
///
/// Returnerer (overskrift, forklaring).
(String, String) _delvisTekst(BaneStatus b) {
  final bFra = b.banetidFra, bTil = b.banetidTil;
  final kFra = b.kamptidFra, kTil = b.kamptidTil;

  final bane = bFra == null
      ? 'Baner booket'
      : bTil == null
          ? 'Baner booket fra kl. ${_fmtTime(bFra)}'
          : 'Baner booket kl. ${_fmtTime(bFra)}–${_fmtTime(bTil)}';

  final kamp = (kFra == null || kTil == null)
      ? 'Kampen ligger uden for den tid'
      : 'Kampen er kl. ${_fmtTime(kFra)}–${_fmtTime(kTil)} i appen';

  return (bane, kamp);
}

/// De udækkede stykker, fx "mangler 16.30–18.00".
///
/// Kun de to første nævnes. Flere huller på én kamp er i praksis to
/// bookinger med et hak imellem, og en liste der løber ud over linjen
/// hjælper ingen.
String _hulTekst(List<BaneHul> huller) {
  if (huller.isEmpty) return '';
  final vist = huller
      .take(2)
      .map((h) => '${_fmtTime(h.fra)}–${_fmtTime(h.til)}')
      .join(', ');
  return 'mangler $vist${huller.length > 2 ? ' m.fl.' : ''}';
}

/// Bane-mærket på en hjemmekamp.
///
/// Sandheden kommer fra Bookli gennem automations-broen. Appens eget
/// `bane_booket` er kun et menneskes afkrydsning, og den kunne stå og
/// modsige virkeligheden — en advarselstrekant på en kamp hvor D10, D12
/// og D11 var reserveret. Derfor:
///
///   broen siger BOOKET        → grønt mærke med banenumrene
///   broen siger MANGLER_BANE  → gul advarsel
///   broen svarer ikke         → appens gamle flag, som hidtil
///
/// Mærket markerer IKKE længere noget som booket. Et tryk åbner Bookli,
/// hvor man kan se og rette det rigtige sted. Afkrydsningen findes kun ét
/// sted endnu: påmindelsen når en hjemmekamp oprettes eller flyttes, hvor
/// der ikke er andet at gå efter for dem uden bro.
class BookliBadge extends StatelessWidget {
  final Map<String, dynamic> training;

  /// PC-udgave. Store skærme har plads, og bane-linjen er det eneste
  /// sted banenumrene står — den skal kunne læses på en meters afstand.
  final bool stor;

  const BookliBadge({super.key, required this.training, this.stor = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, BaneStatus>>(
      valueListenable: BaneFacit.lytter,
      builder: (context, _, __) {
        final svar = BaneFacit.af(training['id']);

        if (svar?.booket ?? (training['bane_booket'] == true)) {
          // Kun broen kender banenumrene. Er der ikke noget at fortælle,
          // tegnes intet: "alt er som det skal være" behøver ikke mærkat.
          final baner = svar?.baner ?? const <String>[];
          if (baner.isEmpty) return const SizedBox.shrink();
          return _maerke(
            farve: _success,
            ikon: Icons.sports_tennis,
            tekst: 'Baner booket',
            under: svar?.banetidFra != null && svar?.banetidTil != null
                ? 'kl. ${_fmtTime(svar!.banetidFra!)}'
                    '–${_fmtTime(svar.banetidTil!)}'
                : null,
            baner: baner,
          );
        }

        // Delvis dækning er den farligste tilstand: der ER baner, så alt
        // ser rigtigt ud i Bookli, men kampen løber uden for tiden.
        // Derfor skal mærket sige HVAD der mangler, ikke bare advare.
        final delvis = svar?.delvis ?? false;

        return GestureDetector(
          // Åbnes synkront i trykket, ellers blokerer browseren vinduet.
          onTap: () => aabnBookli(context),
          behavior: HitTestBehavior.opaque,
          child: delvis
              ? _maerke(
                  farve: _gold,
                  ikon: Icons.warning_amber_rounded,
                  tekst: _delvisTekst(svar!).$1,
                  under: '${_delvisTekst(svar).$2} · '
                      '${_hulTekst(svar.mangler)}',
                  baner: svar.baner,
                )
              : _maerke(
                  farve: _gold,
                  ikon: Icons.warning_amber_rounded,
                  tekst: svar == null
                      ? 'Tjek Bookli'
                      : 'Ingen baner booket',
                  under: svar?.kamptidFra != null && svar?.kamptidTil != null
                      ? 'Kampen er kl. ${_fmtTime(svar!.kamptidFra!)}'
                          '–${_fmtTime(svar.kamptidTil!)} i appen'
                      : null,
                ),
        );
      },
    );
  }

  /// Selve mærket. Én form, tre farver — så det er farven og teksten
  /// der skiller tilstandene ad, ikke tre forskellige layouts.
  Widget _maerke({
    required Color farve,
    required IconData ikon,
    required String tekst,
    String? under,
    List<String> baner = const [],
  }) {
    return Container(
      padding: stor
          ? const EdgeInsets.fromLTRB(12, 9, 9, 9)
          : const EdgeInsets.fromLTRB(9, 6, 7, 6),
      decoration: BoxDecoration(
        color: farve.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(stor ? 12 : 10),
        border: Border.all(color: farve.withValues(alpha: 0.5)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ikon, size: stor ? 19 : 15, color: farve),
        SizedBox(width: stor ? 9 : 7),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tekst,
                  style: _body(
                      size: stor ? 14.5 : 12,
                      weight: FontWeight.w800,
                      color: farve),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              if (under != null)
                Text(under,
                    style: _body(
                        size: stor ? 13 : 11,
                        weight: FontWeight.w600,
                        color: farve.withValues(alpha: 0.82)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        // Banenumrene er det man leder efter på vej ud ad døren. De får
        // deres egen brik i den smalle skrift, så de kan læses i et blik.
        for (final b in baner.take(4)) _baneBrik(b, farve),
      ]),
    );
  }

  Widget _baneBrik(String navn, Color farve) => Container(
        margin: EdgeInsets.only(left: stor ? 7 : 5),
        padding: EdgeInsets.symmetric(
            horizontal: stor ? 10 : 7, vertical: stor ? 5 : 3),
        decoration: BoxDecoration(
          color: farve.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(stor ? 8 : 6),
        ),
        child: Text(navn,
            style: _cond(
                size: stor ? 21 : 15, weight: FontWeight.w800, color: farve)),
      );

}

// ─── Træningskort i Oversigt ────────────────────────────────────────────────

const _shortMonths = [
  'JAN', 'FEB', 'MAR', 'APR', 'MAJ', 'JUN',
  'JUL', 'AUG', 'SEP', 'OKT', 'NOV', 'DEC'
];

/// Dato-blok (dag stort i accent + måned) — bruges af hero og event-kort.
Widget _dateBlock(DateTime d, {bool big = false}) => Container(
      constraints: BoxConstraints(minWidth: big ? 50 : 46),
      padding: EdgeInsets.symmetric(
          horizontal: big ? 11 : 10, vertical: big ? 8 : 7),
      decoration: BoxDecoration(
        color: _surfaceElevated,
        borderRadius: BorderRadius.circular(big ? 11 : 10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${d.day}',
              style: _cond(
                  size: big ? 22 : 19, weight: FontWeight.w800, color: _neon)),
          Text(_shortMonths[d.month - 1],
              style: _body(size: 10, color: _textMuted)),
        ],
      ),
    );

class _FeedTrainingCard extends StatefulWidget {
  final _TrainingFeedItem item;
  final bool isAdmin;
  final VoidCallback onSignUp;
  final VoidCallback onDecline;
  final VoidCallback? onDelete;
  final VoidCallback? onPublish;
  final List<String> groupNames;
  final bool canManage; // kaptajn/staff/opretter → må redigere/slette
  /// Kaldes når banerne er markeret som booket, så feedet kan hente igen.
  const _FeedTrainingCard({
    required this.item,
    required this.isAdmin,
    this.canManage = false,
    this.groupNames = const [],
    required this.onSignUp,
    required this.onDecline,
    this.onDelete,
    this.onPublish,
  });
  @override
  State<_FeedTrainingCard> createState() => _FeedTrainingCardState();
}

class _FeedTrainingCardState extends State<_FeedTrainingCard> {
  @override
  Widget build(BuildContext context) {
    final item     = widget.item;
    final t        = item.training;
    final start    = DateTime.parse(t['start_tid'] as String).toLocal();
    final slut     = DateTime.parse(t['slut_tid'] as String).toLocal();
    final deadline = DateTime.parse(t['tilmeldings_deadline'] as String).toLocal();
    final adresse  = t['adresse'] as String;
    final titel    = t['titel'] as String;
    final max      = t['max_deltagere'] as int?;
    final cnt      = item.signedUpCount;
    final status   = item.myStatus;
    final hasAddr  = adresse.isNotEmpty && adresse != _addressUnspecified;
    final deadlinePassed = DateTime.now().isAfter(deadline);
    final canSignUp = !deadlinePassed || widget.isAdmin;
    final canDecline =
        canSignUp || status == 'tilmeldt' || status == 'venteliste';
    final isSignedUp = status == 'tilmeldt' || status == 'venteliste';
    final hasDeclined = status == 'afmeldt';
    final synligFraStr = t['synlig_fra'] as String?;
    final hiddenUntil = synligFraStr == null
        ? null : DateTime.parse(synligFraStr).toLocal();
    final isHidden = hiddenUntil != null && hiddenUntil.isAfter(DateTime.now());
    final staffHidden = widget.isAdmin && isHidden && widget.onPublish != null;

    // Undertekst: "18:00–20:00 · Hallen · Talentløse 1"
    final parts = <String>['${_fmtTime(start)}–${_fmtTime(slut)}'];
    if (hasAddr) parts.add(adresse);
    if (widget.groupNames.isNotEmpty) parts.add(widget.groupNames.join(' + '));
    final subtitle = parts.join(' · ');

    void openDetail() => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => EventDetailScreen(
              training: t, isStaff: widget.isAdmin, canManage: widget.canManage),
        ));

    return GestureDetector(
      onTap: openDetail,
      child: Container(
        decoration: BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderSubtle),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              _dateBlock(start),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(titel.toUpperCase(),
                        style: _cond(size: 16, weight: FontWeight.w700),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: _body(size: 12, color: _textSecondary),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    // Kun for dem der kan gøre noget ved det, og kun på
                    // hjemmekampe hvor banerne ikke er meldt booket.
                    if (widget.canManage && erHjemmekamp(titel)) ...[
                      const SizedBox(height: 5),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: BookliBadge(training: t),
                      ),
                    ],
                    // Fremmøde — samme ordlyd som heroet, så tallet betyder
                    // det samme uanset hvor i feedet man kigger.
                    const SizedBox(height: 3),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.people_outline,
                          size: 13, color: _success),
                      const SizedBox(width: 5),
                      Text.rich(TextSpan(children: [
                        TextSpan(
                            text: '$cnt',
                            style: _body(
                                size: 12,
                                weight: FontWeight.w700,
                                color: _success)),
                        TextSpan(
                            text: max == null
                                ? ' tilmeldt'
                                : ' af $max kommer',
                            style: _body(size: 12, color: _textSecondary)),
                      ])),
                    ]),
                  ],
                ),
              ),
              if (widget.canManage) ...[
                const SizedBox(width: 6),
                _CardMenu(onDelete: widget.onDelete),
              ],
            ]),
            const SizedBox(height: 11),
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: _borderSubtle)),
              ),
              padding: const EdgeInsets.only(top: 11),
              child: staffHidden
                  ? Row(children: [
                      const Icon(Icons.visibility_off_outlined,
                          size: 15, color: _textMuted),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                            'Udgives ${_fmtDate(hiddenUntil)}',
                            style: _body(
                                size: 12.5,
                                weight: FontWeight.w600,
                                color: _textMuted),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      OutlinedButton(
                        onPressed: widget.onPublish,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _neon,
                          side: BorderSide(color: _neon.withValues(alpha: 0.55)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          textStyle: _body(size: 13, weight: FontWeight.w700),
                        ),
                        child: const Text('Udgiv nu'),
                      ),
                    ])
                  : isSignedUp
                      ? Row(children: [
                          Expanded(
                            child: Row(children: [
                              const Icon(Icons.check,
                                  size: 15, color: _success),
                              const SizedBox(width: 6),
                              Text('Tilmeldt',
                                  style: _body(
                                      size: 13,
                                      weight: FontWeight.w700,
                                      color: _success)),
                            ]),
                          ),
                          OutlinedButton(
                            onPressed: canDecline ? widget.onDecline : null,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _danger,
                              side: BorderSide(
                                  color: _danger.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 9),
                              textStyle: _body(size: 13, weight: FontWeight.w700),
                            ),
                            child: const Text('Meld afbud'),
                          ),
                        ])
                      : hasDeclined
                      // Meldt afbud skal se anderledes ud end "ikke svaret
                      // endnu" — ellers kan man ikke se om man har svaret.
                      ? Row(children: [
                          Expanded(
                            child: Row(children: [
                              const Icon(Icons.close,
                                  size: 15, color: _danger),
                              const SizedBox(width: 6),
                              Text('Meldt afbud',
                                  style: _body(
                                      size: 13,
                                      weight: FontWeight.w700,
                                      color: _danger)),
                            ]),
                          ),
                          OutlinedButton(
                            onPressed: canSignUp ? widget.onSignUp : null,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _success,
                              side: BorderSide(
                                  color: _success.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 9),
                              textStyle: _body(size: 13, weight: FontWeight.w700),
                            ),
                            child: const Text('Tilmeld alligevel'),
                          ),
                        ])
                      : Row(children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: canSignUp ? widget.onSignUp : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: _neon,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                textStyle:
                                    _body(size: 13, weight: FontWeight.w700),
                              ),
                              child: const Text('Tilmeld'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: canDecline ? widget.onDecline : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: _surfaceElevated,
                                foregroundColor: _textSecondary,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                textStyle:
                                    _body(size: 13, weight: FontWeight.w700),
                              ),
                              child: const Text('Afbud'),
                            ),
                          ),
                        ]),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── PC: begivenheder som kompakt tabel ─────────────────────────────────────
//
// 24 næsten ens træninger som store kort er umuligt at overskue. Her er én
// linje pr. begivenhed med faste kolonner, så gentagelserne bliver til noget
// man kan skimme. Samme data og samme handlinger som kortet — kun tættere.
// Bruges udelukkende på PC; mobilen har kortene som hidtil.

// Faste kolonner. De voksede med skriften, men kun så meget som der er
// råd til: BEGIVENHED og HOLD deler resten, og ved 1100 px (hvor
// PC-visningen begynder) er der kun omkring 150 px tilbage til dem.
const double _kolDato   = 100;
const double _kolTid    = 120;
const double _kolTilm   = 96;
const double _kolHandl  = 250;
const double _kolMenu   = 38;
const double _kolMellem = 14;

Widget _tabelHoved({required bool kanStyre}) => Padding(
      // Flugter med rækkernes vandrette indrykning (10 px) plus kortets kant.
      padding: const EdgeInsets.fromLTRB(11, 0, 11, 9),
      child: Row(children: [
        SizedBox(width: _kolDato, child: _kolNavn('DATO')),
        const SizedBox(width: _kolMellem),
        Expanded(flex: 3, child: _kolNavn('BEGIVENHED')),
        const SizedBox(width: _kolMellem),
        SizedBox(width: _kolTid, child: _kolNavn('TID')),
        const SizedBox(width: _kolMellem),
        Expanded(flex: 2, child: _kolNavn('HOLD')),
        const SizedBox(width: _kolMellem),
        SizedBox(width: _kolTilm, child: _kolNavn('TILMELDT')),
        const SizedBox(width: _kolMellem),
        const SizedBox(width: _kolHandl),
        if (kanStyre) const SizedBox(width: _kolMenu),
      ]),
    );

Widget _kolNavn(String s) => Text(s,
    style: _body(
        size: 12.5, weight: FontWeight.w700, spacing: 0.9, color: _textMuted));

class _FeedTrainingRow extends StatelessWidget {
  final _TrainingFeedItem item;
  final bool isAdmin;
  final bool canManage;
  final List<String> groupNames;
  final VoidCallback onSignUp;
  final VoidCallback onDecline;
  final VoidCallback? onDelete;
  final VoidCallback? onPublish;
  final bool foerste;

  /// Reserverer menu-kolonnen på alle linjer, også dem uden menu — ellers
  /// ville kolonnerne stå forskudt fra linje til linje.
  final bool visMenuKolonne;

  const _FeedTrainingRow({
    required this.item,
    required this.isAdmin,
    required this.canManage,
    required this.groupNames,
    required this.onSignUp,
    required this.onDecline,
    required this.foerste,
    required this.visMenuKolonne,
    this.onDelete,
    this.onPublish,
  });

  @override
  Widget build(BuildContext context) {
    final t = item.training;
    final start = DateTime.parse(t['start_tid'] as String).toLocal();
    final slut = DateTime.parse(t['slut_tid'] as String).toLocal();
    final deadline =
        DateTime.parse(t['tilmeldings_deadline'] as String).toLocal();
    final adresse = t['adresse'] as String;
    final max = t['max_deltagere'] as int?;
    final cnt = item.signedUpCount;
    final status = item.myStatus;
    final hasAddr = adresse.isNotEmpty && adresse != _addressUnspecified;
    final deadlinePassed = DateTime.now().isAfter(deadline);
    final canSignUp = !deadlinePassed || isAdmin;
    final canDecline =
        canSignUp || status == 'tilmeldt' || status == 'venteliste';
    final isSignedUp = status == 'tilmeldt' || status == 'venteliste';
    final hasDeclined = status == 'afmeldt';
    final synligFraStr = t['synlig_fra'] as String?;
    final hiddenUntil =
        synligFraStr == null ? null : DateTime.parse(synligFraStr).toLocal();
    final isHidden = hiddenUntil != null && hiddenUntil.isAfter(DateTime.now());
    final staffHidden = isAdmin && isHidden && onPublish != null;

    void openDetail() => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => EventDetailScreen(
              training: t, isStaff: isAdmin, canManage: canManage),
        ));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: openDetail,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 17),
          decoration: BoxDecoration(
            border: foerste
                ? null
                : const Border(top: BorderSide(color: _borderSubtle)),
          ),
          child: Row(children: [
            // Dato
            SizedBox(
              width: _kolDato,
              child: Row(children: [
                Text('${start.day}',
                    style: _cond(
                        size: 25, weight: FontWeight.w800, color: _neon)),
                const SizedBox(width: 6),
                Text(_shortMonths[start.month - 1],
                    style: _body(
                        size: 13, weight: FontWeight.w600, color: _textMuted)),
              ]),
            ),
            const SizedBox(width: _kolMellem),
            // Begivenhed (+ adresse som understreg)
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text((t['titel'] as String).toUpperCase(),
                      style: _cond(size: 19.5, weight: FontWeight.w700),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (hasAddr)
                    Text(adresse,
                        style: _body(size: 13, color: _textMuted),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (canManage && erHjemmekamp(t['titel'] as String)) ...[
                    const SizedBox(height: 7),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: BookliBadge(training: t, stor: true),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: _kolMellem),
            // Tid
            SizedBox(
              width: _kolTid,
              child: Text('${_fmtTime(start)}–${_fmtTime(slut)}',
                  style: _body(
                      size: 15, weight: FontWeight.w600,
                      color: _textSecondary),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: _kolMellem),
            // Hold
            Expanded(
              flex: 2,
              child: Text(groupNames.isEmpty ? '—' : groupNames.join(' + '),
                  style: _body(size: 15, color: _textSecondary),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: _kolMellem),
            // Tilmeldt
            SizedBox(
              width: _kolTilm,
              child: Row(children: [
                const Icon(Icons.people_outline, size: 17, color: _success),
                const SizedBox(width: 6),
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: '$cnt',
                          style: _body(
                              size: 15.5,
                              weight: FontWeight.w800,
                              color: _success)),
                      if (max != null)
                        TextSpan(
                            text: ' / $max',
                            style: _body(size: 14, color: _textMuted)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
            ),
            const SizedBox(width: _kolMellem),
            // Handling
            SizedBox(
              width: _kolHandl,
              child: staffHidden
                  ? Row(children: [
                      const Icon(Icons.visibility_off_outlined,
                          size: 17, color: _textMuted),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text('Udgives ${_fmtDate(hiddenUntil)}',
                            style: _body(size: 13.5, color: _textMuted),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      _MiniKnap(
                          label: 'Udgiv nu',
                          farve: _neon,
                          onTap: onPublish),
                    ])
                  : isSignedUp
                      ? Row(children: [
                          const Icon(Icons.check, size: 17, color: _success),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text('Tilmeldt',
                                style: _body(
                                    size: 15,
                                    weight: FontWeight.w700,
                                    color: _success),
                                maxLines: 1),
                          ),
                          _MiniKnap(
                              label: 'Afbud',
                              farve: _danger,
                              onTap: canDecline ? onDecline : null),
                        ])
                      : hasDeclined
                          ? Row(children: [
                              const Icon(Icons.close, size: 17, color: _danger),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text('Meldt afbud',
                                    style: _body(
                                        size: 15,
                                        weight: FontWeight.w700,
                                        color: _danger),
                                    maxLines: 1),
                              ),
                              _MiniKnap(
                                  label: 'Tilmeld',
                                  farve: _success,
                                  onTap: canSignUp ? onSignUp : null),
                            ])
                          : Row(children: [
                              Expanded(
                                child: _MiniKnap(
                                    label: 'Tilmeld',
                                    farve: _neon,
                                    fyldt: true,
                                    bred: true,
                                    onTap: canSignUp ? onSignUp : null),
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: _MiniKnap(
                                    label: 'Afbud',
                                    farve: _textSecondary,
                                    bred: true,
                                    onTap: canDecline ? onDecline : null),
                              ),
                            ]),
            ),
            if (visMenuKolonne)
              SizedBox(
                width: _kolMenu,
                child: canManage
                    ? _CardMenu(onDelete: onDelete)
                    : const SizedBox.shrink(),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Lav knap til tabellinjerne — samme handlinger som kortets, bare i den
/// højde en tabelrække har råd til.
class _MiniKnap extends StatelessWidget {
  final String label;
  final Color farve;
  final VoidCallback? onTap;
  final bool fyldt;
  final bool bred;
  const _MiniKnap({
    required this.label,
    required this.farve,
    required this.onTap,
    this.fyldt = false,
    this.bred = false,
  });

  @override
  Widget build(BuildContext context) {
    final aktiv = onTap != null;
    final f = aktiv ? farve : _textMuted;
    return Material(
      color: fyldt && aktiv ? f : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding:
              EdgeInsets.symmetric(horizontal: bred ? 10 : 14, vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: fyldt && aktiv
                ? null
                : Border.all(color: f.withValues(alpha: 0.5)),
          ),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(
                  size: 14,
                  weight: FontWeight.w700,
                  color: fyldt && aktiv ? Colors.white : f)),
        ),
      ),
    );
  }
}

/// Kort-overløbsmenu (kaptajn/staff): slet. Stopper tap i at åbne detalje.
class _CardMenu extends StatelessWidget {
  final VoidCallback? onDelete;
  const _CardMenu({this.onDelete});
  @override
  Widget build(BuildContext context) {
    if (onDelete == null) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, size: 20, color: _textMuted),
      padding: EdgeInsets.zero,
      onSelected: (v) {
        if (v == 'delete') onDelete?.call();
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'delete',
          child: Row(children: [
            Icon(Icons.delete_outline, size: 18, color: _danger),
            SizedBox(width: 10),
            Text('Slet begivenhed'),
          ]),
        ),
      ],
    );
  }
}

class _ParticipantGroup extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;
  final List<String> names;
  const _ParticipantGroup({
    required this.label,
    required this.color,
    required this.icon,
    required this.names,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: color,
                    fontSize: 10,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.bold)),
            const SizedBox(width: 6),
            Text('· ${names.length}',
                style: const TextStyle(
                    color: _textSecondary, fontSize: 11)),
          ],
        ),
        const SizedBox(height: 6),
        if (names.isEmpty)
          const Padding(
            padding: EdgeInsets.only(left: 20),
            child: Text('Ingen',
                style: TextStyle(color: _textMuted, fontSize: 13)),
          )
        else
          Wrap(
            spacing: 6, runSpacing: 6,
            children: names.map((n) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _surfaceElevated,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                    color: color.withValues(alpha: 0.3), width: 1),
              ),
              child: Text(n,
                  style: const TextStyle(
                      color: _textPrimary, fontSize: 13,
                      fontWeight: FontWeight.w600)),
            )).toList(),
          ),
      ],
    );
  }
}

// ─── Poll-kort i Oversigt ───────────────────────────────────────────────────

class _FeedPollCard extends StatefulWidget {
  final _PollFeedItem item;
  final bool isAdmin;
  final void Function(String optionId, bool svar) onVote;
  final VoidCallback? onOpenSynergy;
  final VoidCallback? onDelete;
  /// Hold afstemningen gælder. Tom = klub-bred → ingen badge.
  final List<String> groupNames;
  const _FeedPollCard({
    required this.item,
    required this.isAdmin,
    required this.onVote,
    this.onOpenSynergy,
    this.onDelete,
    this.groupNames = const [],
  });
  @override
  State<_FeedPollCard> createState() => _FeedPollCardState();
}

class _FeedPollCardState extends State<_FeedPollCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item  = widget.item;
    final p     = item.poll;
    final beskr = p['beskrivelse'] as String?;
    final missing = item.totalMembers - item.respondedCount;
    final hasAnyVoter = item.votersByOption.values
        .any((v) => v.yes.isNotEmpty || v.no.isNotEmpty);

    // Er det en tekstafstemning? Feltet er sandheden, men hvis det ikke er
    // hentet med, afgør DATA det: har ingen af svarmulighederne et
    // tidspunkt, kan det umuligt være en datoafstemning. Kortet skal kunne
    // tegne sig selv også når en forespørgsel glemmer en kolonne — før
    // kastede det en fejl, og i release tegner Flutter bare en grå boks.
    final erTekst = p['type'] == 'tekst' ||
        (p['type'] == null &&
            item.options.every((o) => o['option_tid'] == null));

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.purple.shade300.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text('AFSTEMNING',
                          style: TextStyle(
                              color: Colors.purple.shade200,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5)),
                    ),
                    // Hvilke hold er spurgt? Vigtigt nu hvor en afstemning kan
                    // dække flere hold. Tom = klub-bred → ingen badge.
                    if (widget.groupNames.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: _borderSubtle),
                        ),
                        child: Text(widget.groupNames.join(' + '),
                            style: _body(
                                size: 10.5,
                                weight: FontWeight.w700,
                                color: _textSecondary)),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: missing > 0
                            ? Colors.orange.shade400.withValues(alpha: 0.12)
                            : Colors.green.shade400.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: (missing > 0
                                    ? Colors.orange.shade400
                                    : Colors.green.shade400)
                                .withValues(alpha: 0.4),
                            width: 1),
                      ),
                      child: Text(
                        missing > 0
                            ? '$missing mangler at svare'
                            : 'Alle har svaret',
                        style: TextStyle(
                            color: missing > 0
                                ? Colors.orange.shade400
                                : Colors.green.shade400,
                            fontSize: 12,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (widget.isAdmin && widget.onOpenSynergy != null)
                      Tooltip(
                        message: 'Åbn synergi-rapport',
                        child: IconButton(
                          onPressed: widget.onOpenSynergy,
                          icon: const Icon(Icons.insights,
                              size: 20, color: _neon),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        ),
                      ),
                    if (widget.onDelete != null)
                      Tooltip(
                        message: 'Slet afstemning',
                        child: IconButton(
                          onPressed: widget.onDelete,
                          icon: const Icon(Icons.delete_outline,
                              size: 20, color: _danger),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(p['titel'] as String, style: theme.textTheme.titleLarge),
                if (beskr != null && beskr.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(beskr,
                      style: theme.textTheme.bodyMedium?.copyWith(color: _textSecondary)),
                ],
                const SizedBox(height: 14),
                if (item.options.isEmpty)
                  Text(erTekst
                      ? 'Ingen svarmuligheder endnu'
                      : 'Ingen datoer endnu', style: theme.textTheme.bodySmall)
                else if (erTekst)
                  ...item.options.map((o) {
                    final id = o['id'] as String;
                    final yes =
                        (item.votersByOption[id]?.yes ?? const <String>[]).length;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        const Icon(Icons.radio_button_unchecked,
                            size: 16, color: _textMuted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(o['beskrivelse'] as String? ?? '',
                              style: theme.textTheme.bodyLarge
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                        ),
                        Text('$yes',
                            style: _cond(
                                size: 16,
                                weight: FontWeight.w800,
                                color: _textSecondary)),
                      ]),
                    );
                  })
                else
                  ...item.options.map((o) {
                    final id  = o['id'] as String;
                    // tryParse, ikke parse: én svarmulighed uden tidspunkt
                    // må ikke kunne vælte hele kortet.
                    final tid = DateTime.tryParse(
                            o['option_tid'] as String? ?? '')
                        ?.toLocal();
                    final lbl = o['beskrivelse'] as String?;
                    final my  = item.myVotes[id];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 140),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                    tid == null
                                        ? (lbl?.isNotEmpty ?? false)
                                            ? lbl!
                                            : 'Uden tidspunkt'
                                        : _fmtOption(tid,
                                            heldags: _optionHeldags(o)),
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                        fontWeight: FontWeight.w600)),
                                if (lbl != null && lbl.isNotEmpty)
                                  Text(lbl, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                          _MiniVoteBtn(label: 'JA',
                              active: my == true,
                              activeColor: Colors.green.shade400,
                              onPressed: () => widget.onVote(id, true)),
                          _MiniVoteBtn(label: 'NEJ',
                              active: my == false,
                              activeColor: Colors.red.shade400,
                              onPressed: () => widget.onVote(id, false)),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
          if (hasAnyVoter) ...[
            const Divider(height: 1, color: _borderSubtle),
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Row(
                  children: [
                    Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                        size: 20, color: _neon),
                    const SizedBox(width: 8),
                    Text(_expanded ? 'Skjul stemmer' : 'Se hvem der har stemt',
                        style: const TextStyle(
                            color: _neon,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5)),
                    const Spacer(),
                    Text('${item.respondedCount} stemmere',
                        style: const TextStyle(
                            color: _textSecondary, fontSize: 12)),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              crossFadeState: _expanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 200),
              firstChild: const SizedBox(width: double.infinity, height: 0),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: Column(
                  children: item.options.map((o) {
                    final id  = o['id'] as String;
                    final tidStr = o['option_tid'] as String?;
                    final lbl = tidStr != null
                        ? _fmtOption(DateTime.parse(tidStr).toLocal(),
                            heldags: _optionHeldags(o))
                        : (o['beskrivelse'] as String? ?? '');
                    final voters = item.votersByOption[id] ??
                        const _OptionVoters(yes: [], no: []);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(lbl,
                              style: const TextStyle(
                                  color: _textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          _ParticipantGroup(
                            label: 'JA',
                            color: Colors.green.shade400,
                            icon: Icons.thumb_up,
                            names: voters.yes,
                          ),
                          const SizedBox(height: 10),
                          _ParticipantGroup(
                            label: 'NEJ',
                            color: Colors.red.shade400,
                            icon: Icons.thumb_down,
                            names: voters.no,
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniVoteBtn extends StatelessWidget {
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onPressed;
  const _MiniVoteBtn({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    if (active) {
      return SizedBox(
        height: 36,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: activeColor,
            foregroundColor: Colors.black,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            minimumSize: Size.zero,
          ),
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );
    }
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: Size.zero,
          foregroundColor: _textPrimary,
          side: const BorderSide(color: _borderSubtle),
        ),
        child: Text(label),
      ),
    );
  }
}

// ─── Redesign-widgets: pille-toggle, hero, sæson-historik ───────────────────

/// "Om X dage"-tekst ud fra kalenderdage til start.
String _omDage(DateTime start) {
  final now = DateTime.now();
  final today   = DateTime(now.year, now.month, now.day);
  final dayOf   = DateTime(start.year, start.month, start.day);
  final days    = dayOf.difference(today).inDays;
  if (days < 0)  return 'Afholdt';
  if (days == 0) return start.isAfter(now) ? 'I dag' : 'I gang';
  if (days == 1) return 'I morgen';
  if (days < 7)  return 'Om $days dage';
  if (days < 14) return 'Om 1 uge';
  return 'Om ${(days / 7).round()} uger';
}

/// Sæson-label ("2025/26") ud fra en dato — sæsonen starter i juli.
/// Lunar ligaen spiller to sæsoner om året: forår (februar–juni) og efterår
/// (august–december). Januar og juli er mellemrum og lægges til den sæson de
/// grænser op til, så alt har et navn.
String _saeson(DateTime d) {
  final foraar = d.month >= 2 && d.month <= 7;
  return foraar ? 'Forår ${d.year}' : 'Efterår ${d.month == 1 ? d.year - 1 : d.year}';
}

/// Initial-avatar (cirkel med forbogstav). [attended]=false → afbud-styling.
class _InitialAvatar extends StatelessWidget {
  final String navn;
  final double size;
  final bool attended;
  const _InitialAvatar({
    required this.navn,
    this.size = 28,
    this.attended = true,
  });

  @override
  Widget build(BuildContext context) {
    final initial = navn.trim().isEmpty ? '?' : navn.trim().substring(0, 1).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: attended ? _neon : _surfaceElevated,
        shape: BoxShape.circle,
        border: attended
            ? Border.all(color: _bgBlack, width: 2)
            : Border.all(color: _danger.withValues(alpha: 0.5), width: 1),
      ),
      child: Text(
        initial,
        style: _cond(
          size: size * 0.42,
          weight: FontWeight.w800,
          color: attended ? Colors.white : _textMuted,
        ),
      ),
    );
  }
}

/// Overlappende avatar-række (26–28px, -8px overlap).
class _AvatarStack extends StatelessWidget {
  final List<String> names;
  final double size;
  const _AvatarStack({required this.names, this.size = 26});

  @override
  Widget build(BuildContext context) {
    if (names.isEmpty) return const SizedBox.shrink();
    const maxShown = 5;
    final shown = names.take(maxShown).toList();
    final step  = size - 8;
    final width = shown.length == 1
        ? size
        : size + (shown.length - 1) * step;
    return SizedBox(
      height: size,
      width: width,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: _InitialAvatar(navn: shown[i], size: size),
            ),
        ],
      ),
    );
  }
}

/// Kommende / Historik — pille-toggle.
class _KommendeHistorikToggle extends StatelessWidget {
  final bool showHistory;
  final ValueChanged<bool> onChanged;
  const _KommendeHistorikToggle({
    required this.showHistory,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool isHistory) {
      final active = showHistory == isHistory;
      return GestureDetector(
        onTap: () => onChanged(isHistory),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: active ? _surfaceElevated : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: active
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 3, offset: const Offset(0, 1))]
                : null,
          ),
          child: Text(
            label.toUpperCase(),
            style: _cond(
              size: 15,
              weight: FontWeight.w800,
              spacing: 0.3,
              color: active ? _textPrimary : _textMuted,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1713),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [seg('Kommende', false), seg('Historik', true)],
      ),
    );
  }
}

/// "Næste på programmet"-hero — den næste kommende aktivitet, fremhævet.
class _NextUpHero extends StatelessWidget {
  final _TrainingFeedItem item;
  final bool isAdmin;
  final VoidCallback onSignUp;
  final VoidCallback onDecline;
  const _NextUpHero({
    required this.item,
    required this.isAdmin,
    required this.onSignUp,
    required this.onDecline,
  });

  @override
  Widget build(BuildContext context) {
    final t        = item.training;
    final start    = DateTime.parse(t['start_tid'] as String).toLocal();
    final slut     = DateTime.parse(t['slut_tid'] as String).toLocal();
    final deadline = DateTime.parse(t['tilmeldings_deadline'] as String).toLocal();
    final adresse  = t['adresse'] as String;
    final titel    = t['titel'] as String;
    final max      = t['max_deltagere'] as int?;
    final cnt      = item.signedUpCount;
    final status   = item.myStatus;
    final hasAddr  = adresse.isNotEmpty && adresse != _addressUnspecified;
    final deadlinePassed = DateTime.now().isAfter(deadline);
    final canSignUp = !deadlinePassed || isAdmin;
    final isSignedUp = status == 'tilmeldt' || status == 'venteliste';
    final hasDeclined = status == 'afmeldt';
    final canDecline = canSignUp || isSignedUp;
    final subtitle = hasAddr
        ? '${_fmtTime(start)}–${_fmtTime(slut)} · $adresse'
        : '${_fmtTime(start)}–${_fmtTime(slut)}';

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(_neon.withValues(alpha: 0.12), _surfaceDark),
            _surfaceDark,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _neon.withValues(alpha: 0.3)),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text('NÆSTE PÅ PROGRAMMET',
                  style: _cond(
                      size: 12,
                      weight: FontWeight.w700,
                      spacing: 0.8,
                      color: _neon)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: _neon.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(_omDage(start),
                  style: _body(
                      size: 11, weight: FontWeight.w700, color: _neon)),
            ),
          ]),
          const SizedBox(height: 11),
          Row(children: [
            _dateBlock(start, big: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(titel.toUpperCase(),
                      style: _cond(size: 20, weight: FontWeight.w800),
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: _body(size: 12.5, color: _textSecondary),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Container(
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: _borderSubtle),
                bottom: BorderSide(color: _borderSubtle),
              ),
            ),
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(children: [
              const Icon(Icons.people_outline, size: 16, color: _success),
              const SizedBox(width: 9),
              Text.rich(TextSpan(children: [
                TextSpan(
                    text: '$cnt',
                    style: _body(
                        size: 13, weight: FontWeight.w700, color: _success)),
                TextSpan(
                    text: max == null ? ' tilmeldt' : ' af $max kommer',
                    style: _body(size: 13, color: _textSecondary)),
              ])),
            ]),
          ),
          const SizedBox(height: 12),
          if (isSignedUp)
            Row(children: [
              Expanded(
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: _success.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: _success.withValues(alpha: 0.5)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.check, size: 16, color: _success),
                    const SizedBox(width: 7),
                    Text('Tilmeldt',
                        style: _body(
                            size: 13.5,
                            weight: FontWeight.w700,
                            color: _success)),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: canDecline ? onDecline : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _danger,
                  side: BorderSide(color: _danger.withValues(alpha: 0.5)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  textStyle: _body(size: 13.5, weight: FontWeight.w700),
                ),
                child: const Text('Meld afbud'),
              ),
            ])
          else if (hasDeclined)
            // Samme behandling som "Tilmeldt", bare i rødt — så man kan se at
            // man HAR svaret, og ikke bare mangler at gøre det.
            Row(children: [
              Expanded(
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: _danger.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: _danger.withValues(alpha: 0.5)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.close, size: 16, color: _danger),
                    const SizedBox(width: 7),
                    Text('Meldt afbud',
                        style: _body(
                            size: 13.5,
                            weight: FontWeight.w700,
                            color: _danger)),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: canSignUp ? onSignUp : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _success,
                  side: BorderSide(color: _success.withValues(alpha: 0.5)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  textStyle: _body(size: 13.5, weight: FontWeight.w700),
                ),
                child: const Text('Tilmeld alligevel'),
              ),
            ])
          else
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: canSignUp ? onSignUp : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: _neon,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    textStyle: _body(size: 13.5, weight: FontWeight.w700),
                  ),
                  child: const Text('Tilmeld'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: canDecline ? onDecline : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _danger,
                    side: BorderSide(color: _danger.withValues(alpha: 0.5)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    textStyle: _body(size: 13.5, weight: FontWeight.w700),
                  ),
                  child: const Text('Afbud'),
                ),
              ),
            ]),
        ],
      ),
    );
  }
}

/// Sæson-oversigtskort (vises øverst i Historik) — din deltagelse.
class _SeasonSummaryCard extends StatelessWidget {
  final List<_TrainingFeedItem> trainings;
  const _SeasonSummaryCard({required this.trainings});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total    = trainings.length;
    final attended = trainings.where((t) => t.myStatus == 'tilmeldt').length;
    final pct      = total == 0 ? 0.0 : attended / total;
    final pctText  = '${(pct * 100).round()}%';
    final saeson   = trainings.isEmpty
        ? _saeson(DateTime.now())
        : _saeson(trainings
            .map((t) => DateTime.parse(t.training['start_tid'] as String))
            .reduce((a, b) => a.isAfter(b) ? a : b));

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_surfaceElevated, _surfaceDark],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderSubtle),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text('SÆSON $saeson',
                    style: theme.textTheme.titleLarge),
              ),
              Text('$total træninger',
                  style: _body(size: 13, color: _textSecondary)),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: pct,
                  minHeight: 8,
                  backgroundColor: _surfaceElevated,
                  valueColor: const AlwaysStoppedAnimation(_success),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(pctText,
                style: _cond(size: 20, weight: FontWeight.w800, color: _success)),
          ]),
          const SizedBox(height: 10),
          Text('Din deltagelse · $attended af $total',
              style: _body(size: 13, color: _textSecondary)),
        ],
      ),
    );
  }
}

/// Afholdt træning i historikken — dato-blok + fremmøde + deltager-avatarer.
class _HistoryTrainingCard extends StatelessWidget {
  final _TrainingFeedItem item;
  const _HistoryTrainingCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t      = item.training;
    final start  = DateTime.parse(t['start_tid'] as String).toLocal();
    final titel  = t['titel'] as String;
    final adresse = t['adresse'] as String? ?? '';
    final max    = t['max_deltagere'] as int?;
    final attended = item.tilmeldte.length;
    final afbud    = item.afmeldte.length;
    final full   = max != null && attended >= max;
    final denom  = max ?? (attended + afbud);
    final frac   = denom == 0 ? 0.0 : attended / denom;
    final hasAddr = adresse.isNotEmpty && adresse != _addressUnspecified;
    const months = ['JAN','FEB','MAR','APR','MAJ','JUN','JUL','AUG','SEP','OKT','NOV','DEC'];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              // Dato-blok
              Container(
                width: 52,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(children: [
                  Text('${start.day}',
                      style: _cond(size: 22, weight: FontWeight.w800, color: _neon)),
                  Text(months[start.month - 1],
                      style: _body(size: 10, weight: FontWeight.w600, spacing: 0.5, color: _textSecondary)),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(titel.toUpperCase(),
                        style: theme.textTheme.titleMedium,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 3),
                    Text(
                      '${_fmtTime(start)}${hasAddr ? ' · $adresse' : ''}',
                      style: _body(size: 12, color: _textSecondary),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // DELTOG X/Y
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('DELTOG',
                      style: _body(
                          size: 9, weight: FontWeight.w700, spacing: 0.8,
                          color: _textMuted)),
                  Text(max == null ? '$attended' : '$attended/$max',
                      style: _cond(
                          size: 18, weight: FontWeight.w800,
                          color: full ? _success : _textPrimary)),
                ],
              ),
            ]),
            const SizedBox(height: 10),
            // Fremmøde-måler
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: frac.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: _surfaceElevated,
                valueColor: const AlwaysStoppedAnimation(_success),
              ),
            ),
            if (item.tilmeldte.isNotEmpty || item.afmeldte.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6, runSpacing: 6,
                      children: [
                        for (final p in item.tilmeldte)
                          _InitialAvatar(navn: p.navn, size: 28, attended: true),
                        for (final p in item.afmeldte)
                          _InitialAvatar(navn: p.navn, size: 28, attended: false),
                      ],
                    ),
                  ),
                  if (afbud > 0) ...[
                    const SizedBox(width: 8),
                    Text('$afbud afbud',
                        style: _body(size: 12, weight: FontWeight.w600, color: _danger)),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sæson-matrix (web) — spiller × dato med deltager-status.
class _SeasonMatrix extends StatelessWidget {
  final List<_TrainingFeedItem> trainings;
  const _SeasonMatrix({required this.trainings});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Kolonner = træninger sorteret ældst→nyest
    final cols = [...trainings]
      ..sort((a, b) => DateTime.parse(a.training['start_tid'] as String)
          .compareTo(DateTime.parse(b.training['start_tid'] as String)));

    // Spillere (efter navn) → status pr. kolonne: 'deltog' | 'afbud' | 'intet'
    final status = <String, Map<int, String>>{};
    for (var c = 0; c < cols.length; c++) {
      for (final p in cols[c].tilmeldte) {
        (status[p.navn] ??= {})[c] = 'deltog';
      }
      for (final p in cols[c].afmeldte) {
        (status[p.navn] ??= {})[c] = 'afbud';
      }
    }
    final players = status.keys.toList()..sort();

    String two(int n) => n.toString().padLeft(2, '0');
    String colLabel(int c) {
      final d = DateTime.parse(cols[c].training['start_tid'] as String).toLocal();
      return '${two(d.day)}.${two(d.month)}';
    }

    const nameW = 130.0;
    const cellW = 46.0;
    const totalW = 54.0;

    Widget cell(String? s) {
      final (bg, fg, glyph) = switch (s) {
        'deltog' => (_success.withValues(alpha: 0.16), _success, '✓'),
        'afbud'  => (_danger.withValues(alpha: 0.16), _danger, '✕'),
        _        => (_surfaceElevated, _textMuted, '–'),
      };
      return SizedBox(
        width: cellW,
        child: Center(
          child: Container(
            width: 24, height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Text(glyph, style: _body(size: 13, weight: FontWeight.w700, color: fg)),
          ),
        ),
      );
    }

    Widget headerRow() => Row(
          children: [
            SizedBox(
                width: nameW,
                child: Text('SPILLER',
                    style: _body(size: 11, weight: FontWeight.w700, spacing: 0.8, color: _textSecondary))),
            for (var c = 0; c < cols.length; c++)
              SizedBox(
                  width: cellW,
                  child: Center(
                      child: Text(colLabel(c),
                          style: _body(size: 11, weight: FontWeight.w600, color: _textSecondary)))),
            SizedBox(
                width: totalW,
                child: Center(
                    child: Text('I ALT',
                        style: _body(size: 11, weight: FontWeight.w700, spacing: 0.6, color: _textSecondary)))),
          ],
        );

    Widget playerRow(String navn) {
      final s = status[navn] ?? const {};
      final deltog = s.values.where((v) => v == 'deltog').length;
      return Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: _borderSubtle)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: nameW,
              child: Row(children: [
                _InitialAvatar(navn: navn, size: 26),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(navn,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: _body(size: 13, weight: FontWeight.w600))),
              ]),
            ),
            for (var c = 0; c < cols.length; c++) cell(s[c]),
            SizedBox(
                width: totalW,
                child: Center(
                    child: Text('$deltog/${cols.length}',
                        style: _cond(size: 15, weight: FontWeight.w800)))),
          ],
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SÆSON-HISTORIK', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (players.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text('Ingen registreret deltagelse endnu',
                    style: theme.textTheme.bodySmall),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    headerRow(),
                    for (final navn in players) playerRow(navn),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            // Legende
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: const [
                _MatrixLegend(color: _success, glyph: '✓', label: 'Deltog'),
                _MatrixLegend(color: _danger, glyph: '✕', label: 'Afbud'),
                _MatrixLegend(color: _textMuted, glyph: '–', label: 'Intet svar'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MatrixLegend extends StatelessWidget {
  final Color color;
  final String glyph;
  final String label;
  const _MatrixLegend({required this.color, required this.glyph, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 20, height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
          child: Text(glyph, style: _body(size: 11, weight: FontWeight.w700, color: color)),
        ),
        const SizedBox(width: 6),
        Text(label, style: _body(size: 12, color: _textSecondary)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Begivenheds-detalje (9b) — hvem er tilmeldt/afbud/mangler + admin-svar
// ─────────────────────────────────────────────────────────────────────────────
class _AttPerson {
  final String id, navn;
  final DateTime? svarTid;
  /// Foretrukken banehalvdel: venstre / hoejre / begge. null = ikke angivet.
  final String? side;
  _AttPerson(this.id, this.navn, this.svarTid, {this.side});
}

/// Kort mærkat for banehalvdelen — V / H / B, eller "?" når den mangler.
({String kort, String fuld, Color farve}) _sideInfo(String? side) =>
    switch (side) {
      'venstre' => (kort: 'V', fuld: 'Venstre', farve: _info),
      'hoejre'  => (kort: 'H', fuld: 'Højre',   farve: _gold),
      'begge'   => (kort: 'B', fuld: 'Begge',   farve: _success),
      _         => (kort: '?', fuld: 'Ikke angivet', farve: _textMuted),
    };

String _fmtSvar(DateTime d) {
  const m = ['jan','feb','mar','apr','maj','jun','jul','aug','sep','okt','nov','dec'];
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.day}. ${m[l.month - 1]} · ${two(l.hour)}:${two(l.minute)}';
}

class EventDetailScreen extends StatefulWidget {
  final Map<String, dynamic> training;
  final bool isStaff;
  // Må redigere/slette (kaptajn for holdet, opretter, eller staff).
  final bool canManage;
  const EventDetailScreen({
    super.key,
    required this.training,
    required this.isStaff,
    bool? canManage,
  }) : canManage = canManage ?? isStaff;
  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen> {
  List<_AttPerson> _tilmeldt = const [];
  List<_AttPerson> _afbud = const [];
  List<_AttPerson> _mangler = const [];
  List<_AttPerson> _trainere = const []; // trænere for holdet der har svaret
  List<Map<String, dynamic>> _guests = const []; // afløsere (uden konto)
  bool _loading = true;
  String? _error;
  bool _busy = false;
  String? _myId;

  /// Er jeg selv tilmeldt? Afgør om "Se min bane" vises.
  bool get _erMedSelv =>
      _myId != null && _tilmeldt.any((p) => p.id == _myId);
  int _tab = 0;          // 0 = Deltagere, 1 = Kommentarer
  int _commentCount = 0; // vist på kommentar-fanen
  bool _showAllMissing = false; // fold lange "mangler svar"-lister ud
  bool _afbudExpanded = false;   // fold afbud-striben ud
  final Set<String> _remindSkip = {}; // personer der IKKE skal påmindes

  @override
  void initState() {
    super.initState();
    _myId = supabase.auth.currentUser?.id;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final tid = widget.training['id'];
      final results = await Future.wait([
        supabase.from('training_participants')
            .select('user_id, status, updated_at, '
                'profiles!training_participants_user_id_fkey(navn)')
            .eq('training_id', tid),
        supabase.from('profiles')
            .select('id, navn, spiller_side')
            .order('navn', ascending: true),
      ]);
      final parts = List<Map<String, dynamic>>.from(results[0] as List);
      var profiles = List<Map<String, dynamic>>.from(results[1] as List);
      final byUser = {for (final p in parts) p['user_id'] as String: p};

      // Holdspecifik aktivitet: vis kun medlemmer af aktivitetens hold(s).
      // Alle der allerede har svaret beholdes uanset (fx en træner/admin).
      // Trænere for holdet er ikke svar-pligtige og ryger derfor ikke i
      // "Mangler svar" — men har de svaret, vises de under TRÆNERE.
      final groupIds = _trainingGroupIds(widget.training);
      final trainerIds = <String>{};
      if (groupIds.isNotEmpty) {
        final gm = await supabase
            .from('group_members')
            .select('user_id, is_trainer')
            .inFilter('group_id', groupIds);
        final rows = List<Map<String, dynamic>>.from(gm as List);
        final eligible = <String>{};
        for (final r in rows) {
          final uid = r['user_id'] as String;
          if (r['is_trainer'] == true) {
            trainerIds.add(uid);
          } else {
            eligible.add(uid);
          }
        }
        // Er man både træner på ét af holdene og spiller på et andet, tæller
        // spiller-medlemskabet.
        trainerIds.removeAll(eligible);
        profiles = profiles
            .where((p) =>
                eligible.contains(p['id'] as String) ||
                trainerIds.contains(p['id'] as String) ||
                byUser.containsKey(p['id'] as String))
            .toList();
      }

      final tilmeldt = <_AttPerson>[], afbud = <_AttPerson>[], mangler = <_AttPerson>[];
      final trainere = <_AttPerson>[];
      for (final prof in profiles) {
        final id = prof['id'] as String;
        final navn = prof['navn'] as String? ?? '(ukendt)';
        final side = prof['spiller_side'] as String?;
        final part = byUser[id];
        final isTrainer = trainerIds.contains(id);
        if (part == null) {
          // Trænere rykkes ikke — de skal ikke stå som "mangler svar".
          if (!isTrainer) mangler.add(_AttPerson(id, navn, null, side: side));
        } else {
          final status = part['status'] as String;
          final ts = part['updated_at'] == null
              ? null
              : DateTime.parse(part['updated_at'] as String);
          if (status == 'afmeldt') {
            afbud.add(_AttPerson(id, navn, ts, side: side));
          } else if (isTrainer) {
            trainere.add(_AttPerson(id, navn, ts, side: side));
          } else {
            tilmeldt.add(_AttPerson(id, navn, ts, side: side));
          }
        }
      }
      // Antal kommentarer (til fane-badgen) + afløsere.
      int commentCount = _commentCount;
      List<Map<String, dynamic>> guests = _guests;
      try {
        final res = await Future.wait([
          supabase.from('training_comments').select('id').eq('training_id', tid),
          supabase.from('training_guests')
              .select('id, navn, added_by, profiles(navn)')
              .eq('training_id', tid).order('created_at', ascending: true),
        ]);
        commentCount = (res[0] as List).length;
        guests = List<Map<String, dynamic>>.from(res[1] as List);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _tilmeldt = tilmeldt;
        _afbud = afbud;
        _mangler = mangler;
        _trainere = trainere;
        _guests = guests;

        _commentCount = commentCount;
        _loading = false;
      });
      // Tavlen er ét tryk væk herfra — hent dens data imens.
      _forhaandshentParData();
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _setStatus(String userId, String status) async {
    setState(() => _busy = true);
    try {
      await supabase.from('training_participants').upsert({
        'training_id': widget.training['id'],
        'user_id': userId,
        'status': status,
      }, onConflict: 'training_id,user_id');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _noShowCheck() async {
    final cfg = await ClubConfig.fetchNoShowConfig();
    if (cfg.fineTypeId == null) {
      if (mounted) {
        _snack(context,
            'Vælg først en udeblivelses-bøde under Admin → Bøder', _gold);
      }
      return;
    }
    if (!mounted) return;
    final selected = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _NoShowSheet(
        tilmeldte: _tilmeldt,
        belobOere: cfg.belobOere ?? 0,
        titel: cfg.titel ?? 'Udeblivelse',
      ),
    );
    if (selected == null || selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final giver = supabase.auth.currentUser!.id;
      // titel/beløb udelades — snapshot-trigger på fines fylder dem.
      final rows = selected
          .map((uid) => {
                'user_id': uid,
                'given_by': giver,
                'fine_type_id': cfg.fineTypeId,
                'begrundelse': 'Udeblivelse',
              })
          .toList();
      await supabase.from('fines').insert(rows);
      if (mounted) {
        _snack(
            context,
            '${selected.length} udeblivelses-bøde${selected.length == 1 ? "" : "r"} uddelt',
            _success);
      }
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addGuest() async {
    // Kandidater: alle klubbens medlemmer der ikke allerede er på
    // begivenheden — også fra andre hold, det er hele pointen med en afløser.
    final paaEvent = {
      ..._tilmeldt.map((p) => p.id),
      ..._afbud.map((p) => p.id),
      ..._mangler.map((p) => p.id),
      ..._trainere.map((p) => p.id),
    };
    List<Map<String, dynamic>> kandidater = const [];
    try {
      final res = await Future.wait([
        supabase.from('profiles').select('id, navn').order('navn', ascending: true),
        supabase.from('group_members').select('user_id, groups(navn)'),
      ]);
      final holdAf = <String, List<String>>{};
      for (final r in List<Map<String, dynamic>>.from(res[1] as List)) {
        final g = r['groups'] as Map<String, dynamic>?;
        final navn = g?['navn'] as String?;
        if (navn != null) {
          (holdAf[r['user_id'] as String] ??= []).add(navn);
        }
      }
      kandidater = [
        for (final p in List<Map<String, dynamic>>.from(res[0] as List))
          if (!paaEvent.contains(p['id']))
            {...p, 'hold': (holdAf[p['id']] ?? const []).join(' · ')}
      ];
    } catch (_) {}

    if (!mounted) return;
    final valg = await showModalBottomSheet<_AfloeserValg>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddGuestSheet(kandidater: kandidater),
    );
    if (valg == null) return;
    try {
      if (valg.userId != null) {
        // Rigtigt medlem → tilmeld som deltager, så de selv kan se
        // begivenheden og få den i kalenderen. Triggeren giver dem besked.
        await supabase.from('training_participants').upsert({
          'training_id': widget.training['id'],
          'user_id': valg.userId,
          'status': 'tilmeldt',
        }, onConflict: 'training_id,user_id');
      } else {
        final navn = valg.navn?.trim() ?? '';
        if (navn.isEmpty) return;
        await supabase.from('training_guests').insert({
          'training_id': widget.training['id'],
          'navn': navn,
          'added_by': _myId,
        });
      }
      await _load();
      if (mounted) _snack(context, 'Afløser tilføjet', _success);
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  /// Fjerner en afløser. Var den eneste sletning i appen uden bekræftelse —
  /// ét fejlklik på et lille kryds, og gæsten var væk uden varsel.
  Future<void> _deleteGuest(String id, String navn) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fjern afløser?'),
        content: Text('$navn fjernes fra begivenheden.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Behold')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: _danger),
            child: const Text('Fjern'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await supabase.from('training_guests').delete().eq('id', id);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  Widget _guestRow(Map<String, dynamic> g) {
    final navn = g['navn'] as String? ?? 'Gæst';
    final by = (g['profiles'] as Map<String, dynamic>?)?['navn'] as String?;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Container(
          width: 34, height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _surfaceElevated,
            shape: BoxShape.circle,
            border: Border.all(color: _gold.withValues(alpha: 0.6)),
          ),
          child: Text(navn.isNotEmpty ? navn[0].toUpperCase() : 'G',
              style: _cond(size: 15, weight: FontWeight.w800, color: _gold)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text(navn,
                      style: _body(size: 14, weight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(
                      color: _gold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999)),
                  child: Text('GÆST',
                      style: _body(
                          size: 9, weight: FontWeight.w800, color: _gold)),
                ),
              ]),
              if (by != null)
                Text('Tilføjet af $by',
                    style: _body(size: 11, color: _textMuted)),
            ],
          ),
        ),
        if (widget.canManage)
          IconButton(
            onPressed: () => _deleteGuest(g['id'] as String, navn),
            icon: const Icon(Icons.close, size: 18, color: _textMuted),
            tooltip: 'Fjern afløser',
            visualDensity: VisualDensity.compact,
          ),
      ]),
    );
  }

  /// Åbner adressen i kort-app / Google Maps.
  Future<void> _openMaps(String adresse) async {
    final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(adresse)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) _snack(context, 'Kunne ikke åbne kort', _danger);
  }

  Future<void> _remindMissing() async {
    setState(() => _busy = true);
    try {
      final count = await supabase.rpc('send_training_reminders', params: {
        'p_training_id': widget.training['id'],
        'p_exclude': _remindSkip.toList(),
      });
      if (mounted) {
        _snack(context, 'Rykker sendt til $count medlem${count == 1 ? '' : 'mer'}',
            _success);
      }
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditEventSheet(training: widget.training),
    );
    if (changed == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _publish() async {
    setState(() => _busy = true);
    try {
      final id = widget.training['id'];
      await supabase.from('trainings')
          .update({'synlig_fra': null}).eq('id', id);
      widget.training['synlig_fra'] = null; // opdater lokalt så banneret forsvinder
      if (mounted) {
        _snack(context, 'Udgivet — nu synlig for spillerne', _success);
        setState(() {});
      }
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Slet begivenhed?'),
        content: Text('"${widget.training['titel']}" og alle tilmeldinger '
            'fjernes permanent for alle.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annullér')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: _danger),
            child: const Text('Slet'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final id = widget.training['id'];
      await supabase.from('training_participants').delete().eq('training_id', id);
      await supabase.from('trainings').delete().eq('id', id);
      if (mounted) {
        _snack(context, 'Begivenhed slettet', _textSecondary);
        Navigator.of(context).pop(true);
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        _snack(context, e.message, _danger);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = widget.training;
    final start = DateTime.parse(t['start_tid'] as String).toLocal();
    final slut = t['slut_tid'] == null
        ? null
        : DateTime.parse(t['slut_tid'] as String).toLocal();
    final adresse = t['adresse'] as String? ?? '';
    final hasAddr = adresse.isNotEmpty && adresse != _addressUnspecified;
    final synligFraStr = t['synlig_fra'] as String?;
    final hiddenUntil = synligFraStr == null
        ? null : DateTime.parse(synligFraStr).toLocal();
    final isHidden = hiddenUntil != null && hiddenUntil.isAfter(DateTime.now());
    final started = start.isBefore(DateTime.now());

    return Scaffold(
      appBar: AppBar(
        title: Text((t['titel'] as String).toUpperCase()),
        actions: [
          if (widget.canManage)
            IconButton(
              onPressed: _busy ? null : _edit,
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Redigér',
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(error: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 700),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(children: [
                              const Icon(Icons.schedule, size: 15, color: _textSecondary),
                              const SizedBox(width: 6),
                              Text('${_fmtDateTime(start)}${slut != null ? ' – ${_fmtTime(slut)}' : ''}',
                                  style: theme.textTheme.bodyMedium
                                      ?.copyWith(color: _textSecondary)),
                            ]),
                            if (hasAddr) ...[
                              const SizedBox(height: 5),
                              InkWell(
                                onTap: () => _openMaps(adresse),
                                borderRadius: BorderRadius.circular(6),
                                child: Row(children: [
                                  const Icon(Icons.place_outlined,
                                      size: 15, color: _neon),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(adresse,
                                        style: _body(size: 14, color: _neon).copyWith(
                                            decoration: TextDecoration.underline,
                                            decorationColor: _neon),
                                        overflow: TextOverflow.ellipsis),
                                  ),
                                  const SizedBox(width: 5),
                                  const Icon(Icons.open_in_new,
                                      size: 13, color: _neon),
                                ]),
                              ),
                            ],
                            const SizedBox(height: 16),
                            _DetailTabs(
                              tab: _tab,
                              commentCount: _commentCount,
                              onChanged: (v) => setState(() => _tab = v),
                            ),
                            const SizedBox(height: 14),
                            if (_tab == 1)
                              _EventComments(
                                trainingId: t['id'] as String,
                                isStaff: widget.isStaff,
                                onCountChanged: (n) {
                                  if (mounted && n != _commentCount) {
                                    setState(() => _commentCount = n);
                                  }
                                },
                              ),
                            if (_tab == 0) ...[
                            if (widget.canManage && isHidden) ...[
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                                decoration: BoxDecoration(
                                  color: _gold.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _gold.withValues(alpha: 0.4)),
                                ),
                                child: Row(children: [
                                  const Icon(Icons.visibility_off_outlined,
                                      size: 18, color: _gold),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Skjult for spillerne',
                                            style: _body(
                                                size: 12,
                                                weight: FontWeight.w700,
                                                color: _gold)),
                                        Text('Bliver synlig ${_fmtDateTime(hiddenUntil)}',
                                            style: _body(
                                                size: 11, color: _textSecondary)),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.icon(
                                    onPressed: _busy ? null : _publish,
                                    icon: const Icon(Icons.campaign_outlined, size: 18),
                                    label: const Text('Udgiv nu'),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _gold,
                                      foregroundColor: _onGold,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 10),
                                    ),
                                  ),
                                ]),
                              ),
                            ],
                            if (widget.canManage) ...[
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: _gold.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: _gold.withValues(alpha: 0.35)),
                                ),
                                child: Row(children: [
                                  const Icon(Icons.info_outline, size: 18, color: _gold),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                        'Du kan sætte tilmeld/afbud på andres vegne — tryk ✓/✗ ved spilleren.',
                                        style: _body(size: 12, color: _textSecondary)),
                                  ),
                                ]),
                              ),
                            ],
                            const SizedBox(height: 18),
                            _trainerSection(),
                            _tilmeldtSection(),
                            _manglerSection(),
                            _afbudSection(),
                            if (widget.canManage && _mangler.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Row(children: [
                                const Icon(Icons.notifications_active_outlined,
                                    size: 13, color: _textMuted),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                      'Tryk klokken for at udelade nogen fra '
                                      'påmindelsen',
                                      style: _body(
                                          size: 11, color: _textMuted)),
                                ),
                              ]),
                              const SizedBox(height: 8),
                              Builder(builder: (_) {
                                final n = _mangler
                                    .where((p) => !_remindSkip.contains(p.id))
                                    .length;
                                return SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed:
                                        (_busy || n == 0) ? null : _remindMissing,
                                    icon: const Icon(
                                        Icons.notifications_active_outlined,
                                        size: 18),
                                    label: Text(n == 0
                                        ? 'Ingen valgt til påmindelse'
                                        : (n == _mangler.length
                                            ? 'Påmind alle $n der mangler'
                                            : 'Påmind $n af ${_mangler.length}')),
                                  ),
                                );
                              }),
                            ],
                            if (widget.canManage && started && _tilmeldt.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _busy ? null : _noShowCheck,
                                  icon: const Icon(Icons.event_busy_outlined, size: 18),
                                  label: const Text('Hvem mødte ikke op?'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _gold,
                                    side: BorderSide(color: _gold.withValues(alpha: 0.5)),
                                  ),
                                ),
                              ),
                            ],
                            // Tavlen giver kun mening på træninger — en kamp
                            // har faste par fra holdopstillingen.
                            if (widget.canManage &&
                                _showInTrainingTab(
                                    widget.training['titel'] as String)) ...[
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _busy ? null : _aabnTavle,
                                  icon: const Icon(Icons.grid_view_rounded,
                                      size: 18),
                                  label: const Text('Tavle / Runder'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _neon,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                  ),
                                ),
                              ),
                            ],
                            // Spillerens egen visning. Vises til ALLE der
                            // er med på træningen, ikke kun dem der må
                            // styre den — de skal bare vide hvilken bane
                            // de står på.
                            if (!widget.canManage &&
                                _erMedSelv &&
                                _showInTrainingTab(
                                    widget.training['titel'] as String)) ...[
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                          builder: (_) => TavleSpillerSkaerm(
                                              training: widget.training))),
                                  icon: const Icon(Icons.sports_tennis,
                                      size: 18),
                                  label: const Text('Se min bane'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _neon,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                  ),
                                ),
                              ),
                            ],
                            if (widget.canManage) ...[
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _busy ? null : _delete,
                                  icon: const Icon(Icons.delete_outline, size: 18),
                                  label: const Text('Slet begivenhed'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _danger,
                                    side: const BorderSide(color: _danger),
                                  ),
                                ),
                              ),
                            ],
                            ], // slut på Deltagere-fanen (_tab == 0)
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  // ── 13b: renere fremmøde-overblik ──────────────────────────────────────────

  Widget _sectionHeader(String label, int n, Color color, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Row(children: [
        Container(width: 8, height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text('$label · $n',
            style: _body(
                size: 12, weight: FontWeight.w800, spacing: 0.8, color: color)),
        if (trailing != null) ...[const Spacer(), trailing],
      ]),
    );
  }

  /// Én række for en person der HAR svaret — rolig: navn, tidsstempel, status-prik.
  /// For staff kan man trykke på prikken for at ændre svaret.
  /// Banehalvdel som lille mærkat. Staff/kaptajn kan trykke og sætte den for
  /// dem der ikke selv har udfyldt den.
  /// Henter stjernemarkeringerne i baggrunden, så tavlen åbner uden spinner.
  ///
  /// Bevidst HER og ikke i feedet: feedet skal ikke bære data det ikke
  /// bruger. Åbner man en begivenhedsdetalje, er tavlen ét tryk væk, og så
  /// er det tidsnok. Kaldet er "fire and forget" og kan ikke forsinke
  /// skærmen — slår det fejl, henter tavlen bare selv.
  void _forhaandshentParData() {
    if (!widget.canManage) return;
    if (!_showInTrainingTab(widget.training['titel'] as String)) return;
    unawaited(() async {
      try {
        final kemi = List<Map<String, dynamic>>.from(await supabase
            .from('par_kemi')
            .select('spiller_lav, spiller_hoej') as List);
        CacheService.put('par_kemi', kemi);
      } catch (_) {}
    }());
  }

  /// Åbner roteringstavlen med de tilmeldte, som allerede er hentet her.
  /// Afløsere kommer med på banerne, men kan ikke stjernemarkeres — der er
  /// ingen profil at knytte kemien til.
  Future<void> _aabnTavle() async {
    // Genbruger det skærmen allerede har hentet, så tavlen ikke spørger om
    // noget den ved — men går gennem samme indgang som dashboardet.
    await aabnTavle(
      context,
      widget.training,
      kendte: [
        for (final p in _tilmeldt)
          TavleSpiller(id: p.id, navn: p.navn, side: p.side),
        for (final g in _guests)
          TavleSpiller(
              id: g['id'] as String,
              navn: g['navn'] as String? ?? 'Gæst',
              erGaest: true),
      ],
    );
  }

  Widget _sideBadge(_AttPerson p) {
    final info = _sideInfo(p.side);
    final badge = Container(
      margin: const EdgeInsets.only(right: 8),
      width: 24, height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: info.farve.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: info.farve.withValues(alpha: 0.4)),
      ),
      child: Text(info.kort,
          style: _body(size: 12, weight: FontWeight.w800, color: info.farve)),
    );
    if (!widget.canManage) {
      return Tooltip(message: 'Side: ${info.fuld}', child: badge);
    }
    return Tooltip(
      message: 'Side: ${info.fuld} — tryk for at ændre',
      child: InkWell(
        onTap: _busy ? null : () => _vaelgSide(p),
        borderRadius: BorderRadius.circular(8),
        child: badge,
      ),
    );
  }

  Future<void> _vaelgSide(_AttPerson p) async {
    final valgt = await showModalBottomSheet<String?>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('SIDE FOR ${p.navn.toUpperCase()}',
                  style: _cond(size: 18, weight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('Spilleren kan selv sætte den i Min profil — her kan du '
                  'udfylde den for dem der ikke har.',
                  style: _body(size: 12, color: _textSecondary)),
              const SizedBox(height: 14),
              for (final v in const ['venstre', 'hoejre', 'begge', null])
                Builder(builder: (_) {
                  final info = _sideInfo(v);
                  final valgt = p.side == v;
                  return InkWell(
                    onTap: () => Navigator.of(ctx).pop(v ?? ''),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      decoration: BoxDecoration(
                        color: valgt
                            ? info.farve.withValues(alpha: 0.14)
                            : _surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: valgt ? info.farve : _borderSubtle),
                      ),
                      child: Row(children: [
                        Container(
                          width: 26, height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: info.farve.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(info.kort,
                              style: _body(
                                  size: 12.5,
                                  weight: FontWeight.w800,
                                  color: info.farve)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(info.fuld,
                              style: _body(
                                  size: 14, weight: FontWeight.w600)),
                        ),
                        if (valgt)
                          Icon(Icons.check, size: 18, color: info.farve),
                      ]),
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
    if (valgt == null) return; // fortrudt
    setState(() => _busy = true);
    try {
      await supabase
          .from('profiles')
          .update({'spiller_side': valgt.isEmpty ? null : valgt})
          .eq('id', p.id);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _answeredRow(_AttPerson p, {required bool tilmeldt}) {
    final isMe = p.id == _myId;
    final color = tilmeldt ? _success : _danger;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        _InitialAvatar(navn: p.navn, size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(p.navn,
                  style: _body(size: 14, weight: FontWeight.w600),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (isMe)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text('· dig', style: _body(size: 12, color: _neon)),
              ),
          ]),
        ),
        _sideBadge(p),
        if (p.svarTid != null)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(_fmtSvar(p.svarTid!),
                style: _body(size: 11, color: _textMuted)),
          ),
        if (widget.canManage)
          GestureDetector(
            onTap: _busy
                ? null
                : () => _setStatus(p.id, tilmeldt ? 'afmeldt' : 'tilmeldt'),
            child: Container(
              width: 26, height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                shape: BoxShape.circle,
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              child: Icon(
                  tilmeldt ? Icons.check : Icons.close, size: 14, color: color),
            ),
          )
        else
          Container(width: 10, height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      ]),
    );
  }

  /// Trænere for holdet der har trykket deltag — vist for sig selv, så det er
  /// tydeligt at de er med uden at optage en spillerplads.
  Widget _trainerSection() {
    if (_trainere.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('TRÆNER', _trainere.length, _info),
        for (final p in _trainere)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              _InitialAvatar(navn: p.navn, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Text(p.navn,
                    style: _body(size: 14, weight: FontWeight.w600),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: _info.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('TRÆNER',
                    style: _body(
                        size: 10, weight: FontWeight.w700, color: _info)),
              ),
              const SizedBox(width: 8),
              Text('Tilmeldt',
                  style: _body(
                      size: 12.5, weight: FontWeight.w600, color: _success)),
            ]),
          ),
        const SizedBox(height: 4),
      ],
    );
  }

  /// Fordelingen af banehalvdele blandt de tilmeldte — så man kan se om
  /// holdet hænger sammen uden at tælle mærkater i listen.
  /// Gæster tælles ikke med: de har ingen profil og dermed ingen side.
  Widget _sideOptaelling() {
    if (_tilmeldt.isEmpty) return const SizedBox.shrink();
    final antal = <String?, int>{};
    for (final p in _tilmeldt) {
      final n = p.side;
      antal[n] = (antal[n] ?? 0) + 1;
    }
    // Fast rækkefølge, og kun de kategorier der faktisk optræder.
    const raekkefoelge = ['venstre', 'hoejre', 'begge', null];
    final viste = [for (final k in raekkefoelge) if ((antal[k] ?? 0) > 0) k];
    if (viste.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final k in viste)
            Builder(builder: (_) {
              final info = _sideInfo(k);
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: info.farve.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border:
                      Border.all(color: info.farve.withValues(alpha: 0.35)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('${antal[k]}',
                      style: _cond(
                          size: 15,
                          weight: FontWeight.w800,
                          color: info.farve)),
                  const SizedBox(width: 5),
                  Text(k == null ? 'mangler side' : info.fuld.toLowerCase(),
                      style: _body(size: 12, color: _textSecondary)),
                ]),
              );
            }),
        ],
      ),
    );
  }

  Widget _tilmeldtSection() {
    // Tilmeldt-sektionen vises altid for staff (så "+ Afløser" er tilgængelig).
    if (_tilmeldt.isEmpty && _guests.isEmpty && !widget.canManage) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          'TILMELDT', _tilmeldt.length + _guests.length, _success,
          trailing: widget.canManage
              ? TextButton.icon(
                  onPressed: _busy ? null : _addGuest,
                  icon: const Icon(Icons.person_add_alt_1, size: 16),
                  label: const Text('Afløser'),
                  style: TextButton.styleFrom(
                    foregroundColor: _neon,
                    visualDensity: VisualDensity.compact,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  ),
                )
              : null,
        ),
        _sideOptaelling(),
        for (final p in _tilmeldt) _answeredRow(p, tilmeldt: true),
        for (final g in _guests) _guestRow(g),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _manglerSection() {
    if (_mangler.isEmpty) return const SizedBox.shrink();
    const cutoff = 6;
    final showAll = _showAllMissing || _mangler.length <= cutoff;
    final shown = showAll ? _mangler : _mangler.take(cutoff).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        _sectionHeader('MANGLER SVAR', _mangler.length, _textMuted),
        for (final p in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              _InitialAvatar(navn: p.navn, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Text(p.navn,
                    style: _body(size: 14, weight: FontWeight.w600),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (widget.canManage) ...[
                _bellToggle(p.id),
                const SizedBox(width: 6),
                _miniBtn(Icons.check, _success, () => _setStatus(p.id, 'tilmeldt')),
                const SizedBox(width: 6),
                _miniBtn(Icons.close, _danger, () => _setStatus(p.id, 'afmeldt')),
              ],
            ]),
          ),
        if (!showAll)
          TextButton(
            onPressed: () => setState(() => _showAllMissing = true),
            child: Text('Vis alle ${_mangler.length}'),
          ),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _afbudSection() {
    if (_afbud.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _afbudExpanded = !_afbudExpanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              const Icon(Icons.cancel, size: 16, color: _danger),
              const SizedBox(width: 8),
              Text('AFBUD · ${_afbud.length}',
                  style: _body(
                      size: 12, weight: FontWeight.w800, spacing: 0.8,
                      color: _danger)),
              const SizedBox(width: 10),
              if (!_afbudExpanded)
                Expanded(
                  child: _AvatarStack(
                      names: _afbud.map((p) => p.navn).toList(), size: 24),
                )
              else
                const Spacer(),
              Icon(_afbudExpanded ? Icons.expand_less : Icons.expand_more,
                  size: 20, color: _textMuted),
            ]),
          ),
        ),
        if (_afbudExpanded)
          for (final p in _afbud) _answeredRow(p, tilmeldt: false),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _miniBtn(IconData icon, Color color, VoidCallback onTap) {
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: Container(
        width: 34, height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }

  /// Klokke-toggle: bestemmer om personen skal have rykkeren (aktiv = ja).
  Widget _bellToggle(String userId) {
    final skip = _remindSkip.contains(userId);
    return GestureDetector(
      onTap: () => setState(() {
        if (skip) {
          _remindSkip.remove(userId);
        } else {
          _remindSkip.add(userId);
        }
      }),
      child: Container(
        width: 34, height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: skip ? Colors.transparent : _neon.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: skip ? _borderSubtle : _neon.withValues(alpha: 0.45)),
        ),
        child: Icon(
            skip ? Icons.notifications_off_outlined : Icons.notifications_active_outlined,
            size: 17,
            color: skip ? _textMuted : _neon),
      ),
    );
  }
}

/// Fane-skift i begivenheds-detaljen: Deltagere / Kommentarer (m. antal-badge).
class _DetailTabs extends StatelessWidget {
  final int tab;
  final int commentCount;
  final ValueChanged<int> onChanged;
  const _DetailTabs({
    required this.tab,
    required this.commentCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, int i, {int? badge}) {
      final active = tab == i;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? _neon : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: _body(
                        size: 13,
                        weight: FontWeight.w700,
                        color: active ? Colors.white : _textSecondary)),
                if (badge != null && badge > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: active
                          ? Colors.white.withValues(alpha: 0.25)
                          : _surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('$badge',
                        style: _body(
                            size: 10,
                            weight: FontWeight.w800,
                            color: active ? Colors.white : _textSecondary)),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderSubtle),
      ),
      child: Row(children: [
        seg('Deltagere', 0),
        seg('Kommentarer', 1, badge: commentCount),
      ]),
    );
  }
}

/// Kommentar-tråd på en begivenhed — chat-bobler (egne til højre i accent).
class _EventComments extends StatefulWidget {
  final String trainingId;
  final bool isStaff;
  final ValueChanged<int> onCountChanged;
  const _EventComments({
    required this.trainingId,
    required this.isStaff,
    required this.onCountChanged,
  });
  @override
  State<_EventComments> createState() => _EventCommentsState();
}

class _EventCommentsState extends State<_EventComments> {
  List<Map<String, dynamic>> _comments = const [];
  bool _loading = true;
  bool _posting = false;
  final _ctrl = TextEditingController();
  String? get _myId => supabase.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await supabase
          .from('training_comments')
          .select('id, user_id, body, created_at, profiles(navn, rolle)')
          .eq('training_id', widget.trainingId)
          .order('created_at', ascending: true);
      if (!mounted) return;
      final list = List<Map<String, dynamic>>.from(rows as List);
      setState(() {
        _comments = list;
        _loading = false;
      });
      widget.onCountChanged(list.length);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _post() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _myId == null) return;
    setState(() => _posting = true);
    try {
      await supabase.from('training_comments').insert({
        'training_id': widget.trainingId,
        'user_id': _myId,
        'body': text,
      });
      _ctrl.clear();
      if (mounted) FocusScope.of(context).unfocus();
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  Future<void> _delete(String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Slet kommentar?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annullér')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: _danger),
            child: const Text('Slet'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await supabase.from('training_comments').delete().eq('id', id);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_comments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text('Ingen kommentarer endnu — vær den første.',
                textAlign: TextAlign.center,
                style: _body(size: 13, color: _textMuted)),
          )
        else
          for (final c in _comments) _bubble(c),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: _surfaceElevated,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: _borderSubtle),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _ctrl,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Skriv en kommentar…',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _posting
              ? const SizedBox(
                  width: 44, height: 44,
                  child: Center(
                      child: SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))))
              : IconButton.filled(
                  onPressed: _post,
                  icon: const Icon(Icons.send, size: 18),
                  style: IconButton.styleFrom(
                      backgroundColor: _neon, foregroundColor: Colors.white),
                ),
        ]),
      ],
    );
  }

  Widget _bubble(Map<String, dynamic> c) {
    final mine = c['user_id'] == _myId;
    final prof = c['profiles'] as Map<String, dynamic>?;
    final navn = prof?['navn'] as String? ?? '(ukendt)';
    final rolle = prof?['rolle'] as String? ?? 'medlem';
    final isTrainer = rolle == 'træner' || rolle == 'admin';
    final created = DateTime.parse(c['created_at'] as String).toLocal();
    final canDelete = mine || widget.isStaff;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(mine ? 'Dig' : navn,
                style: _body(
                    size: 11, weight: FontWeight.w700, color: _textSecondary)),
            if (isTrainer && !mine) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                    color: _neon.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999)),
                child: Text('TRÆNER',
                    style: _body(
                        size: 9, weight: FontWeight.w800, color: _neon)),
              ),
            ],
            const SizedBox(width: 6),
            Text(_fmtRelative(created).replaceFirst('· ', ''),
                style: _body(size: 10, color: _textMuted)),
          ]),
          const SizedBox(height: 3),
          GestureDetector(
            onLongPress: canDelete ? () => _delete(c['id'] as String) : null,
            child: Container(
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.72),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: mine
                    ? _neon.withValues(alpha: 0.16)
                    : _surfaceElevated,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                    color: mine
                        ? _neon.withValues(alpha: 0.35)
                        : _borderSubtle),
              ),
              child: Text(c['body'] as String,
                  style: _body(size: 14, color: _textPrimary)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bundsheet: tilføj en afløser/gæst på navn (uden konto).
/// Resultatet af "+ Afløser": enten et eksisterende medlem eller et løst navn.
class _AfloeserValg {
  final String? userId; // medlem i appen
  final String? navn;   // fritekst — person uden konto
  const _AfloeserValg.medlem(this.userId) : navn = null;
  const _AfloeserValg.gaest(this.navn) : userId = null;
}

/// Tilføj afløser — vælg et medlem fra klubben, eller skriv et navn på en der
/// ikke er i appen. Medlemmer tilmeldes rigtigt (så de selv kan se
/// begivenheden); fritekst bliver en gæsterække som hidtil.
class _AddGuestSheet extends StatefulWidget {
  /// Alle klubbens medlemmer, undtagen dem der allerede er på begivenheden.
  final List<Map<String, dynamic>> kandidater;
  const _AddGuestSheet({required this.kandidater});
  @override
  State<_AddGuestSheet> createState() => _AddGuestSheetState();
}

class _AddGuestSheetState extends State<_AddGuestSheet> {
  final _navn = TextEditingController();

  /// Egen FocusNode, så fokus kan sættes I SELVE trykket på "skriv et navn".
  ///
  /// Feltet findes ikke før dét tryk, så `autofocus` havde intet at gribe
  /// fat i — den fyrede mens arket stadig var ved at flyve ind. Derfor tog
  /// det første tryk kun fokus, og først det andet åbnede tastaturet.
  ///
  /// WebKit åbner kun tastaturet hvis fokus sættes mens brugerens tryk
  /// stadig gælder. Samme regel som den der får MobilePay-vinduet til at
  /// blive blokeret hvis man åbner det efter et await.
  final _navnFokus = FocusNode();

  String _sog = '';
  bool _fritekst = false;

  @override
  void dispose() {
    _navn.dispose();
    _navnFokus.dispose();
    super.dispose();
  }

  void _submitNavn() {
    final v = _navn.text.trim();
    if (v.isEmpty) {
      _snack(context, 'Skriv et navn på afløseren', _gold);
      return;
    }
    Navigator.of(context).pop(_AfloeserValg.gaest(v));
  }

  @override
  Widget build(BuildContext context) {
    final q = _sog.trim().toLowerCase();
    final liste = q.isEmpty
        ? widget.kandidater
        : widget.kandidater
            .where((m) =>
                (m['navn'] as String? ?? '').toLowerCase().contains(q))
            .toList();

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardLoft(context)),
      child: SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.all(12),
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('TILFØJ AFLØSER',
                        style: _cond(size: 20, weight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                        _fritekst
                            ? 'Til en der ikke er i appen. Vises som "Gæst" og '
                                'kan få bøde som alle andre.'
                            : 'Vælg et medlem — også fra et andet hold. De bliver '
                                'tilmeldt og kan selv se begivenheden.',
                        style: _body(size: 12.5, color: _textSecondary)),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
              if (_fritekst) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
                  child: TextField(
                    controller: _navn,
                    focusNode: _navnFokus,
                    // Eksplicit 16px: under det zoomer iOS ind ved fokus.
                    style: _body(size: 16),
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitNavn(),
                    decoration: const InputDecoration(
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      labelText: 'Navn på afløseren',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                  child: Row(children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () => setState(() => _fritekst = false),
                        style:
                            TextButton.styleFrom(foregroundColor: _textSecondary),
                        child: const Text('Vælg medlem i stedet'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: _submitNavn,
                        child: const Text('Tilføj som gæst'),
                      ),
                    ),
                  ]),
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 13, vertical: 2),
                    decoration: BoxDecoration(
                      color: _surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _borderSubtle),
                    ),
                    child: Row(children: [
                      const Icon(Icons.search, size: 16, color: _textMuted),
                      const SizedBox(width: 9),
                      Expanded(
                        child: TextField(
                          onChanged: (v) => setState(() => _sog = v),
                          style: _body(size: 14),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: 'Søg medlem…',
                            hintStyle: _body(size: 14, color: _textMuted),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
                Flexible(
                  child: liste.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Ingen medlemmer at tilføje',
                              style: _body(size: 13, color: _textMuted)),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          itemCount: liste.length,
                          itemBuilder: (_, i) {
                            final m = liste[i];
                            final navn = m['navn'] as String? ?? '?';
                            final hold = m['hold'] as String?;
                            return InkWell(
                              onTap: () => Navigator.of(context)
                                  .pop(_AfloeserValg.medlem(m['id'] as String)),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Row(children: [
                                  _InitialAvatar(navn: navn, size: 34),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(navn,
                                            style: _body(
                                                size: 14,
                                                weight: FontWeight.w600),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                        if (hold != null && hold.isNotEmpty)
                                          Text(hold,
                                              style: _body(
                                                  size: 11.5,
                                                  color: _textSecondary),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.add_circle_outline,
                                      size: 20, color: _neon),
                                ]),
                              ),
                            );
                          },
                        ),
                ),
                const Divider(height: 18, color: _borderSubtle),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  child: Row(children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _fritekst = true);
                          // Samme frame som trykket: feltet bygges nu, og
                          // fokus sættes før aktiveringen udløber.
                          _navnFokus.requestFocus();
                        },
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: const Text('Skriv et navn i stedet'),
                        style: TextButton.styleFrom(foregroundColor: _neon),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(foregroundColor: _textSecondary),
                      child: const Text('Annullér'),
                    ),
                  ]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Hvem mødte ikke op?" (4b) — kryds de udeblevne af → uddel bøder.
class _NoShowSheet extends StatefulWidget {
  final List<_AttPerson> tilmeldte;
  final int belobOere;
  final String titel;
  const _NoShowSheet({
    required this.tilmeldte,
    required this.belobOere,
    required this.titel,
  });
  @override
  State<_NoShowSheet> createState() => _NoShowSheetState();
}

class _NoShowSheetState extends State<_NoShowSheet> {
  final Set<String> _picked = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _picked.length * widget.belobOere;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardLoft(context)),
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85),
        decoration: const BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: _borderSubtle)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              decoration: BoxDecoration(
                  color: _borderSubtle, borderRadius: BorderRadius.circular(999)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('HVEM MØDTE IKKE OP?',
                      style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text('Kryds de tilmeldte af som udeblev — de får '
                      '"${widget.titel}" (${_fmtKr(widget.belobOere)}).',
                      style: _body(size: 12.5, color: _textSecondary)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                children: [
                  for (final p in widget.tilmeldte)
                    CheckboxListTile(
                      value: _picked.contains(p.id),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _picked.add(p.id);
                        } else {
                          _picked.remove(p.id);
                        }
                      }),
                      activeColor: _danger,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(p.navn,
                          style: _body(size: 14.5, weight: FontWeight.w600)),
                      dense: true,
                    ),
                ],
              ),
            ),
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: _borderSubtle)),
              ),
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, 12 + MediaQuery.of(context).padding.bottom),
              child: Row(children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${_picked.length} udeblevet',
                          style: _body(
                              size: 12, weight: FontWeight.w700, color: _danger)),
                      Text('Bøde i alt: ${_fmtKr(total)}',
                          style: _body(size: 12, color: _textSecondary)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _picked.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(_picked),
                  icon: const Icon(Icons.gavel, size: 18),
                  label: const Text('Uddel bøder'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: _onGold,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// Redigér begivenhed (11b) — bundsheet med grupperede dato/tid-felter.
class _EditEventSheet extends StatefulWidget {
  final Map<String, dynamic> training;
  const _EditEventSheet({required this.training});
  @override
  State<_EditEventSheet> createState() => _EditEventSheetState();
}

class _EditEventSheetState extends State<_EditEventSheet> {
  late final TextEditingController _titel;
  late final TextEditingController _adresse;
  late final TextEditingController _maxCtrl;
  DateTime? _dato;
  TimeOfDay? _fra;
  TimeOfDay? _til;
  int? _deadlineDays; // null = ingen frist
  int? _visibleDays;  // null = straks synlig
  bool _applySeries = false;
  bool _saving = false;

  String? get _seriesId => widget.training['series_id'] as String?;

  @override
  void initState() {
    super.initState();
    final t = widget.training;
    _titel = TextEditingController(text: t['titel'] as String? ?? '');
    final adr = t['adresse'] as String? ?? '';
    _adresse = TextEditingController(text: adr == _addressUnspecified ? '' : adr);
    final mx = t['max_deltagere'];
    _maxCtrl = TextEditingController(text: mx == null ? '' : '$mx');
    final start = DateTime.parse(t['start_tid'] as String).toLocal();
    _dato = DateTime(start.year, start.month, start.day);
    _fra = TimeOfDay(hour: start.hour, minute: start.minute);
    if (t['slut_tid'] != null) {
      final slut = DateTime.parse(t['slut_tid'] as String).toLocal();
      _til = TimeOfDay(hour: slut.hour, minute: slut.minute);
    }
    // Udled relativ frist/udgivelse (dage før start) fra de gemte tidspunkter.
    int? daysBefore(String? iso) {
      if (iso == null) return null;
      final when = DateTime.parse(iso).toLocal();
      final d = DateTime(start.year, start.month, start.day)
          .difference(DateTime(when.year, when.month, when.day))
          .inDays;
      return d <= 0 ? null : d;
    }
    _deadlineDays = daysBefore(t['tilmeldings_deadline'] as String?);
    _visibleDays = daysBefore(t['synlig_fra'] as String?);
  }

  @override
  void dispose() {
    _titel.dispose();
    _adresse.dispose();
    _maxCtrl.dispose();
    super.dispose();
  }

  static DateTime _combine(DateTime d, TimeOfDay t) =>
      DateTime(d.year, d.month, d.day, t.hour, t.minute);

  // Beregner start/slut/frist/synlig-fra for én begivenhed ud fra dens dato.
  Map<String, dynamic> _fieldsFor(DateTime evStart) {
    final slut = _til != null
        ? _combine(DateTime(evStart.year, evStart.month, evStart.day), _til!)
        : evStart.add(const Duration(minutes: 90));
    // Kalenderdage, ikke timer — ellers rykker fristen sig en time når
    // sommertiden skifter mellem frist og begivenhed.
    final deadline = _deadlineDays == null
        ? evStart
        : flytDage(evStart, -_deadlineDays!);
    final synlig = _visibleDays == null
        ? null
        : flytDage(evStart, -_visibleDays!);
    final maxRaw = _maxCtrl.text.trim();
    return {
      'titel': _titel.text.trim(),
      'start_tid': evStart.toUtc().toIso8601String(),
      'slut_tid': slut.toUtc().toIso8601String(),
      'adresse': _adresse.text.trim().isEmpty
          ? _addressUnspecified
          : _adresse.text.trim(),
      'max_deltagere': maxRaw.isEmpty ? null : int.tryParse(maxRaw),
      'tilmeldings_deadline': deadline.toUtc().toIso8601String(),
      'synlig_fra': synlig?.toUtc().toIso8601String(),
    };
  }

  Future<void> _save() async {
    if (_titel.text.trim().isEmpty) {
      _snack(context, 'Titel er påkrævet', _gold);
      return;
    }
    if (_dato == null || _fra == null) {
      _snack(context, 'Vælg dato og fra-tid', _gold);
      return;
    }
    final start = _combine(_dato!, _fra!);
    final slut =
        _til != null ? _combine(_dato!, _til!) : start.add(const Duration(minutes: 90));
    if (!slut.isAfter(start)) {
      _snack(context, 'Til-tid skal være efter fra-tid', _gold);
      return;
    }
    setState(() => _saving = true);
    try {
      if (_applySeries && _seriesId != null) {
        // Hele serien fra og med denne begivenhed: behold hver begivenheds egen
        // DATO, men anvend ny titel/sted/tid/frist/udgivelse.
        final origStart = DateTime.parse(widget.training['start_tid'] as String);
        final siblings = List<Map<String, dynamic>>.from(await supabase
            .from('trainings')
            .select('id, start_tid')
            .eq('series_id', _seriesId!)
            .gte('start_tid', origStart.toUtc().toIso8601String()) as List);
        for (final s in siblings) {
          final sibStart = DateTime.parse(s['start_tid'] as String).toLocal();
          // Behold søskens dato, men brug den valgte fra-tid.
          final evStart = _combine(
              DateTime(sibStart.year, sibStart.month, sibStart.day), _fra!);
          await supabase
              .from('trainings')
              .update(_fieldsFor(evStart))
              .eq('id', s['id']);
        }
        if (mounted) {
          _snack(context, 'Hele serien opdateret (${siblings.length})', _success);
          Navigator.pop(context, true);
        }
      } else {
        await supabase
            .from('trainings')
            .update(_fieldsFor(start))
            .eq('id', widget.training['id']);
        if (mounted) {
          _snack(context, 'Begivenhed opdateret', _success);
          // Flyttes en hjemmekamp, nulstiller databasen bane_booket. Så
          // skal man mindes om Bookli MENS man står med den i hånden.
          if (erHjemmekamp(_titel.text)) {
            await huskBookliDialog(
                context, widget.training['id'] as String);
          }
          if (mounted) Navigator.pop(context, true);
        }
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        _snack(context, e.message, _danger);
        setState(() => _saving = false);
      }
    }
  }

  Widget _relChip(String label, int? days, int? current, ValueChanged<int?> onTap) {
    final active = current == days;
    return GestureDetector(
      onTap: () => onTap(days),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: active ? _neon : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? _neon : _borderSubtle),
        ),
        child: Text(label,
            style: _body(
                size: 12.5,
                weight: FontWeight.w700,
                color: active ? Colors.white : _textSecondary)),
      ),
    );
  }

  Widget _dateField() => InkWell(
        onTap: () async {
          final d = await _showQuickDatePicker(context, _dato ?? DateTime.now());
          if (d != null) setState(() => _dato = d);
        },
        borderRadius: BorderRadius.circular(11),
        child: InputDecorator(
          decoration: const InputDecoration(
              labelText: 'Dato', prefixIcon: Icon(Icons.event)),
          child: Text(_dato == null ? 'Vælg dato' : _fmtDate(_dato!),
              style: TextStyle(color: _dato == null ? _textMuted : null)),
        ),
      );

  Widget _timeField(String label, TimeOfDay? v, ValueChanged<TimeOfDay?> onCh) =>
      InkWell(
        onTap: () async {
          final t = await _showQuickTimePicker(context, v);
          if (t != null) onCh(t);
        },
        borderRadius: BorderRadius.circular(11),
        child: InputDecorator(
          decoration: InputDecoration(
              labelText: label, prefixIcon: const Icon(Icons.schedule, size: 18)),
          child: Text(
            v == null
                ? 'Vælg tid'
                : '${v.hour.toString().padLeft(2, '0')}:${v.minute.toString().padLeft(2, '0')}',
            style: TextStyle(
                color: v == null ? _textMuted : _neon,
                fontWeight: FontWeight.w700,
                letterSpacing: v == null ? 0 : 1.2),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardLoft(context)),
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.92),
        decoration: const BoxDecoration(
          color: _surfaceDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: _borderSubtle)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              decoration: BoxDecoration(
                  color: _borderSubtle, borderRadius: BorderRadius.circular(999)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 10, 6),
              child: Row(children: [
                Expanded(child: Text('REDIGÉR BEGIVENHED',
                    style: theme.textTheme.titleLarge)),
                IconButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                  color: _textSecondary,
                ),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _titel,
                      decoration: const InputDecoration(labelText: 'Titel'),
                    ),
                    const SizedBox(height: 16),
                    _fieldGroup('DATO & TIDSPUNKT', [
                      _dateField(),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: _timeField('Fra', _fra, (t) => setState(() => _fra = t))),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(Icons.arrow_forward, size: 16, color: _textMuted),
                        ),
                        Expanded(child: _timeField('Til · valgfri', _til, (t) => setState(() => _til = t))),
                      ]),
                    ]),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _maxCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(
                              labelText: 'Max', hintText: '∞'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _adresse,
                          decoration: const InputDecoration(
                              labelText: 'Sted / adresse'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    _fieldGroup('SVAR FRIST', [
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        _relChip('Ingen frist', null, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                        _relChip('På dagen', 0, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                        _relChip('1 dag før', 1, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                        _relChip('2 dage før', 2, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                        _relChip('3 dage før', 3, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                        _relChip('1 uge før', 7, _deadlineDays,
                            (v) => setState(() => _deadlineDays = v)),
                      ]),
                    ]),
                    const SizedBox(height: 16),
                    _fieldGroup('UDGIVELSE', [
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        _relChip('Straks', null, _visibleDays,
                            (v) => setState(() => _visibleDays = v)),
                        _relChip('1 dag før', 1, _visibleDays,
                            (v) => setState(() => _visibleDays = v)),
                        _relChip('3 dage før', 3, _visibleDays,
                            (v) => setState(() => _visibleDays = v)),
                        _relChip('1 uge før', 7, _visibleDays,
                            (v) => setState(() => _visibleDays = v)),
                        _relChip('2 uger før', 14, _visibleDays,
                            (v) => setState(() => _visibleDays = v)),
                      ]),
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                            'Bestemmer hvornår begivenheden bliver synlig for '
                            'spillerne. "Straks" = synlig med det samme.',
                            style: _body(size: 11.5, color: _textMuted)),
                      ),
                    ]),
                    if (_seriesId != null) ...[
                      const SizedBox(height: 16),
                      InkWell(
                        onTap: () =>
                            setState(() => _applySeries = !_applySeries),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: _applySeries
                                ? _neon.withValues(alpha: 0.10)
                                : _surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: _applySeries ? _neon : _borderSubtle),
                          ),
                          child: Row(children: [
                            Icon(Icons.repeat,
                                size: 20,
                                color: _applySeries ? _neon : _textSecondary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Gælder hele serien',
                                      style: _body(
                                          size: 14, weight: FontWeight.w700)),
                                  Text(
                                      'Anvend titel, sted, tid, frist og '
                                      'udgivelse på alle fremtidige begivenheder '
                                      'i serien (hver beholder sin egen dato).',
                                      style: _body(
                                          size: 11.5, color: _textSecondary)),
                                ],
                              ),
                            ),
                            Switch(
                              value: _applySeries,
                              onChanged: (v) =>
                                  setState(() => _applySeries = v),
                            ),
                          ]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: _borderSubtle)),
              ),
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, 12 + MediaQuery.of(context).padding.bottom),
              child: Row(children: [
                Expanded(
                  child: TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    style: TextButton.styleFrom(foregroundColor: _textSecondary),
                    child: const Text('Annullér'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('Gem ændringer'),
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tab 3: Profil + makker-valg
// ─────────────────────────────────────────────────────────────────────────────

