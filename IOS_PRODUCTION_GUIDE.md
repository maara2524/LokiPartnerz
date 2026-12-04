# iOS Production Guide — Loki Partnerz

This is the end-to-end runbook for taking the Flutter app from this Windows
repository to a live App Store release.

Read [IOS_READINESS_AUDIT.md](IOS_READINESS_AUDIT.md) first for the audit and
the current fixed-term StoreKit approach.

**Current facts**

| Item | Value |
|---|---|
| App version | `3.2.18+47` |
| Bundle ID | `com.lwv.bridalbookermachine` |
| Display name | `Loki Partnerz` |
| Minimum iOS | `15.0` |
| iPhone / iPad | Universal (`TARGETED_DEVICE_FAMILY = 1,2`) |
| Firebase project | `lead-management-app-74c44` |
| Firebase iOS app ID | `1:103543831309:ios:5abacb86219615daccce44` |
| API base URL | `https://bbm.lokiwebvibe.com` |
| Privacy policy | `https://bbm.lokiwebvibe.com/privacy.html` |
| Support page | `https://bbm.lokiwebvibe.com/support.html` (upload `support.html`) |

> iOS uses StoreKit for the same fixed-term digital plans sold on Android.
> Never direct iOS users to Razorpay or a website checkout for these plans.
> The Apple product price and term shown in the app must match App Store Connect.

---

## Phase 0 — Prerequisites

You need:

- [ ] A Mac (Apple Silicon recommended) with the latest stable Xcode.
- [ ] Xcode Command Line Tools: `xcode-select --install`.
- [ ] CocoaPods 1.16 or newer: `sudo gem install cocoapods`.
- [ ] Flutter 3.47.x (or the version that built `3.2.15+43`).
- [ ] An Apple Developer Program membership (paid, individual or organization).
- [ ] Access to App Store Connect with the Admin or App Manager role.
- [ ] Paid Apps agreement accepted, with banking and tax details completed.
- [ ] Apply to the App Store Small Business Program if eligible (current program
      details: <https://developer.apple.com/app-store/small-business-program/>).
- [ ] Access to the Firebase project `lead-management-app-74c44`.
- [ ] SSH/HTTPS access to this Git repository.
- [ ] Access to an iPhone for a final push-notification check. You can build and
      test the main app and StoreKit purchase flow in the iOS Simulator; push
      validation needs a physical device.

> An organization account needs a D-U-N-S number. Start enrollment early; it can
> take several days.

### If you are on Windows and only have remote Mac access

You do not need to own a Mac to publish, but CocoaPods, Xcode signing, archiving,
and uploading the iOS build must run on macOS. TeamViewer only gives you remote
screen and keyboard access; it does not install Xcode or make an iOS build on
Windows.

#### First remote-Mac session (TeamViewer)

1. Arrange a Mac that you are authorized to use. Confirm with its owner that it
   has enough free disk space, a reliable internet connection, and permission
   for you to install/use Xcode, Flutter, and CocoaPods. A dedicated Mac is
   preferable to a public or shared machine because signing credentials are
   stored in the macOS login keychain.
2. Install TeamViewer on your Windows PC from TeamViewer's official site. Have
   the Mac owner install/open TeamViewer on the Mac and share the connection ID
   and a temporary session password with you through a private channel. Connect
   and confirm that you can use the Mac's desktop, keyboard, and clipboard.
   TeamViewer menu labels vary by version.
3. Keep the session private. Do not let the Mac owner or an unknown operator
   sign into your Apple Account for you. You should personally enter your Apple
   Account password and two-factor authentication code when needed. Never send
   passwords, verification codes, distribution certificates, `.p8` APNs keys,
   or private signing keys through TeamViewer chat, email, or this repository.
4. On the Mac, open a browser and sign in to the Apple Developer website and
   App Store Connect using your own account. Verify that the paid membership
   and the required App Store Connect role are active. Complete agreements,
   tax, and banking yourself.
5. In macOS, open **Applications → Utilities → Terminal**. Use the commands in
   Phase 1 to clone the private repository and prepare Flutter/CocoaPods. If
   you prefer Finder, open the repository folder after cloning and double-click
   `ios/Runner.xcworkspace` to start Xcode. Do not open `Runner.xcodeproj`.
6. When you finish, confirm the build has uploaded and that no source changes
   are stranded only on the remote Mac. Sign out of Apple Developer/App Store
   Connect and Git in the browser, disconnect TeamViewer, and follow the Mac
   owner's instructions for removing your working copy and any downloaded
   credentials. Do not remove certificates or keychain items that belong to
   the owner.

Before switching machines, commit and push the exact source changes you intend
to build to a **private** Git branch, or transfer them securely. A Git push does
not include uncommitted or untracked files. On the Mac, clone that branch and
check `git status` before building so you can tell which files are part of the
release. Do not copy Windows `build/` or `.dart_tool/` outputs; run `flutter pub
get` on the Mac instead.

The iOS Simulator is suitable for UI and StoreKit sandbox testing; ask a friend
or tester with an iPhone to confirm real push notifications before release.
App Store Connect metadata can be prepared from Windows in a browser, but the
signed iOS archive and upload need the Mac/Xcode toolchain.

---

## Phase 1 — Get the project onto the Mac

```bash
git clone <your-repo-url> bbm
cd bbm
git checkout <the-branch-with-the-ios-fixes>
flutter --version
flutter pub get
```

`flutter pub get` creates `ios/Flutter/Generated.xcconfig`, which is intentionally
not committed.

**Firebase plist.** This pass un-ignored `ios/Runner/GoogleService-Info.plist`
and committed it, so a clone already contains it. If it is ever missing, download
it again from:

Firebase Console → Project settings → Your apps → the iOS app with bundle ID
`com.lwv.bridalbookermachine` → `GoogleService-Info.plist`.

The plist's `GOOGLE_APP_ID` must be
`1:103543831309:ios:5abacb86219615daccce44` and `BUNDLE_ID` must be
`com.lwv.bridalbookermachine`.

> Do not run `flutterfire configure` against a different iOS app. The repo's
> `firebase.json` is now aligned with the plist. If you regenerate, verify the
> app ID again.

Install pods:

```bash
cd ios
pod install --repo-update
cd ..
```

Open the workspace, **not** the project:

```bash
open ios/Runner.xcworkspace
```

You should see `Pods` in the left sidebar and the `Runner` scheme. If
`Runner.xcworkspace` only shows `Runner.xcodeproj`, `pod install` did not
complete.

---

## Phase 2 — Apple Developer Portal

1. Go to <https://developer.apple.com/account>.
2. Open **Certificates, Identifiers & Profiles → Identifiers**.
3. Find or create the App ID:
   - Bundle ID: `com.lwv.bridalbookermachine` (explicit, not wildcard).
   - Enable **Push Notifications**.
   - Enable any capabilities you add in Xcode later.
4. Create an APNs key:
   - **Keys → + → Apple Push Notifications service (APNs)**.
   - Download the `.p8` file once and store it safely. Apple cannot show it again.
   - Note the **Key ID** and your **Team ID**.
5. If Xcode asks to register a device, let it. For TestFlight you do not need to
   register every tester's device.

---

## Phase 3 — Firebase Cloud Messaging (iOS push)

1. Open the Firebase Console → project `lead-management-app-74c44`.
2. **Project settings → Cloud Messaging → Apple app configuration**.
3. Upload the APNs `.p8` key, with its Key ID and your Team ID.
4. Confirm the iOS app in Firebase uses bundle ID
   `com.lwv.bridalbookermachine` and app ID
   `1:103543831309:ios:5abacb86219615daccce44`.
5. The backend sends FCM messages; the iOS app registers its FCM token through
   `save_fcm_token.php`. No APNs server code is needed in this repo.

Test after the first device build: log in, allow notifications, then send a test
message from Firebase Console → Messaging → Create campaign → test on device.

---

## Phase 4 — Xcode project setup

Open `ios/Runner.xcworkspace`.

### 4.1 Signing

1. Select the **Runner** project → **Runner** target → **Signing & Capabilities**.
2. Team: select your Apple Developer team.
3. Check **Automatically manage signing**.
4. Bundle Identifier: `com.lwv.bridalbookermachine`.
5. If Xcode reports a conflict, make sure the App ID in the portal matches
   exactly and that no other app uses it.

### 4.2 Capabilities

Add:

- [ ] **Push Notifications**
- [ ] **Background Modes** → check **Remote notifications**

You do **not** need "Background fetch" or "Audio" for this app.

### 4.3 Deployment target

Confirm **Runner → General → Minimum Deployments** is **iOS 15.0**. The Podfile
and project are already set to 15.0 because Firebase 12.x requires it.

### 4.4 Verify bundled files

In **Runner → Build Phases → Copy Bundle Resources**, confirm:

- [ ] `GoogleService-Info.plist`
- [ ] `PrivacyInfo.xcprivacy`
- [ ] `Assets.xcassets`

In **Runner → Info**, confirm the display name is `Loki Partnerz`.

### 4.5 Version and build number

The Xcode project uses `$(FLUTTER_BUILD_NAME)` and `$(FLUTTER_BUILD_NUMBER)`, so
the values come from `pubspec.yaml`:

```yaml
version: 3.2.15+43
```

App Store Connect rejects a build number that was already uploaded. Before every
upload, increment `+43` to `+44`, `+45`, and so on. The marketing version can stay
`3.2.15` until you ship a user-facing release.

### 4.6 App icon

The icons in `ios/Runner/Assets.xcassets/AppIcon.appiconset` were flattened to
remove the alpha channel. The `pubspec.yaml` now also has:

```yaml
flutter_launcher_icons:
  remove_alpha_ios: true
```

If you ever regenerate icons, run:

```bash
dart run flutter_launcher_icons
```

and verify the 1024×1024 icon has no alpha channel. A transparent App Store icon
fails upload with "Invalid App Store Icon".

### 4.7 Build a device build

```bash
flutter devices
flutter run --release -d <your-iphone-id>
```

If the app builds but crashes at launch, check:

- `GoogleService-Info.plist` is in **Copy Bundle Resources**.
- The bundle ID matches Firebase and the App ID.
- You opened the `.xcworkspace`.

---

## Phase 5 — Backend deployment (critical)

The iOS app calls endpoints that are **not all live yet**. Complete this before
submitting.

### 5.1 Upload the new/changed PHP files

Upload these to the production server, preserving paths:

```text
mobile_api/check_app_version.php
mobile_api/delete_account.php
mobile_api/admin/settings.php
mobile_api/admin/settings_update_version.php
mobile_api/subscriptions/get_subscription_plans.php
mobile_api/subscriptions/verify_apple_purchase.php
mobile_api/subscriptions/get_my_subscription.php
mobile_api/subscriptions/apple_iap_helpers.php
mobile_api/claim_leads.php
```

`delete_account.php` currently returns **404** in production, so the in-app
Delete Account button will fail until it is uploaded. App Store Guideline
5.1.1(v) requires in-app account deletion, so this is a hard blocker.
Before deploying the deletion endpoint, run
`mobile_api/migrations/2026_11_07_add_account_deletion_audit.sql` after the
Apple IAP migration. It creates a deletion audit containing no account identity
and stores only keyed HMACs of consumed Apple transaction IDs to prevent
purchase replay. Configure `APPLE_IAP_TOMBSTONE_HMAC_KEY` as a private server
environment variable with at least 32 random characters; keep it identical
across deployments and do not commit it. Do not rotate this key without a
planned migration that preserves validation of existing tombstones. It also
makes the team-tracking creator nullable so account deletion can remove that
association. Deploy the helper file
`mobile_api/subscriptions/apple_iap_helpers.php` with both the deletion and
purchase-verification endpoints.

### 5.2 Add the iOS version row

Run the migration on the production database:

```text
mobile_api/migrations/2026_11_05_add_ios_app_version.sql
```

This inserts an `ios` row into `app_version_config`. Until it exists, the updated
`check_app_version.php` returns a non-blocking response instead of HTTP 500.

### 5.3 Configure StoreKit plans

Back up the production database, then run
`mobile_api/migrations/2026_11_06_add_apple_iap.sql` once. Confirm that the
active `basic` and `extended_basic` plan rows have the correct durations and
product IDs.

In App Store Connect, create **Non-Renewing Subscription** products with these
exact IDs:

```text
com.lwv.bridalbookermachine.basic.nrs2    → Basic Plan, 15 days, ₹4,999
com.lwv.bridalbookermachine.extended.nrs2 → Extended Basic, 30 days, ₹9,999
```

Non-renewing subscriptions have **no duration field** in App Store Connect;
Apple never auto-renews them and never calculates an expiry. The backend already
enforces `duration_days` (15 for Basic, 30 for Extended) from
`subscription_plans`, and the app displays that duration. Keep the App Store
product description aligned with the backend duration.

Only Basic and Extended Basic are currently shown in the Android purchase
workflow; trial and admin test plans are not mapped to Apple products. Product
type cannot be changed after creation. Set localized product prices in App
Store Connect; the iOS app reads the StoreKit price rather than the Android/web
price setting, and the backend records the price/currency from Apple's signed
transaction.

The verifier accepts **both** `Production` and `Sandbox` transactions on the
production endpoint by default (`APPLE_IAP_ALLOWED_ENVIRONMENT` defaults to
`Production,Sandbox`). This is required because App Review and TestFlight always
send Sandbox transactions, while the released App Store app sends Production
transactions. Each subscription row records the source in
`subscription_history.payment_mode` (`apple_iap` or `apple_iap_sandbox`).

Do not set the production endpoint to `Production` only before submitting: the
reviewer's purchase would be rejected with `INVALID_ENVIRONMENT` and the app
would fail review. If you want stricter separation later, point TestFlight at a
staging backend and set `APPLE_IAP_ALLOWED_ENVIRONMENT=Sandbox` there, but keep
the production endpoint on `Production,Sandbox` so future reviews continue to
work.

The backend validates the signed transaction, checks bundle ID/product mapping,
prevents transaction reuse across accounts, and applies the configured fixed
term once. Account recovery is done by signing in to the same Loki Partnerz
account and using **Restore account access**. Do not rely on StoreKit restore
behavior for non-renewing products.

### 5.4 Verify

```bash
curl "https://bbm.lokiwebvibe.com/mobile_api/check_app_version.php?version=3.2.15&platform=ios"
```

Expected: `success: true`, `force_update: false`, a `store_url` field, and HTTP
200. After the App Store record exists, set the iOS row's `playstore_url` to the
real App Store URL (for example
`https://apps.apple.com/app/id1234567890`). That value is returned as
`store_url` and is used by the force-update screen.

Test account deletion with a disposable account:

```bash
curl -X POST "https://bbm.lokiwebvibe.com/mobile_api/delete_account.php" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer <API_TOKEN>" \
  -d "{\"api_token\":\"<API_TOKEN>\"}"
```

Expected: `{"success":true,"message":"Account deleted successfully"}`.
Verify that the user/profile/entitlements and linked activity are removed, the
deletion audit has no account identifier, and hashed Apple transaction records
prevent a deleted account's purchase from being applied to another account.

### 5.5 Upload the support page

Upload the updated `support.html` to the web root and verify this URL returns
HTTP 200 before submission:

```text
https://bbm.lokiwebvibe.com/support.html
```

Verify:

```bash
curl -I "https://bbm.lokiwebvibe.com/support.html"
```

App Store Connect requires a Support URL and a Privacy Policy URL. During the
5 November 2026 readiness check, the Support URL returned HTTP 404 and the live
Privacy Policy still had its older text. Deploy the updated `support.html` and
`privacy.html`, then verify both live pages show current, accurate information.

---

## Phase 6 — Test on device (do not skip)

Use a real iPhone and, if possible, an iPad. Test at least iOS 15 and the latest
iOS.

| Area | What to test |
|---|---|
| Launch | Splash → login; no white screen; correct logo/name |
| Login | Valid and invalid credentials; session restore |
| Version check | No 500; force-update screen opens the App Store URL when configured |
| Push | Permission prompt, token saved, foreground/background/terminated notification |
| Leads | Available leads, claim, release, status updates |
| Profile | Edit profile, validation, save |
| Registration | Create an account on iOS; registration completes at the StoreKit plans screen |
| StoreKit | Sandbox purchase for each product; localized prices match App Store Connect and backend grants the configured fixed term |
| Restore access | Restore access while signed into an account with an active plan; expired/replayed purchases do not extend access |
| Payment interruption | Pending, cancelled, failed, offline verification, and retry behavior |
| Subscription navigation | Inactive login and registration reach the same plans workflow as Android; active login reaches the main app |
| Account deletion | Settings → Delete Account → confirm → returns to login; test with a disposable account |
| PDF report | Generate and print/share a telecaller report |
| Video | Wistia video plays inside the app (WKWebView) |
| Links | `tel:` call button, WhatsApp link, Instagram/Facebook links open correctly |
| iPad | Layout, orientation, keyboard, sheets, and print popover |
| Offline | Airplane mode shows a friendly error, not a crash |

For IAP testing, use the iOS Simulator with a StoreKit configuration or a
TestFlight build with a Sandbox tester. A real iPhone is not required for every
purchase-flow test. Simulator testing does not validate push delivery; borrow a
physical iPhone or ask a tester to validate APNs/FCM before release.

---

## Phase 7 — App Store Connect setup

### 7.1 Create the app record

App Store Connect → **My Apps → + → New App**:

- Platform: **iOS**
- Name: **Loki Partnerz** (must be unique on the App Store; use a subtitle if
  needed)
- Primary language: English
- Bundle ID: `com.lwv.bridalbookermachine`
- SKU: something internal, for example `lokipartnerz-ios-001`
- User access: full access for your team

### 7.2 App information

- **Category:** Business (or Productivity, if you prefer)
- **Content rights:** answer honestly. If the app displays content owned by third
  parties, confirm you have the rights.
- **Age rating:** complete the questionnaire. A lead-management app with no
  mature content is usually 4+ or 12+.
- **Made for Kids:** No.

### 7.3 Pricing and in-app products (real money)

- **App price:** Free (the app is free to download; access is sold as IAP).
- In **App Store Connect → Monetization → In-App Purchases**, create:
  - `com.lwv.bridalbookermachine.basic.nrs2` — **Non-Renewing Subscription**
  - `com.lwv.bridalbookermachine.extended.nrs2` — **Non-Renewing Subscription**
- Give each product a reference name, a duration description that matches the
  backend `duration_days`, and an App Store price. The iOS app displays
  StoreKit's localized price, and the backend stores the price/currency from
  Apple's signed transaction, so the App Store price is the real charged price.
- Set the App Store price to the same amount you charge on Android/web
  (currently **₹4,999 for Basic / 15 days** and **₹9,999 for Extended Basic /
  30 days**). If Apple does not offer that exact India price point, pick the
  closest point and use that number in your marketing; the app and receipt will
  both show the App Store price.
- Non-renewing subscriptions do not have a duration setting in App Store
  Connect. Put the duration in the product description/localized text and keep
  the backend `duration_days` as the source of truth.
- Upload the product screenshot that App Store Connect requires and submit both
  products **with the first app version**. Products must be in
  `Ready to Submit`/approved state for review.
- Add the products to the first version's **In-App Purchases** section and add
  review notes: fixed-term access, no auto-renewal, and how to restore access
  (sign in with the same account → **Restore account access**).

#### Paid Apps agreement (required before any real sale)

In **App Store Connect → Business**:

1. Accept the **Paid Applications Agreement** (Account Holder only).
2. Complete **Banking** (bank account in the legal entity's name).
3. Complete **Tax** forms (India: typically the U.S. W-8BEN for an individual or
   W-8BEN-E for a company, plus local GST details if applicable).
4. Wait until the agreement status is **Active** and the bank/tax status shows
   no pending action. Real purchases cannot settle before this.

#### 15% commission — App Store Small Business Program

Apple's standard IAP commission is **30%**. To pay **15%**:

1. The Account Holder enrolls in the **App Store Small Business Program**
   (App Store Connect → Business → App Store Small Business Program). It is
   free.
2. Eligibility: **≤ USD 1,000,000** in prior-calendar-year proceeds across all
   your apps and associated developer accounts, or a developer new to the App
   Store.
3. List every **Associated Developer Account** in the enrollment form.
4. After approval, the 15% rate starts **15 days after the end of Apple's fiscal
   month in which you were approved** — not on the approval day. Sales before
   that date are charged at 30%, and Apple does not backdate them. Enroll well
   before launch.
5. Confirm the reduced rate in **Payments and Financial Reports** before
   announcing a 15% margin internally.

Non-renewing subscriptions do **not** get the automatic 15% that auto-renewable
subscriptions receive after a subscriber's first paid year. For this app,
enrollment in the Small Business Program is the only way to reach 15%.

#### First real-money purchase

After the app is live (not TestFlight):

1. Buy the cheapest plan with a real Apple ID and a real payment method.
2. Confirm the App Store receipt email and the bank settlement report.
3. Confirm the backend row in `subscription_history` has
   `payment_mode = 'apple_iap'`, the correct `amount_paid`/`currency`, and a
   future `end_date`.
4. Confirm the account can claim leads and that a second device restores access
   by signing in.
5. Refund the test purchase in App Store Connect if needed; a refund does not
   create a second term because `apple_transaction_id` is unique.

### 7.4 App Privacy

Complete the privacy questionnaire. At minimum, the app collects account and
contact data, and uses push notifications and Facebook App Events. A conservative
answer set:

- **Data linked to the user:** Yes.
- **Data used for tracking:** No. The app disables Facebook Advertiser ID
  collection (`FacebookAdvertiserIDCollectionEnabled = false`), so do not turn on
  ATT or IDFA collection.
- **Contact Info:** Name, email address, phone number, other contact info.
- **User Content:** Other user content (profile links, business details, notes).
- **Identifiers:** User ID, device ID (FCM token).
- **Usage Data:** Product interaction (Facebook App Events).
- **Diagnostics:** Only if your final SDK set collects crash/diagnostic data.

Review the Facebook SDK's data disclosure and the Firebase/Google privacy
manifests. Do not declare "no data collected"; this app has accounts and leads.

### 7.5 Screenshots

Screenshots must show the app in use, not the splash or login screen. Show the
dashboard, leads, claim flow, and settings.

App Store Connect will list the exact required sizes. At minimum prepare:

- iPhone 6.9-inch (for example 1320×2868 or 2868×1320).
- iPhone 6.5-inch (1242×2688 or 1284×2778) if requested.
- iPad 13-inch if the app remains universal (`TARGETED_DEVICE_FAMILY = 1,2`).

If you do not want to support iPad, change `TARGETED_DEVICE_FAMILY` to `1` and
retest. Apple encourages iPad support, but iPhone-only apps are allowed.

### 7.6 Metadata

- **Subtitle:** e.g. "Lead management for artists".
- **Description:** describe the actual features. Do not mention "subscribe on our
  website" or link to a purchase page.
- **Keywords:** lead management, makeup artist, bridal, bookings, CRM.
- **Support URL:** `https://bbm.lokiwebvibe.com/support.html`.
- **Privacy Policy URL:** `https://bbm.lokiwebvibe.com/privacy.html`.
- **Marketing URL:** optional. Leave blank unless you have a landing page that
  does not direct iOS users to an external payment method for digital plans.

Do not use the marketing URL as an in-app payment link or steer iOS customers to
external payment for digital plan access.

---

## Phase 8 — TestFlight

1. In Xcode, select **Any iOS Device (arm64)**.
2. **Product → Archive**.
3. In Organizer, **Distribute App → App Store Connect → Upload**.
4. Wait for processing in App Store Connect → TestFlight.
5. Add internal testers first. Internal testing does not require Beta App Review.
6. Test push, login, deletion, printing, and video on a real device. Test StoreKit
   purchases with a Sandbox tester.
7. For external testers, submit the build for Beta App Review.

TestFlight builds expire after 90 days.

---

## Phase 9 — Submit for App Review

1. In App Store Connect, select the processed build.
2. Fill in **App Review Information**:
   - Contact name, phone, email.
   - Provide both an active, non-admin artist demo account and an inactive
     artist account for purchase testing. The app logs in with **username**, not
     email. Do not use an admin or telecaller account.
   - **Notes:** use the template below.
3. Answer export compliance. The app sets
   `ITSAppUsesNonExemptEncryption = false` for standard HTTPS only.
4. Select **Manually release** for your first release so you can control the
   launch.
5. **Add for Review → Submit**.

### Review notes template

```text
Loki Partnerz is a lead-management app for makeup artists. Users can register
or sign in, purchase a fixed-term plan through Apple's in-app purchase sheet,
view and claim leads, manage their profile, and receive push notifications.
Purchases do not auto-renew. The active demo account can access the full app.

The Basic and Extended Basic plans are non-renewing subscriptions. Product
identifiers: com.lwv.bridalbookermachine.basic.nrs2 and
com.lwv.bridalbookermachine.extended.nrs2. The app displays the localized App Store
price and grants access for the duration shown on the plan card. Use the
inactive test account below to review the purchase sheet.

Active demo account:
  Username: <demo-username>
  Password: <demo-password>

Inactive purchase-test account:
  Username: <inactive-demo-username>
  Password: <inactive-demo-password>

Account deletion: Settings > Delete Account (available to signed-in users).
Privacy policy: https://bbm.lokiwebvibe.com/privacy.html
Support: https://bbm.lokiwebvibe.com/support.html / contact@lokiwebvibe.com
```

> Be honest about how accounts are created and how payment unlocks digital
> features. Include a working demo account and instructions for finding the
> plans. Never direct iOS users to a website or Razorpay checkout for digital
> access.

---

## Phase 10 — After approval

1. Release the app.
2. Copy the App Store URL (`https://apps.apple.com/app/id<APP_ID>`).
3. Update the iOS `app_version_config` row's `playstore_url` field to that URL.
   The admin settings screen now has an **iOS** platform option where you can
   paste the App Store URL.
4. Increment the build number for every future upload.
5. Monitor reviews and crashes. This app does not currently include Crashlytics;
   add it if you want production crash reporting.

---

## Commands cheat sheet

```bash
# First-time setup
flutter pub get
cd ios && pod install --repo-update && cd ..

# Debug on a device
flutter run -d <device-id>

# Analyze
flutter analyze

# Regenerate icons (keep alpha removal)
dart run flutter_launcher_icons

# Build an IPA (signing must be configured in Xcode first)
flutter build ipa --release

# Where the IPA goes
build/ios/ipa/
```

If `flutter build ipa` complains about signing, open `ios/Runner.xcworkspace`,
select the Runner target, and fix **Signing & Capabilities** first.

---

## Troubleshooting

### `pod install` fails with a deployment target error

Firebase 12.x requires iOS 15.0. Confirm:

- `ios/Podfile` starts with `platform :ios, '15.0'`.
- `post_install` sets `IPHONEOS_DEPLOYMENT_TARGET` to `15.0`.
- `ios/Runner.xcodeproj/project.pbxproj` has `IPHONEOS_DEPLOYMENT_TARGET = 15.0;`.

If needed:

```bash
cd ios
rm -rf Pods Podfile.lock
pod install --repo-update
```

### `No such module 'Firebase'` or missing plugin symbols

- Open `Runner.xcworkspace`, not `Runner.xcodeproj`.
- Run `pod install`.
- Clean: **Product → Clean Build Folder** (Shift+Cmd+K), then rebuild.

### Push notifications do not arrive

Check, in order:

1. Real device, not simulator.
2. App ID has Push Notifications enabled.
3. Xcode Runner target has the Push Notifications capability.
4. Background Modes has Remote notifications.
5. APNs key is uploaded to Firebase with the correct Key ID and Team ID.
6. The iOS app in Firebase uses bundle ID `com.lwv.bridalbookermachine`.
7. Notification permission was granted.
8. The backend saved the FCM token (`save_fcm_token.php`).

### "Invalid App Store Icon" / transparent icon

The icon was flattened in this pass. If you regenerate icons, keep
`remove_alpha_ios: true` in `pubspec.yaml`, or use ImageMagick:

```bash
magick mogrify -background white -alpha remove -alpha off \
  ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png
```

### "Missing API declaration" / ITMS-91053

The app's own `PrivacyInfo.xcprivacy` covers `UserDefaults`. If App Store
Connect reports a missing declaration from a third-party SDK, update that pod.
Firebase 12.x and Facebook SDK 18.x ship privacy manifests. If the Razorpay pod
or StoreKit plugin is flagged, review the exact SDK report and update the
dependency before resubmitting.

### Account deletion fails

- Confirm `mobile_api/delete_account.php` is uploaded (production currently
  returns 404).
- Confirm the user's token is valid and the user is not an admin.
- Check the PHP error log. The endpoint deletes related rows inside a
  transaction and rolls back on failure.

### iOS version check returns 500

Run `mobile_api/migrations/2026_11_05_add_ios_app_version.sql` and upload the
updated `check_app_version.php`. The updated endpoint also returns a
non-blocking response when the row is missing.

### StoreKit products do not load or purchases fail

- Confirm the Paid Apps agreement is active and the products are approved or
  available to the Sandbox tester.
- Confirm product IDs exactly match `subscription_plans.apple_product_id`.
- Confirm the product type is **Non-Renewing Subscription** and the backend
  allows the environment being tested.
- Production should accept `Production,Sandbox`; App Review and TestFlight send
  Sandbox transactions. Sandbox rows are marked
  `payment_mode = 'apple_iap_sandbox'`.
- Check server logs for `[APPLE_IAP]` errors and make sure
  `verify_apple_purchase.php` is uploaded.

---

## Final pre-submission checklist

- [ ] `flutter analyze` passes.
- [ ] `pod install` succeeds on the Mac.
- [ ] Xcode signing team selected; no signing errors.
- [ ] Minimum iOS is 15.0.
- [ ] Push Notifications capability enabled.
- [ ] Background Modes → Remote notifications enabled.
- [ ] `GoogleService-Info.plist` is in Copy Bundle Resources and the bundle ID
      matches Firebase.
- [ ] `PrivacyInfo.xcprivacy` is in Copy Bundle Resources.
- [ ] App icon 1024×1024 has no alpha channel.
- [ ] iOS build number is higher than every previous upload.
- [ ] Production `delete_account.php` works (no 404).
- [ ] iOS version row exists; `check_app_version.php` returns 200.
- [ ] App Store URL added to the iOS version row after the record exists.
- [ ] `support.html` and `privacy.html` are live.
- [ ] Live privacy disclosures match actual Firebase, Meta, WhatsApp, email,
      Apple, Razorpay, and backend data handling; App Store Connect privacy answers and
      the app privacy manifest have been checked against the final SDK build.
- [ ] iOS plan purchase uses StoreKit only; no Razorpay checkout or external
      purchase link is present.
- [ ] StoreKit products exist, have the correct type/IDs/prices, and match the
      backend plan durations.
- [ ] Registration, sign-in, inactive-account navigation, and plan purchase
      work on iOS.
- [ ] Account access can be restored by signing into the same Loki Partnerz
      account, and expired transactions do not grant a new term.
- [ ] Demo account is active and can access the full app.
- [ ] Screenshots show real app screens (not login/splash).
- [ ] App Privacy answers completed.
- [ ] Tested on a real iPhone and, if universal, an iPad.
- [ ] TestFlight build passes internal testing.
