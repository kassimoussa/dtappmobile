# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a Flutter mobile application for DT Mobile (Djibouti Telecom) that provides telecommunication services including:
- Phone number authentication via OTP
- Balance checking and management
- Forfait (package) purchasing and management
- Money transfers and credit transfers
- Refill services via voucher codes

The app is built for the Djibouti telecommunications market with specific integrations for Djibouti Telecom's backend systems.

## Development Commands

### Flutter Commands
```bash
# Install dependencies
flutter pub get

# Run the app in debug mode
flutter run

# Build for Android
flutter build apk

# Build for iOS
flutter build ios

# Run tests
flutter test

# Analyze code for linting issues
flutter analyze

# Format code
dart format .
```

### Linting and Code Quality
The project uses `flutter_lints` for code analysis. Configuration is in `analysis_options.yaml`.

## Architecture Overview

### Core Architecture Patterns
- **Service Layer Pattern**: Business logic is separated into service classes in `lib/services/`
- **Session Management**: Sophisticated user session handling with automatic expiration (5 minutes of inactivity)
- **Responsive Design**: Custom responsive sizing system that adapts to different screen sizes
- **State Management**: Built-in Flutter state management with StatefulWidget pattern
- **API Integration**: HTTP-based API calls to backend services with proper error handling

### Project Structure
```
lib/
├── constants/          # App-wide constants (themes, colors, spacing)
├── enums/             # Enumerations for type safety
├── extensions/        # Dart extensions (color utilities)
├── models/            # Data models (Forfait, Transaction, etc.)
├── routes/            # Custom route transitions and navigation
├── screens/           # UI screens organized by feature
├── services/          # Business logic and API services
├── utils/             # Utility functions (validation, responsive)
├── widgets/           # Reusable UI components
└── main.dart          # App entry point with lifecycle management
```

### Key Architectural Components

#### Session Management System
The app implements a sophisticated session management system in `UserSession` (`lib/services/user_session.dart`):
- **Automatic Expiration**: Sessions expire after 5 minutes of inactivity
- **Background vs closed**: putting the app in the background keeps the session (resume within 5 min); closing the app ends it. A valid session found on disk at process start (cold start) means the app was closed or killed, so `AuthProvider` clears it locally and revokes the token server-side (`LogoutService.revokeToken`). The user logs in again (PIN/biometrics if set up). Android killing a background app looks the same and also ends the session.
- **App Lifecycle Integration**: Tracks when app goes to background/foreground
- **What the 5 minutes count**: the time spent **in the background** (`UserSession.appPaused` → `appResumed`). Nothing refreshes the activity while the app is on screen, so never judge expiry from the stored timestamp alone: it would log out an active user (coming back from Face ID also fires `resumed`).
- **Screens opened from outside** (notification taps): go through `NotificationService.openFromTap`, which opens nothing without a valid session.
- **Cached Data**: Uses in-memory caching for performance optimization
- **SharedPreferences**: Persistent storage for session data

#### Responsive Design System
Custom responsive sizing system in `ResponsiveSize` (`lib/utils/responsive_size.dart`):
- **Adaptive Scaling**: Automatically adapts to different screen sizes
- **Design-First Approach**: Uses 375x812 as base design dimensions
- **Device Detection**: Handles tablets, small phones, and regular phones differently
- **Font Scaling**: Intelligent font size scaling based on screen width

