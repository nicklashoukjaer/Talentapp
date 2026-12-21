// Web-udgaven, bygget på dart:js_interop og package:web.
//
// VIGTIGT — hvorfor ikke dart:html:
//
// Filen brugte dart:html og dart:js, og den betingede import i
// platform_io.dart spurgte efter `dart.library.html`. Det er sandt når
// Flutter oversætter til JavaScript, men FALSK i et WebAssembly-build —
// dart:html findes ikke under wasm.
//
// `flutter build web --wasm` laver BEGGE dele: et wasm-build og et
// JS-fallback. Browseren vælger selv. Resultatet var at Android Chrome, som
// kan WasmGC, fik wasm-udgaven og dermed STUBBEN, hvor platformIsWeb() er
// false. Appen gik så ad den native vej og kaldte onesignal_flutter's
// MethodChannel, som ikke findes på web:
//
//   MissingPluginException(No implementation found for method
//   OneSignal#requestPermission on channel OneSignal#notifications)
//
// Og iPhone virkede, fordi Safari uden WasmGC fik JS-fallbacket, hvor
// dart:html findes. Samme kode, to udfald, afhængigt af browserens
// wasm-understøttelse.
//
// dart:js_interop og package:web virker under begge oversættere, og
// betingelsen hedder nu `dart.library.js_interop`.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

// ── Småting oven på JS ────────────────────────────────────────────────────

/// Læser en global JS-variabel som streng. Null når den mangler, er tom
/// eller bogstaveligt talt er "null".
String? _globalStr(String navn) {
  try {
    final v = web.window.getProperty<JSAny?>(navn.toJS)?.dartify();
    if (v == null) return null;
    final s = v.toString();
    return (s.isEmpty || s == 'null') ? null : s;
  } catch (_) {
    return null;
  }
}

/// Kalder en global JS-funktion. Fejler stille — JS-hjælperne i index.html
/// er altid "nice to have", aldrig en forudsætning for at appen kan køre.
void _kald(String navn, [JSAny? arg]) {
  try {
    if (arg == null) {
      web.window.callMethod<JSAny?>(navn.toJS);
    } else {
      web.window.callMethod<JSAny?>(navn.toJS, arg);
    }
  } catch (_) {}
}

// ── Lager ─────────────────────────────────────────────────────────────────

String? platformStorageGet(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    // Privat tilstand og blokerede cookies får localStorage til at kaste.
    return null;
  }
}

void platformStorageSet(String key, String value) {
  try {
    web.window.localStorage.setItem(key, value);
  } catch (_) {}
}

/// Genindlæser siden. Eneste måde at komme videre på når en widget er
/// gået ned: træet kan ikke bygges om indefra fra en ErrorWidget.
bool get platformKanGenindlaese => true;
void platformReload() => web.window.location.reload();

/// Starter et browser-download af [content] som en fil ved navn [filename].
void platformDownloadText(String filename, String mime, String content) {
  final blob = web.Blob(
    [content.toJS].toJS,
    web.BlobPropertyBag(type: mime),
  );
  final url = web.URL.createObjectURL(blob);
  final a = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename;
  a.click();
  web.URL.revokeObjectURL(url);
}

// ── Platform ──────────────────────────────────────────────────────────────

bool platformIsWeb() => true;

/// True hvis appen allerede kører som installeret PWA (standalone).
bool platformIsStandalone() {
  try {
    if (web.window.matchMedia('(display-mode: standalone)').matches) return true;
  } catch (_) {}
  try {
    // iOS Safari: navigator.standalone findes ikke i nogen standard, så den
    // læses løst.
    final v = web.window.navigator.getProperty<JSAny?>('standalone'.toJS);
    if (v != null && v.dartify() == true) return true;
  } catch (_) {}
  return false;
}

/// 'ios' | 'android' | 'other' ud fra user agent.
String platformOS() {
  final ua = web.window.navigator.userAgent.toLowerCase();
  if (ua.contains('iphone') || ua.contains('ipad') || ua.contains('ipod')) {
    return 'ios';
  }
  if (ua.contains('android')) return 'android';
  return 'other';
}

/// Android Chrome: er der et fanget 'beforeinstallprompt'-event klar?
bool platformCanInstallPrompt() {
  try {
    return web.window.getProperty<JSAny?>('_deferredPrompt'.toJS) != null;
  } catch (_) {
    return false;
  }
}

/// Trigger den native Android-installationsdialog (via index.html-hook).
void platformTriggerInstall() => _kald('triggerInstall');

