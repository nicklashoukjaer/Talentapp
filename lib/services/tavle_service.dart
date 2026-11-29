// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Tavlens databaseadgang
//
// Samlet her af to grunde. Dels lå de samme forespørgsler spredt ud over
// rotation_view og to næsten ens indgange i oversigt_view, hvor kun den ene
// tog gæster med — to veje til samme skærm der viste forskelligt. Dels skal
// skrivningerne kunne gøres atomare i fase 2 uden at skulle findes frem fra
// midten af en widget.
// ─────────────────────────────────────────────────────────────────────────────

/// Tavlens opsætning for én træning.
class TavleOpsaetning {
  /// `mixet` eller `opdelt` (efter hold).
  final String tilstand;

  /// `manuel` eller `timer`.
  final String afvikling;
  final int minutter;
  final int baner;

  /// `lunar` = makkeren vælges blandt spillerens Lunar-makkere.
  /// `frit` = alle kan spille med alle.
  final String makkere;

  /// Den gamle kontakt for faste par. Læses stadig, så en tavle gemt før
  /// Lunar-makkerne kan åbnes uden at miste valget, men skrives ikke mere.
  final bool brugFastePar;

  /// Rundenummeret der afvikles lige nu. Null = den højeste.
  final int? aktivRunde;

  /// Hvornår planen blev sendt til holdet. Null = kladde.
  final DateTime? planSendtAt;

  const TavleOpsaetning({
    this.tilstand = 'mixet',
    this.afvikling = 'manuel',
    this.minutter = 15,
    this.baner = 2,
    this.makkere = 'lunar',
    this.brugFastePar = true,
    this.aktivRunde,
    this.planSendtAt,
  });

  bool get erLunar => makkere == 'lunar';
  bool get planErSendt => planSendtAt != null;

  factory TavleOpsaetning.fraRaekke(Map<String, dynamic>? m) => m == null
      ? const TavleOpsaetning()
      : TavleOpsaetning(
          tilstand: m['tilstand'] as String? ?? 'mixet',
          afvikling: m['afvikling'] as String? ?? 'manuel',
          minutter: (m['minutter'] as num?)?.toInt() ?? 15,
          baner: (m['baner'] as num?)?.toInt() ?? 2,
          // En tavle fra før Lunar-makkerne havde kun kontakten for faste
          // par. Stod den slået fra, var ønsket "bland frit" — og det er
          // netop hvad 'frit' betyder nu.
          makkere: m['makkere'] as String? ??
              ((m['brug_faste_par'] as bool? ?? true) ? 'lunar' : 'frit'),
          brugFastePar: m['brug_faste_par'] as bool? ?? true,
          aktivRunde: (m['aktiv_runde'] as num?)?.toInt(),
          planSendtAt: m['plan_sendt_at'] == null
              ? null
              : DateTime.parse(m['plan_sendt_at'] as String).toLocal(),
        );

  TavleOpsaetning kopiMed({
    String? afvikling,
    int? minutter,
    int? baner,
    String? makkere,
    int? aktivRunde,
  }) =>
      TavleOpsaetning(
        tilstand: tilstand,
        afvikling: afvikling ?? this.afvikling,
        minutter: minutter ?? this.minutter,
        baner: baner ?? this.baner,
        makkere: makkere ?? this.makkere,
        brugFastePar: brugFastePar,
        aktivRunde: aktivRunde ?? this.aktivRunde,
        planSendtAt: planSendtAt,
      );
}

/// Alt tavlen skal bruge for at tegne sig selv første gang.
class TavleStart {
  final TavleOpsaetning opsaetning;
  final int rundeNr;
  final String? rundeId;
  final DateTime? slutterAt;

  /// Stjernemarkerede par, som sorterede nøgler.
  final Set<String> kemi;

  /// Par der allerede har spillet sammen i DENNE træning.
  final Set<String> spilletSammen;

  /// uid → spillerens Lunar-makkere på begivenhedens hold. Gensidigt.
  final Map<String, Set<String>> lunarMakkere;

  /// uid → [førstevalg, andetvalg] fra spillernes egne profiler.
  final Map<String, List<String>> favoritter;

  /// Par → gange de har spillet sammen før, på tværs af træninger.
  final Map<String, int> historik;

  /// uid → runder spillet i denne træning. Styrer hvem der sidder over.
  final Map<String, int> runderSpillet;

  /// Modstanderpar der allerede er mødtes i dag.
  final Set<String> modtFoer;

  /// Versionen af den aktuelle runde, til samtidighedstjek.
  final int version;

  /// Har træneren gemt en opsætning før? Er den ikke det, vælger tavlen
  /// et antal baner der passer til de tilmeldte — ellers ville to baner
  /// sætte halvdelen af en stor træning på bænken uden at nogen bad om
  /// det.
  final bool harOpsaetning;

