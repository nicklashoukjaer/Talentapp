// Auto-split (del af biblioteket padel_app)
part of '../main.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Når en widget går ned
//
// Flutters standard i release er en ANONYM grå flade. Den kostede en hel
// fejlsøgning da afstemningskortet gik ned i sidepanelet: der var ingen
// antydning af at noget var gået galt — det lignede bare et tomt felt.
//
// Her sættes en erstatning der ser ud som resten af appen og siger hvad
// der er sket. Den afløser KUN det der gik ned; resten af skærmen virker
// videre, præcis som før.
// ─────────────────────────────────────────────────────────────────────────────

/// Installeres i main() før runApp.
void opsaetFejlVisning() {
  ErrorWidget.builder = (FlutterErrorDetails detaljer) {
    // Skriv altid til konsollen. I release melder Flutter ikke selv fra,
    // og uden det ville fejlen være usynlig for den der skal rette den.
    debugPrint('Widget-fejl: ${detaljer.exception}');
    return _FejlKort(detaljer: detaljer);
  };
}

class _FejlKort extends StatelessWidget {
  final FlutterErrorDetails detaljer;
  const _FejlKort({required this.detaljer});

  @override
  Widget build(BuildContext context) {
    // En ErrorWidget kan havne hvor som helst i træet — også uden for
    // MaterialApp, hvor hverken Directionality, Material eller tema
    // findes. Derfor sættes de selv, og der bruges ingen widget der
    // kræver en Material-forfader.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (context, rammer) {
          // Gik noget lille ned — et mærke, en knap — er der ikke plads
          // til en besked. Så bliver det et diskret tegn i stedet for en
          // kasse der sprænger layoutet.
          final smal = rammer.maxWidth < 220 || rammer.maxHeight < 72;
          if (smal) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.error_outline, size: 18, color: _gold),
              ),
            );
          }
          return Container(
            // Ikke uendelig: en ErrorWidget arver den plads den gik ned
            // i, og den kan være ubundet i højden.
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _gold.withValues(alpha: 0.45)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline, size: 20, color: _gold),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Noget gik galt her',
                          style: _body(
                              size: 13.5,
                              weight: FontWeight.w700,
                              color: _textPrimary)),
                      const SizedBox(height: 3),
                      Text(
                          'Resten af siden virker. Prøv at genindlæse — '
                          'bliver det ved, så sig til.',
                          style: _body(size: 11.5, color: _textSecondary)),
                      if (platformKanGenindlaese) ...[
                        const SizedBox(height: 10),
                        // GestureDetector, ikke en knap: TextButton og
                        // InkWell kræver en Material-forfader, og den
                        // findes ikke med sikkerhed her.
                        GestureDetector(
                          onTap: platformReload,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 13, vertical: 7),
                            decoration: BoxDecoration(
                              color: _neon.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: _neon.withValues(alpha: 0.55)),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.refresh,
                                      size: 15, color: _neon),
                                  const SizedBox(width: 6),
                                  Text('Genindlæs',
                                      style: _body(
                                          size: 12,
                                          weight: FontWeight.w700,
                                          color: _neon)),
                                ]),
                          ),
                        ),
                      ],
                      // Selve fejlteksten kun under udvikling. Brugeren
                      // skal ikke læse en staksporing, men den der retter
                      // den skal kunne se den uden at bygge om.
                      if (kDebugMode) ...[
                        const SizedBox(height: 10),
                        Text('${detaljer.exception}',
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: _body(size: 10.5, color: _textMuted)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
