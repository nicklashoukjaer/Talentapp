// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Fordelingen
//
// Hvert muligt par får en karakter, og de bedste par vælges først. Så kan
// flere hensyn veje mod hinanden i stedet for at det første hensyn afgør
// alt. Vægtene står samlet i [Vaegte] og kan justeres uden at røre
// logikken.
//
// To ting er IKKE vægte, men krav:
//
//   • Hvert par består af én venstre- og én højrespiller. De fleste kan
//     kun det ene, så et par af to venstrespillere er ikke et dårligt
//     par — det er en kamp der ikke kan spilles. Det var før en vægt på
//     +25/−20, og den kunne tabe til en stjernemarkering på 40.
//
//   • Lunar-makkere er et ØNSKE, ikke en binding. Spilleren har to-tre af
//     dem, og pointen er at skifte mellem dem — derfor en vægt. Det er
//     forskellen fra de gamle faste par, som var bindende og derfor
//     kunne gøre en runde uløselig.
//
// Går sidekravet ikke op — møder der fem venstrespillere og tre højre —
// dannes parrene alligevel, og den der står forkert markeres gult på
// tavlen. Et hold der ikke kan stille op er værre end et hold med en
// advarsel på.
// ─────────────────────────────────────────────────────────────────────────────

/// Vægtene i fordelingen. Ét sted, så de kan skrues på uden at lede.
class Vaegte {
  /// Træneren har stjernemarkeret parret.
  static const kemi = 40;

  /// Spilleren har selv valgt den anden som første eller anden makker.
  static const favorit1 = 30;
  static const favorit2 = 20;

  /// Begge har valgt hinanden. Lægges oven i den bedste af de to
  /// ovenstående — ikke oven i begge, ellers ville et gensidigt
  /// førstevalg alene veje tungere end alt andet tilsammen.
  static const gensidig = 15;

  /// Makkeren er ikke en af spillerens Lunar-makkere. Tæller kun i
  /// Lunar-tilstand. Middel: det skal flytte valget, men ikke gøre en
  /// runde umulig, for så ville tre makkere pr. spiller ikke kunne
  /// fordeles over fire runder.
  static const lunarUdenfor = -35;

  /// En Lunar-makker man ikke har brugt i dag. Et lille skub, så runderne
  /// kommer rundt om alle makkerne frem for at bruge den samme hver gang.
  static const lunarUbrugt = 10;

  /// Har allerede spillet sammen i DAG. Vejer tungere end stjernen, så et
  /// stjernepar ikke får hinanden to runder i træk.
  static const sammenIDag = -60;

  /// Har spillet sammen før, pr. gang — med et loft, så en gammel makker
  /// ikke bliver umulig for evigt.
  static const sammenFoer = -5;
  static const sammenFoerLoft = -25;
}

/// Hvorfor en plan ikke kunne dannes.
enum PlanFejl {
  /// Antallet går ikke op i fire. Så ville nogen sidde over, og til
  /// træning spiller alle.
  ikkeHeleBaner,
}

/// Svaret fra [planlaeg]: enten runderne, eller grunden til at der ikke
/// kom nogen.
class PlanSvar {
  final List<Opstilling> runder;
  final PlanFejl? fejl;

  /// Hvor mange der mangler for at fylde næste bane. 0 når alt er fint.
  final int mangler;

  /// Hvor mange der er tilmeldt. Med i svaret, så beskeden kan skrives
  /// uden at skærmen skal tælle efter.
  final int tilmeldte;

  const PlanSvar.ok(this.runder)
      : fejl = null,
        mangler = 0,
        tilmeldte = 0;

  const PlanSvar.manglerSpillere(this.tilmeldte, this.mangler)
      : runder = const [],
        fejl = PlanFejl.ikkeHeleBaner;

  bool get ok => fejl == null;

  /// Beskeden træneren skal læse. Nævner tallet, for "går ikke op" siger
  /// ikke hvad man skal gøre ved det.
  String get besked {
    if (ok) return '';
    final baner = tilmeldte ~/ 4 + 1;
    return '$tilmeldte tilmeldte – der mangler $mangler '
        '${mangler == 1 ? 'spiller' : 'spillere'} for at fylde bane $baner';
  }
}

