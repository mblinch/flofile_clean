/// Paddle Billing + licence config (dart-defines; never commit secrets).
///
/// Checkout uses the **client-side** token only. API keys and webhook secrets
/// stay in Cloud Functions / Firebase secrets.
///
/// ```bash
/// flutter run -d macos \
///   --dart-define=PADDLE_CLIENT_TOKEN=test_… \
///   --dart-define=PADDLE_PRICE_MONTHLY=pri_… \
///   --dart-define=PADDLE_PRICE_YEARLY=pri_… \
///   --dart-define=PADDLE_SANDBOX=true \
///   --dart-define=BILLING_ENFORCEMENT=false
/// ```
library;

/// When true, unpaid / over-seat accounts lose paid access. Keep false in beta
/// until Paddle products + webhooks are live.
const bool kBillingEnforcement = bool.fromEnvironment(
  'BILLING_ENFORCEMENT',
  defaultValue: false,
);

const String kPaddleClientToken = String.fromEnvironment(
  'PADDLE_CLIENT_TOKEN',
  defaultValue: '',
);

const String kPaddlePriceMonthly = String.fromEnvironment(
  'PADDLE_PRICE_MONTHLY',
  defaultValue: '',
);

const String kPaddlePriceYearly = String.fromEnvironment(
  'PADDLE_PRICE_YEARLY',
  defaultValue: '',
);

const bool kPaddleSandbox = bool.fromEnvironment(
  'PADDLE_SANDBOX',
  defaultValue: true,
);

/// Website checkout / account pages (custom_data carries Firebase uid).
const String kBillingCheckoutBaseUrl = String.fromEnvironment(
  'BILLING_CHECKOUT_URL',
  defaultValue: 'https://flofilecaptions.com/pricing',
);

const String kBillingManageUrl = String.fromEnvironment(
  'BILLING_MANAGE_URL',
  defaultValue: 'https://paddle.net',
);

/// Licence seat caps (must match Terms / pricing page).
const int kMaxDesktopDevices = 2;
const int kMaxIosDevices = 1;
const int kMaxAndroidDevices = 1;

String? get paddleClientToken {
  final t = kPaddleClientToken.trim();
  return t.isEmpty ? null : t;
}

bool get paddleCheckoutConfigured =>
    paddleClientToken != null &&
    (kPaddlePriceMonthly.trim().isNotEmpty ||
        kPaddlePriceYearly.trim().isNotEmpty);
