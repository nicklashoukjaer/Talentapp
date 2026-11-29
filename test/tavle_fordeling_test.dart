// Prøver fordelingen af. Den kender hverken database eller skærm, så den
// kan køres her uden opsætning — og det er den eneste del af tavlen hvor
// en regnefejl ikke kan ses med det blotte øje.
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

TavleSpiller sp(String id, {String? side}) =>
    TavleSpiller(id: id, navn: id.toUpperCase(), side: side);

void main() {
  group('parPoint', () {
    // Siden er ikke en vægt mere, men et krav. Lå den i point, kunne en
    // stjernemarkering på 40 købe sig til et par af to venstrespillere.
    test('siden giver ingen point — hverken plus eller minus', () {
      const ind = FordelingsInput(spillere: []);
      expect(parPoint(sp('a', side: 'venstre'), sp('b', side: 'hoejre'), ind), 0);
      expect(parPoint(sp('a', side: 'venstre'), sp('b', side: 'venstre'), ind), 0);
      expect(parPoint(sp('a', side: 'begge'), sp('b', side: 'begge'), ind), 0);
    });

    test('makker uden for Lunar-makkerne straffes — men kun i lunar', () {
      final ind = FordelingsInput(spillere: const [], lunarMakkere: {
        'a': {'c'},
        'c': {'a'},
      });
      expect(parPoint(sp('a'), sp('b'), ind), Vaegte.lunarUdenfor);
      expect(parPoint(sp('a'), sp('c'), ind), Vaegte.lunarUbrugt);

      final frit = FordelingsInput(
          spillere: const [],
          makkere: 'frit',
          lunarMakkere: {
            'a': {'c'},
            'c': {'a'},
          });
      expect(parPoint(sp('a'), sp('b'), frit), 0,
          reason: 'i frit er det hele pointen at prøve nye sammensætninger');
    });

    test('den der slet ikke har makkere registreret, straffes ikke', () {
      const ind = FordelingsInput(spillere: []);
      expect(parPoint(sp('a'), sp('b'), ind), 0);
    });

    test('stjernen vægter, men taber til "spillet sammen i dag"', () {
      final n = parNoegle('a', 'b');
      final medStjerne = FordelingsInput(spillere: const [], kemi: {n});
      expect(parPoint(sp('a'), sp('b'), medStjerne), Vaegte.kemi);

      final ogsaaIDag =
          FordelingsInput(spillere: const [], kemi: {n}, sammenIDag: {n});
      expect(parPoint(sp('a'), sp('b'), ogsaaIDag), lessThan(0),
          reason: 'et stjernepar må ikke få hinanden to runder i træk');
    });

    test('gensidig favorit lægger tillæg til den bedste retning', () {
      final enVej = FordelingsInput(spillere: const [], favoritter: {
        'a': ['b']
      });
      expect(parPoint(sp('a'), sp('b'), enVej), Vaegte.favorit1);

      final beggeVeje = FordelingsInput(spillere: const [], favoritter: {
        'a': ['b'],
        'b': ['a'],
      });
      expect(parPoint(sp('a'), sp('b'), beggeVeje),
          Vaegte.favorit1 + Vaegte.gensidig);
    });

    test('historik trækker fra, men har et loft', () {
      final n = parNoegle('a', 'b');
      final mange = FordelingsInput(spillere: const [], historik: {n: 99});
      expect(parPoint(sp('a'), sp('b'), mange), Vaegte.sammenFoerLoft);
    });
  });

  group('fordel', () {
    final otte = [for (var i = 0; i < 8; i++) sp('s$i')];

    test('to baner fylder fire par og ingen sidder over', () {
      final r = fordel(FordelingsInput(spillere: otte, baner: 2));
      expect(r.baner.length, 2);
      expect(r.baenk, isEmpty);
      expect(r.alle.length, 8, reason: 'ingen må forsvinde');
    });

    test('flere tilmeldte end pladser sætter resten på bænken', () {
      final ti = [for (var i = 0; i < 10; i++) sp('s$i')];
      final r = fordel(FordelingsInput(spillere: ti, baner: 2));
      expect(r.baenk.length, 2);
      expect(r.alle.length, 10);
    });

    test('den der har spillet færrest kommer ind før de øvrige', () {
      final ti = [for (var i = 0; i < 10; i++) sp('s$i')];
      // Alle har spillet to runder undtagen s9, som har spillet nul.
      final r = fordel(FordelingsInput(
        spillere: ti,
        baner: 2,
        runderSpillet: {for (var i = 0; i < 9; i++) 's$i': 2},
      ));
      expect(r.baenk.map((s) => s.id), isNot(contains('s9')));
    });

    test('Lunar-makkere findes hinanden', () {
      final r = fordel(FordelingsInput(spillere: otte, baner: 2, lunarMakkere: {
        's0': {'s5'},
        's5': {'s0'},
      }));
      expect(r.parrene.any((p) => p.noegle == parNoegle('s0', 's5')), isTrue);
    });

    test('Lunar-makker der ikke er tilmeldt, forhindrer ingenting', () {
      final r = fordel(FordelingsInput(spillere: otte, baner: 2, lunarMakkere: {
        's0': {'ukendt'},
      }));
      expect(r.alle.length, 8);
      expect(r.alle.map((s) => s.id), contains('s0'));
    });

    test('låste par bliver stående', () {
      final laast = TavlePar([sp('s2'), sp('s3')]);
      final r = fordel(
          FordelingsInput(spillere: otte, baner: 2, laaste: [laast]));
      expect(r.parrene.any((p) => p.noegle == parNoegle('s2', 's3')), isTrue);
    });

    test('siderne parres på tværs når det kan lade sig gøre', () {
      final fire = [
        sp('v1', side: 'venstre'),
        sp('v2', side: 'venstre'),
        sp('h1', side: 'hoejre'),
        sp('h2', side: 'hoejre'),
      ];
      final r = fordel(FordelingsInput(spillere: fire, baner: 1));
      for (final p in r.parrene) {
        if (!p.erHelt) continue;
        expect(p.spillere[0].side, isNot(p.spillere[1].side),
            reason: 'to venstrespillere skulle ikke stå sammen');
      }
    });

    test('opdelt holder holdene for sig', () {
      final r = fordel(FordelingsInput(
        spillere: otte,
        baner: 2,
        tilstand: 'opdelt',
        holdAf: {
          for (var i = 0; i < 8; i++) 's$i': i < 4 ? 'T1' : 'T2',
        },
      ));
      for (final p in r.parrene) {
        if (!p.erHelt) continue;
        final a = int.parse(p.spillere[0].id.substring(1));
        final b = int.parse(p.spillere[1].id.substring(1));
        expect(a < 4, b < 4,
            reason: 'et par må ikke gå på tværs af hold i opdelt tilstand');
      }
    });

    test('ingen Lunar-makkere registreret er ikke en fejl', () {
      final r = fordel(FordelingsInput(
          spillere: otte, baner: 2, lunarMakkere: const {}));
      expect(r.alle.length, 8);
    });

    // Den fejl der blev set på tavlen: den 11. spiller stod alene i et
    // par på en bane i stedet for at sidde over.
    test('11 spillere på 3 baner giver INGEN halve par', () {
      final elleve = [for (var i = 0; i < 11; i++) sp('s$i')];
      final r = fordel(FordelingsInput(spillere: elleve, baner: 3));
      for (final b in r.baner) {
        expect(b.par1.spillere.length, 2, reason: 'bane ${b.nr} par 1');
        expect(b.par2.spillere.length, 2, reason: 'bane ${b.nr} par 2');
      }
      expect(r.baner.length, 2, reason: 'kun hele baner');
      expect(r.baenk.length, 3);
      expect(r.alle.length, 11, reason: 'ingen må forsvinde');
    });

    test('alle ulige antal fordeles uden halve par', () {
      for (var n = 1; n <= 23; n++) {
        final folk = [for (var i = 0; i < n; i++) sp('s$i')];
        final r = fordel(FordelingsInput(spillere: folk, baner: 4));
        for (final b in r.baner) {
          expect(b.par1.spillere.length, 2, reason: '\$n spillere');
          expect(b.par2.spillere.length, 2, reason: '\$n spillere');
        }
        expect(r.alle.length, n, reason: '\$n spillere må ikke forsvinde');
        expect(r.baner.length, n ~/ 4 > 4 ? 4 : n ~/ 4,
            reason: '\$n spillere skal give hele baner');
      }
    });

    test('opdelt med ulige hold sætter de overskydende på bænken', () {
      // T1 har 5, T2 har 5 — begge ulige, så én fra hvert hold må vente.
      final ti = [for (var i = 0; i < 10; i++) sp('s$i')];
      final r = fordel(FordelingsInput(
        spillere: ti,
        baner: 3,
        tilstand: 'opdelt',
        holdAf: {for (var i = 0; i < 10; i++) 's$i': i < 5 ? 'T1' : 'T2'},
      ));
      for (final b in r.baner) {
        expect(b.par1.spillere.length, 2);
        expect(b.par2.spillere.length, 2);
      }
      expect(r.alle.length, 10);
    });

    test('ingen spiller optræder to steder', () {
      final tolv = [for (var i = 0; i < 12; i++) sp('s$i')];
      final r = fordel(FordelingsInput(spillere: tolv, baner: 2));
      final ids = r.alle.map((s) => s.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(ids.length, 12);
    });
  });

  group('fordelFlere', () {
    test('runde 2 genbruger ikke runde 1s par', () {
      final otte = [for (var i = 0; i < 8; i++) sp('s$i')];
      final r = fordelFlere(FordelingsInput(spillere: otte, baner: 2), 3);
      expect(r.length, 3);

      final set1 = r[0].parrene.map((p) => p.noegle).toSet();
      final set2 = r[1].parrene.map((p) => p.noegle).toSet();
      expect(set1.intersection(set2), isEmpty,
          reason: 'straffen for "spillet sammen i dag" skal bæres videre');
    });

    test('bænken roterer over runderne', () {
      final ti = [for (var i = 0; i < 10; i++) sp('s$i')];
      final r = fordelFlere(FordelingsInput(spillere: ti, baner: 2), 3);
      // Over tre runder sidder 2 over hver gang = 6 pladser. Ingen må
      // sidde over alle tre gange når der er ti at tage af.
      final gange = <String, int>{};
      for (final op in r) {
        for (final s in op.baenk) {
          gange[s.id] = (gange[s.id] ?? 0) + 1;
        }
      }
      expect(gange.values.every((n) => n < 3), isTrue,
          reason: 'ingen må sidde over hele træningen');
    });

    test('hver forberedt runde har hele par', () {
      final elleve = [for (var i = 0; i < 11; i++) sp('s$i')];
      final r = fordelFlere(FordelingsInput(spillere: elleve, baner: 3), 3);
      for (final op in r) {
        for (final b in op.baner) {
          expect(b.par1.spillere.length, 2);
          expect(b.par2.spillere.length, 2);
        }
        expect(op.alle.length, 11);
      }
    });

    test('låste par holdes sammen i alle runder', () {
      final otte = [for (var i = 0; i < 8; i++) sp('s$i')];
      final n = parNoegle('s0', 's5');
      final r = fordelFlere(
          FordelingsInput(
              spillere: otte,
              baner: 2,
              laaste: [TavlePar([sp('s0'), sp('s5')], laast: true)]),
          3);
      for (final op in r) {
        expect(op.parrene.any((p) => p.noegle == n), isTrue);
      }
    });
  });

  group('Opstilling', () {
    test('byt flytter begge veje og efterlader ikke en halv ombytning', () {
      final op = Opstilling(baner: [
        TavleBane(1, TavlePar([sp('a'), sp('b')]), TavlePar([sp('c'), sp('d')]))
      ]);
      final ny = op.byt(sp('a'), sp('d'));
      expect(ny.baner[0].par1.spillere.map((s) => s.id), ['d', 'b']);
      expect(ny.baner[0].par2.spillere.map((s) => s.id), ['c', 'a']);
      // Den oprindelige må ikke være rørt.
      expect(op.baner[0].par1.spillere.map((s) => s.id), ['a', 'b']);
    });

    // Databasen indeholder runder fra før reglen om hele par. De skal
    // rettes ved indlæsning, ikke tegnes som de står.
    test('ryddet() flytter en enlig spiller til bænken', () {
      final op = Opstilling(baner: [
        TavleBane(1, TavlePar([sp('a'), sp('b')]), TavlePar([sp('c'), sp('d')])),
        TavleBane(2, TavlePar([sp('e')]), TavlePar([sp('f'), sp('g')])),
      ]);
      final r = op.ryddet();
      // Bane 2 kan ikke spilles: e stod alene, og f+g har ingen modstander.
      expect(r.baner.length, 1);
      expect(r.baner[0].par1.spillere.length, 2);
      expect(r.baner[0].par2.spillere.length, 2);
      expect(r.baenk.map((s) => s.id).toSet(), {'e', 'f', 'g'});
      expect(r.alle.length, 7, reason: 'ingen må forsvinde');
    });

    test('ryddet() rører ikke en opstilling der allerede er hel', () {
      final op = Opstilling(
        baner: [
          TavleBane(1, TavlePar([sp('a'), sp('b')]), TavlePar([sp('c'), sp('d')]))
        ],
        baenk: [sp('e')],
      );
      expect(identical(op.ryddet(), op), isTrue);
    });

    test('ryddet() nummererer banerne om uden huller', () {
      final op = Opstilling(baner: [
        TavleBane(1, TavlePar([sp('a')]), TavlePar([sp('b'), sp('c')])),
        TavleBane(2, TavlePar([sp('d'), sp('e')]), TavlePar([sp('f'), sp('g')])),
      ]);
      final r = op.ryddet();
      expect(r.baner.length, 1);
      expect(r.baner[0].nr, 1, reason: 'må ikke stadig hedde bane 2');
    });

    test('bænken serialiseres med tom bane og par', () {
      final op = Opstilling(
        baner: [
          TavleBane(1, TavlePar([sp('a'), sp('b')]), const TavlePar.tom())
        ],
        baenk: [sp('c')],
      );
      final r = op.tilRaekker('runde-1');
      expect(r.length, 3);
      final over = r.firstWhere((x) => x['user_id'] == 'c');
      expect(over['bane'], isNull);
      expect(over['par'], isNull);
    });
  });
  // ───────────────────────────────────────────────────────────────────────
  // Kravene fra specifikationen. Til træning spiller ALLE, og hvert par
  // består af én venstre- og én højrespiller.
  // ───────────────────────────────────────────────────────────────────────
  group('planlaeg', () {
    List<TavleSpiller> folk(int n) => [for (var i = 0; i < n; i++) sp('s$i')];

    test('8, 12 og 16 giver 2, 3 og 4 baner — og alle spiller', () {
      for (final (antal, baner) in [(8, 2), (12, 3), (16, 4)]) {
        final svar = planlaeg(
            FordelingsInput(spillere: folk(antal)), const ['blandet']);
        expect(svar.ok, isTrue, reason: '$antal tilmeldte');
        final op = svar.runder.single;
        expect(op.baner.length, baner, reason: '$antal tilmeldte');
        expect(op.baenk, isEmpty,
            reason: 'til træning sidder ingen over ($antal tilmeldte)');
        expect(op.alle.length, antal);
      }
    });

    test('9 spillere giver fejl og siger at der mangler 3', () {
      final svar =
          planlaeg(FordelingsInput(spillere: folk(9)), const ['blandet']);
      expect(svar.ok, isFalse);
      expect(svar.fejl, PlanFejl.ikkeHeleBaner);
      expect(svar.mangler, 3);
      expect(svar.tilmeldte, 9);
      expect(svar.besked, contains('mangler 3'));
      expect(svar.besked, contains('bane 3'));
      expect(svar.runder, isEmpty, reason: 'ingen plan hvor nogen sidder over');
    });

    test('hvert antal der ikke går op i fire, afvises', () {
      for (var n = 0; n <= 20; n++) {
        final svar =
            planlaeg(FordelingsInput(spillere: folk(n)), const ['blandet']);
        expect(svar.ok, n >= 4 && n % 4 == 0, reason: '$n tilmeldte');
        if (!svar.ok) {
          expect(svar.mangler, inInclusiveRange(1, 4), reason: '$n tilmeldte');
        }
      }
    });

    test('én runde pr. tilstand, og tilstanden følger listen', () {
      final svar = planlaeg(
          FordelingsInput(
            spillere: folk(8),
            holdAf: {for (var i = 0; i < 8; i++) 's$i': i < 4 ? 'T1' : 'T2'},
          ),
          const ['blandet', 'holdvis', 'blandet']);
      expect(svar.runder.length, 3);
      for (final op in svar.runder) {
        expect(op.baenk, isEmpty);
        expect(op.alle.length, 8);
      }
      // Runde 2 er holdvis: intet par går på tværs af hold.
      for (final p in svar.runder[1].parrene) {
        final a = int.parse(p.spillere[0].id.substring(1)) < 4;
        final b = int.parse(p.spillere[1].id.substring(1)) < 4;
        expect(a, b, reason: 'holdvis må ikke blande holdene');
      }
    });

    test('samme terning giver samme forslag, en ny giver et andet', () {
      List<String> noegler(int seed) => planlaeg(
              FordelingsInput(spillere: folk(12), seed: seed),
              const ['blandet'])
          .runder
          .single
          .parrene
          .map((p) => p.noegle!)
          .toList()
        ..sort();

      expect(noegler(7), noegler(7), reason: '"Nyt forslag" skal kunne gentages');
      expect(noegler(7), isNot(noegler(8)));
    });
  });

  group('sidekravet', () {
    test('intet par består af to der kun kan samme side', () {
      // Fire venstre, fire højre. Går lige op.
      final folk = [
        for (var i = 0; i < 4; i++) sp('v$i', side: 'venstre'),
        for (var i = 0; i < 4; i++) sp('h$i', side: 'hoejre'),
      ];
      final op = planlaeg(FordelingsInput(spillere: folk), const ['blandet'])
          .runder
          .single;
      for (final p in op.parrene) {
        expect(p.spillere[0].side, isNot(p.spillere[1].side));
      }
    });

    test('en stjernemarkering kan ikke købe sig til to venstrespillere', () {
      // Uden det hårde krav ville +40 slå alt andet, og v0+v1 ville stå
      // sammen. Det var præcis fejlen i den gamle vægtning.
      final folk = [
        sp('v0', side: 'venstre'),
        sp('v1', side: 'venstre'),
        sp('h0', side: 'hoejre'),
        sp('h1', side: 'hoejre'),
      ];
      final op = fordel(FordelingsInput(
          spillere: folk, baner: 1, kemi: {parNoegle('v0', 'v1')}));
      expect(op.parrene.any((p) => p.noegle == parNoegle('v0', 'v1')), isFalse);
    });

    test('"begge" dækker forskellen mellem siderne', () {
      // Tre venstre, en højre, fire fleksible: |3−1| = 2 ≤ 4, så det går an.
      final folk = [
        for (var i = 0; i < 3; i++) sp('v$i', side: 'venstre'),
        sp('h0', side: 'hoejre'),
        for (var i = 0; i < 4; i++) sp('b$i', side: 'begge'),
      ];
      final op = planlaeg(FordelingsInput(spillere: folk), const ['blandet'])
          .runder
          .single;
      for (final p in op.parrene) {
        expect(p.medSide, isTrue);
        final v = p.venstre!, h = p.hoejre!;
        expect(v.side == 'hoejre', isFalse,
            reason: '${v.id} kan ikke stå til venstre');
        expect(h.side == 'venstre', isFalse,
            reason: '${h.id} kan ikke stå til højre');
      }
    });

    test('kan siderne slet ikke gå op, kommer alle stadig på banen', () {
      // Seks venstre, to højre. |6−2| = 4 > 0 fleksible: uløseligt. Så
      // skal der stilles op alligevel og advares på tavlen — en runde der
      // ikke kan afvikles er værre end en gul markering.
      final folk = [
        for (var i = 0; i < 6; i++) sp('v$i', side: 'venstre'),
        for (var i = 0; i < 2; i++) sp('h$i', side: 'hoejre'),
      ];
      final svar = planlaeg(FordelingsInput(spillere: folk), const ['blandet']);
      expect(svar.ok, isTrue);
      final op = svar.runder.single;
      expect(op.alle.length, 8, reason: 'ingen må forsvinde');
      expect(op.baenk, isEmpty);
      for (final b in op.baner) {
        expect(b.par1.erHelt, isTrue);
        expect(b.par2.erHelt, isTrue);
      }
      // Og mindst én står forkert — ellers var prøven meningsløs.
      final forkert = op.parrene
          .expand((p) => p.spillere.map((s) => p.staarForkert(s)))
          .where((x) => x)
          .length;
      expect(forkert, greaterThan(0));
    });

    test('siderne gemmes og læses tilbage uændret', () {
      final op = Opstilling(baner: [
        TavleBane(
            1,
            TavlePar.sider(sp('a', side: 'venstre'), sp('b', side: 'hoejre')),
            TavlePar.sider(sp('c', side: 'venstre'), sp('d', side: 'hoejre')))
      ]);
      final raekker = op.tilRaekker('runde-1');
      expect(raekker.firstWhere((r) => r['user_id'] == 'a')['side'], 'venstre');
      expect(raekker.firstWhere((r) => r['user_id'] == 'b')['side'], 'hoejre');

      // Rækkerne kommer tilbage i omvendt orden — siden skal bestemme,
      // ikke rækkefølgen.
      final tilbage = Opstilling.fraRaekker(raekker.reversed.toList(), {
        for (final s in op.alle) s.id: s,
      });
      expect(tilbage.baner.single.par1.venstre!.id, 'a');
      expect(tilbage.baner.single.par1.hoejre!.id, 'b');
    });

    test('en gammel runde uden sider tegnes uden sider', () {
      final raekker = [
        {'round_id': 'r', 'bane': 1, 'par': 1, 'user_id': 'a'},
        {'round_id': 'r', 'bane': 1, 'par': 1, 'user_id': 'b'},
      ];
      final op = Opstilling.fraRaekker(raekker, {'a': sp('a'), 'b': sp('b')});
      final par = op.baner.single.par1;
      expect(par.medSide, isFalse);
      expect(par.venstre, isNull);
      expect(par.staarForkert(sp('a', side: 'venstre')), isFalse,
          reason: 'ingen gul advarsel om en plads ingen har valgt');
    });

    test('⇄ bytter de to sider og intet andet', () {
      final op = Opstilling(baner: [
        TavleBane(
            1,
            TavlePar.sider(sp('a', side: 'venstre'), sp('b', side: 'hoejre')),
            TavlePar.sider(sp('c'), sp('d')))
      ]);
      final ny = op.byttSide(1, 1);
      expect(ny.baner.single.par1.venstre!.id, 'b');
      expect(ny.baner.single.par1.hoejre!.id, 'a');
      expect(ny.baner.single.par2.venstre!.id, 'c', reason: 'par 2 er urørt');
      // Nu står begge forkert — og det skal kunne ses.
      expect(ny.baner.single.par1.staarForkert(sp('a', side: 'venstre')),
          isTrue);
    });

    test('et bytte på tværs flytter siden med pladsen', () {
      final op = Opstilling(baner: [
        TavleBane(
            1,
            TavlePar.sider(sp('a', side: 'venstre'), sp('b', side: 'hoejre')),
            TavlePar.sider(sp('c', side: 'venstre'), sp('d', side: 'hoejre')))
      ]);
      final ny = op.byt(sp('a'), sp('d'));
      // d står nu i venstre side, hvor a stod — og d vil helst til højre.
      expect(ny.baner.single.par1.venstre!.id, 'd');
      expect(ny.baner.single.par1.medSide, isTrue);
      expect(ny.baner.single.par1.staarForkert(sp('d', side: 'hoejre')),
          isTrue);
    });
  });

  group('makkerskift mellem runder', () {
    test('ingen får samme makker to runder i træk — 1 til 4 runder', () {
      for (var runder = 1; runder <= 4; runder++) {
        for (final antal in [8, 12, 16]) {
          final folk = [
            for (var i = 0; i < antal; i++)
              sp('s$i', side: i.isEven ? 'venstre' : 'hoejre')
          ];
          final svar = planlaeg(FordelingsInput(spillere: folk, seed: runder),
              [for (var i = 0; i < runder; i++) 'blandet']);
          expect(svar.ok, isTrue);
          for (var i = 1; i < svar.runder.length; i++) {
            final foer = svar.runder[i - 1].parrene.map((p) => p.noegle).toSet();
            final nu = svar.runder[i].parrene.map((p) => p.noegle).toSet();
            expect(foer.intersection(nu), isEmpty,
                reason: '$antal spillere, runde ${i + 1} af $runder');
          }
        }
      }
    });
  });

  group('holdvis', () {
    test('hvert hold på sin egen bane, og afløsere fylder hullerne', () {
      // T1 har 4, T2 har 3, og en afløser uden hold gør T2 hel.
      final folk = [
        for (var i = 0; i < 4; i++) sp('t1_$i'),
        for (var i = 0; i < 3; i++) sp('t2_$i'),
        sp('afl'),
      ];
      final ind = FordelingsInput(
        spillere: folk,
        tilstand: 'holdvis',
        holdAf: {
          for (var i = 0; i < 4; i++) 't1_$i': 'T1',
          for (var i = 0; i < 3; i++) 't2_$i': 'T2',
        },
        afloesere: const {'afl'},
      );
      final op = planlaeg(ind, const ['holdvis']).runder.single;
      expect(op.baner.length, 2);
      expect(op.baenk, isEmpty);

      for (final b in op.baner) {
        final hold = b.alle
            .where((s) => !ind.afloesere.contains(s.id))
            .map((s) => ind.holdAf[s.id])
            .toSet();
        expect(hold.length, 1,
            reason: 'bane ${b.nr} blander hold: $hold');
      }

      // Banen med afløseren skal sige det — i grønt, ikke som en fejl.
      final medAfl = op.baner
          .firstWhere((b) => b.alle.any((s) => s.id == 'afl'));
      final besked = baneBesked(medAfl, ind);
      expect(besked.info, '+ 1 afløser');
      expect(besked.advarsel, isNull,
          reason: 'en afløser på en holdbane er ikke en advarsel');
    });

    test('en fast spiller fra det andet hold giver en gul advarsel', () {
      final ind = FordelingsInput(
        spillere: [for (var i = 0; i < 4; i++) sp('s$i')],
        tilstand: 'holdvis',
        holdAf: {'s0': 'T1', 's1': 'T1', 's2': 'T1', 's3': 'T2'},
      );
      final bane = TavleBane(
          1,
          TavlePar([sp('s0'), sp('s1')]),
          TavlePar([sp('s2'), sp('s3')]));
      final besked = baneBesked(bane, ind);
      expect(besked.advarsel, '1 fra T2');
      expect(besked.info, isNull);
    });

    test('i blandet tilstand er der ingen holdbesked', () {
      final ind = FordelingsInput(
        spillere: [for (var i = 0; i < 4; i++) sp('s$i')],
        holdAf: {'s0': 'T1', 's1': 'T1', 's2': 'T1', 's3': 'T2'},
      );
      final bane = TavleBane(
          1,
          TavlePar([sp('s0'), sp('s1')]),
          TavlePar([sp('s2'), sp('s3')]));
      expect(baneBesked(bane, ind).advarsel, isNull);
      expect(baneBesked(bane, ind).info, isNull);
    });
  });
}
