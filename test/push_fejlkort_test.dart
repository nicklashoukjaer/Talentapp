// Prøver fejlkortet for notifikationer.
//
// Baggrund: brugeren fik "Noget gik galt. Prøv igen senere." uanset hvad der
// var galt. Årsagen var kendt inde i browseren hele tiden — den blev bare
// tabt på vejen op gennem appen. Prøven her holder fast i at forklaringen
// FAKTISK kommer på skærmen.
//
// Der var oven i købet to indgange der begge spurgte om tilladelse, og begge
// havde en switch der efter omskrivningen aldrig ville matche. Dart kalder
// det en advarsel, ikke en fejl, så brugeren ville have fået slet ingen
// besked. Derfor prøves begge veje gennem svaret.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

Future<void> _aabn(WidgetTester tester, PushSvar svar) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (ctx) => TextButton(
          onPressed: () => visPushFejl(ctx, svar),
          child: const Text('vis'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('vis'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('forklaringen og diagnosen står på skærmen', (tester) async {
    await _aabn(
        tester,
        const PushSvar(PushResult.denied,
            grund: 'forkert-adresse',
            detalje: 'Appen er åbnet på https://forkert.dk, men '
                'notifikationer er kun sat op til '
                'https://de-talentlose.vercel.app.',
            diagnose: 'platform=android, origin=https://forkert.dk, '
                'tilladelse=default, osId=nej'));

    expect(find.text('Notifikationer blev ikke slået til'), findsOneWidget);
    expect(find.textContaining('https://forkert.dk'), findsWidgets);
    expect(find.textContaining('platform=android'), findsOneWidget);
    expect(find.text('Kopiér'), findsOneWidget);
    // Den gamle besked må ikke snige sig ind igen.
    expect(find.textContaining('Noget gik galt'), findsNothing);
  });

  testWidgets('uden diagnose vises hverken teknik-afsnit eller kopiér',
      (tester) async {
    await _aabn(
        tester,
        const PushSvar(PushResult.denied,
            grund: 'annulleret', detalje: 'Du trykkede "Ikke nu".'));

    expect(find.text('Du trykkede "Ikke nu".'), findsOneWidget);
    expect(find.text('TEKNISK'), findsNothing);
    expect(find.text('Kopiér'), findsNothing,
        reason: 'der er intet at kopiere');
  });

  testWidgets('selv et svar helt uden tekst siger noget brugbart',
      (tester) async {
    await _aabn(tester, const PushSvar(PushResult.error));
    expect(find.textContaining('browseren oplyste ikke'), findsOneWidget);
  });

  group('PushSvar', () {
    test('kun saved tæller som ok', () {
      expect(const PushSvar(PushResult.saved).ok, isTrue);
      for (final r in [
        PushResult.denied,
        PushResult.error,
        PushResult.noUser,
        PushResult.notConfigured,
      ]) {
        expect(PushSvar(r).ok, isFalse, reason: r.name);
      }
    });
  });

  // ── Koblingen mellem enhed og bruger ───────────────────────────────────
  //
  // Det var her fejlen gemte sig: id'et BLEV gemt i databasen, og alligevel
  // kom der ingen notifikationer, fordi afsendelsen ramte et external_id
  // OneSignal afviste. Uden den her visning kan man ikke se forskel på
  // "ikke tilmeldt" og "tilmeldt, men vi sender et andet sted hen".
  group('PushKobling', () {
    const id = 'aaaaaaaa-1111-2222-3333-444444444444';
    const andet = 'bbbbbbbb-5555-6666-7777-888888888888';

    test('intet abonnement og intet gemt', () {
      const k = PushKobling(tilladelse: 'default');
      expect(k.harAbonnement, isFalse);
      expect(k.erKoblet, isFalse);
      expect(k.overskrift, 'Denne enhed er ikke tilmeldt');
    });

    test('abonnement og samme id gemt er den rigtige tilstand', () {
      const k = PushKobling(
          gemtId: id, enhedensId: id, tilladelse: 'granted', optedIn: true);
      expect(k.erKoblet, isTrue);
      expect(k.andenEnhedGemt, isFalse);
      expect(k.overskrift, 'Denne enhed modtager notifikationer');
    });

    test('en ANDEN enhed gemt — beskederne går forbi denne', () {
      const k = PushKobling(
          gemtId: andet, enhedensId: id, tilladelse: 'granted');
      expect(k.erKoblet, isFalse);
      expect(k.andenEnhedGemt, isTrue);
      expect(k.overskrift, 'En anden enhed står registreret');
      expect(k.forklaring, contains('anden telefon'));
    });

    test('abonnement men intet gemt — id et nåede aldrig databasen', () {
      const k = PushKobling(enhedensId: id, tilladelse: 'granted');
      expect(k.harAbonnement, isTrue);
      expect(k.erGemt, isFalse);
      expect(k.andenEnhedGemt, isFalse);
      expect(k.overskrift, 'Enheden er tilmeldt, men ikke registreret');
    });

    test('blokeret vejer tungere end alt andet', () {
      const k = PushKobling(
          gemtId: id, enhedensId: id, tilladelse: 'denied', optedIn: false);
      expect(k.erBlokeret, isTrue);
      expect(k.overskrift, 'Notifikationer er blokeret');
    });

    test('den tekniske linje bærer det hele og vælter ikke på korte id er', () {
      const k = PushKobling(
          gemtId: 'kort', enhedensId: id, tilladelse: 'granted',
          optedIn: true, externalId: 'u-1');
      final l = k.teknisk;
      expect(l, contains('tilladelse=granted'));
      expect(l, contains('optedIn=true'));
      expect(l, contains('enhed=aaaaaaaa'));
      expect(l, contains('gemt=kort'), reason: 'substring måtte ikke kaste');
      expect(l, contains('externalId=sat'));
    });

    test('manglende external_id siges ligeud', () {
      const k = PushKobling(enhedensId: id, tilladelse: 'granted');
      expect(k.teknisk, contains('externalId=IKKE SAT'));
    });
  });
}