#### API Integration Architecture
- **Base URL Configuration**: l'adresse du backend est résolue **à l'exécution**, jamais figée à la compilation. `AppConfig.baseUrl` (`lib/config/app_config.dart`) est un getter ; ne jamais redéclarer une URL backend en `static const`. Trois niveaux, du plus prioritaire au plus faible :
  1. **Firebase Remote Config** — paramètre `api_base_url` (origine sans `/api`), lu par `RemoteConfigService` (`lib/config/remote_config_service.dart`) après l'init Firebase dans `main.dart`. Permet de déplacer le backend **sans republier l'app** ; la valeur est persistée en `SharedPreferences` donc elle survit à un démarrage hors ligne, et une valeur invalide est ignorée. Mises à jour temps réel activées (Android/iOS). **Hôtes acceptés** (`AppConfig.isAllowedBackendHost`) : `mydtapp.djiboutitelecom.dj`, `196.201.193.252` et tout sous-domaine de `djiboutitelecom.dj` ; le HTTP en clair n'est accepté que vers l'IP. Tout autre hôte est refusé, y compris au rechargement de la valeur mémorisée : c'est ce qui empêche une publication Remote Config malveillante de détourner jetons, OTP et PIN. Déplacer le backend hors de ce périmètre exige une nouvelle version de l'app.
  2. **Hôte appris** — `AppConfig.init()` restaure le dernier hôte joignable puis sonde ; `BackendFailoverClient` (`lib/config/failover_http_client.dart`, branché via `runWithClient` dans `main.dart`) aligne chaque requête backend sur l'origine active et, en cas d'échec réseau, rejoue **les lectures seulement** (`GET`, `HEAD`) sur l'hôte de secours. Un envoi (`POST`, `PUT`…) part **une seule fois** (délai 30 s) ; son échec lance une sonde pour que la tentative suivante parte sur le bon hôte. La bascule se fait **entre `mydtapp.djiboutitelecom.dj` et `196.201.193.252`, toujours en HTTPS** : elle contourne une panne DNS, jamais le chiffrement.
  3. **Valeurs compilées** — `https://mydtapp.djiboutitelecom.dj` par défaut, `https://196.201.193.252` en secours (les deux servent le même backend, chacun avec un certificat valide).
  ⚠️ **Échéances de certificats** — depuis le retrait de `_TrustAllCerts`, l'app valide réellement les certificats : le domaine expire le **30/01/2027**, et l'IP porte un Let's Encrypt **de 6 jours** dépendant de son renouvellement automatique. Une expiration casse l'app ou fait disparaître le filet de secours.
  ⚠️ **HTTP en clair** — plus aucun chemin de code ne l'emprunte. Les exceptions cleartext (`android/app/src/main/res/xml/network_security_config.xml`, `ios/Runner/Info.plist`) restent ouvertes vers l'IP seule comme **soupape manuelle** : publier `http://196.201.193.252` dans Remote Config si le 443 était de nouveau bloqué par le réseau mobile. À retirer une fois le réseau stable dans la durée.
