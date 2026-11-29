// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Tavlens datamodel
//
// Én opstilling, én sandhed. Før lå baner og par som private klasser inde i
// skærmen, og hver handling — byt, lås, ny runde — skrev selv sine rækker til
// databasen ud fra den tilstand den tilfældigvis kendte. Det var dér
// synkroniseringsfejlene opstod: to veje til den samme skrivning kunne nå at
// være uenige.
//
// Her ejer [Opstilling] hele billedet, og ALLE skrivninger går gennem
// [Opstilling.tilRaekker]. Modellen er uforanderlig: hver handling giver en ny
// opstilling frem for at rette i den gamle. Så kan en halvfærdig ændring ikke
// blive stående, og UI'et kan ikke komme til at tegne noget andet end det der
// bliver gemt.
// ─────────────────────────────────────────────────────────────────────────────

/// En spiller på tavlen.
///
/// Afløsere uden profil har [erGaest]. De kan hverken stjernemarkeres eller
/// tælles med i par-overblikket — der er ingen bruger at knytte det til.
class TavleSpiller {
  final String id;
  final String navn;

  /// Foretrukken banehalvdel: `venstre`, `hoejre`, `begge` eller null.
  final String? side;
  final bool erGaest;

  const TavleSpiller({
    required this.id,
    required this.navn,
    this.side,
    this.erGaest = false,
  });

  @override
  bool operator ==(Object other) => other is TavleSpiller && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Et par på en bane. Står med én spiller hvis antallet ikke går op.
///
/// [laast] betyder at parret bliver stående når resten blandes. Låsen hører
/// til parret, ikke til en sideløbende liste over koordinater — det var den
/// gamle `Set<String> _laaste`, og den kunne komme ud af trit med banerne når
/// de blev nummereret om.
class TavlePar {
  final List<TavleSpiller> spillere;
  final bool laast;

  /// Står der venstre og højre på de to pladser?
  ///
  /// Når den er sand, er `spillere[0]` venstrespilleren og `spillere[1]`
  /// højrespilleren. Rækkefølgen ER siden — der er ingen sideløbende
  /// liste at komme i utakt med.
  ///
  /// Falsk for alle runder gemt før siderne fandtes. De tegnes som de
  /// altid er blevet: to navne uden side, og uden en gul advarsel om en
  /// placering ingen har valgt.
  final bool medSide;

  const TavlePar(this.spillere, {this.laast = false, this.medSide = false});

  const TavlePar.tom()
      : spillere = const [],
        laast = false,
        medSide = false;

  /// Et par hvor siderne er kendt.
  TavlePar.sider(TavleSpiller venstre, TavleSpiller hoejre,
      {this.laast = false})
      : spillere = [venstre, hoejre],
        medSide = true;

  bool get erTom => spillere.isEmpty;
  bool get erHelt => spillere.length == 2;

  TavleSpiller? get venstre => medSide && erHelt ? spillere[0] : null;
  TavleSpiller? get hoejre => medSide && erHelt ? spillere[1] : null;

  /// ⇄ — bytter venstre og højre inde i parret. Makkerne er de samme;
  /// det er kun pladserne der skifter.
  TavlePar byttSide() => erHelt
      ? TavlePar([spillere[1], spillere[0]], laast: laast, medSide: true)
      : this;

  /// Står spilleren i den side hun helst vil? `begge` og ukendt passer
  /// altid — de har ikke bedt om noget bestemt.
  bool staarForkert(TavleSpiller s) {
    if (!medSide || !erHelt) return false;
    final oenske = s.side;
    if (oenske != 'venstre' && oenske != 'hoejre') return false;
    final staar = spillere[0].id == s.id ? 'venstre' : 'hoejre';
    return oenske != staar;
  }

  TavlePar medLaas(bool v) =>
      TavlePar(spillere, laast: v, medSide: medSide);

  /// Nøglen til par-historik og stjerner. Sorteret, så (A,B) og (B,A) er
  /// samme par — præcis som `par_kemi` gemmer dem i databasen.
  String? get noegle => erHelt
      ? parNoegle(spillere[0].id, spillere[1].id)
      : null;
}

/// En bane med to par der spiller mod hinanden.
class TavleBane {
  final int nr;
  final TavlePar par1;
  final TavlePar par2;

  const TavleBane(this.nr, this.par1, this.par2);

  Iterable<TavleSpiller> get alle => [...par1.spillere, ...par2.spillere];

  bool get erTom => par1.erTom && par2.erTom;

  /// Hele banen er låst når begge par er det.
  bool get laast => par1.laast && par2.laast;