  const TavleStart({
    required this.opsaetning,
    required this.rundeNr,
    required this.rundeId,
    required this.slutterAt,
    required this.kemi,
    required this.spilletSammen,
    this.lunarMakkere = const {},
    this.favoritter = const {},
    this.historik = const {},
    this.runderSpillet = const {},
    this.modtFoer = const {},
    this.version = 1,
    this.harOpsaetning = false,
  });
}

/// Deltagerne til en træning, klar til tavlen.
class TavleDeltagere {
  final List<TavleSpiller> spillere;

  /// uid → holdnavn. Bruges af holdvis tilstand og af holdmærkerne.
  final Map<String, String> holdAf;

  /// holdnavn → farve fra databasen. Mærkerne bruger holdets EGEN farve,
  /// så T1 og T2 har samme kulør på tavlen som i resten af appen.
  final Map<String, String?> holdFarve;

  const TavleDeltagere(this.spillere, this.holdAf,
      {this.holdFarve = const {}});

  /// Hvem er med som afløser?
  ///
  /// Afløser er ikke en registrering på spilleren — den findes ikke i
  /// basen. Det er en ROLLE i dagens træning: enten en gæst uden konto,
  /// eller et medlem der ikke hører til et af begivenhedens hold. Derfor
  /// udregnes den her frem for at blive læst.
  Set<String> get afloesere => {
        for (final s in spillere)
          if (s.erGaest || holdAf[s.id] == null) s.id
      };
}

/// En runde på trænerens tavle, med sin egen opstilling og version.
///
/// Flere runder kan være forberedt på forhånd, og de redigeres hver for
/// sig — derfor bærer hver sin version, så to skærme ikke overskriver
/// hinandens rettelser i hver sin runde.
class TavleRunde {
  final String id;
  final int nr;
  final Opstilling opstilling;
  final int version;
  final DateTime? slutterAt;

  /// `blandet` eller `holdvis`. Står på RUNDEN, ikke på tavlen: det er
  /// runde for runde det er interessant — øv opstillingerne i runde 1,
  /// bland holdene i runde 2.
  final String tilstand;

  const TavleRunde({
    required this.id,
    required this.nr,
    required this.opstilling,
    this.version = 1,
    this.slutterAt,
    this.tilstand = 'blandet',
  });

  bool get erHoldvis => tilstand == 'holdvis';

  TavleRunde medOpstilling(Opstilling o, {int? version}) => TavleRunde(
        id: id,
        nr: nr,
        opstilling: o,
        version: version ?? this.version,
        slutterAt: slutterAt,
        tilstand: tilstand,
      );

  TavleRunde medTilstand(String t) => TavleRunde(
        id: id,
        nr: nr,
        opstilling: opstilling,
        version: version,
        slutterAt: slutterAt,
        tilstand: t,
      );
}

/// Én runde set fra én spillers stol.
class SpillerRunde {
  final int nr;

  /// Null når spilleren sad over i runden.
  final int? bane;
  final TavleSpiller? makker;
  final List<TavleSpiller> modstandere;

  /// Hvornår runden slutter, hvis træneren kører med ur.
  final DateTime? slutterAt;

  const SpillerRunde({
    required this.nr,
    this.bane,
    this.makker,
    this.modstandere = const [],
    this.slutterAt,
  });

  bool get sidderOver => bane == null;
}

class TavleService {
  static const _kemiNoegle = 'par_kemi';

  // ── Deltagere ──────────────────────────────────────────────────────────

  /// Henter tilmeldte og afløsere til en træning.
  ///
  /// Én indgang til tavlen. Før fandtes to: begivenhedsdetaljen sendte de
  /// deltagere den allerede havde (med gæster), mens dashboardet hentede
  /// sine egne (uden gæster). Samme skærm, to forskellige holdlister.
  ///
  /// [kendte] lader kalderen genbruge det den allerede har hentet, så
  /// begivenhedsdetaljen ikke spørger databasen om noget den ved.
  static Future<TavleDeltagere> hentDeltagere(
    Map<String, dynamic> training, {
    List<TavleSpiller>? kendte,
  }) async {
    final tid = training['id'] as String;
    final spillere = <TavleSpiller>[];

    if (kendte != null) {
      spillere.addAll(kendte);
    } else {
      final parts = List<Map<String, dynamic>>.from(await supabase
          .from('training_participants')
          .select('user_id, status')
          .eq('training_id', tid) as List);
      final tilmeldte = parts
          .where((p) => p['status'] != 'afmeldt')
          .map((p) => p['user_id'] as String)
          .toSet();

      if (tilmeldte.isNotEmpty) {
        final profiler = List<Map<String, dynamic>>.from(await supabase
            .from('profiles')
            .select('id, navn, spiller_side')
            .inFilter('id', tilmeldte.toList()) as List);
        spillere.addAll([
          for (final p in profiler)
            TavleSpiller(
              id: p['id'] as String,
              navn: p['navn'] as String? ?? '?',
              side: p['spiller_side'] as String?,
            )
        ]);
      }

      // Afløsere uden konto. De manglede helt i dashboard-indgangen.
      final gaester = List<Map<String, dynamic>>.from(await supabase
          .from('training_guests')
          .select('id, navn')
          .eq('training_id', tid) as List);
      spillere.addAll([
        for (final g in gaester)
          TavleSpiller(
            id: g['id'] as String,
            navn: g['navn'] as String? ?? 'Gæst',
            erGaest: true,
          )
      ]);
    }

    final hold = await hentHold(training);
    return TavleDeltagere(spillere, hold.holdAf, holdFarve: hold.farver);
  }