/// Alt fordelingen skal vide. Samlet i ét objekt, så funktionen kan prøves
/// af uden en database og uden en skærm.
class FordelingsInput {
  final List<TavleSpiller> spillere;

  /// Antal baner der er til rådighed.
  final int baner;

  /// `blandet` (holdene på tværs) eller `holdvis` (hvert hold for sig).
  /// `mixet`/`opdelt` forstås stadig — det er de gamle ord, og de står i
  /// databasen på tavler fra før.
  final String tilstand;
  final Map<String, String> holdAf;

  /// `lunar` = makkeren vælges blandt spillerens Lunar-makkere.
  /// `frit` = alle kan spille med alle.
  final String makkere;

  /// uid → spillerens Lunar-makkere. Gensidigt, så begge retninger står
  /// i kortet.
  final Map<String, Set<String>> lunarMakkere;

  /// Dem der er med som afløser. De må stå på begge holds baner uden at
  /// det tæller som en fejl.
  final Set<String> afloesere;

  /// Stjernemarkerede par.
  final Set<String> kemi;

  /// uid → [førstevalg, andetvalg]. Tomme pladser udelades.
  final Map<String, List<String>> favoritter;

  /// Par der allerede har spillet sammen i dag.
  final Set<String> sammenIDag;

  /// Par → antal gange de har spillet sammen tidligere.
  final Map<String, int> historik;

  /// uid → runder spillet i denne træning. Styrer hvem der sidder over,
  /// hvis der undtagelsesvis er en bænk.
  final Map<String, int> runderSpillet;

  /// Par der skal blive stående præcis hvor de er.
  final List<TavlePar> laaste;

  /// Modstanderpar man allerede har mødt i dag, som "parnøgle vs parnøgle".
  final Set<String> modtFoer;

  /// Terningen. Samme tal giver samme forslag; et nyt tal giver et nyt.
  /// Det er det "Nyt forslag" bygger på — uden den kunne knappen ramme
  /// det samme igen og igen.
  final int seed;

  const FordelingsInput({
    required this.spillere,
    this.baner = 2,
    this.tilstand = 'blandet',
    this.holdAf = const {},
    this.makkere = 'lunar',
    this.lunarMakkere = const {},
    this.afloesere = const {},
    this.kemi = const {},
    this.favoritter = const {},
    this.sammenIDag = const {},
    this.historik = const {},
    this.runderSpillet = const {},
    this.laaste = const [],
    this.modtFoer = const {},
    this.seed = 0,
  });

  /// Hvert hold på sin egen bane?
  bool get erHoldvis => tilstand == 'holdvis' || tilstand == 'opdelt';

  /// Skal makkeren findes blandt Lunar-makkerne?
  bool get erLunar => makkere == 'lunar';

  FordelingsInput kopiMed({
    Set<String>? sammenIDag,
    Map<String, int>? runderSpillet,
    Set<String>? modtFoer,
    String? tilstand,
    int? baner,
    int? seed,
  }) =>
      FordelingsInput(
        spillere: spillere,
        baner: baner ?? this.baner,
        tilstand: tilstand ?? this.tilstand,
        holdAf: holdAf,
        makkere: makkere,
        lunarMakkere: lunarMakkere,
        afloesere: afloesere,
        kemi: kemi,
        favoritter: favoritter,
        sammenIDag: sammenIDag ?? this.sammenIDag,
        historik: historik,
        runderSpillet: runderSpillet ?? this.runderSpillet,
        laaste: laaste,
        modtFoer: modtFoer ?? this.modtFoer,
        seed: seed ?? this.seed,
      );
}

/// Lægger hele træningens plan: én runde pr. tilstand i [tilstande].
///
/// Til træning spiller ALLE. Går antallet ikke op i fire, kommer der
/// derfor ingen plan — kun beskeden om hvor mange der mangler. Antallet
/// af baner udregnes; det vælges ikke.
PlanSvar planlaeg(FordelingsInput start, List<String> tilstande) {
  final n = start.spillere.length;
  if (n < 4 || n % 4 != 0) {
    return PlanSvar.manglerSpillere(n, n < 4 ? 4 - n : 4 - (n % 4));
  }
  if (tilstande.isEmpty) return const PlanSvar.ok([]);

  return PlanSvar.ok(fordelFlere(
      start.kopiMed(baner: n ~/ 4), tilstande.length,
      tilstande: tilstande));
}

