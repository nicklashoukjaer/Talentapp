// Vogter over at web-udgaven af platform-laget FAKTISK bliver valgt på web.
//
// Baggrund: den betingede import spurgte efter `dart.library.html`, som er
// falsk i et WebAssembly-build. `flutter build web --wasm` laver både et
// wasm-build og et JS-fallback, så Android Chrome (kan WasmGC) fik
// stubben, hvor platformIsWeb() er false — og appen kaldte derefter
// onesignal_flutter's native MethodChannel inde i en browser:
//
//   MissingPluginException(No implementation found for method
//   OneSignal#requestPermission on channel OneSignal#notifications)
//
// iPhone virkede, fordi Safari uden WasmGC fik JS-fallbacket.
//
// Prøven SKAL derfor køres begge veje. Den er grøn under JS i forvejen —
// det var netop pointen med fejlen — så det er wasm-kørslen der betyder
// noget:
//
//   flutter test --platform chrome        test/platform_web_test.dart
//   flutter test --platform chrome --wasm test/platform_web_test.dart
//
// Kør den kun under wasm, og den ville have været rød før rettelsen.
@TestOn('browser')
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:padel_app/platform_io.dart';

void main() {
  test('platform-laget og oversætteren er enige', () {
    // kIsWeb afgøres af oversætteren og kan ikke tage fejl. Er de to
    // uenige, har den betingede import valgt forkert fil — præcis det der
    // skete under wasm.
    expect(platformIsWeb(), kIsWeb,
        reason: 'den betingede import i platform_io.dart peger forkert');
  });

  test('web-udgaven er valgt — også i et wasm-build', () {
    expect(platformIsWeb(), isTrue,
        reason: 'stubben er valgt: så kalder appen native kode i en browser');
  });

  test('browser-API erne svarer, ikke stubbens tomme værdier', () {
    // Stubben returnerer 'other' og false for alt. Her skal der komme
    // rigtige svar fra browseren.
    expect(platformOS(), isIn(['ios', 'android', 'other']));
    expect(platformKanGenindlaese, isTrue,
        reason: 'stubben kan ikke genindlæse; en browser kan');
  });

  test('localStorage kan skrives og læses', () {
    // Det er den vej invitations-tokenet overlever at Supabase rydder URL en.
    const noegle = 'proeve_platform_web';
    platformStorageSet(noegle, 'virker');
    expect(platformStorageGet(noegle), 'virker');
    platformStorageSet(noegle, '');
    expect(platformStorageGet(noegle), '');
  });

  test('OneSignal-broen kalder JS og ikke en MethodChannel', () async {
    // Uden JS-hjælperne i index.html findes osStartPrompt ikke. Broen skal
    // svare med en grund frem for at kaste — og ALDRIG ramme native kode.
    final svar = await platformOneSignalPromptAndGetId('proeve-bruger')
        .timeout(const Duration(seconds: 5), onTimeout: () =>
            (id: null, grund: 'tidsudloeb', detalje: null, diagnose: null));
    expect(svar.id, isNull);
    expect(svar.grund, isNotNull,
        reason: 'broen skal altid kunne sige hvorfor');
  }, timeout: const Timeout(Duration(seconds: 20)));
}
