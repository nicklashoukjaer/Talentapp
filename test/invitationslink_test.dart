// Prøver dialogen med invitationslinket.
//
// Den sagde før "Linket er kopieret" som en påstand: kopieringen skete efter
// et await, hvor browseren har mistet brugerens aktivering, så skrivningen
// kunne blive blokeret i stilhed mens teksten sagde det modsatte. Prøven her
// holder fast i at der FAKTISK bliver skrevet linket til udklipsholderen, og
// at det sker på et tryk.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

void main() {
  const link = 'https://de-talentlose.vercel.app/?invite='
      '3f2504e0-4f89-11d3-9a0c-0305e82c3301';

  /// Opsnapper Clipboard.setData, så vi kan se hvad der blev kopieret.
  List<String> _lytPaaUdklipsholder(WidgetTester tester) {
    final kopieret = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          kopieret.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    return kopieret;
  }

  Future<void> aabn(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                visInvitationsLink(ctx, link: link, hold: 'Talentløse 1'),
            child: const Text('inviter'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('inviter'));
    await tester.pumpAndSettle();
  }

  testWidgets('linket står i dialogen og kan markeres', (tester) async {
    _lytPaaUdklipsholder(tester);
    await aabn(tester);

    expect(find.text('Invitation til Talentløse 1'), findsOneWidget);
    expect(find.text(link), findsOneWidget);
    expect(find.text('Kopiér link'), findsOneWidget);
    // Den gamle påstand må ikke stå der længere.
    expect(find.textContaining('Linket er kopieret'), findsNothing);
  });

  testWidgets('der kopieres først når man trykker — ikke før', (tester) async {
    final kopieret = _lytPaaUdklipsholder(tester);
    await aabn(tester);

    expect(kopieret, isEmpty,
        reason: 'intet må kopieres før brugeren trykker');

    await tester.tap(find.text('Kopiér link'));
    await tester.pumpAndSettle();

    expect(kopieret, [link], reason: 'præcis linket, intet andet');
  });

  testWidgets('knappen kvitterer, og kvitteringen bliver stående',
      (tester) async {
    _lytPaaUdklipsholder(tester);
    await aabn(tester);

    await tester.tap(find.text('Kopiér link'));
    await tester.pumpAndSettle();
    expect(find.text('Kopieret'), findsOneWidget);
    expect(find.text('Kopiér link'), findsNothing);

    // Den fejl jeg selv lavede: stod tilstanden inde i builderen, blev den
    // nulstillet ved hver gentegning, og knappen sagde "Kopiér link" igen.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Kopieret'), findsOneWidget,
        reason: 'kvitteringen må ikke falde tilbage ved næste gentegning');
  });

  testWidgets('man kan kopiere igen uden at lukke dialogen', (tester) async {
    final kopieret = _lytPaaUdklipsholder(tester);
    await aabn(tester);

    await tester.tap(find.text('Kopiér link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kopieret'));
    await tester.pumpAndSettle();

    expect(kopieret, [link, link]);
  });

  testWidgets('dialogen siger hvad linket giver adgang til', (tester) async {
    _lytPaaUdklipsholder(tester);
    await aabn(tester);
    expect(find.textContaining('oprette en bruger'), findsOneWidget);
    expect(find.textContaining('ÉN gang'), findsOneWidget);
  });

  // Uden den linje sender man det gamle link videre i god tro og undrer sig
  // over at det ikke virker.
  testWidgets('dialogen siger at de gamle links er sat ud af kraft',
      (tester) async {
    _lytPaaUdklipsholder(tester);
    await aabn(tester);
    expect(find.textContaining('sat ud af kraft'), findsOneWidget);
    expect(find.textContaining('kun dette, der gælder'), findsOneWidget);
  });
}