/// Danner runder i træk.
///
/// Pointen med at gøre det samlet frem for én ad gangen: hver runde skal
/// kende de foregående. Har to spillet sammen i runde 1, rammer straffen
/// på −60 dem i runde 2, og den der sad over kommer ind først. Genererede
/// man runderne enkeltvis på forhånd, ville de alle sammen tage
/// udgangspunkt i en tom dag og kunne finde på det samme hver gang.
///
/// Låste par følger med i ALLE runderne — en lås er netop en besked om at
/// de to skal blive stående.
List<Opstilling> fordelFlere(FordelingsInput start, int antal,
    {List<String>? tilstande}) {
  final ud = <Opstilling>[];
  final sammen = {...start.sammenIDag};
  final modt = {...start.modtFoer};
  final spillet = {...start.runderSpillet};

  for (var i = 0; i < antal; i++) {
    final op = fordel(start.kopiMed(
      sammenIDag: sammen,
      runderSpillet: spillet,
      modtFoer: modt,
      tilstand:
          tilstande != null && i < tilstande.length ? tilstande[i] : null,
      // Ellers ville runde 2 blande kortene præcis som runde 1 og nå frem
      // til det samme, når alt andet var ens.
      seed: start.seed + i,
    ));
    ud.add(op);

    for (final p in op.parrene) {
      final n = p.noegle;
      if (n != null) sammen.add(n);
    }
    for (final b in op.baner) {
      final n1 = b.par1.noegle, n2 = b.par2.noegle;
      if (n1 != null && n2 != null) {
        modt.add(n1.compareTo(n2) < 0 ? '$n1#$n2' : '$n2#$n1');
      }
      for (final sp in b.alle) {
        spillet[sp.id] = (spillet[sp.id] ?? 0) + 1;
      }
    }
  }
  return ud;
}

/// Resultatet: banerne og dem der sidder over.
Opstilling fordel(FordelingsInput ind) {
  final laasteIds = {
    for (final p in ind.laaste)
      for (final s in p.spillere) s.id
  };
  final terning = Random(ind.seed);

  // ── 1. Hvem spiller, og hvem sidder over ──────────────────────────────
  //
  // Der er plads til fire pr. bane. Er der flere tilmeldte, prioriteres de
  // der har spillet færrest runder — så siddetiden fordeler sig af sig
  // selv over en træning.
  //
  // Der rundes NED til hele baner. Elleve spillere på tre baner bliver
  // altså otte på banen og tre på bænken — ikke fem par hvor det ene står
  // med én mand. Tre personer kan ikke spille en padelkamp.
  //
  // Til træning kommer det normalt ikke hertil: planlaeg() har allerede
  // afvist et antal der ikke går op. Men tavlen kan åbnes på en gammel
  // runde, og så skal den kunne tegne hvad der står.
  final plads = ind.baner * 4;
  final heleBaner = (ind.spillere.length ~/ 4) * 4;
  final paaBane = plads < heleBaner ? plads : heleBaner;

  final kandidater =
      ind.spillere.where((s) => !laasteIds.contains(s.id)).toList()
        ..shuffle(terning)
        ..sort((a, b) => (ind.runderSpillet[a.id] ?? 0)
            .compareTo(ind.runderSpillet[b.id] ?? 0));

  var tilbage = paaBane - laasteIds.length;
  if (tilbage < 0) tilbage = 0;
  final spiller = kandidater.take(tilbage).toList();
  final baenk = kandidater.skip(spiller.length).toList();

  // ── 2. Dan parrene ────────────────────────────────────────────────────
  final par = <TavlePar>[...ind.laaste];
  final laasteSaet = {
    for (final p in ind.laaste)
      if (p.erHelt) p.noegle!
  };

  for (final pulje in _puljer(spiller, ind)) {
    final (dannet, tilOvers) = _parDan(pulje, ind);
    par.addAll(dannet);
    // En pulje med ulige antal efterlader én uden makker. Den sidste går
    // på bænken frem for at stå alene på en bane.
    baenk.addAll(tilOvers);
  }

  // Et ULIGE antal par ville give en bane med kun ét par, og to spillere
  // kan ikke spille en kamp alene. Så ryger det mindst presserende par på
  // bænken — det hvis spillere har været på banen flest gange.
  while (par.length.isOdd || par.length > ind.baner * 2) {
    final idx = _mindstPresserende(par, ind, laasteSaet);
    if (idx < 0) break; // alt er låst; så står det som det er
    baenk.addAll(par.removeAt(idx).spillere);
  }

  // ── 3. Fordel parrene på baner ────────────────────────────────────────
  return Opstilling(baner: _paaBaner(par, ind), baenk: baenk);
}

