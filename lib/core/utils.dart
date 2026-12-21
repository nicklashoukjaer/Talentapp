// Auto-split (del af biblioteket padel_app)
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
part of '../main.dart';

/// Genererer en tilfældig UUID v4 (til fx serie-id på gentagne begivenheder).
String genUuidV4() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variant
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  return '${h(0)}${h(1)}${h(2)}${h(3)}-${h(4)}${h(5)}-${h(6)}${h(7)}-'
      '${h(8)}${h(9)}-${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
}

String _fmtDate(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)}.${l.year}';
}

String _fmtDateTime(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)}.${l.year} ${two(l.hour)}:${two(l.minute)}';
}

// ─────────────────────────────────────────────────────────────────────────────
// Invitations-links
// ─────────────────────────────────────────────────────────────────────────────

/// Token'et fra et invitations-link, eller null hvis der ikke er et gyldigt.
///
/// Linket ser sådan ud: `https://…/?invite=<uuid>`. Tokenet valideres HER og
/// ikke i databasen, fordi en forvansket adresse — et afkortet link i en
/// sms, et ekstra tegn fra en mail-klient — ellers gav en rå Postgres-fejl
/// om ugyldig uuid-syntaks oppe i ansigtet på den der skulle oprette sig.
///
/// Lagt uden for main() så den kan prøves af: det er den eneste del af
/// flowet der kan læse en adresse forkert.
String? inviteTokenFra(Uri url) {
  final raa = url.queryParameters['invite']?.trim();
  if (raa == null || raa.isEmpty) return null;
  return erUuid(raa) ? raa : null;
}

/// Ser teksten ud som et uuid? Otte-fire-fire-fire-tolv hexadecimaler.
bool erUuid(String s) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
        r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
    .hasMatch(s);

const _ugedage = [
  'mandag', 'tirsdag', 'onsdag', 'torsdag', 'fredag', 'lørdag', 'søndag'
];

/// "onsdag 26.08.2026" — ugedagen er det man planlægger efter, så den står
/// først. DateTime.weekday er 1..7 med mandag som 1.
String _fmtDatoMedUgedag(DateTime d) {
  final l = d.toLocal();
  return '${_ugedage[l.weekday - 1]} ${_fmtDate(l)}';
}

/// Formatering af en afstemnings-mulighed. Heldags-muligheder har ikke noget
/// meningsfuldt klokkeslæt (gemt som 00:00), så der vises kun datoen.
/// Ugedagen skrives altid på: skal man vælge kampdage, er det den man kigger
/// efter — ikke datotallet.
String _fmtOption(DateTime d, {required bool heldags}) => heldags
    ? _fmtDatoMedUgedag(d)
    : '${_fmtDatoMedUgedag(d)} ${_fmtTime(d)}';

/// Læser heldags-flaget af en poll_options-række (mangler på gamle rækker).
bool _optionHeldags(Map<String, dynamic> o) => o['heldags'] == true;

/// Flytter et tidspunkt et antal KALENDERDAGE, med klokkeslættet i behold.
///
/// `DateTime.add(Duration(days: 7))` lægger 168 TIMER til, ikke en uge.
/// Det er to forskellige ting når sommertiden skifter undervejs: en
/// træning kl. 19.30 om torsdagen blev til 18.30 fra den sidste søndag i
/// oktober, fordi det absolutte tidspunkt stod fast mens uret flyttede
/// sig.
///
/// DateTime-konstruktøren regner i kalender: den normaliserer selv
/// dag-overløb og bruger den NYE datos tidszone-forskydning, så
/// klokkeslættet står fast hele serien igennem.
DateTime flytDage(DateTime t, int dage) => DateTime(
    t.year, t.month, t.day + dage, t.hour, t.minute, t.second);

