// Prøver aflæsningen af invitations-linket.
//
// Det er den eneste del af aktiverings-flowet der kan læse en adresse
// forkert, og den fejler stille: finder den ikke tokenet, viser appen bare
// log ind-skærmen uden oprettelses-felter. Så ligner det at modtageren
// ikke må oprette sig, frem for at linket blev læst forkert.
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

void main() {
  const token = '3f2504e0-4f89-11d3-9a0c-0305e82c3301';

  group('inviteTokenFra', () {
    test('finder tokenet i et almindeligt link', () {
      expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=$token')), token);
    });

    test('finder det også med Flutters hash-rute bagefter', () {
      // Flutter web lægger ruten i fragmentet. Forespørgslen står før og
      // skal stadig kunne læses.
      expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=$token#/')), token);
    });

    test('finder det ved siden af andre parametre', () {
      expect(
          inviteTokenFra(Uri.parse('https://x.dk/?utm=mail&invite=$token&a=1')),
          token);
    });

    test('mellemrum fra en mail-klient skæres væk', () {
      expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=%20$token%20')),
          token);
    });

    test('intet link, tomt felt og manglende parameter giver null', () {
      expect(inviteTokenFra(Uri.parse('https://x.dk/')), isNull);
      expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=')), isNull);
      expect(inviteTokenFra(Uri.parse('https://x.dk/?andet=$token')), isNull);
    });

    // Et afkortet link i en sms gav før en rå Postgres-fejl om ugyldig
    // uuid-syntaks — med hele fejlteksten på oprettelses-skærmen.
    test('et forvansket token afvises frem for at blive sendt videre', () {
      for (final daarligt in [
        '3f2504e0-4f89-11d3-9a0c',                      // afkortet
        '3f2504e04f8911d39a0c0305e82c3301',             // uden bindestreger
        '3f2504e0-4f89-11d3-9a0c-0305e82c3301x',        // ét tegn for meget
        'nope',
        '<$token>',                                      // mail-klientens klammer
      ]) {
        expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=$daarligt')),
            isNull,
            reason: daarligt);
      }
    });

    test('store bogstaver er også et uuid', () {
      final stort = token.toUpperCase();
      expect(inviteTokenFra(Uri.parse('https://x.dk/?invite=$stort')), stort);
    });
  });

  group('erUuid', () {
    test('kender forskel på et uuid og skrald', () {
      expect(erUuid(token), isTrue);
      expect(erUuid(''), isFalse);
      expect(erUuid('   '), isFalse);
      expect(erUuid('$token-$token'), isFalse);
    });
  });
}