/// Hvilket par kan bedst undværes? Det hvis spillere har spillet flest
/// runder. Låste par røres ikke — træneren har sagt at de skal stå.
/// Returnerer -1 hvis der ikke er noget at fjerne.
int _mindstPresserende(
    List<TavlePar> par, FordelingsInput ind, Set<String> laaste) {
  var bedst = -1, flest = -1;
  for (var i = 0; i < par.length; i++) {
    final p = par[i];
    if (p.erHelt && laaste.contains(p.noegle)) continue;
    final spillet = p.spillere
        .fold<int>(0, (sum, s) => sum + (ind.runderSpillet[s.id] ?? 0));
    if (spillet > flest) {
      flest = spillet;
      bedst = i;
    }
  }
  return bedst;
}

/// Puljerne der dannes par indenfor.
///
/// Blandet = én pulje. Holdvis = én pr. hold, fyldt op med afløsere —
/// mangler et hold spillere, er det ikke en fejl, det er derfor afløsere
/// findes.
///
/// Et hold hvis antal ikke går op i fire afgiver sine overskydende
/// spillere til en fælles pulje, så de spiller med et andet holds
/// overskydende i stedet for at sidde over. Derfor er summen af resterne
/// altid delelig med fire, når det samlede antal er.
List<List<TavleSpiller>> _puljer(
    List<TavleSpiller> spillere, FordelingsInput ind) {
  if (!ind.erHoldvis) return [spillere];

  final efterHold = <String, List<TavleSpiller>>{};
  final uden = <TavleSpiller>[];
  for (final s in spillere) {
    final hold = ind.holdAf[s.id];
    // Afløsere og dem uden hold hører ikke til en bestemt bane. De
    // fordeles hvor der er brug for dem.
    if (hold == null || ind.afloesere.contains(s.id) || s.erGaest) {
      uden.add(s);
    } else {
      (efterHold[hold] ??= []).add(s);
    }
  }
  if (efterHold.isEmpty) return [spillere];

  // Holdene med størst behov fyldes først. `(4 - n % 4) % 4` er netop hvad
  // der mangler for at nå en hel bane — 0 når det går op.
  final navne = efterHold.keys.toList()
    ..sort((a, b) {
      final ba = (4 - efterHold[a]!.length % 4) % 4;
      final bb = (4 - efterHold[b]!.length % 4) % 4;
      return bb.compareTo(ba);
    });

  for (final hold in navne) {
    var behov = (4 - efterHold[hold]!.length % 4) % 4;
    while (behov > 0 && uden.isNotEmpty) {
      efterHold[hold]!.add(uden.removeAt(0));
      behov--;
    }
  }
  // Afløsere i overskud sættes hos det mindste hold, så de kommer til at
  // spille frem for at vente.
  while (uden.isNotEmpty) {
    final mindst = navne.reduce(
        (a, b) => efterHold[a]!.length <= efterHold[b]!.length ? a : b);
    efterHold[mindst]!.add(uden.removeAt(0));
  }

  // Resterne samles. En enkelt spiller til overs på hvert af fire hold kan
  // tilsammen fylde en bane.
  final puljer = <List<TavleSpiller>>[];
  final rest = <TavleSpiller>[];
  for (final hold in navne) {
    final liste = efterHold[hold]!;
    final hele = (liste.length ~/ 4) * 4;
    puljer.add(liste.take(hele).toList());
    rest.addAll(liste.skip(hele));
  }
  if (rest.isNotEmpty) puljer.add(rest);
  return puljer.where((p) => p.isNotEmpty).toList();
}