String _fmtTime(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

/// Kompakt "for X tid siden" + dato/klokkeslæt — admin kan se hvornår
/// status sidst blev sat (især når en spiller har sendt afbud).
String _fmtRelative(DateTime t) {
  final l = t.toLocal();
  final diff = DateTime.now().difference(l);
  String stamp;
  String two(int n) => n.toString().padLeft(2, '0');
  if (diff.inSeconds < 60) {
    stamp = 'lige nu';
  } else if (diff.inMinutes < 60) {
    stamp = '${diff.inMinutes} min siden';
  } else if (diff.inHours < 24) {
    stamp = '${diff.inHours} t siden';
  } else if (diff.inDays < 7) {
    stamp = '${diff.inDays} d siden';
  } else {
    stamp = '${two(l.day)}.${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }
  return '· $stamp';
}

/// øre → "X kr" (heltal) eller "X,YZ kr" hvis der er decimaler
String _fmtKr(int oere) {
  if (oere == 0) return '0 kr';
  if (oere % 100 == 0) return '${oere ~/ 100} kr';
  final kr = oere / 100;
  return '${kr.toStringAsFixed(2).replaceAll('.', ',')} kr';
}

void _snack(BuildContext ctx, String text, Color color) {
  ScaffoldMessenger.of(ctx).showSnackBar(
    SnackBar(content: Text(text), backgroundColor: color),
  );
}

/// Puls-skeleton-blok til loading-tilstande (i stedet for en spinner på tom flade).
class _Skeleton extends StatefulWidget {
  final double height;
  final double width;
  final double radius;
  const _Skeleton({this.height = 14, this.width = double.infinity, this.radius = 8});
  @override
  State<_Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<_Skeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(
          color: Color.lerp(_surfaceDark, _surfaceElevated, _c.value),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// Nogle kort-formede skeletons — samme form som rigtige kort.
Widget _skeletonCards({int count = 4}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < count; i++)
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderSubtle),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Skeleton(height: 12, width: 90, radius: 999),
              SizedBox(height: 14),
              _Skeleton(height: 18, width: 170),
              SizedBox(height: 8),
              _Skeleton(height: 12, width: 230),
              SizedBox(height: 16),
              Row(children: [
                Expanded(child: _Skeleton(height: 42, radius: 12)),
                SizedBox(width: 8),
                Expanded(child: _Skeleton(height: 42, radius: 12)),
              ]),
            ],
          ),
        ),
    ],
  );
}

/// Loading-skærm med skeleton-kort (i stedet for en spinner på tom flade).
Widget _loadingSkeleton() => ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: _skeletonCards(),
          ),
        ),
      ],
    );

/// Rolig tom-tilstand: ikon + titel + evt. undertekst.
class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  const _EmptyState({required this.icon, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: _textMuted),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!,
                textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String       error;
  final VoidCallback onRetry;
  const _ErrorView({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Prøv igen')),
          ],
        ),
      ),
    );
  }
}

class _MissingEnvApp extends StatelessWidget {
  const _MissingEnvApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.warning_amber_rounded, size: 64, color: Colors.orange),
                const SizedBox(height: 16),
                const Text('SUPABASE_URL og SUPABASE_ANON_KEY mangler',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center),
                const SizedBox(height: 8),
                const Text('Start appen med --dart-define for begge nøgler.',
                    textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hvor meget et ark eller en dialog selv skal løfte sig for tastaturet.
///
/// På iOS flytter WebKit SELV hele visningen op når tastaturet kommer frem.
/// Lagde vi `viewInsets.bottom` oveni, blev der kompenseret to gange, og
/// arket røg helt op under topbaren med tekstfeltet ude af syne — det var
/// den rigtige årsag til at gæste-dialogen "forsvandt".
///
/// Derfor 0 på iOS, hvor browseren klarer det, og den faktiske højde alle
/// andre steder, hvor den ikke gør.
/// Pakker en centreret dialog, så den ikke flytter sig selv for tastaturet
/// på iOS. Flutters `Dialog` lægger selv `viewInsets` ind som luft, og
/// oveni WebKits egen forskydning ender dialogen oppe under topbaren.
///
/// Uden for iOS returneres dialogen uændret.
Widget fastDialog(BuildContext context, Widget dialog) {
  if (!(platformIsWeb() && platformOS() == 'ios')) return dialog;
  return MediaQuery.removeViewInsets(
    context: context,
    removeBottom: true,
    child: dialog,
  );
}

double keyboardLoft(BuildContext context) {
  if (platformIsWeb() && platformOS() == 'ios') return 0;
  return MediaQuery.of(context).viewInsets.bottom;
}
