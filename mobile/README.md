# Zola mobile app (Flutter)

Run (Android / iOS / web):

```bash
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR-PROJECT.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR-ANON-KEY \
  --dart-define=API_BASE_URL=http://10.0.2.2:4000/v1   # Android emulator -> host machine
```

Principles enforced in the UI (blueprint 3, 7, 8):
- Only the Supabase **anon** key lives in the app. All money / eligibility logic is server-side.
- Money is integer minor units + currency; formatted by `core/money.dart`. Currencies are never mixed.
- The payout fee, net amount and expected timing are shown **before** the confirm button; the confirm call
  uses a stable `Idempotency-Key` so retries cannot double-pay.
- Unavailable countries are visible but clearly marked; nothing is hidden or silently disabled.
- Earnings copy never promises income, referral rewards, or deposit-funded returns.

NOTE: this app was authored without a Flutter SDK in the build sandbox. Run `flutter analyze` and fix
any version-specific API drift before release; add widget/integration tests for your target devices.
