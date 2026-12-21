// Auto-split (del af biblioteket padel_app)
// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
part of '../main.dart';

/// Resultat af [NotificationService.requestPermissionAndSaveToken].
enum PushResult {
  /// Token blev hentet og gemt i Supabase.
  saved,

  /// Brugeren afviste prompten (eller intet id kunne hentes).
  denied,

  /// Intet rigtigt OneSignal App ID er indsat endnu (placeholder).
  notConfigured,

  /// Ingen bruger er logget ind.
  noUser,

  /// Uventet fejl (fx netværk/Supabase).
  error,
}

/// Svaret fra [NotificationService.requestPermissionAndSaveToken].
///
/// Bærer en forklaring med, ikke kun en kategori. Skærmen viste før
/// "Noget gik galt. Prøv igen senere." uanset hvad der var galt — og den
/// besked kan man hverken handle på eller fejlsøge ud fra. De præcise
/// årsager fandtes allerede inde i browseren; de blev bare tabt på vejen.
class PushSvar {
  final PushResult resultat;

  /// Kort kode, fx `forkert-adresse`, `blokeret`, `intet-abonnement`.
  final String? grund;

  /// Forklaringen til brugeren, i hele sætninger.
  final String? detalje;

  /// Browserens tekniske tilstand, til den der skal rette fejlen.
  final String? diagnose;

  const PushSvar(this.resultat, {this.grund, this.detalje, this.diagnose});

  bool get ok => resultat == PushResult.saved;
}

/// Hænger denne enhed sammen med den bruger vi sender til?
///
/// Det var præcis dét der manglede: brugeren slog notifikationer til, id'et
/// blev gemt i profiles.onesignal_id — og alligevel kom der intet, fordi
/// afsendelsen targetede et external_id som OneSignal afviste. Uden en
/// visning af koblingen kan man ikke se forskel på "ikke tilmeldt" og
/// "tilmeldt, men vi sender til noget andet".
class PushKobling {
  /// Abonnements-id'et vi har gemt i databasen. Null = intet gemt.
  final String? gemtId;

  /// Abonnements-id'et for NETOP denne browser. Null = intet abonnement.
  final String? enhedensId;

  /// `granted`, `denied`, `default` eller `mangler`.
  final String tilladelse;
  final bool? optedIn;
  final String? externalId;

  const PushKobling({
    this.gemtId,
    this.enhedensId,
    this.tilladelse = 'mangler',
    this.optedIn,
    this.externalId,
  });

  bool get erBlokeret => tilladelse == 'denied';
  bool get harAbonnement => (enhedensId ?? '').isNotEmpty;
  bool get erGemt => (gemtId ?? '').isNotEmpty;

  /// Enheden er tilmeldt OG det er dens id vi sender til.
  bool get erKoblet => harAbonnement && gemtId == enhedensId;

  /// Tilmeldt, men vi har et ANDET id gemt — typisk en gammel telefon eller
  /// en anden browser. Beskederne går til den, ikke til denne.
  bool get andenEnhedGemt => harAbonnement && erGemt && gemtId != enhedensId;

  String get overskrift {
    if (erBlokeret) return 'Notifikationer er blokeret';
    if (erKoblet) return 'Denne enhed modtager notifikationer';
    if (andenEnhedGemt) return 'En anden enhed står registreret';
    if (harAbonnement) return 'Enheden er tilmeldt, men ikke registreret';
    return 'Denne enhed er ikke tilmeldt';
  }

  String get forklaring {
    if (erBlokeret) {
      return 'Browseren eller telefonen har blokeret notifikationer for '
          'appen. Slå dem til i indstillingerne og tryk Forny.';
    }
    if (erKoblet) return 'Alt er som det skal være.';
    if (andenEnhedGemt) {
      return 'Beskederne bliver sendt til en anden telefon eller browser. '
          'Tryk Forny, så er det denne enhed der får dem.';
    }
    if (harAbonnement) {
      return 'Enheden har et abonnement, men det nåede aldrig databasen — '
          'så der bliver ikke sendt til den. Tryk Forny.';
    }
    return 'Tryk "Aktivér notifikationer" for at få besked om træninger, '
        'kampe, afstemninger og bøder.';
  }

