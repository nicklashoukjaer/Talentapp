// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Tavlen — opsætning
//
// Én kolonne, og alt skal kunne ses uden at rulle ved almindelige
// holdstørrelser. Øverst en tegning af hvordan runde 1 faktisk bliver:
// den regnes ud på rigtigt grundlag og opdateres med det samme, så valgene
// kan ses frem for forklares.
//
// Tre ting er væk fra den gamle skærm, og det er med vilje:
//
//   • "Mixet / Opdelt" sagde ikke noget til dem der brugte det. Det reelle
//     valg er HVEM man spiller med — Lunar-makkere eller frit — og om
//     holdene blandes vælges nu runde for runde i planen.
//   • Antal baner var 1 til 5 og kunne sættes højere end der var spillere
//     til. Det UDREGNES: fire pr. bane.
//   • Faste par bandt én spiller til én makker. Erstattet af Lunar-makkere.
//
// Går antallet tilmeldte ikke op i fire, kan der ikke dannes en plan — til
// træning spiller alle. Beskeden peger på "+ Afløser", for det er sådan et
// hul faktisk fyldes.
// ─────────────────────────────────────────────────────────────────────────────

// Farverne på banetegningen og teksten på den orange accent. De står
// her og ikke i theme.dart: temaet er fælles for hele appen, og en
// banegrøn hører kun til tavlen.
const _baneGroen = Color(0xFF233A33);
const _baneKant = Color(0xFF36574C);
const _baneTekst = Color(0xFF8FBFAE);
const _paaNeon = Color(0xFF1A0E08);

class TavleOpsaetningSkaerm extends StatefulWidget {
  final Map<String, dynamic> training;
  final TavleDeltagere deltagere;
  final TavleStart start;

  const TavleOpsaetningSkaerm({
    super.key,
    required this.training,
    required this.deltagere,
    required this.start,
  });

  @override
  State<TavleOpsaetningSkaerm> createState() => _TavleOpsaetningSkaermState();
}

class _TavleOpsaetningSkaermState extends State<TavleOpsaetningSkaerm> {
  late String _makkere = widget.start.opsaetning.makkere;
  late String _afvikling = widget.start.opsaetning.afvikling;
  late int _minutIdx = _naermesteTrin(widget.start.opsaetning.minutter);
  int _runder = 2;
  bool _busy = false;

  /// Terningen bag forhåndsvisningen. Skifter kun når træneren trykker
  /// "Vis et andet forslag", så tegningen ikke hopper ved hvert tryk på en
  /// indstilling.
  int _seed = DateTime.now().millisecondsSinceEpoch % 100000;

  /// Lunar-makkerne kan være rettet i et andet vindue siden tavlen blev
  /// åbnet, så de hentes forfra når man kommer tilbage fra "Ret ›".
  late Map<String, Set<String>> _lunar = widget.start.lunarMakkere;

  static const _minutTrin = [10, 12, 15, 20];

  static int _naermesteTrin(int minutter) {
    var bedst = 0;
    for (var i = 1; i < _minutTrin.length; i++) {
      if ((_minutTrin[i] - minutter).abs() <
          (_minutTrin[bedst] - minutter).abs()) {
        bedst = i;
      }
    }
    return bedst;
  }

  List<TavleSpiller> get _spillere => widget.deltagere.spillere;
  int get _antal => _spillere.length;
  int get _baner => _antal ~/ 4;
  bool get _erTimer => _afvikling == 'timer';
  int get _minutter => _minutTrin[_minutIdx];

  List<String> get _gruppeIds => _trainingGroupIds(widget.training);

  // ── Grundlaget for fordelingen ─────────────────────────────────────────

  FordelingsInput get _input => FordelingsInput(
        spillere: _spillere,
        baner: _baner,
        holdAf: widget.deltagere.holdAf,
        makkere: _makkere,
        lunarMakkere: _lunar,
        afloesere: widget.deltagere.afloesere,
        kemi: widget.start.kemi,
        favoritter: widget.start.favoritter,
        sammenIDag: widget.start.spilletSammen,
        historik: widget.start.historik,
        runderSpillet: widget.start.runderSpillet,
        modtFoer: widget.start.modtFoer,
        seed: _seed,
      );

  /// Planen som den ville blive lige nu. Også når den ikke kan dannes —
  /// så bærer svaret grunden.
  PlanSvar get _svar =>
      planlaeg(_input, [for (var i = 0; i < _runder; i++) 'blandet']);

  /// Hvor mange af de tilmeldte har en Lunar-makker der også er tilmeldt?
  int get _medMakkere {
    final medIAften = _spillere.map((s) => s.id).toSet();
    return _spillere
        .where((s) => (_lunar[s.id] ?? const <String>{}).any(medIAften.contains))
        .length;
  }

