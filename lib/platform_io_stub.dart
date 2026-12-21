// Non-web stub used on mobile/desktop, where dart:html is unavailable.
// Storage is kept in memory for the session (the calendar-sync toggle still
// works during the run). File download is a no-op for now; on mobile this
// would typically use share_plus or write to the Downloads folder.
final Map<String, String> _memoryStorage = <String, String>{};

String? platformStorageGet(String key) => _memoryStorage[key];

void platformStorageSet(String key, String value) =>
    _memoryStorage[key] = value;

/// Ingen side at genindlæse i den native app. Fejlkortet skjuler derfor
/// sin knap dér, frem for at tilbyde noget der ikke virker.
bool get platformKanGenindlaese => false;
void platformReload() {}

void platformDownloadText(String filename, String mime, String content) {
  // No-op on non-web. TODO: implement with share_plus / path_provider.
}

// ── PWA-installation: ikke relevant i den native app ──────────────────────────
bool platformIsWeb() => false;
bool platformIsStandalone() => true; // native app = "installeret", vis aldrig banner
String platformOS() => 'other';
bool platformCanInstallPrompt() => false;
void platformTriggerInstall() {}
double platformSafeAreaBottom() => 0.0; // native håndteres af MediaQuery/SafeArea

// OneSignal Web SDK-broen findes kun på web; native bruger onesignal_flutter
// direkte i NotificationService, så her er de blot no-ops.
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

/// Native: onesignal_flutter svarer selv, så der er intet at aflæse her.
PushEnhedStatus platformOneSignalStatus() =>
    (tilladelse: 'mangler', id: null, optedIn: null, externalId: null);

typedef PushPromptSvar = ({
  String? id,
  String? grund,
  String? detalje,
  String? diagnose,
});

Future<PushPromptSvar> platformOneSignalPromptAndGetId(
        String externalId) async =>
    (id: null, grund: 'ikke-web', detalje: null, diagnose: null);
void platformOneSignalIdentify(String externalId) {}