  /// uid → holdnavn for de hold begivenheden hører til.
  static Future<Map<String, String>> hentHoldAf(
          Map<String, dynamic> training) async =>
      (await hentHold(training)).holdAf;

  /// Holdene bag begivenheden: hvem hører til hvilket, og hvilken farve
  /// har det.
  static Future<({Map<String, String> holdAf, Map<String, String?> farver})>
      hentHold(Map<String, dynamic> training) async {
    final gids = _trainingGroupIds(training);
    if (gids.isEmpty) {
      return (holdAf: const <String, String>{}, farver: const <String, String?>{});
    }
    try {
      final rows = List<Map<String, dynamic>>.from(await supabase
          .from('group_members')
          .select('user_id, groups!inner(navn, farve)')
          .inFilter('group_id', gids) as List);
      final holdAf = <String, String>{};
      final farver = <String, String?>{};
      for (final r in rows) {
        if (r['groups'] is! Map) continue;
        final g = r['groups'] as Map;
        final navn = g['navn'] as String? ?? '?';
        holdAf[r['user_id'] as String] = navn;
        farver[navn] = g['farve'] as String?;
      }
      return (holdAf: holdAf, farver: farver);
    } catch (_) {
      // Holdnavne er pynt i holdvis tilstand. Tavlen skal kunne åbne
      // uden dem.
      return (holdAf: const <String, String>{}, farver: const <String, String?>{});
    }
  }

  // ── Opstart ────────────────────────────────────────────────────────────

  /// Stjernemarkeringerne fra cachen, så tavlen kan tegne uden spinner.
  static Set<String> kemiFraCache() {
    final raa = CacheService.getList(_kemiNoegle);
    if (raa == null) return {};
    return {
      for (final k in raa)
        if (k['spiller_lav'] != null && k['spiller_hoej'] != null)
          parNoegle(k['spiller_lav'] as String, k['spiller_hoej'] as String)
    };
  }

  /// Alt der skal til for at åbne tavlen.
  ///
  /// [gruppeIds] er begivenhedens hold — faste par hentes kun for dem.
  /// [deltagere] bruges til at hente favoritter og historik for netop de
  /// spillere der er med, frem for hele klubben.
  static Future<TavleStart> hentStart(
    String trainingId, {
    List<String> gruppeIds = const [],
    List<TavleSpiller> deltagere = const [],
  }) async {
    // Hver for sig: Future.wait over forskellige returtyper kan ikke udlede
    // en fælles type her.
    final board = await supabase
        .from('training_boards')
        .select('tilstand, afvikling, minutter, baner, makkere, '
            'brug_faste_par, aktiv_runde, plan_sendt_at')
        .eq('training_id', trainingId)
        .maybeSingle();

    final sidste = await supabase
        .from('training_rounds')
        .select('id, nr, slutter_at, version')
        .eq('training_id', trainingId)
        .order('nr', ascending: false)
        .limit(1)
        .maybeSingle();

    final kemiRaekker = List<Map<String, dynamic>>.from(await supabase
        .from('par_kemi')
        .select('spiller_lav, spiller_hoej') as List);
    CacheService.put(_kemiNoegle, kemiRaekker);

    return TavleStart(
      opsaetning: TavleOpsaetning.fraRaekke(board),
      rundeNr: (sidste?['nr'] as num?)?.toInt() ?? 0,
      rundeId: sidste?['id'] as String?,
      slutterAt: sidste?['slutter_at'] == null
          ? null
          : DateTime.parse(sidste!['slutter_at'] as String).toLocal(),
      kemi: {
        for (final k in kemiRaekker)
          parNoegle(k['spiller_lav'] as String, k['spiller_hoej'] as String)
      },
      spilletSammen: await hentSpilletSammen(trainingId),
      lunarMakkere: await hentLunarMakkere(gruppeIds),
      favoritter: await hentFavoritter(
          [for (final d in deltagere) if (!d.erGaest) d.id]),
      historik: await hentHistorik(),
      runderSpillet: await hentRunderSpillet(trainingId),
      modtFoer: await hentModtFoer(trainingId),
      version: (sidste?['version'] as num?)?.toInt() ?? 1,
      harOpsaetning: board != null,
    );
  }