  /// Kort form af et id. substring ville kaste på noget kortere end otte
  /// tegn, og en fejlsøgningslinje må aldrig være det der vælter skærmen.
  static String _kort(String? s) {
    if (s == null || s.isEmpty) return 'ingen';
    return s.length <= 8 ? s : s.substring(0, 8);
  }

  /// Linjen til fejlsøgning. Samme tanke som diagnosen på fejlkortet.
  String get teknisk => 'tilladelse=$tilladelse'
      ', optedIn=$optedIn'
      ', enhed=${_kort(enhedensId)}'
      ', gemt=${_kort(gemtId)}'
      ', externalId=${(externalId ?? '').isEmpty ? 'IKKE SAT' : 'sat'}';
}

// ─────────────────────────────────────────────────────────────────────────────
// NotificationService — push-notifikationer via OneSignal.
//
// VIGTIGT — to platforme, to veje:
//   • Native (Android/iOS): bruger onesignal_flutter-pakken direkte herunder.
//   • Web/PWA (jeres Vercel-deploy): onesignal_flutter virker IKKE på web, så
//     web-push kører via OneSignal Web SDK indlæst i web/index.html. Denne
//     service kalder så blot JS-broen i platform_io_web.dart.
//
// App ID'et skal stå to steder med samme værdi: _appId herunder OG appId i
// web/index.html. (Worker-filen henter SDK'et fra CDN og har intet ID.)
// ─────────────────────────────────────────────────────────────────────────────
class NotificationService {
  NotificationService._();

  /// Kører vi i en browser?
  ///
  /// `kIsWeb` og IKKE `platformIsWeb()`. Den sidste kommer fra den betingede
  /// import, og netop DEN tog fejl under wasm: dart:html findes ikke der, så
  /// stubben blev valgt, platformIsWeb() svarede false, og appen kaldte
  /// onesignal_flutter's native MethodChannel inde i Android Chrome:
  ///
  ///   MissingPluginException(No implementation found for method
  ///   OneSignal#requestPermission on channel OneSignal#notifications)
  ///
  /// kIsWeb afgøres af oversætteren selv og kan ikke tage fejl af det. Den
  /// betingede import er rettet, men netop her — hvor en forkert gæt rammer
  /// native kode der ikke findes — spørger vi det der ikke kan gå galt.
  static bool get _erWeb => kIsWeb;

  /// OneSignal App ID — find det i OneSignal-dashboardet:
  /// Settings → Keys & IDs → "OneSignal App ID".
  static const String _appId = 'b404a88c-5684-4650-bff4-a72d84892a00';

  /// True når et rigtigt App ID er indsat (undgår crash/no-op under udvikling).
  static bool get isConfigured => _appId != 'DIT-ONESIGNAL-APP-ID';

  static bool _initialized = false;

  /// Kald én gang ved app-start (efter Supabase.initialize, i main()).
  static Future<void> init() async {
    if (_initialized || !isConfigured) return;
    _initialized = true;

    if (_erWeb) {
      // Web-push initialiseres i web/index.html (OneSignal Web SDK) ved
      // sideindlæsning — der er intet at gøre her.
      return;
    }

    OneSignal.Debug.setLogLevel(OSLogLevel.warn);
    OneSignal.initialize(_appId);
  }

  /// Knytter den loggede bruger til OneSignal som `external_id` — UDEN at vise
  /// nogen prompt. Kaldes når man er logget ind, så vi senere kan sende
  /// målrettet push (fx bøder) til netop denne bruger via deres Supabase-id.
  /// Selve "vil du tillade?"-spørgsmålet håndteres af OneSignals slide-prompt
  /// (eller knappen i Profil) — vi spørger aldrig automatisk her.
  static Future<void> identify(String userId) async {
    if (!isConfigured) return;
    try {
      if (_erWeb) {
        platformOneSignalIdentify(userId);
      } else {
        OneSignal.login(userId);
      }
    } catch (e) {
      debugPrint('NotificationService: identify fejlede: $e');
    }
  }