/// Karakteren for at sætte [a] og [b] sammen. Højere er bedre.
///
/// Siden indgår IKKE — den er et krav og håndteres af [_sideGaarAn]. Lagde
/// man den ind som point her, kunne en stjernemarkering købe sig til et
/// par af to venstrespillere.
int parPoint(TavleSpiller a, TavleSpiller b, FordelingsInput ind) {
  final n = parNoegle(a.id, b.id);
  var p = 0;

  if (ind.kemi.contains(n)) p += Vaegte.kemi;

  // Favoritter: den bedste af de to retninger tæller, og et gensidigt valg
  // lægger et tillæg oveni.
  int favor(TavleSpiller x, TavleSpiller y) {
    final v = ind.favoritter[x.id] ?? const [];
    if (v.isNotEmpty && v[0] == y.id) return Vaegte.favorit1;
    if (v.length > 1 && v[1] == y.id) return Vaegte.favorit2;
    return 0;
  }

  final fa = favor(a, b), fb = favor(b, a);
  p += fa > fb ? fa : fb;
  if (fa > 0 && fb > 0) p += Vaegte.gensidig;

  // Lunar-makkere. Kun i Lunar-tilstand; i "frit" er det hele pointen at
  // prøve nye sammensætninger, og så skal det ikke straffes.
  if (ind.erLunar) {
    final mine = ind.lunarMakkere[a.id] ?? const <String>{};
    final dine = ind.lunarMakkere[b.id] ?? const <String>{};
    final erMakker = mine.contains(b.id) || dine.contains(a.id);
    if (!erMakker) {
      // Har ingen af dem registreret en makker, er det ikke deres skyld.
      if (mine.isNotEmpty || dine.isNotEmpty) p += Vaegte.lunarUdenfor;
    } else if (!ind.sammenIDag.contains(n)) {
      p += Vaegte.lunarUbrugt;
    }
  }

  if (ind.sammenIDag.contains(n)) p += Vaegte.sammenIDag;

  final foer = (ind.historik[n] ?? 0) * Vaegte.sammenFoer;
  p += foer < Vaegte.sammenFoerLoft ? Vaegte.sammenFoerLoft : foer;

  return p;
}

/// Kan de to stå i et par? Én skal kunne venstre, én højre.
///
/// `begge` og ukendt passer altid — de har ikke bedt om noget bestemt.
bool _sideGaarAn(TavleSpiller a, TavleSpiller b) {
  const faste = {'venstre', 'hoejre'};
  if (!faste.contains(a.side) || !faste.contains(b.side)) return true;
  return a.side != b.side;
}

/// Kan de tilbageværende stadig parres, så alle står i en gyldig side?
///
/// Med v venstrespillere, h højre og b fleksible skal de fleksible kunne
/// dække forskellen: `|v − h| ≤ b`. Ellers er der et par for meget af den
/// ene slags, uanset hvordan man vender dem.
///
/// Tjekket er det der gør grådigheden forsvarlig: et godt par må ikke
/// vælges, hvis det efterlader resten uløselig.
bool _sideMuligt(Iterable<TavleSpiller> rest) {
  var v = 0, h = 0, b = 0;
  for (final s in rest) {
    switch (s.side) {
      case 'venstre':
        v++;
      case 'hoejre':
        h++;
      default:
        b++;
    }
  }
  if ((v + h + b).isOdd) return false;
  return (v - h).abs() <= b;
}

/// Sætter de to i hver sin side ud fra hvad de helst vil.
TavlePar _medSider(TavleSpiller a, TavleSpiller b, {bool laast = false}) =>
    (a.side == 'hoejre' || b.side == 'venstre')
        ? TavlePar.sider(b, a, laast: laast)
        : TavlePar.sider(a, b, laast: laast);