  // ── Lunar-makkere ──────────────────────────────────────────────────────
  //
  // Afløser faste par. Forholdet er gensidigt og gemmes én gang, sorteret,
  // så (A,B) og (B,A) er samme række — men LÆSES i begge retninger, for
  // fordelingen spørger "hvem er As makkere?" uanset hvilken vej rækken
  // står.

  /// uid → spillerens Lunar-makkere på de angivne hold.
  static Future<Map<String, Set<String>>> hentLunarMakkere(
      List<String> gruppeIds) async {
    if (gruppeIds.isEmpty) return const {};
    try {
      final rows = List<Map<String, dynamic>>.from(await supabase
          .from('lunar_makkere')
          .select('spiller_lav, spiller_hoej')
          .inFilter('group_id', gruppeIds) as List);
      final ud = <String, Set<String>>{};
      for (final r in rows) {
        final a = r['spiller_lav'] as String, b = r['spiller_hoej'] as String;
        (ud[a] ??= {}).add(b);
        (ud[b] ??= {}).add(a);
      }
      return ud;
    } catch (_) {
      // Makkerne er et blødt signal. Kan de ikke hentes, fordeles der
      // uden dem frem for at tavlen ikke kan åbne.
      return const {};
    }
  }

  /// Rækkerne som de står, til redigeringsskærmen.
  static Future<List<Map<String, dynamic>>> hentLunarPerHold(
      List<String> gruppeIds) async {
    if (gruppeIds.isEmpty) return const [];
    return List<Map<String, dynamic>>.from(await supabase
        .from('lunar_makkere')
        .select('group_id, spiller_lav, spiller_hoej')
        .inFilter('group_id', gruppeIds) as List);
  }