  // ── Handlinger ─────────────────────────────────────────────────────────

  Future<void> _gem() async {
    try {
      await TavleService.gemOpsaetning(
          widget.training['id'] as String,
          widget.start.opsaetning.kopiMed(
              afvikling: _afvikling,
              minutter: _minutter,
              baner: _baner,
              makkere: _makkere));
    } on PostgrestException catch (e) {
      if (mounted) _snack(context, e.message, _danger);
    }
  }

  Future<void> _retMakkere() async {
    if (_gruppeIds.isEmpty) {
      _snack(context, 'Begivenheden er ikke knyttet til et hold', _gold);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => LunarMakkereSkaerm(gruppeIds: _gruppeIds)));
    if (!mounted) return;
    // Hentes forfra: makkerne kan være ændret, og næste runde skal bruge
    // det der står NU.
    try {
      final friske = await TavleService.hentLunarMakkere(_gruppeIds);
      if (mounted) setState(() => _lunar = friske);
    } catch (_) {
      // Et mislykket opslag må ikke spærre skærmen. Så bruges de makkere
      // tavlen allerede kender.
    }
  }

  Future<void> _generer() async {
    final svar = _svar;
    if (!svar.ok) return;

    setState(() => _busy = true);
    final tid = widget.training['id'] as String;
    try {
      await _gem();
      final nye = await TavleService.opretFlereRunder(
        trainingId: tid,
        foersteNr: 1,
        opstillinger: svar.runder,
        tilstande: [for (var i = 0; i < svar.runder.length; i++) 'blandet'],
      );
      if (nye.isEmpty) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      await TavleService.startRunde(
          nye.first.id, _erTimer ? _minutter : null);
      await TavleService.saetAktivRunde(tid, nye.first.nr);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(context, e.message, _danger);
    }
  }

  Future<void> _aabnPlan() async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PlanSkaerm(
        training: widget.training,
        deltagere: widget.deltagere,
        start: widget.start,
        lunarMakkere: _lunar,
      ),
    ));
    if (ok == true && mounted) Navigator.of(context).pop(true);
  }

  // ── Byggesten ──────────────────────────────────────────────────────────

  /// To knapper der vælger mellem hinanden.
  Widget _vaelger(
          String aTekst, String bTekst, bool aValgt, VoidCallback paaA,
          VoidCallback paaB) =>
      Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: _bgBlack,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: _borderSubtle),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _segment(aTekst, aValgt, paaA),
          const SizedBox(width: 2),
          _segment(bTekst, !aValgt, paaB),
        ]),
      );

  Widget _segment(String tekst, bool valgt, VoidCallback onTap) => Semantics(
        button: true,
        selected: valgt,
        child: Material(
          color: valgt ? _surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              constraints: const BoxConstraints(minWidth: 72, minHeight: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border:
                    Border.all(color: valgt ? _neon : Colors.transparent),
              ),
              child: Text(tekst,
                  style: _body(
                      size: 15,
                      weight: FontWeight.w600,
                      color: valgt ? _neon : _textSecondary)),
            ),
          ),
        ),
      );

  /// − tal + . [vaerdi] vises som tekst når der ikke er noget at trykke på.
  Widget _tapper({
    required String vaerdi,
    required String ned,
    required String op,
    VoidCallback? paaNed,
    VoidCallback? paaOp,
  }) =>
      Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: _bgBlack,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: _borderSubtle),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _trin(Icons.remove, ned, paaNed),
          Container(
            constraints: const BoxConstraints(minWidth: 34),
            alignment: Alignment.center,
            child: Text(vaerdi,
                style: _body(size: 18, weight: FontWeight.w800)),
          ),
          _trin(Icons.add, op, paaOp),
        ]),
      );

  Widget _trin(IconData ikon, String beskrivelse, VoidCallback? onTap) =>
      Semantics(
        label: beskrivelse,
        button: true,
        enabled: onTap != null,
        child: Material(
          color: onTap == null ? Colors.transparent : _surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(ikon,
                  size: 17, color: onTap == null ? _textMuted : _textPrimary),
            ),
          ),
        ),
      );

  /// En linje i indstillingslisten: navn og forklaring til venstre,
  /// betjening til højre.
  Widget _linje({
    required String navn,
    required String forklaring,
    required Widget hoejre,
    Color? forklaringFarve,
    bool sidste = false,
  }) =>
      Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          border: sidste
              ? null
              : const Border(bottom: BorderSide(color: _borderSubtle)),
        ),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(navn, style: _body(size: 16, weight: FontWeight.w600)),
                const SizedBox(height: 1),
                Text(forklaring,
                    style: _body(
                        size: 13,
                        color: forklaringFarve ?? _textSecondary,
                        height: 1.3)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          hoejre,
        ]),
      );

  // ── Forhåndsvisning ────────────────────────────────────────────────────

  /// En spiller som en brik på banetegningen.
  Widget _brik(TavleSpiller s, {required bool venstreSide}) {
    final farve = venstreSide ? _neon : _textPrimary;
    return Tooltip(
      message: s.navn,
      child: Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: farve, shape: BoxShape.circle),
        child: Text(_initialer(s.navn),
            style: _body(
                size: 10.5, weight: FontWeight.w800, color: _paaNeon)),
      ),
    );
  }

  static String _initialer(String navn) {
    final dele =
        navn.trim().split(RegExp(r'\s+')).where((d) => d.isNotEmpty).toList();
    if (dele.isEmpty) return '?';
    if (dele.length == 1) {
      return dele.first.substring(0, 1).toUpperCase();
    }
    return (dele.first.substring(0, 1) + dele.last.substring(0, 1))
        .toUpperCase();
  }

  Widget _baneTegning(TavleBane b) => Column(children: [
        Semantics(
          label: 'Bane ${b.nr}: '
              '${b.par1.spillere.map((s) => s.navn).join(' og ')} mod '
              '${b.par2.spillere.map((s) => s.navn).join(' og ')}',
          child: Container(
            height: 78,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: _baneGroen,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _baneKant),
            ),
            child: Stack(children: [
              // Nettet i midten.
              Align(
                alignment: Alignment.center,
                child: Container(
                  width: 2,
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  color: _textPrimary.withValues(alpha: 0.55),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final s in b.par1.spillere)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: _brik(s, venstreSide: true),
                        ),
                    ],
                  ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final s in b.par2.spillere)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: _brik(s, venstreSide: false),
                        ),
                    ],
                  ),
                ],
              ),
            ]),
          ),
        ),
        const SizedBox(height: 4),
        Text('Bane ${b.nr}',
            style: _body(size: 13, color: _textSecondary)),
      ]);

  Widget _forhaandsvisning() {
    final svar = _svar;
    final op = svar.ok && svar.runder.isNotEmpty ? svar.runder.first : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Text('SÅDAN SER RUNDE 1 UD',
                  style: _body(
                      size: 13,
                      weight: FontWeight.w600,
                      spacing: 1,
                      color: _textSecondary)),
            ),
            Text('$_antal tilmeldte',
                style: _body(size: 14, weight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),
          if (op == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded,
                    size: 18, color: _gold),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(svar.besked,
                      style: _body(
                          size: 13, weight: FontWeight.w600, color: _gold)),
                ),
              ]),
            )
          else
            LayoutBuilder(builder: (context, rammer) {
              // Højst tre baner pr. række, som i designet.
              const pr = 3;
              const mellemrum = 8.0;
              final bredde =
                  (rammer.maxWidth - mellemrum * (pr - 1)) / pr;
              return Wrap(
                spacing: mellemrum,
                runSpacing: 10,
                children: [
                  for (final b in op.baner)
                    SizedBox(width: bredde, child: _baneTegning(b)),
                ],
              );
            }),
          if (op != null) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text(
                    'Alle $_antal spiller. Tegningen er et forslag — du '
                    'kan rette i den bagefter.',
                    style: _body(size: 11.5, color: _textMuted)),
              ),
              TextButton(
                onPressed: () => setState(
                    () => _seed = _seed + 1),
                style: TextButton.styleFrom(
                  foregroundColor: _neon,
                  textStyle: _body(size: 12, weight: FontWeight.w700),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Vis et andet'),
              ),
            ]),
          ],
        ],
      ),
    );
  }

  // ── Indstillinger ──────────────────────────────────────────────────────

  Widget _indstillinger() {
    final svar = _svar;
    final gaarOp = svar.ok;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(children: [
        _linje(
          navn: 'Makkere',
          forklaring: _makkere == 'lunar'
              ? 'Skifter mellem jeres Lunar-makkere'
              : 'Nye makkere hver runde',
          hoejre: _vaelger('Lunar', 'Frit', _makkere == 'lunar', () {
            setState(() => _makkere = 'lunar');
            unawaited(_gem());
          }, () {
            setState(() => _makkere = 'frit');
            unawaited(_gem());
          }),
        ),
        _linje(
          navn: 'Baner',
          forklaring: gaarOp
              ? 'Ud fra $_antal tilmeldte'
              : svar.besked,
          forklaringFarve: gaarOp ? null : _gold,
          hoejre: Container(
            constraints: const BoxConstraints(minWidth: 46, minHeight: 44),
            alignment: Alignment.center,
            child: Text('$_baner',
                style: _body(
                    size: 18,
                    weight: FontWeight.w800,
                    color: gaarOp ? _textPrimary : _gold)),
          ),
        ),
        _linje(
          navn: 'Runder ad gangen',
          forklaring: 'Ingen får samme makker to gange i træk',
          hoejre: _tapper(
            vaerdi: '$_runder',
            ned: 'Færre runder',
            op: 'Flere runder',
            paaNed: _runder > 1 ? () => setState(() => _runder--) : null,
            paaOp: _runder < 4 ? () => setState(() => _runder++) : null,
          ),
        ),
        _linje(
          navn: 'Afvikling',
          forklaring: _erTimer
              ? 'Runden slutter automatisk'
              : 'Du starter næste runde',
          hoejre: _vaelger('Manuel', 'Timer', !_erTimer, () {
            setState(() => _afvikling = 'manuel');
            unawaited(_gem());
          }, () {
            setState(() => _afvikling = 'timer');
            unawaited(_gem());
          }),
        ),
        if (_erTimer)
          _linje(
            navn: 'Minutter pr. runde',
            forklaring: 'Uret sættes når runden starter',
            hoejre: _tapper(
              vaerdi: '$_minutter',
              ned: 'Færre minutter',
              op: 'Flere minutter',
              paaNed: _minutIdx > 0
                  ? () {
                      setState(() => _minutIdx--);
                      unawaited(_gem());
                    }
                  : null,
              paaOp: _minutIdx < _minutTrin.length - 1
                  ? () {
                      setState(() => _minutIdx++);
                      unawaited(_gem());
                    }
                  : null,
            ),
          ),
        _linje(
          sidste: true,
          navn: 'Lunar-makkere',
          forklaring: _gruppeIds.isEmpty
              ? 'Begivenheden er ikke knyttet til et hold'
              : '$_medMakkere af $_antal har makkere med i aften',
          hoejre: Semantics(
            button: true,
            child: TextButton(
              onPressed: _gruppeIds.isEmpty ? null : _retMakkere,
              style: TextButton.styleFrom(
                foregroundColor: _neon,
                minimumSize: const Size(0, 44),
                textStyle: _body(size: 15, weight: FontWeight.w600),
              ),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Text('Ret'),
                SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _planKort() => Material(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: _busy ? null : _aabnPlan,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _neon.withValues(alpha: 0.45)),
            ),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _neon.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.calendar_month_outlined,
                    size: 20, color: _neon),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Planlæg træningen på forhånd',
                        style: _body(size: 16, weight: FontWeight.w600)),
                    const SizedBox(height: 1),
                    Text('Læg runderne, så alle ved hvem de spiller med',
                        style: _body(size: 13, color: _textSecondary)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: _neon),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final svar = _svar;
    return Scaffold(
      appBar: AppBar(title: const Text('TAVLE')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _forhaandsvisning(),
                  const SizedBox(height: 12),
                  _indstillinger(),
                  const SizedBox(height: 12),
                  _planKort(),
                  if (!svar.ok) ...[
                    const SizedBox(height: 12),
                    _manglerKort(svar),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(
            color: _header,
            border: Border(top: BorderSide(color: _borderSubtle)),
          ),
          child: SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: _busy || !svar.ok ? null : _generer,
              icon: Icon(_busy ? Icons.hourglass_top : Icons.play_arrow),
              label: Text(_runder == 1
                  ? 'Generér 1 runde'
                  : 'Generér $_runder runder'),
              style: FilledButton.styleFrom(
                backgroundColor: _neon,
                foregroundColor: _paaNeon,
                disabledBackgroundColor: _surfaceElevated,
                disabledForegroundColor: _textMuted,
                textStyle: _body(size: 18, weight: FontWeight.w700),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Hvorfor knappen er grå — og hvad man gør ved det.
  ///
  /// "Går ikke op i fire" er ikke en instruks. Det gøres i praksis ved at
  /// sætte en afløser på begivenheden, så beskeden peger derhen.
  Widget _manglerKort(PlanSvar svar) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _gold.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _gold.withValues(alpha: 0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Icon(Icons.warning_amber_rounded, size: 18, color: _gold),
              const SizedBox(width: 9),
              Expanded(
                child: Text(svar.besked,
                    style: _body(
                        size: 13.5, weight: FontWeight.w700, color: _gold)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
                'Til træning spiller alle, og der skal fire til en bane. '
                'Mangler der nogen, kan du sætte en afløser på '
                'begivenheden — det er under Tilmeldte, "+ Afløser".',
                style: _body(size: 12, color: _textSecondary, height: 1.4)),
          ],
        ),
      );
}