/// Danner par i én pulje: bedste karakter først, derefter et forsøg på at
/// bytte sig til en bedre samlet sum.
///
/// @returns (de dannede par, dem der blev til overs uden makker)
(List<TavlePar>, List<TavleSpiller>) _parDan(
  List<TavleSpiller> pulje,
  FordelingsInput ind,
) {
  final rest = [...pulje];

  // Alle mulige par, bedste først. Kun dem hvor siderne går op — et par af
  // to venstrespillere er ikke en mulighed man vejer, det er en kamp der
  // ikke kan spilles.
  final muligheder = <({int point, TavleSpiller a, TavleSpiller b})>[];
  for (var i = 0; i < rest.length; i++) {
    for (var j = i + 1; j < rest.length; j++) {
      if (!_sideGaarAn(rest[i], rest[j])) continue;
      muligheder.add(
          (point: parPoint(rest[i], rest[j], ind), a: rest[i], b: rest[j]));
    }
  }
  muligheder.sort((x, y) => y.point.compareTo(x.point));

  final brugt = <String>{};
  final dannet = <TavlePar>[];
  for (final m in muligheder) {
    if (brugt.contains(m.a.id) || brugt.contains(m.b.id)) continue;
    // Efterlader dette par resten uløselig? Så lad det ligge, hvor godt
    // det end er.
    final tilbage = rest.where(
        (s) => !brugt.contains(s.id) && s.id != m.a.id && s.id != m.b.id);
    if (!_sideMuligt(tilbage)) continue;
    brugt
      ..add(m.a.id)
      ..add(m.b.id);
    dannet.add(_medSider(m.a, m.b));
  }

  // Grådigt er ikke altid bedst: to middelgode par kan slå ét glimrende og
  // ét dårligt. Prøv at bytte makkere to og to så længe det hæver summen.
  // Få spillere, få runder — det koster ingenting.
  _forbedr(dannet, ind);

  final alene = rest.where((s) => !brugt.contains(s.id)).toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  // Kunne siderne slet ikke gå op — fem venstrespillere og tre højre —
  // står der stadig nogen tilbage. De parres nu UDEN sidekravet, så de
  // kommer på banen. Den der står forkert får en gul markering på tavlen;
  // det er bedre end en runde der ikke kan afvikles.
  while (alene.length >= 2) {
    final a = alene.removeAt(0);
    var bedstIdx = 0, bedstPoint = -1 << 30;
    for (var i = 0; i < alene.length; i++) {
      final p = parPoint(a, alene[i], ind);
      if (p > bedstPoint) {
        bedstPoint = p;
        bedstIdx = i;
      }
    }
    dannet.add(_medSider(a, alene.removeAt(bedstIdx)));
  }

  return (dannet, alene);
}

/// Bytter makkere to par ad gangen så længe det giver flere point.
///
/// Et bytte skal stadig overholde sidekravet. Ellers kunne forbedringen
/// lave to spilbare par om til ét glimrende og ét ulovligt.
void _forbedr(List<TavlePar> par, FordelingsInput ind) {
  var bedret = true;
  var runder = 0;
  while (bedret && runder++ < 4) {
    bedret = false;
    for (var i = 0; i < par.length; i++) {
      for (var j = i + 1; j < par.length; j++) {
        if (!par[i].erHelt || !par[j].erHelt) continue;
        if (par[i].laast || par[j].laast) continue;
        final (a, b) = (par[i].spillere[0], par[i].spillere[1]);
        final (c, d) = (par[j].spillere[0], par[j].spillere[1]);
        final nu = parPoint(a, b, ind) + parPoint(c, d, ind);

        final kan1 = _sideGaarAn(a, c) && _sideGaarAn(b, d);
        final kan2 = _sideGaarAn(a, d) && _sideGaarAn(b, c);
        final v1 = kan1 ? parPoint(a, c, ind) + parPoint(b, d, ind) : -1 << 30;
        final v2 = kan2 ? parPoint(a, d, ind) + parPoint(b, c, ind) : -1 << 30;

        if (kan1 && v1 > nu && v1 >= v2) {
          par[i] = _medSider(a, c);
          par[j] = _medSider(b, d);
          bedret = true;
        } else if (kan2 && v2 > nu) {
          par[i] = _medSider(a, d);
          par[j] = _medSider(b, c);
          bedret = true;
        }
      }
    }
  }
}