  /// Alle medlemmer af de angivne hold — ikke kun de tilmeldte.
  ///
  /// Lunar-makkere sættes op én gang pr. spiller, ikke pr. træning, så
  /// redigeringen skal kunne nå dem der ikke er med i aften.
  static Future<Map<String, List<TavleSpiller>>> hentHoldMedlemmer(
      List<String> gruppeIds) async {
    if (gruppeIds.isEmpty) return const {};
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('group_members')
        .select('group_id, user_id, profiles!inner(navn, spiller_side)')
        .inFilter('group_id', gruppeIds) as List);
    final ud = <String, List<TavleSpiller>>{};
    for (final r in rows) {
      if (r['profiles'] is! Map) continue;
      final p = r['profiles'] as Map;
      (ud[r['group_id'] as String] ??= []).add(TavleSpiller(
        id: r['user_id'] as String,
        navn: p['navn'] as String? ?? '?',
        side: p['spiller_side'] as String?,
      ));
    }
    for (final liste in ud.values) {
      liste.sort((a, b) => a.navn.compareTo(b.navn));
    }
    return ud;
  }

  /// Holdenes navne og farver, slået op direkte på id.
  static Future<List<Map<String, dynamic>>> hentHoldNavne(
      List<String> gruppeIds) async {
    if (gruppeIds.isEmpty) return const [];
    return List<Map<String, dynamic>>.from(await supabase
        .from('groups')
        .select('id, navn, farve')
        .inFilter('id', gruppeIds)
        .order('navn') as List);
  }

  static Future<void> gemLunarMakker(String groupId, String a, String b) async {
    await supabase.from('lunar_makkere').upsert({
      'group_id': groupId,
      'spiller_lav': a.compareTo(b) < 0 ? a : b,
      'spiller_hoej': a.compareTo(b) < 0 ? b : a,
      'oprettet_af': supabase.auth.currentUser?.id,
    });
  }

  static Future<void> sletLunarMakker(
      String groupId, String a, String b) async {
    await supabase
        .from('lunar_makkere')
        .delete()
        .eq('group_id', groupId)
        .eq('spiller_lav', a.compareTo(b) < 0 ? a : b)
        .eq('spiller_hoej', a.compareTo(b) < 0 ? b : a);
  }

  // ── Øvrige signaler til fordelingen ────────────────────────────────────

  /// Spillernes egne makkervalg: uid → [førstevalg, andetvalg].
  static Future<Map<String, List<String>>> hentFavoritter(
      List<String> uids) async {
    if (uids.isEmpty) return const {};
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('profiles')
        .select('id, makker_prio_1, makker_prio_2')
        .inFilter('id', uids) as List);
    return {
      for (final r in rows)
        r['id'] as String: [
          if (r['makker_prio_1'] != null) r['makker_prio_1'] as String,
          if (r['makker_prio_2'] != null) r['makker_prio_2'] as String,
        ]
    };
  }

  /// Hvor mange gange hvert par har spillet sammen før, på tværs af
  /// træninger. Læses fra par_overblik, som allerede regner det ud.
  static Future<Map<String, int>> hentHistorik() async {
    try {
      final rows = List<Map<String, dynamic>>.from(await supabase
          .from('par_overblik')
          .select('spiller_lav, spiller_hoej, runder_sammen') as List);
      return {
        for (final r in rows)
          parNoegle(r['spiller_lav'] as String, r['spiller_hoej'] as String):
              (r['runder_sammen'] as num?)?.toInt() ?? 0
      };
    } catch (_) {
      // Historik er et blødt signal. Kan den ikke hentes, fordeles der
      // uden den frem for at tavlen ikke kan åbne.
      return const {};
    }
  }

  /// uid → runder spillet i denne træning. Bænken fordeles efter det.
  static Future<Map<String, int>> hentRunderSpillet(String trainingId) async {
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('user_id, guest_id, bane, training_rounds!inner(training_id)')
        .eq('training_rounds.training_id', trainingId) as List);
    final ud = <String, int>{};
    for (final r in rows) {
      if (r['bane'] == null) continue; // sad over — tæller ikke
      final id = (r['user_id'] ?? r['guest_id']) as String?;
      if (id != null) ud[id] = (ud[id] ?? 0) + 1;
    }
    return ud;
  }

  /// Hvilke par der allerede har mødt hinanden i dag.
  static Future<Set<String>> hentModtFoer(String trainingId) async {
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('round_id, bane, par, user_id, guest_id, '
            'training_rounds!inner(training_id)')
        .eq('training_rounds.training_id', trainingId) as List);

    // Saml spillerne pr. (runde, bane, par) og dan derefter mødepar.
    final grupper = <String, List<String>>{};
    for (final r in rows) {
      if (r['bane'] == null) continue;
      final id = (r['user_id'] ?? r['guest_id']) as String?;
      if (id == null) continue;
      (grupper['${r['round_id']}-${r['bane']}-${r['par']}'] ??= []).add(id);
    }

    final perBane = <String, List<String>>{};
    for (final e in grupper.entries) {
      if (e.value.length != 2) continue;
      final dele = e.key.split('-');
      final bane = '${dele[0]}-${dele[1]}';
      (perBane[bane] ??= []).add(parNoegle(e.value[0], e.value[1]));
    }

    return {
      for (final par in perBane.values)
        if (par.length == 2)
          par[0].compareTo(par[1]) < 0
              ? '${par[0]}#${par[1]}'
              : '${par[1]}#${par[0]}'
    };
  }

  /// Par der allerede har spillet sammen i denne træning.
  static Future<Set<String>> hentSpilletSammen(String trainingId) async {
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('round_id, bane, par, user_id, training_rounds!inner(training_id)')
        .eq('training_rounds.training_id', trainingId) as List);

    final grupper = <String, List<String>>{};
    for (final s in rows) {
      final uid = s['user_id'] as String?;
      if (uid == null || s['bane'] == null) continue;
      (grupper['${s['round_id']}-${s['bane']}-${s['par']}'] ??= []).add(uid);
    }

    final ud = <String>{};
    for (final g in grupper.values) {
      for (var i = 0; i < g.length; i++) {
        for (var j = i + 1; j < g.length; j++) {
          ud.add(parNoegle(g[i], g[j]));
        }
      }
    }
    return ud;
  }

  /// Opstillingen i en bestemt runde.
  /// ALLE runder for en træning, med opstilling og version. Sorteret
  /// efter nummer, så rundevælgeren kan tegne dem i rækkefølge.
  static Future<List<TavleRunde>> hentAlleRunder(
      String trainingId, List<TavleSpiller> spillere) async {
    final runder = List<Map<String, dynamic>>.from(await supabase
        .from('training_rounds')
        .select('id, nr, version, slutter_at, tilstand')
        .eq('training_id', trainingId)
        .order('nr', ascending: true) as List);
    if (runder.isEmpty) return const [];

    final slots = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('round_id, bane, par, user_id, guest_id, laast, side')
        .inFilter('round_id', [for (final r in runder) r['id'] as String])
        as List);

    final kendte = {for (final s in spillere) s.id: s};
    return [
      for (final r in runder)
        TavleRunde(
          id: r['id'] as String,
          nr: (r['nr'] as num).toInt(),
          version: (r['version'] as num?)?.toInt() ?? 1,
          tilstand: r['tilstand'] as String? ?? 'blandet',
          slutterAt: r['slutter_at'] == null
              ? null
              : DateTime.parse(r['slutter_at'] as String).toLocal(),
          // ryddet(): gamle runder kan indeholde et par med én spiller,
          // fra før reglen om hele par fandtes.
          opstilling: Opstilling.fraRaekker(
                  slots.where((s) => s['round_id'] == r['id']).toList(),
                  kendte)
              .ryddet(),
        )
    ];
  }

  /// Opretter flere runder på én gang og skriver deres opstillinger.
  ///
  /// Rækkefølgen betyder noget: runderne nummereres fortløbende fra
  /// [foersteNr], så "spillet sammen i dag" og bænk-rotationen holder.
  static Future<List<TavleRunde>> opretFlereRunder({
    required String trainingId,
    required int foersteNr,
    required List<Opstilling> opstillinger,
    List<String> tilstande = const [],
    bool startFoerste = true,
  }) async {
    if (opstillinger.isEmpty) return const [];

    String tilstandFor(int i) =>
        i < tilstande.length ? tilstande[i] : 'blandet';

    final raekker = [
      for (final (i, _) in opstillinger.indexed)
        {
          'training_id': trainingId,
          'nr': foersteNr + i,
          'tilstand': tilstandFor(i),
          // Kun den FØRSTE får et starttidspunkt, og kun når runderne
          // afvikles nu. Lægges planen på forhånd, er ingen af dem
          // startet — uret sættes når træneren skifter til dem.
          if (i == 0 && startFoerste)
            'startet_at': DateTime.now().toUtc().toIso8601String(),
        }
    ];
    final nye = List<Map<String, dynamic>>.from(await supabase
        .from('training_rounds')
        .insert(raekker)
        .select('id, nr, version') as List)
      ..sort((a, b) => (a['nr'] as num).compareTo(b['nr'] as num));

    final ud = <TavleRunde>[];
    for (final (i, r) in nye.indexed) {
      final id = r['id'] as String;
      await skrivOpstilling(id, opstillinger[i]);
      ud.add(TavleRunde(
        id: id,
        nr: (r['nr'] as num).toInt(),
        opstilling: opstillinger[i],
        tilstand: tilstandFor(i),
        // skrivOpstilling tæller versionen op fra 1 til 2.
        version: 2,
      ));
    }
    return ud;
  }

  /// Fjerner en runde der ikke er sat i gang.
  ///
  /// Bruges når træneren skruer antallet af runder NED i planen. Filteret
  /// på `startet_at` er med vilje i forespørgslen og ikke kun i skærmen:
  /// en runde der er spillet er historik, og den skal ikke kunne
  /// forsvinde fordi nogen trykkede på minus. Spillede runder tæller med
  /// i par-overblikket.
  ///
  /// @returns Om der faktisk blev fjernet en runde.
  static Future<bool> sletUstartetRunde(String roundId) async {
    final fjernet = List<Map<String, dynamic>>.from(await supabase
        .from('training_rounds')
        .delete()
        .eq('id', roundId)
        .isFilter('startet_at', null)
        .select('id') as List);
    return fjernet.isNotEmpty;
  }

  /// Skriver en hel plan om UDEN at slette runder.
  ///
  /// "Nyt forslag" lægger opstillingerne om, men rækkerne bliver de
  /// samme: slettede man runderne og lavede dem forfra, ville
  /// par-overblikket miste det der er spillet. Hver runde skrives med sin
  /// egen version, så en samtidig rettelse ikke overskrives ubemærket.
  static Future<List<TavleRunde>> skrivPlan(
      List<TavleRunde> runder, List<Opstilling> nye) async {
    final ud = <TavleRunde>[];
    for (final (i, r) in runder.indexed) {
      if (i >= nye.length) {
        ud.add(r);
        continue;
      }
      final v = await skrivOpstilling(r.id, nye[i], version: r.version);
      ud.add(r.medOpstilling(nye[i], version: v));
    }
    return ud;
  }

  /// Blandet eller holdvis for ÉN runde. De andre runder røres ikke.
  static Future<void> saetRundeTilstand(String roundId, String tilstand) async {
    await supabase
        .from('training_rounds')
        .update({'tilstand': tilstand}).eq('id', roundId);
  }

  /// Sender planen til holdet: markerer den som sendt og giver de
  /// tilmeldte besked.
  ///
  /// Begge dele sker i RPC'en `send_plan`, så de ikke kan komme fra
  /// hinanden. Findes den ikke endnu, markeres planen alligevel som
  /// sendt — det kan klienten selv, RLS tillader det for den der styrer
  /// træningen — og der returneres -1. Så kan skærmen sige at beskeden
  /// ikke blev sendt, frem for at kalde en halv handling for en succes.
  ///
  /// @returns Antal der fik besked, eller -1 hvis beskeden ikke kunne
  /// sendes.
  static Future<int> sendPlan(String trainingId) async {
    try {
      final n = await supabase.rpc('send_plan', params: {
        'p_training_id': trainingId,
      });
      return (n as num?)?.toInt() ?? 0;
    } on PostgrestException catch (e) {
      // 42883 = funktionen findes ikke. PGRST202 = PostgREST kender den
      // ikke i sit skema-cache; samme situation set fra forsiden.
      if (e.code != '42883' && e.code != 'PGRST202') rethrow;
      await supabase.from('training_boards').upsert({
        'training_id': trainingId,
        'plan_sendt_at': DateTime.now().toUtc().toIso8601String(),
        'oprettet_af': supabase.auth.currentUser?.id,
      });
      return -1;
    }
  }

  /// Tager markeringen af igen, så planen bliver en kladde.
  static Future<void> fortrydSendt(String trainingId) async {
    await supabase
        .from('training_boards')
        .update({'plan_sendt_at': null}).eq('training_id', trainingId);
  }

  /// Peger tavlen på den runde der afvikles nu. Det er DEN spillerne ser.
  static Future<void> saetAktivRunde(String trainingId, int nr) async {
    await supabase
        .from('training_boards')
        .update({'aktiv_runde': nr}).eq('training_id', trainingId);
  }

  /// Sætter uret på en runde når træneren skifter til den.
  static Future<DateTime?> startRunde(String roundId, int? minutter) async {
    final slut = minutter == null
        ? null
        : DateTime.now().add(Duration(minutes: minutter));
    await supabase.from('training_rounds').update({
      'startet_at': DateTime.now().toUtc().toIso8601String(),
      'slutter_at': slut?.toUtc().toIso8601String(),
    }).eq('id', roundId);
    return slut;
  }

  static Future<Opstilling> hentRunde(
      String roundId, List<TavleSpiller> spillere) async {
    final rows = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('bane, par, user_id, guest_id, laast, side')
        .eq('round_id', roundId)
        .order('bane', ascending: true) as List);
    return Opstilling.fraRaekker(rows, {for (final s in spillere) s.id: s})
        .ryddet();
  }

  // ── Spillerens egen visning ────────────────────────────────────────────

  /// Alle runder, set fra [uid]'s stol — nyeste først.
  ///
  /// Læseadgangen findes allerede: RLS på runder og pladser tillader alle
  /// indloggede at se dem. Spilleren skal bare have det vist uden at
  /// skulle åbne trænerens tavle.
  static Future<List<SpillerRunde>> hentSpillerRunder(
    Map<String, dynamic> training,
    String uid,
  ) async {
    final tid = training['id'] as String;
    final runder = List<Map<String, dynamic>>.from(await supabase
        .from('training_rounds')
        .select('id, nr, slutter_at')
        .eq('training_id', tid)
        .order('nr', ascending: false) as List);
    if (runder.isEmpty) return const [];

    // Hvilken runde afvikles lige nu? Træneren kan have forberedt flere
    // på forhånd, og så er den HØJESTE ikke den aktuelle — spilleren
    // ville få runde 3 at se mens holdet stod i runde 1.
    final tavle = await supabase
        .from('training_boards')
        .select('aktiv_runde')
        .eq('training_id', tid)
        .maybeSingle();
    final aktiv = (tavle?['aktiv_runde'] as num?)?.toInt();
    if (aktiv != null) {
      // Den aktive først, resten under som historik.
      runder.sort((a, b) {
        final na = (a['nr'] as num).toInt(), nb = (b['nr'] as num).toInt();
        if (na == aktiv) return -1;
        if (nb == aktiv) return 1;
        return nb.compareTo(na);
      });
      // Runder der endnu ikke er nået, skal ikke afsløres på forhånd.
      runder.removeWhere((r) => (r['nr'] as num).toInt() > aktiv);
      if (runder.isEmpty) return const [];
    }

    final slots = List<Map<String, dynamic>>.from(await supabase
        .from('training_round_slots')
        .select('round_id, bane, par, user_id, guest_id')
        .inFilter('round_id', [for (final r in runder) r['id'] as String])
        as List);

    final navne = {
      for (final s in (await hentDeltagere(training)).spillere) s.id: s
    };

    final ud = <SpillerRunde>[];
    for (final r in runder) {
      final rid = r['id'] as String;
      final mine = slots.where((s) => s['round_id'] == rid).toList();
      final min = mine.firstWhere((s) => s['user_id'] == uid,
          orElse: () => const <String, dynamic>{});

      // Ikke med i runden overhovedet — hverken på bane eller bænk.
      if (min.isEmpty) continue;

      final bane = (min['bane'] as num?)?.toInt();
      final par = (min['par'] as num?)?.toInt();
      final nr = (r['nr'] as num).toInt();
      final slut = r['slutter_at'] == null
          ? null
          : DateTime.parse(r['slutter_at'] as String).toLocal();

      if (bane == null) {
        ud.add(SpillerRunde(nr: nr, slutterAt: slut));
        continue;
      }

      TavleSpiller? navnFor(Map<String, dynamic> s) =>
          navne[(s['user_id'] ?? s['guest_id']) as String? ?? ''];

      final paaBanen = mine.where((s) => s['bane'] == bane);
      final makker = paaBanen
          .where((s) => s['par'] == par && s['user_id'] != uid)
          .map(navnFor)
          .firstWhere((x) => x != null, orElse: () => null);

      // Ingen makker = intet gyldigt par. Runder fra før reglen om hele
      // par kunne have én mand alene på en bane; spilleren skal se det
      // samme som træneren gør — at de venter — frem for en bane de ikke
      // kan spille på.
      if (makker == null) {
        ud.add(SpillerRunde(nr: nr, slutterAt: slut));
        continue;
      }

      ud.add(SpillerRunde(
        nr: nr,
        bane: bane,
        slutterAt: slut,
        makker: makker,
        modstandere: [
          for (final s in paaBanen.where((s) => s['par'] != par))
            if (navnFor(s) != null) navnFor(s)!
        ],
      ));
    }
    return ud;
  }

  /// Er der en tavle i gang for træningen? Bruges af genvejen i Oversigt.
  static Future<Map<String, int>> hentAktiveTavler(
      List<String> trainingIds) async {
    if (trainingIds.isEmpty) return const {};
    try {
      final rows = List<Map<String, dynamic>>.from(await supabase
          .from('training_rounds')
          .select('training_id, nr')
          .inFilter('training_id', trainingIds) as List);
      final hoejeste = <String, int>{};
      for (final r in rows) {
        final t = r['training_id'] as String;
        final nr = (r['nr'] as num).toInt();
        if (nr > (hoejeste[t] ?? 0)) hoejeste[t] = nr;
      }

      // Den aktive runde går forud for den højeste: er tre runder
      // forberedt men kun den første i gang, skal genvejen sige "Runde 1".
      final tavler = List<Map<String, dynamic>>.from(await supabase
          .from('training_boards')
          .select('training_id, aktiv_runde')
          .inFilter('training_id', trainingIds) as List);
      for (final t in tavler) {
        final nr = (t['aktiv_runde'] as num?)?.toInt();
        if (nr != null) hoejeste[t['training_id'] as String] = nr;
      }
      return hoejeste;
    } catch (_) {
      return const {};
    }
  }

  // ── Skrivning ──────────────────────────────────────────────────────────

  static Future<void> gemOpsaetning(
      String trainingId, TavleOpsaetning o) async {
    await supabase.from('training_boards').upsert({
      'training_id': trainingId,
      // `tilstand` skrives IKKE. Den er den gamle mixet/opdelt-kolonne,
      // og tre tavler i basen står på 'opdelt'. Skrev vi standarden
      // ('mixet') med, ville de blive overskrevet første gang en træner
      // rørte en indstilling — og det er en ændring ingen har bedt om.
      // Tilstanden ligger nu på runden.
      'afvikling': o.afvikling,
      'minutter': o.minutter,
      'baner': o.baner,
      'makkere': o.makkere,
      'aktiv_runde': o.aktivRunde,
      'oprettet_af': supabase.auth.currentUser?.id,
    });
  }

  /// Opretter en runde og skriver opstillingen. Returnerer runde-id'et.
  static Future<String> opretRunde({
    required String trainingId,
    required int nr,
    required Opstilling opstilling,
    DateTime? slutterAt,
  }) async {
    final runde = await supabase.from('training_rounds').insert({
      'training_id': trainingId,
      'nr': nr,
      'startet_at': DateTime.now().toUtc().toIso8601String(),
      'slutter_at': slutterAt?.toUtc().toIso8601String(),
    }).select('id').single();

    final rid = runde['id'] as String;
    await skrivOpstilling(rid, opstilling);
    return rid;
  }

  /// Skriver en runde om. Det eneste sted slots ændres.
  ///
  /// Slet-og-indsæt frem for at flytte enkeltrækker: en ombytning rører to
  /// rækker der begge har unikke nøgler på (round_id, user_id), og en
  /// delvis opdatering ville bryde dem undervejs. Fase 2 lægger det ind i
  /// én transaktion med versionstjek, så to trænere ikke kan overskrive
  /// hinanden ubemærket.
  /// @returns Den nye version af runden.
  static Future<int> skrivOpstilling(
    String roundId,
    Opstilling opstilling, {
    int? version,
  }) async {
    final raekker = opstilling
        .tilRaekker(roundId)
        .map((r) => {
              'bane': r['bane'],
              'par': r['par'],
              'laast': r['laast'],
              'user_id': r['user_id'],
              'guest_id': r['guest_id'],
              // Uden denne linje ville siden se rigtig ud på skærmen og
              // komme tilbage uden efter en genindlæsning: gem_runde
              // indsætter en fast kolonneliste fra jsonb'et.
              'side': r['side'],
            })
        .toList();
    final ny = await supabase.rpc('gem_runde', params: {
      'p_round_id': roundId,
      'p_slots': raekker,
      'p_version': version,
    });
    return (ny as num?)?.toInt() ?? 1;
  }

  /// Slår en stjernemarkering til eller fra. Returnerer den nye tilstand.
  static Future<bool> saetKemi(String a, String b, bool paa) async {
    final lav = a.compareTo(b) < 0 ? a : b;
    final hoej = a.compareTo(b) < 0 ? b : a;
    if (paa) {
      await supabase.from('par_kemi').upsert({
        'spiller_lav': lav,
        'spiller_hoej': hoej,
        'markeret_af': supabase.auth.currentUser?.id,
      });
    } else {
      await supabase
          .from('par_kemi')
          .delete()
          .eq('spiller_lav', lav)
          .eq('spiller_hoej', hoej);
    }
    CacheService.glem(_kemiNoegle);
    return paa;
  }
}