- **RESTful Services**: HTTP-based API calls with proper error handling
- **Phone Number Formatting**: Automatic formatting to include country code (253)
- **Request/Response Patterns**: Consistent error handling and response parsing
- ⚠️ **Never retry a payment automatically.** After a cut or a timeout nobody knows whether the server got it, and both hosts are the same backend: the former replay sent every payment twice (fixed-line top-ups six times). This holds in `BackendFailoverClient` and in any service retry loop (`TopUpApiService._execute` takes `retry: false` for payments). `test/payment_single_send_test.dart` counts the sends of each payment: add any new payment operation to it.
  **Single exception:** an answer with `status: "pending"` (the server's 503 while the first request of this id still runs). `sendPayment` (`lib/utils/payment_attempt.dart`) then sends the same body again, at most 3 times. Every payment goes through it. A cut, a timeout, a 5xx without `status` and a 409 are never resent.
- **`transaction_id` on every payment** (`PaymentAttempt`, `lib/utils/payment_attempt.dart`): the server debits an id once. The screen keeps the **same** id while the outcome is unknown or after a 409, and calls `settle()` on success or a certain refusal. A new id on each tap would cancel the protection. 5xx, 408 and a `pending` answer (`isPendingPayment`) are unknown outcomes. `rembourse: false` (transfer, purchase, gift), whatever the status, means debited and not returned: unknown outcome, message shown as is (`unconfirmedDebitMessage`); no other 5xx text is shown. The server replays the same answer for an id during 24 h, so retrying after a failure that debited nothing needs leaving the screen: the unknown-outcome messages say so. The server blocks an identical payment under another id for one minute only (409). Test: `test/payment_transaction_id_test.dart`.
- **PIN reset**: `sendOtp(forPinReset: true)` → `/sms/otp/verify` returns `data.reset_token` (5 min, single use, kept in memory by `AuthProvider`) → `/mobile/reset-pin` sends it **without session**. The server then revokes the sessions, so the app ends its own. 401/403 = proof missing, expired or used (a new code is requested), 429 = 3 resets per day.

## Key Services

### UserSession (`lib/services/user_session.dart`)
Manages user authentication state with automatic session expiration:
- **Session Creation**: `createSession(phoneNumber)` after successful OTP verification
- **Activity Tracking**: `updateActivity()` called throughout app usage
- **Lifecycle Management**: `appResumed()`, `appPaused()`, `appTerminated()` for state transitions
- **Authentication Check**: `isAuthenticated()` verifies session validity
- **Cache Optimization**: In-memory caching to reduce SharedPreferences reads

### BalanceService (`lib/services/balance_service.dart`)
Handles balance checking and management:
- **API Integration**: Connects to `/api/air/balance` endpoint
- **Session Validation**: Ensures user is authenticated before API calls
- **Phone Number Processing**: Automatically formats numbers with country code
- **Error Handling**: Comprehensive error handling with user-friendly messages

### OtpService (`lib/services/otp_service.dart`)
Handles OTP verification for authentication:
- **SMS Integration**: Works with `sms_autofill` package for automatic OTP detection
- **API Integration**: Connects to backend OTP verification endpoints
- **Session Integration**: Creates user sessions upon successful verification

## Theme and Design System

### Color Scheme
Primary colors are defined in `AppTheme` (`lib/constants/app_theme.dart`):
- **DT Blue**: `#002464` (Primary brand color)
- **DT Blue 2**: `#003B7F` (Secondary blue)
- **DT Yellow**: `#F8C02C` (Accent color)
- **Background Grey**: `#F5F5F5`
- **Text Colors**: Primary (`#212121`) and Secondary (`#757575`)

### Spacing and Typography
- **Consistent Spacing**: XS (4px), S (8px), M (16px), L (24px), XL (32px)
- **Border Radius**: XS (4px), S (8px), M (12px), L (24px), XL (32px)
- **Typography**: Roboto font family with defined heading, subheading, and body styles
- **Responsive Text**: Font sizes adapt based on screen dimensions

### Navigation and UX
- **Portrait Only**: App enforces portrait orientation
- **Custom Transitions**: Smooth route transitions in `CustomRouteTransitions`
- **Gradient Backgrounds**: Primary gradient from DT Blue to DT Blue 2
- **Card Design**: Consistent card styling with shadows and rounded corners

## Key Dependencies and Integrations

### Core Dependencies
- **shared_preferences**: Persistent local storage for user data and session management
- **provider**: State management (though primarily uses StatefulWidget)
- **permission_handler**: Phone and SMS permissions for OTP functionality
- **http**: HTTP client for API communication
- **flutter_contacts**: Contact access for phone number selection
- **sms_autofill**: Automatic OTP detection and filling

### Phone Number Validation
The app includes sophisticated phone number validation in `PhoneNumberValidator`:
- **Djibouti Format**: 8 digits starting with 77, 78, 70, 75, 76, or 33
- **International Format**: 253 country code prefix
- **Regex Patterns**: Comprehensive validation for local and international formats

## Development Patterns

### Error Handling
- **Try-Catch Blocks**: Comprehensive error handling in all service methods
- **User-Friendly Messages**: Translated error messages for better UX
- **Logging**: Debug prints for development and troubleshooting
- **Graceful Degradation**: App continues to function even with API failures

### State Management
- **StatefulWidget Pattern**: Primary state management approach
- **Service Layer**: Business logic separated from UI components
- **Caching Strategy**: In-memory caching for frequently accessed data
- **Lifecycle Awareness**: Proper widget lifecycle management

### API Integration Patterns
- **Consistent Headers**: Standard JSON headers for all API requests
- **Response Parsing**: Structured response handling with proper error checking
- **Phone Number Formatting**: Automatic country code handling
- **Session Integration**: All API calls validate user session first

## Navigation Flow

1. **SplashScreen** → **LoginScreen** (phone number input)
2. **LoginScreen** → **OtpScreen** (OTP verification via SMS)
3. **OtpScreen** → **HomeScreen** (main dashboard after successful authentication)
4. **HomeScreen** serves as the main hub with bottom navigation to:
   - Balance and account information
   - Forfait purchasing screens
   - Money transfer functionality
   - Refill services

## Security Considerations

- **OTP-Based Authentication**: Secure phone number verification
- **Session Timeout**: Automatic logout after 5 minutes of inactivity, and on app closure
- **Data Validation**: Input validation for all user inputs
- **API Security**: Proper error handling without exposing sensitive information
- **Local Storage**: Secure storage of user session data

## Testing and Quality Assurance

### Test Structure
- Unit tests should be placed in `test/` directory
- Widget tests for UI components
- Integration tests for API services
- Use `flutter test` command to run tests

### Code Quality
- Follow Flutter/Dart style guidelines
- Use `flutter analyze` to check for linting issues
- Implement proper error handling in all services
- Use `dart format .` to maintain consistent formatting

## Platform-Specific Considerations

### Android
- **OTP auto-fill**: uses the SMS Retriever API (`sms_autofill`), which needs **no** SMS permission. Do not add `READ_SMS` / `RECEIVE_SMS` back: Google Play reserves them for default SMS apps. The SMS must end with the app signature hash, which depends on the signing key (see `ANDROID_PLAY_STORE_GUIDE.md`).
  The plugin registers its own receiver at runtime (`listenForCode`): do not declare a `SMS_RETRIEVED` `<receiver>` in the manifest (the old `SmsAutoFillReceiver` class does not exist).
- **Release signing**: `android/key.properties` (git-ignored) is required. Without it `bundleRelease` **fails on purpose** (the debug key is committed, so public); `assembleRelease` / `flutter run --release` still fall back to the debug key, with a warning, for local tests only.
- **Backups**: `android:allowBackup="false"`. The session token and the secure PIN must not leave the device, and an encrypted-preferences file restored on another phone cannot be decrypted anyway (the Keystore key does not follow).
- **Recents preview**: `MainActivity` hides the screen capture shown in the recent apps list (`setRecentsScreenshotEnabled(false)` on Android 13+, `FLAG_SECURE` set in `onPause` before). The user's own screenshots stay allowed; blocking them too would be a one-line `FLAG_SECURE` in `onCreate`, a product decision.

### iOS
- **SMS Integration**: Uses native iOS SMS handling
- **Privacy Permissions**: Proper permission handling for contacts and SMS
- **App switcher preview**: `AppDelegate` covers the windows in DT blue on `didEnterBackground` (not `willResignActive`, which also fires for Face ID and Control Center) and removes the cover on `didBecomeActive`.
- **Keychain**: the biometric PIN (`UserSession._secureStorage`) uses `unlocked_this_device`, so it never joins an encrypted backup restored on another iPhone. An existing PIN stays readable and is rewritten under the new setting on the next save.
- **Notification delegate**: `AppDelegate` sets `UNUserNotificationCenter.current().delegate = self` before the plugins register. Keep it: without it `firebase_messaging` takes the delegate for itself and taps on local reminders never reach `flutter_local_notifications`; with it, Flutter serves both plugins. Push reception can be checked on a simulator with `xcrun simctl push <udid> com.djiboutitelecom.dtappmobile payload.json`, the payload holding a `gcm.message_id` key.

## Material and Cupertino (Flutter 3.50+)

- Import `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart`, never `package:flutter/material.dart` or `cupertino.dart` (deprecated since Flutter 3.47).
- Import `flutter_localizations` **only** as `import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;`. Without the `show`, `GlobalMaterialLocalizations` and `GlobalCupertinoLocalizations` exist in two libraries and the file does not compile (`ambiguous_import`).
- **Never use `AppLocalizations.localizationsDelegates`.** The list generated by `gen-l10n` (Flutter 3.50.1) still holds the `flutter_localizations` delegates, which the `MaterialApp` of `material_ui` ignores: no French Material/Cupertino translations, and widget tests fail. List the four delegates explicitly (`AppLocalizations.delegate`, `GlobalMaterialLocalizations.delegate`, `GlobalWidgetsLocalizations.delegate`, `GlobalCupertinoLocalizations.delegate`), as `lib/main.dart` does.
- **No Material widget from a third-party package.** A package built on `flutter/material.dart` finds neither its `Material` nor its `MaterialLocalizations` here and fails to render, release included: the `PinFieldAutoFill` of `sms_autofill` left the "PIN oublié" code screen blank. Use a `material_ui` `TextField` with `autofillHints: [AutofillHints.oneTimeCode]`; `CodeAutoFill` still reads the SMS.
- The two deprecation notices left in `lib/generated/l10n/app_localizations.dart` come from the `gen-l10n` template: regenerating does not remove them; they will go when Flutter updates the template.

## Crash reporting (Firebase Crashlytics)

- `CrashReporting.init()` (`lib/services/crash_reporting.dart`) runs right after `Firebase.initializeApp` in `main.dart`. Collection is **off in debug**, on in release; it installs `FlutterError.onError` and `PlatformDispatcher.onError`. Since release logs are silenced, this is the only trace of a production crash.
- **Never send user data.** No `setUserIdentifier`, no custom key holding personal data. Every message goes through `CrashReporting.scrub` (masks numbers of 6+ digits, tokens, e-mails, PIN/OTP fields, truncates to 300 characters), because exception messages quote URLs (`/air/balance/<msisdn>`) and response fragments. Report a handled error with `CrashReporting.recordError(e, st, fatal: false)`, never through `FirebaseCrashlytics.instance` directly.
- **Versions go together.** Every FlutterFire plugin pins an exact `firebase-ios-sdk`: upgrade `firebase_core`, `firebase_messaging`, `firebase_remote_config`, `firebase_app_check` and `firebase_crashlytics` in the same `pub upgrade`, otherwise Swift Package Manager fails with "depends on firebase-ios-sdk X and Y". The Crashlytics Gradle plugin 3 needs `google-services` 4.4.1 or later (`android/settings.gradle.kts`).
- **Symbols.** Android: the Gradle plugin uploads the R8 mapping on every release build (`uploadCrashlyticsMappingFileRelease`, needs the network). iOS: the Run Script phase "Upload Crashlytics Symbols" (Release only, never fails the build, falls back to the default DerivedData for `flutter build ipa`) uploads the dSYMs; it has not been exercised on a real archive yet. Dart stack traces are readable without either.
- The store declarations (Data safety, App Privacy) and the privacy policy must mention crash reports: see the two publishing guides.

## Error banners (SnackBar)

- **No action button on an error SnackBar.** In `material_ui`, a SnackBar with an `action` never closes by itself (`persist` defaults to `action != null`, its `duration` is ignored). Shown by the app-wide `ScaffoldMessenger`, it then stays on every following screen, the login page included.
- **Payment screens never offer an automatic "Retry".** After a network failure nobody knows whether the purchase went through (`/air/purchase` has no idempotency key): retrying can charge twice. The screen's own confirm button stays available.
- Use `errorSnackBar` and the `ScreenSnackBars` mixin (`lib/widgets/screen_snack_bars.dart`): no action, 5 s (10 s above 100 characters), removed when the screen closes. `LoginScreen` also clears any banner left from a previous session.
- Tell a **known refusal** from an **unknown outcome**: `PurchaseOfferService` throws `PurchaseFailed` (server refusal or no session, message shown as is); any other exception, or a `TopUpException` with `statusCode == 0`, means the outcome is unknown and shows `purchaseOutcomeUnknown`. Never prefix a server refusal with "Erreur de connexion".
- **Transfer and fixed-line top-up** follow the same rule, and also treat a 5xx or an unreadable answer as unknown (it may come after the debit): `TransferService` returns `outcomeUnknown`, top-ups use `TopUpException.isOutcomeUnknown`. Never show an exception's text to the user. Test: `test/payment_outcome_message_test.dart`.

## Nom du destinataire

- Les écrans de confirmation (forfait offert, transfert, recharge cadeau) montrent le nom du destinataire sur sa propre ligne, sous celle du numéro, et seulement s'il y en a un (`RecipientNameBuilder`, `lib/widgets/recipient_name_builder.dart` : ni ligne vide ni séparateur sans nom). Source : `RecipientNameService.lookup` (`lib/services/recipient_name_service.dart`) → `POST /api/mobile/recipient-name` `{msisdn}` (session obligatoire) → `data.name` ou `null`. Le serveur répond le même `null` pour un numéro inconnu, un abonné sans nom, un compte désactivé et un abonné qui a coupé le réglage : **l'app n'en déduit jamais qu'un numéro existe ou non**. Secours : nom du répertoire (`RecentRecipientsService.nameFor`), seulement quand le serveur n'en donne pas (`RecipientNameService.displayName`). **Écrans de succès et reçus** (texte et image) reprennent le nom vu à la confirmation (`recipientName`, gardé par `RecipientNameBuilder.onResolved`) : jamais de nouvelle requête au moment du succès, qui retarderait l'écran d'un paiement réussi. Les reçus sont construits par `TransferSuccessScreen.receiptFor`, `ForfaitSuccessScreen.receiptFor` et `RefillCodeScreen.receiptFor`, sans solde, avec « Montant total ». **Détail d'une opération de l'historique** (`ActivityDetailSheet`) : la même ligne « Nom » sous le numéro de la ligne « De » (crédit reçu) ou « Destinataire », jamais pour une ligne fixe ; c'est le nom d'aujourd'hui, pas celui du jour de l'opération, et chaque ouverture coûte un appel (mémoire de 5 min, 20 appels/min côté serveur). Test : `test/activity_detail_name_test.dart`.
- **Rien ne doit bloquer ni retarder un paiement** : 5 s de délai, aucun nouvel essai, toute panne = pas de nom, sans message. Aucune requête pour son propre numéro, un numéro invalide ou sans session (un 401 ferait terminer la session par `ApiClient`). Limites serveur : 20 appels/min et 200/jour par abonné ; un 429 met l'app en pause (`retry_after`). Réponses gardées 5 min **en mémoire seulement** (`RecipientNameCache`, vidée par `UserSession.clearSession`/`clearAllData`) : ce sont des noms de tiers, jamais sur disque.
- Le serveur n'envoie que le prénom et l'initiale (« Moussa A. »). L'utilisateur peut le couper : réglage `show_name` (vrai par défaut) dans `/mobile/profile` et `/mobile/update-profile`, interrupteur de `EditProfileScreen`. Le champ n'est envoyé que s'il a changé (absent, le serveur garde son réglage). Tests : `test/recipient_name_service_test.dart`, `test/recipient_name_test.dart`, `test/profile_show_name_test.dart`.

## Links and cached data

- **Server links** (banners, popups): open them only through `parseWebLink` (`lib/utils/safe_link.dart`): HTTPS only, no credentials in the URL.
- **Opening any external link** (web, `tel:`): use `openExternalLink` (`lib/utils/external_link.dart`), never `canLaunchUrl` first. On Android 11+ `canLaunchUrl` answers "no" for a scheme the manifest does not declare in `<queries>`, so the call or the page silently never opens. `openExternalLink` never throws and returns `false` when nothing opened.
- **Responses cached on disk** (TopUp balances/packages, active forfaits): their key prefixes live in `PersistedApiCache` (`lib/services/persisted_api_cache.dart`), and `UserSession.clearSession` / `clearAllData` erase them. A new persisted cache must take its prefix from there.

## Performance Optimization

- **Responsive Caching**: UserSession and ResponsiveSize use caching
- **Image Assets**: Optimized images in `assets/` directory
- **Memory Management**: Proper widget disposal and cleanup
- **Network Efficiency**: Minimal API calls with proper error handling

## API Documentation References

The project includes comprehensive API documentation:
- **AIR_API_INTEGRATION_GUIDE.md**: Detailed AIR API integration guide
- **MOBILE_INTEGRATION_GUIDE.md**: Mobile-specific integration patterns
- **INVOICE_API_INTEGRATION_GUIDE.md**: Invoice API documentation
- **TOPUP_API_INTEGRATION_GUIDE.md**: Top-up service documentation

These guides provide detailed information about backend API endpoints, request/response formats, and integration patterns.