/// Telefonens safe-area-inset-bottom i px (målt i index.html). 0 hvis ingen.
double platformSafeAreaBottom() {
  final s = _globalStr('__safeAreaInsetBottom');
  return s == null ? 0.0 : (double.tryParse(s) ?? 0.0);
}

// ── OneSignal Web SDK-bro (kun web) ───────────────────────────────────────

/// Knytter brugeren til OneSignal (external_id) uden prompt. JS-helper i
/// web/index.html.
void platformOneSignalIdentify(String externalId) =>
    _kald('osIdentify', externalId.toJS);

/// Enhedens tilstand hos OneSignal, aflæst uden at spørge brugeren om noget.
typedef PushEnhedStatus = ({
  /// `granted`, `denied`, `default` eller `mangler`.
  String tilladelse,

  /// Abonnements-id'et for NETOP denne browser. Null = intet abonnement.
  String? id,

  /// Er abonnementet aktivt hos OneSignal?
  bool? optedIn,

  /// Det external_id enheden er koblet til. Det er DEN kobling afsendelsen
  /// brugte før, og som OneSignal afviste — så den er værd at kunne se.
  String? externalId,
});

/// Læser status fra JS-hjælperen osStatus i web/index.html.
PushEnhedStatus platformOneSignalStatus() {
  try {
    final o = web.window.callMethod<JSObject?>('osStatus'.toJS);
    if (o == null) {
      return (
        tilladelse: 'mangler',
        id: null,
        optedIn: null,
        externalId: null
      );
    }
    String? s(String navn) {
      final v = o.getProperty<JSAny?>(navn.toJS)?.dartify();
      if (v == null) return null;
      final tekst = v.toString();
      return (tekst.isEmpty || tekst == 'null') ? null : tekst;
    }

    final opt = o.getProperty<JSAny?>('optedIn'.toJS)?.dartify();
    return (
      tilladelse: s('tilladelse') ?? 'mangler',
      id: s('id'),
      optedIn: opt is bool ? opt : null,
      externalId: s('externalId'),
    );
  } catch (_) {
    return (tilladelse: 'mangler', id: null, optedIn: null, externalId: null);
  }
}

/// Hvad kom der ud af at bede om push-tilladelse i browseren?
///
/// [grund] er en kort kode ('forkert-adresse', 'blokeret', 'intet-abonnement'
/// …) og [detalje] den forklaring brugeren fik at se. De to følger med, så
/// appen kan vise HVAD der gik galt frem for "noget gik galt".
typedef PushPromptSvar = ({
  String? id,
  String? grund,
  String? detalje,
  String? diagnose,
});

/// JS-hjælperne (osStartPrompt + osPushResult) er defineret i web/index.html.
/// Vi starter prompten og poller resultatet, så vi slipper for at vente på en
/// JS-Promise.
Future<PushPromptSvar> platformOneSignalPromptAndGetId(
    String externalId) async {
  String? felt(JSObject o, String navn) {
    try {
      final v = o.getProperty<JSAny?>(navn.toJS)?.dartify();
      if (v == null) return null;
      final s = v.toString();
      return (s.isEmpty || s == 'null') ? null : s;
    } catch (_) {
      return null;
    }
  }

  try {
    _kald('osStartPrompt', externalId.toJS);
    // Vent op til ~90s: brugeren skal nå at trykke "Tillad" i overlayet OG
    // svare på browserens egen native popup, før id'et registreres. Terminér
    // ved 'done' (svar afgivet) eller 'blocked' (browseren har blokeret).
    for (var i = 0; i < 180; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final res = web.window.getProperty<JSObject?>('osPushResult'.toJS);
      if (res == null) continue;
      final status = felt(res, 'status');
      if (status == 'done' || status == 'blocked') {
        return (
          id: felt(res, 'id'),
          grund: felt(res, 'grund'),
          detalje: felt(res, 'detalje'),
          diagnose: felt(res, 'diagnose'),
        );
      }
    }
    // Hverken ja eller nej inden for 90 sekunder.
    return (
      id: null,
      grund: 'intet-svar',
      detalje: 'Der kom ikke noget svar fra browseren inden for 90 sekunder.',
      diagnose: null,
    );
  } catch (e) {
    return (
      id: null,
      grund: 'bro-fejl',
      detalje: 'Kunne ikke tale med browserens notifikations-kode: $e',
      diagnose: null,
    );
  }
}