/// Sætter parrene på baner, to ad gangen, og undgår at samme to par mødes
/// igen hvis det kan lade sig gøre.
///
/// I holdvis tilstand holdes et holds par på samme bane, så "Bane 1 ·
/// Talentløse" betyder noget.
List<TavleBane> _paaBaner(List<TavlePar> par, FordelingsInput ind) {
  final rest = [...par];
  final ud = <TavleBane>[];

  var nr = 1;
  // To par pr. bane. Er der et ulige antal tilbage, bliver det sidste IKKE
  // sat ud alene — kalderen har allerede flyttet det til bænken, og skulle
  // noget slippe igennem, er en udeladt bane bedre end en bane man ikke
  // kan spille på.
  while (rest.length >= 2 && nr <= ind.baner) {
    final a = rest.removeAt(0);

    int vaelg(bool Function(TavlePar) passer) =>
        rest.indexWhere((b) => a.erHelt && b.erHelt && passer(b));

    // I holdvis tilstand helst en modstander fra samme hold; og helst et
    // par man ikke lige har mødt.
    final sammeHold = ind.erHoldvis ? _hold(a, ind) : null;
    var idx = -1;
    if (sammeHold != null) {
      idx = vaelg((b) =>
          _hold(b, ind) == sammeHold && !ind.modtFoer.contains(_vs(a, b)));
      if (idx < 0) idx = vaelg((b) => _hold(b, ind) == sammeHold);
    }
    if (idx < 0) idx = vaelg((b) => !ind.modtFoer.contains(_vs(a, b)));
    if (idx < 0) idx = 0;

    ud.add(TavleBane(nr, a, rest.removeAt(idx)));
    nr++;
  }
  return ud;
}

/// Hvilket hold hører parret til? Null når de to ikke er enige om det,
/// eller når ingen af dem har et hold. Afløsere tæller ikke med — de låner
/// banen af det hold der har brug for dem.
String? _hold(TavlePar p, FordelingsInput ind) {
  final navne = <String>{
    for (final s in p.spillere)
      if (!ind.afloesere.contains(s.id) &&
          !s.erGaest &&
          ind.holdAf[s.id] != null)
        ind.holdAf[s.id]!
  };
  return navne.length == 1 ? navne.first : null;
}

/// Nøgle for "disse to par mødtes". Sorteret, så rækkefølgen er ligegyldig.
String _vs(TavlePar a, TavlePar b) {
  final na = a.noegle, nb = b.noegle;
  if (na == null || nb == null) return '';
  return na.compareTo(nb) < 0 ? '$na#$nb' : '$nb#$na';
}

/// Hvad skal der stå ved banen i holdvis tilstand?
///
/// Grøn info når afløsere fylder op — det er meningen. Gul advarsel når en
/// fast spiller fra et andet hold står på holdets bane — det er ikke
/// forbudt, men træneren skal kunne se det.
({String? advarsel, String? info}) baneBesked(
    TavleBane bane, FordelingsInput ind) {
  if (!ind.erHoldvis) return (advarsel: null, info: null);

  final paa = bane.alle.toList();
  final afl =
      paa.where((s) => ind.afloesere.contains(s.id) || s.erGaest).length;
  final info = afl > 0 ? '+ $afl afløser${afl == 1 ? '' : 'e'}' : null;

  // Holdet er det, flest af de faste på banen hører til.
  final tael = <String, int>{};
  for (final s in paa) {
    if (ind.afloesere.contains(s.id) || s.erGaest) continue;
    final h = ind.holdAf[s.id];
    if (h != null) tael[h] = (tael[h] ?? 0) + 1;
  }
  if (tael.length < 2) return (advarsel: null, info: info);

  final hold = tael.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  final fremmed = tael.entries.where((e) => e.key != hold);
  final antal = fremmed.fold<int>(0, (sum, e) => sum + e.value);

  return (advarsel: '$antal fra ${fremmed.first.key}', info: info);
}
