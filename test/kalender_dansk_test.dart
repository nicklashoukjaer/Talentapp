// Prøver at kalenderen er dansk og begynder på mandag.
//
// Det er værd at have en prøve på, fordi det ikke fejler støjende: uden
// lokalisering falder Flutter tilbage på amerikansk engelsk, og så står
// der "November 2026" med ugen begyndende på søndag. Det ser ud som en
// bevidst beslutning indtil nogen ser efter.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/main.dart';

/// Appens egen opsætning, som den står i PadelApp.
Widget _iAppen(Widget barn, {ThemeData? tema}) => MaterialApp(
      theme: tema,
      locale: const Locale('da'),
      supportedLocales: const [Locale('da')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: barn),
    );

/// WCAG-kontrast mellem to farver. 4,5:1 er grænsen for almindelig tekst.
double _kontrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hoej = la > lb ? la : lb;
  final lav = la > lb ? lb : la;
  return (hoej + 0.05) / (lav + 0.05);
}

void main() {
  group('de danske localizations', () {
    test('ugen begynder på mandag', () async {
      final loc =
          await GlobalMaterialLocalizations.delegate.load(const Locale('da'));
      // 0 ville være søndag. Ugestarten følger sproget — den sættes ikke
      // særskilt — så det er DEN her værdi der flyttede ugedagsrækken.
      expect(loc.firstDayOfWeekIndex, 1);
    });

    test('ugedage og måneder er på dansk', () async {
      final loc =
          await GlobalMaterialLocalizations.delegate.load(const Locale('da'));
      expect(loc.narrowWeekdays, ['S', 'M', 'T', 'O', 'T', 'F', 'L']);
      expect(loc.formatMonthYear(DateTime(2026, 11, 1)), 'november 2026');
      expect(loc.formatFullDate(DateTime(2026, 11, 29)),
          'søndag den 29. november 2026');
    });
  });

  group('kalenderen på skærmen', () {
    testWidgets('måneden står på dansk', (tester) async {
      await tester.pumpWidget(_iAppen(CalendarDatePicker(
        initialDate: DateTime(2026, 11, 29),
        firstDate: DateTime(2026, 1, 1),
        lastDate: DateTime(2027, 12, 31),
        onDateChanged: (_) {},
      )));
      expect(find.text('november 2026'), findsOneWidget);
      expect(find.text('November 2026'), findsNothing);
    });

    testWidgets('ugedagsrækken går fra mandag til søndag', (tester) async {
      await tester.pumpWidget(_iAppen(CalendarDatePicker(
        initialDate: DateTime(2026, 11, 29),
        firstDate: DateTime(2026, 1, 1),
        lastDate: DateTime(2027, 12, 31),
        onDateChanged: (_) {},
      )));

      // Ugedagene er de eneste enkeltbogstaver på skærmen; datoerne er
      // tal. De læses i den rækkefølge de STÅR, fra venstre mod højre, så
      // prøven ikke bare gentager narrowWeekdays-listen.
      final bogstaver = <({double x, String tekst})>[];
      for (final e in find.byType(Text).evaluate()) {
        final t = (e.widget as Text).data;
        if (t == null || !RegExp(r'^[A-ZÆØÅ]$').hasMatch(t)) continue;
        bogstaver.add((x: tester.getTopLeft(find.byWidget(e.widget)).dx, tekst: t));
      }
      bogstaver.sort((a, b) => a.x.compareTo(b.x));

      expect(bogstaver.map((b) => b.tekst).toList(),
          ['M', 'T', 'O', 'T', 'F', 'L', 'S']);
    });
  });

  group('kalenderens farver', () {
    // Den valgte dag tegnes med primary som baggrund. M3 lægger
    // onPrimary ovenpå, og i vores tema er det hvid — 3,4:1 på #E8622C.
    const accent = Color(0xFFE8622C);
    final scheme =
        ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark)
            .copyWith(primary: accent);

    test('den gamle kombination ville ikke have holdt', () {
      expect(_kontrast(Colors.white, accent), lessThan(4.5),
          reason: 'hvid på orange er grunden til at der skulle gøres noget');
    });

    test('den valgte dag er læsbar', () {
      final tema = kalenderTema(scheme);
      final paaValgt =
          tema.dayForegroundColor!.resolve({WidgetState.selected})!;
      expect(_kontrast(paaValgt, accent), greaterThanOrEqualTo(4.5));
    });

    test('dagens dato er læsbar både valgt og ikke valgt', () {
      final tema = kalenderTema(scheme);
      final valgt = tema.todayForegroundColor!.resolve({WidgetState.selected})!;
      final fri = tema.todayForegroundColor!.resolve(const {})!;
      expect(_kontrast(valgt, accent), greaterThanOrEqualTo(4.5));
      // Ikke valgt står den på kortets flade med orange ring om.
      expect(_kontrast(fri, scheme.surface), greaterThanOrEqualTo(3.0));
    });

    test('en almindelig dag står på kortets egen flade', () {
      final tema = kalenderTema(scheme);
      final dag = tema.dayForegroundColor!.resolve(const {})!;
      expect(dag, scheme.onSurface);
      expect(tema.backgroundColor, scheme.surface,
          reason: 'kalenderen skal have samme flade som resten af appen');
      // Ingen M3-tone oven i vores egne farver.
      expect(tema.surfaceTintColor, Colors.transparent);
    });
  });
}
