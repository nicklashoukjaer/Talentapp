// Prøver erstatningen for Flutters anonyme grå fejlflade af.
//
// Den kan kun eftervises ved at lade noget gå ned med vilje — og netop
// derfor er den værd at have en test på: man opdager aldrig ved et
// tilfælde at den er holdt op med at virke.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

/// Går ned under build, som afstemningskortet gjorde.
class _Spraenger extends StatelessWidget {
  const _Spraenger();
  @override
  Widget build(BuildContext context) => throw StateError('med vilje');
}

Widget _iRamme({required double bredde, required double hoejde}) =>
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: bredde,
            height: hoejde,
            child: const _Spraenger(),
          ),
        ),
      ),
    );

void main() {
  setUp(opsaetFejlVisning);

  testWidgets('en widget der går ned bliver til fejlkortet', (tester) async {
    await tester.pumpWidget(_iRamme(bredde: 400, hoejde: 200));
    expect(tester.takeException(), isStateError);

    expect(find.text('Noget gik galt her'), findsOneWidget);
    expect(find.text('Genindlæs'), findsOneWidget);
  });

  testWidgets('resten af skærmen overlever', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: const [
          Text('Dette skal stadig stå'),
          SizedBox(width: 400, height: 200, child: _Spraenger()),
        ]),
      ),
    ));
    expect(tester.takeException(), isStateError);

    expect(find.text('Dette skal stadig stå'), findsOneWidget);
    expect(find.text('Noget gik galt her'), findsOneWidget);
  });

  testWidgets('et lille felt får kun et tegn, ikke en kasse', (tester) async {
    await tester.pumpWidget(_iRamme(bredde: 40, hoejde: 20));
    expect(tester.takeException(), isStateError);

    // Ingen tekst — der er ikke plads — men en markering skal der være.
    expect(find.text('Noget gik galt her'), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });
}
