# FloFile billing (Paddle + seats)

Beta keeps **enforcement off** (`BILLING_ENFORCEMENT=false`). Turn it on only after sandbox checkout + webhooks work end-to-end.

## Before you have a Paddle account

You can ship everything else. Billing code is already wired with enforcement **off**, so unpaid accounts keep working.

When you’re ready (≈30–60 minutes):

1. Sign up at [paddle.com](https://www.paddle.com) (start in **sandbox**).
2. Create one product + monthly/yearly prices.
3. Copy client token + price IDs into `website/js/paddle-checkout.js` and build dart-defines.
4. Add a webhook destination → `paddleWebhook` URL; set `PADDLE_WEBHOOK_SECRET`.
5. Deploy Functions + Firestore rules (commands below).
6. Do one sandbox purchase while signed into FloFile; confirm Settings → Account shows **Active**.
7. Flip `BILLING_ENFORCEMENT=true` on the next release.

Until then: leave Subscribe buttons as-is (they open pricing / contact), ignore empty billing status, and don’t deploy the webhook yet if you prefer.

## Architecture

| Piece | Role |
| --- | --- |
| Website `/pricing` | Paddle.js overlay; passes `custom_data.firebase_uid` |
| `paddleWebhook` Cloud Function | Verifies signature; writes `users/{uid}/billing/current` |
| App `BillingService` | Listens to that doc; Settings shows status |
| `registerDevice` / `deactivateDevice` | Enforces 2 desktop + 1 iOS + 1 Android |
| `deleteMyAccount` | Deletes Firestore user data + Auth user |

## One-time Paddle setup

1. Create products/prices in Paddle (sandbox first).
2. Create a notification destination → URL:
   `https://us-central1-projectflo-e99c6.cloudfunctions.net/paddleWebhook`
   Subscribe at least to:
   - `subscription.created`
   - `subscription.activated`
   - `subscription.updated`
   - `subscription.past_due`
   - `subscription.paused`
   - `subscription.resumed`
   - `subscription.canceled`
3. Copy the destination **endpoint secret**.
4. Set the secret for Functions:
   ```bash
   firebase functions:secrets:set PADDLE_WEBHOOK_SECRET
   ```
   Then wire `secrets: ["PADDLE_WEBHOOK_SECRET"]` on `paddleWebhook` in `functions/src/billing.ts` and redeploy.
5. Deploy:
   ```bash
   cd functions && npm run build
   firebase deploy --only functions:paddleWebhook,functions:registerDevice,functions:deactivateDevice,functions:deleteMyAccount,firestore:rules
   ```

## App dart-defines (release)

```bash
flutter build macos --release \
  --dart-define=PADDLE_CLIENT_TOKEN=test_… \
  --dart-define=PADDLE_PRICE_MONTHLY=pri_… \
  --dart-define=PADDLE_PRICE_YEARLY=pri_… \
  --dart-define=PADDLE_SANDBOX=true \
  --dart-define=BILLING_ENFORCEMENT=false
```

When live: use live client token, `PADDLE_SANDBOX=false`, then `BILLING_ENFORCEMENT=true`.

## Website checkout

`pricing.html` should open Paddle.js with:

```js
customData: { firebase_uid: new URLSearchParams(location.search).get('uid') }
```

The app’s **Subscribe** buttons open `/pricing?uid=…&email=…&interval=month|year`.

## Seat limits

Matches Terms: **2 computers** (Mac/Windows shared), **1 iOS**, **1 Android**. Deactivate an old device in Settings → Account before adding a new one at the same tier.