  TavleBane medPar(int nr, TavlePar p) =>
      TavleBane(this.nr, nr == 1 ? p : par1, nr == 2 ? p : par2);
}

/// Hele runden: banerne og dem der sidder over.
///
/// Bænken er med i modellen fra nu af, men fyldes først når baner og par må
/// være tomme i databasen (fase 2). Indtil da er den altid tom, og
/// [tilRaekker] skriver derfor ingen bænkrækker.
class Opstilling {
  final List<TavleBane> baner;
  final List<TavleSpiller> baenk;

  const Opstilling({this.baner = const [], this.baenk = const []});

  const Opstilling.tom() : baner = const [], baenk = const [];

  bool get erTom => baner.isEmpty && baenk.isEmpty;

  Iterable<TavleSpiller> get alle =>
      [for (final b in baner) ...b.alle, ...baenk];

  Iterable<TavlePar> get parrene =>
      [for (final b in baner) ...[b.par1, b.par2]].where((p) => !p.erTom);

  /// Alle låste par. Bruges når næste runde dannes — de følger med
  /// uændret, siderne med.
  List<TavlePar> get laastePar =>
      [for (final p in parrene) if (p.laast) p];

  Opstilling medBaner(List<TavleBane> nye) =>
      Opstilling(baner: nye, baenk: baenk);

  /// Bytter to spillere om, uanset hvor de står — også hvis den ene sidder
  /// over. Hele opstillingen bygges om, så der ikke kan blive en halv
  /// ombytning tilbage nogen steder.
  Opstilling byt(TavleSpiller a, TavleSpiller b) {
    if (a.id == b.id) return this;
    TavleSpiller skift(TavleSpiller s) =>
        s.id == a.id ? b : (s.id == b.id ? a : s);
    // medSide følger med: siden hører til PLADSEN, ikke til personen.
    // Byttes to om, overtager hver den andens side — og står nu måske i
    // den forkerte. Det må gerne; tavlen advarer, men spærrer ikke.
    TavlePar skiftPar(TavlePar p) => TavlePar(
        [for (final s in p.spillere) skift(s)],
        laast: p.laast,
        medSide: p.medSide);
    return Opstilling(
      baner: [
        for (final bane in baner)
          TavleBane(bane.nr, skiftPar(bane.par1), skiftPar(bane.par2))
      ],
      baenk: [for (final s in baenk) skift(s)],
    );
  }

  /// Slår låsen til eller fra på ét par.
  Opstilling medLaas(int baneNr, int parNr, bool laast) => Opstilling(
        baner: [
          for (final b in baner)
            if (b.nr != baneNr)
              b
            else
              b.medPar(parNr,
                  (parNr == 1 ? b.par1 : b.par2).medLaas(laast))
        ],
        baenk: baenk,
      );

  /// ⇄ — bytter venstre og højre i ét par.
  Opstilling byttSide(int baneNr, int parNr) => Opstilling(
        baner: [
          for (final b in baner)
            if (b.nr != baneNr)
              b
            else
              b.medPar(parNr, (parNr == 1 ? b.par1 : b.par2).byttSide())
        ],
        baenk: baenk,
      );

  /// Slår låsen til eller fra på begge par på en bane.
  Opstilling medBaneLaas(int baneNr, bool laast) => Opstilling(
        baner: [
          for (final b in baner)
            if (b.nr != baneNr)
              b
            else
              TavleBane(b.nr, b.par1.medLaas(laast), b.par2.medLaas(laast))
        ],
        baenk: baenk,
      );

  /// Retter en opstilling så hver bane har to HELE par.
  ///
  /// Nødvendig fordi databasen indeholder runder fra før reglen fandtes:
  /// fordelingen kunne dengang lægge den overskydende spiller ind som et
  /// par med én mand, og tavlen tegnede den troligt sådan igen hver gang
  /// runden blev åbnet. Det er den visning der blev set.
  ///
  /// Spillere i et ufuldstændigt par — og på en bane uden modstandere —
  /// flyttes til bænken, hvor de hører til. Tre personer kan ikke spille
  /// en padelkamp.
  ///
  /// Der skrives IKKE til databasen her. Historikken står som den stod;
  /// først når træneren ændrer noget i runden, gemmes den rettede udgave.
  Opstilling ryddet() {
    final tilBaenk = <TavleSpiller>[];
    final hele = <TavleBane>[];

    for (final b in baner) {
      // Et par med 0 eller 1 spiller er ikke et par.
      final p1 = b.par1.erHelt ? b.par1 : null;
      final p2 = b.par2.erHelt ? b.par2 : null;
      if (!b.par1.erHelt) tilBaenk.addAll(b.par1.spillere);
      if (!b.par2.erHelt) tilBaenk.addAll(b.par2.spillere);

      if (p1 != null && p2 != null) {
        hele.add(b);
      } else {
        // Banen mangler en modstander. De tilbageværende kan ikke spille
        // en kamp alene, så de venter med de øvrige.
        tilBaenk.addAll((p1 ?? p2)?.spillere ?? const []);
      }
    }

    if (tilBaenk.isEmpty) return this;

    // Banerne nummereres om, så der ikke står et hul i rækken.
    return Opstilling(
      baner: [
        for (final (i, b) in hele.indexed) TavleBane(i + 1, b.par1, b.par2)
      ],
      baenk: [...baenk, ...tilBaenk],
    );
  }

