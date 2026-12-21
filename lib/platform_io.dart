// Platform-abstraktion: vælger web-udgaven når der oversættes til web, og
// stubben på mobil/desktop hvor browser-API'erne ikke findes.
// Brug i appen: `import 'platform_io.dart';`
//
// Betingelsen er `dart.library.js_interop` og IKKE `dart.library.html`.
// dart:html findes ikke i et WebAssembly-build, så den gamle betingelse var
// falsk under wasm — og wasm-bygget valgte stubben, hvor platformIsWeb()
// returnerer false. Appen kaldte derfor onesignal_flutter's native
// MethodChannel inde i en browser og fik MissingPluginException. Se den
// lange forklaring i platform_io_web.dart.
//
// js_interop findes under BEGGE oversættere, og kun dér.
export 'platform_io_stub.dart'
    if (dart.library.js_interop) 'platform_io_web.dart';
