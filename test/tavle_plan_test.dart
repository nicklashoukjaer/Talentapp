// Prøver de dele af de nye skærme der kan regne forkert uden at det kan
// ses: oversættelsen af en gammel tavle, hvem der tælles som afløser, og
// holdmærkerne.
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

TavleSpiller sp(String id, {String? side, bool gaest = false}) =>
    TavleSpiller(
        id: id, navn: id.toUpperCase(), side: side, erGaest: gaest);

void main() {
  group('TavleOpsaetning fra databasen', () {
    test('en tavle med makkere læses som den står', () {
      final o = TavleOpsaetning.fraRaekke({
        'tilstand': 'mixet',
        'afvikling': 'timer',
        'minutter': 20,
        'baner': 3,
        'makkere': 'frit',
        'brug_faste_par': true,
      });
      expect(o.makkere, 'frit');
      expect(o.erLunar, isFalse);
      expect(o.minutter, 20);
    });

    // De fem tavler i basen er gemt FØR kolonnen fandtes. Havde træneren
    // slået faste par fra, var ønsket "bland frit" — og det må ikke blive
    // læst som det modsatte.
    test('en gammel tavle uden makkere oversættes fra faste par', () {
      expect(
          TavleOpsaetning.fraRaekke({'brug_faste_par': false}).makkere, 'frit');
      expect(
          TavleOpsaetning.fraRaekke({'brug_faste_par': true}).makkere, 'lunar');
      // Slet ingen af felterne: standarden er lunar.
      expect(TavleOpsaetning.fraRaekke(const {}).makkere, 'lunar');
      expect(TavleOpsaetning.fraRaekke(null).makkere, 'lunar');
    });

    test('plan_sendt_at afgør om planen er en kladde', () {
      expect(TavleOpsaetning.fraRaekke(const {}).planErSendt, isFalse);
      final sendt = TavleOpsaetning.fraRaekke(
          {'plan_sendt_at': '2026-11-29T18:30:00Z'});
      expect(sendt.planErSendt, isTrue);
      expect(sendt.planSendtAt!.toUtc().hour, 18);
    });

    test('kopiMed beholder det man ikke rører', () {
      final o = TavleOpsaetning.fraRaekke({
        'makkere': 'frit',
        'minutter': 12,
        'plan_sendt_at': '2026-11-29T18:30:00Z',
      });
      final ny = o.kopiMed(minutter: 15);
      expect(ny.minutter, 15);
      expect(ny.makkere, 'frit');
      expect(ny.planErSendt, isTrue, reason: 'en sendt plan må ikke blive kladde igen');
    });
  });

  group('hvem er afløser', () {
    // Afløser findes ikke som registrering på spilleren. Det er en ROLLE
    // i dagens træning, og den udregnes — derfor er den værd at prøve.
    test('gæster og dem uden hold er afløsere, holdets egne er ikke', () {
      final d = TavleDeltagere(
        [sp('t1a'), sp('t1b'), sp('fremmed'), sp('gaest', gaest: true)],
        const {'t1a': 'Talentløse 1', 't1b': 'Talentløse 1'},
      );
      expect(d.afloesere, {'fremmed', 'gaest'});
    });

    test('ingen hold på begivenheden gør alle til afløsere', () {
      final d = TavleDeltagere([sp('a'), sp('b')], const {});
      expect(d.afloesere, {'a', 'b'});
    });
  });

  group('holdmærker', () {
    test('tal og tilnavne bliver to tegn', () {
      expect(holdMaerkeKort('Talentløse 1'), 'T1');
      expect(holdMaerkeKort('Talentløse 2'), 'T2');
      expect(holdMaerkeKort('Talentløse Damer'), 'TD');
    });

    test('ét ord og tomme navne vælter ikke', () {
      expect(holdMaerkeKort('Damerne'), 'DA');
      expect(holdMaerkeKort('X'), 'X');
      expect(holdMaerkeKort('   '), '?');
      expect(holdMaerkeKort('Talentløse   1'), 'T1',
          reason: 'flere mellemrum er stadig to ord');
    });
  });

  group('runden bærer sin egen tilstand', () {
    test('medTilstand rører ikke opstilling eller version', () {
      final r = TavleRunde(
        id: 'r1',
        nr: 2,
        version: 7,
        opstilling: Opstilling(baner: [
          TavleBane(1, TavlePar([sp('a'), sp('b')]),
              TavlePar([sp('c'), sp('d')]))
        ]),
      );
      final ny = r.medTilstand('holdvis');
      expect(ny.erHoldvis, isTrue);
      expect(ny.version, 7);
      expect(ny.opstilling.alle.length, 4);
      expect(r.erHoldvis, isFalse, reason: 'den gamle må ikke ændres');
    });

    test('medOpstilling beholder tilstanden', () {
      final r = TavleRunde(
          id: 'r1',
          nr: 1,
          opstilling: const Opstilling.tom(),
          tilstand: 'holdvis');
      expect(r.medOpstilling(const Opstilling.tom()).erHoldvis, isTrue);
    });
  });
}