  /// Hænger denne enhed sammen med den bruger vi sender til?
  ///
  /// Spørger hverken om tilladelse eller viser noget. Kaldes når
  /// Profil-fanen åbnes, så tilstanden kan vises frem for at skulle gættes.
  static Future<PushKobling> hentKobling() async {
    final user = supabase.auth.currentUser;
    if (user == null) return const PushKobling();

    String? gemt;
    try {
      final r = await supabase
          .from('profiles')
          .select('onesignal_id')
          .eq('id', user.id)
          .maybeSingle();
      gemt = r?['onesignal_id'] as String?;
    } catch (e) {
      debugPrint('NotificationService: kunne ikke læse onesignal_id: $e');
    }

    if (!_erWeb) {
      // Native: pakken svarer selv.
      try {
        return PushKobling(
          gemtId: gemt,
          enhedensId: OneSignal.User.pushSubscription.id,
          optedIn: OneSignal.User.pushSubscription.optedIn,
          tilladelse:
              OneSignal.Notifications.permission ? 'granted' : 'default',
        );
      } catch (_) {
        return PushKobling(gemtId: gemt);
      }
    }

    final s = platformOneSignalStatus();
    return PushKobling(
      gemtId: gemt,
      enhedensId: s.id,
      tilladelse: s.tilladelse,
      optedIn: s.optedIn,
      externalId: s.externalId,
    );
  }

  /// Prompter brugeren for push-tilladelse og gemmer — hvis de siger ja —
  /// deres OneSignal subscription-id i Supabase 'profiles.onesignal_id', så
  /// backenden ved hvilken telefon/browser der hører til hvilken bruger.
  ///
  /// Kaldes "fire-and-forget" i baggrunden når en bruger er logget ind (så de
  /// bliver spurgt på et naturligt tidspunkt) — og fra "Aktivér
  /// notifikationer"-knappen i Profil-fanen, hvor returværdien bruges til at
  /// vise feedback. Fejler aldrig hårdt: push er "nice to have" og må aldrig
  /// vælte UI'et.
  static Future<PushSvar> requestPermissionAndSaveToken() async {
    if (!isConfigured) return const PushSvar(PushResult.notConfigured);
    final user = supabase.auth.currentUser;
    if (user == null) return const PushSvar(PushResult.noUser);

    try {
      String? subId;
      String? grund;
      String? detalje;
      String? diagnose;

      if (_erWeb) {
        // Web: JS-broen logger ind, viser prompten og venter på subscription-id.
        final svar = await platformOneSignalPromptAndGetId(user.id);
        subId = svar.id;
        grund = svar.grund;
        detalje = svar.detalje;
        diagnose = svar.diagnose;
      } else {
        // Native: knyt OneSignal-bruger til vores Supabase-bruger-id…
        OneSignal.login(user.id);
        // …vis system-prompten (true = fallback hvis tidligere afvist)…
        final accepted = await OneSignal.Notifications.requestPermission(true);
        if (!accepted) {
          return const PushSvar(PushResult.denied,
              grund: 'afvist',
              detalje: 'Tilladelsen blev ikke givet. Du kan slå den til under '
                  'telefonens indstillinger for appen.');
        }
        // …id'et er ikke altid klar straks efter ja; prøv et par gange.
        for (var i = 0; i < 6; i++) {
          subId = OneSignal.User.pushSubscription.id;
          if (subId != null && subId.isNotEmpty) break;
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
      }

      if (subId == null || subId.isEmpty) {
        return PushSvar(PushResult.denied,
            grund: grund ?? 'intet-abonnement',
            detalje: detalje ??
                'Browseren fuldførte ikke tilmeldingen til notifikationer.',
            diagnose: diagnose);
      }

      // Selve skrivningen er en SELVSTÆNDIG fejlkilde. Slog den fejl, var
      // tilmeldingen i browseren lykkedes — det skal ikke se ud som om
      // brugeren sagde nej.
      try {
        await supabase
            .from('profiles')
            .update({'onesignal_id': subId})
            .eq('id', user.id);
      } catch (e) {
        debugPrint('NotificationService: kunne ikke gemme push-id: $e');
        return PushSvar(PushResult.error,
            grund: 'kunne-ikke-gemmes',
            detalje: 'Notifikationer blev slået til i browseren, men id\'et '
                'kunne ikke gemmes i databasen. Prøv igen om lidt.',
            diagnose: '$e');
      }
      return PushSvar(PushResult.saved, diagnose: diagnose);
    } catch (e) {
      debugPrint('NotificationService: push-token kunne ikke gemmes: $e');
      return PushSvar(PushResult.error,
          grund: 'undtagelse', detalje: 'Uventet fejl undervejs.',
          diagnose: '$e');
    }
  }
}