  /// Rækkerne til `training_round_slots`. Det ENESTE sted opstillingen
  /// oversættes til database — alle skrivninger går herigennem.
  List<Map<String, dynamic>> tilRaekker(String roundId) {
    Map<String, dynamic> raekke(TavleSpiller s,
            {int? bane, int? par, bool laast = false, String? side}) =>
        {
          'round_id': roundId,
          'bane': bane,
          'par': par,
          'laast': laast,
          'side': side,
          if (s.erGaest) 'guest_id': s.id else 'user_id': s.id,
        };

    return [
      for (final b in baner)
        for (final (i, p) in [b.par1, b.par2].indexed)
          for (final (j, s) in p.spillere.indexed)
            raekke(s,
                bane: b.nr,
                par: i + 1,
                laast: p.laast,
                // Kun når parret VED hvad siderne er. Et par uden side
                // får null, som de gamle runder har, frem for et gæt.
                side: p.medSide && p.erHelt
                    ? (j == 0 ? 'venstre' : 'hoejre')
                    : null),
      // Bænken får bane og par som null. Databasen tillader det først fra
      // fase 2, og indtil da er listen altid tom.
      for (final s in baenk) raekke(s),
    ];
  }

  /// Bygger en opstilling fra databasens rækker.
  ///
  /// [kendte] er spillerne skærmen allerede har. Rækker der peger på nogen
  /// der ikke er med — en afmeldt spiller fra en tidligere runde — springes
  /// over frem for at tegne et tomt navn.
  static Opstilling fraRaekker(
    List<Map<String, dynamic>> rows,
    Map<String, TavleSpiller> kendte,
  ) {
    final baner = <int, Map<int, List<({TavleSpiller sp, String? side})>>>{};
    final laast = <String, bool>{};
    final baenk = <TavleSpiller>[];

    for (final r in rows) {
      final id = (r['user_id'] ?? r['guest_id']) as String?;
      final sp = id == null ? null : kendte[id];
      if (sp == null) continue;

      final b = (r['bane'] as num?)?.toInt();
      final p = (r['par'] as num?)?.toInt();
      if (b == null || p == null) {
        baenk.add(sp);
        continue;
      }
      ((baner[b] ??= {})[p] ??= [])
          .add((sp: sp, side: r['side'] as String?));
      if (r['laast'] == true) laast['$b-$p'] = true;
    }

    /// Rækkerne kommer i den rækkefølge databasen har dem. Er siderne
    /// gemt, er det DEM der bestemmer hvem der står først — ellers kunne
    /// et par bytte plads af sig selv mellem to indlæsninger.
    TavlePar byg(List<({TavleSpiller sp, String? side})> raa, bool l) {
      if (raa.isEmpty) return TavlePar(const [], laast: l);
      final v = raa.where((x) => x.side == 'venstre').toList();
      final h = raa.where((x) => x.side == 'hoejre').toList();
      if (raa.length == 2 && v.length == 1 && h.length == 1) {
        return TavlePar.sider(v.first.sp, h.first.sp, laast: l);
      }
      // Mangler eller halve sider: tegn parret som før, uden side.
      return TavlePar([for (final x in raa) x.sp], laast: l);
    }

    return Opstilling(
      baner: [
        for (final nr in baner.keys.toList()..sort())
          TavleBane(
            nr,
            byg(baner[nr]?[1] ?? const [], laast['$nr-1'] ?? false),
            byg(baner[nr]?[2] ?? const [], laast['$nr-2'] ?? false),
          )
      ],
      baenk: baenk,
    );
  }
}

/// Sorteret nøgle for et par. Samme regel som `par_kemi` og `par_overblik`
/// bruger i databasen: den laveste id først, så (A,B) og (B,A) er ét par.
String parNoegle(String a, String b) =>
    a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';
