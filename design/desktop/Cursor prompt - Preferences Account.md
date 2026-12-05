Redesign the Account page of Preferences to match the Application page redesign. Mock: ~/Downloads/Desktop Preferences Account.html (preview: "Desktop Preferences Account preview.jpg"). Code: lib/widgets/preferences_dialog.dart (SIGNED IN block around line 2036) and lib/widgets/account_billing_panel.dart (Subscription / Devices / Delete). Keep all existing logic (BillingService, DeviceLicenseService, _subscribe, _manage, _deactivate, _deleteAccount and its confirm dialog); this is layout and styling only.

0. REUSE THE APPLICATION PAGE PARTS. Use the same shared pieces built for the Application page: page header (title 20px w700 + one-line description 12.5px textSecondary), section label (10.5px w600, letter-spacing .13em, uppercase, textTertiary), card (radius 12, nocturneChip fill, 1px inset rgba(232,238,244,.06)), _PrefRow (32px icon tile, name 13.5px w600, description 12px textSecondary, controls on the right, 1px hairline between rows), buttons (30px, radius 8, nocturneHv fill, 12.5px w600) and the primary gradient button. If any of these aren't shared widgets yet, extract them now so both pages use the same code. Gap between sections 26px, page padding 26 32 32 — same as Application.

1. HEADER: "Account" / "Your sign-in, subscription and the devices using FloFile."

2. SIGNED IN (one card, padding 16):
   - 44px round avatar with the user's initials (accentSoft fill, 1px accent ring, 15px w700). Use the display name's initials, else the first two letters of the email.
   - Email 15px w600, plus the gold "Admin" badge (same badge as the Application Admin section) when AdminService says admin.
   - Description: "Settings, verbs and rosters sync to this account."
   - Right: "Sign out" as an outline button (transparent, 1px inset rgba(232,238,244,.18), sign-out icon). It's inside the card now, not pinned to the far right of the page.

3. SUBSCRIPTION (one card):
   - Status row: seal-check icon tile, title = snap.status.label ("No subscription", etc.), description = the existing enforcement / access text but use "Subscribe to unlock FloFile Captions on this account." as the line when there's no subscription. If cancelAtPeriodEnd, add "Cancels at period end (date)." to the description. Right: "Manage / cancel" as a text link (accentBright 12.5px w600, external-link icon). It's greyed out (textTertiary, not clickable) when there's no subscription.
   - Plans: two cards side by side (gap 10, padding 0 16 16), each nocturnePanel fill, radius 10, 1px inset rgba(232,238,244,.08), padding 14:
     • Monthly: title 14px w700, "Billed every month. Cancel any time." 12px textSecondary, full-width "Subscribe monthly" secondary button (34px).
     • Yearly: same, with an accentSoft "Best value" badge next to the title, a 1px rgba(74,122,150,.7) ring around the card, "Billed once a year.", and a full-width PRIMARY "Subscribe yearly" button.
     • Hide the plans when the user already has a paid subscription; show the status row only.
     • No prices for now. Leave a TODO to pull them from Paddle.
   - When billing enforcement is off: a footer line under the plans (hairline above, padding 11 16) with the gold status dot (same as the Bluetooth status in Application) + "Beta." in bold + "Billing checks are off until Paddle goes live, so everything is unlocked for now."

4. DEVICES (one card):
   - Seat meters: three tiles in a row (gap 10, padding 16), nocturnePanel fill, radius 10, padding 11 12. Each: platform icon (desktop / device-mobile / android-logo) + "Computers" / "iOS" / "Android" 12.5px w600, and "1 / 2" on the right (used count in text colour, "/ max" in textSecondary). Under it a segmented bar: one 5px segment per seat, filled segments accent, empty ones nocturneHv. Take counts and limits from DeviceLicenseService (the same numbers seatSummary uses today).
   - Then one _PrefRow per device: platform icon tile (accentBright icon for this device), name, with an accentSoft "This Mac" tag (or "This device" on other platforms) for isThisDevice. Description: "<platform> · active now" for this device, otherwise "<platform> · last active <relative time>" from lastSeenAt (omit the time if it's null). Inactive devices: description "<platform> · deactivated", row at 50% opacity.
   - Right: an outline "Deactivate" button on active devices that aren't this one.
   - Loading: two placeholder rows (grey icon tile + two grey bars) instead of the spinner.
   - Empty: one row "No devices registered yet."

5. DANGER ZONE (its own section at the bottom, label "Danger zone"):
   - Card with a 1px inset rgba(240,113,103,.18) ring. One row: trash icon in a red-tinted tile (rgba(240,113,103,.1) fill, danger icon), "Delete account", "Permanently deletes your account, synced settings and devices. Cancel any Paddle subscription separately.", and on the right a danger button "Delete account…" (rgba(240,113,103,.1) fill, 1px inset rgba(240,113,103,.35), danger text).
   - Keep the existing confirm dialog as it is.

6. MESSAGES: show _message (deactivate / delete results) as a small line under the card it relates to, not at the bottom of the page.

7. CHECK
   - Account and Application pages look like one design: same header, labels, card, row, button and spacing.
   - Signed-out, no-subscription, active-subscription, cancel-at-period-end, loading-devices and no-devices states all render.
   - flutter analyze passes with no new warnings.
