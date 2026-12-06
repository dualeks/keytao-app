# Native subscription builds

- App Store: `flutter build ipa --dart-define=KEYTAO_BILLING_CHANNEL=app_store`
- Google Play: `ORG_GRADLE_PROJECT_keytaoBillingChannel=google_play flutter build appbundle --dart-define=KEYTAO_BILLING_CHANNEL=google_play`
- Direct distribution: use the standard build command. The Android build excludes the Play Billing SDK.

Run the commands from `flutter_app`. Android also accepts `-PkeytaoBillingChannel=google_play` when invoking Gradle directly with the matching Flutter Dart define. Store build jobs must use the corresponding flags.

Google Play Billing v7 reached its submission extension deadline on November 1, 2026. Uploading a new app or update requires a supported version. See [Google Play Billing Library version deprecation](https://developer.android.com/google/play/billing/deprecation-faq).

Configure a unique store product ID per plan in the backend. Google Play expects one eligible base plan per product and uses its standard offer. The entitlement endpoint supplies the product IDs and the signed-in user's store account tokens. Configure the Apple and Google verification credentials on the backend before testing purchases.

Use StoreKit sandbox and a Play internal testing build to validate localized prices, cancellation, pending payments, purchase verification and Restore Purchases. StoreKit finishes a verified transaction after backend confirmation. Google Play checks whether the backend already acknowledged the purchase before issuing a client acknowledgement.
