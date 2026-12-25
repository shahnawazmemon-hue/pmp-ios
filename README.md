# PMP for iPhone

The tenant app for the Property Management Platform ([pmp-backend](https://github.com/shahnawazmemon-hue/pmp-backend)):
see what you owe and pay it, see your lease, and report repairs.

SwiftUI, iOS 18 or later, Swift 6. No third-party libraries: sign-in is OpenID Connect with PKCE in
the system's web sign-in sheet (`WebAuthenticationSession`), tokens are kept in the Keychain.

## Build and run

```bash
brew install xcodegen
xcodegen generate          # writes PMP.xcodeproj from project.yml (not in Git)
open PMP.xcodeproj
```

Pick an iPhone simulator and run (⌘R). Tests: ⌘U, or

```bash
xcodebuild test -project PMP.xcodeproj -scheme PMP -destination 'platform=iOS Simulator,name=iPhone 17'
```

Run `xcodegen generate` again after pulling changes that add or move files.

CI (`.github/workflows/ci.yml`) does the same on every pull request: generates the project, builds
for the newest iPhone simulator on the runner (no signing) and runs the tests.

### Trust the LAN's certificate first

The app talks to the LAN cluster over HTTPS with certificates from the LAN's private CA
(pmp-backend: `deploy/lan/tls.sh`). The simulator or phone must trust that CA, or sign-in fails with
"does not trust the server's certificate".

- **Simulator** (once per simulator; boot it first):
  `xcrun simctl keychain booted add-root-cert "$(mkcert -CAROOT)/rootCA.pem"`
- **iPhone**: AirDrop `$(mkcert -CAROOT)/rootCA.pem` to the phone, install the profile (Settings,
  Profile Downloaded), then turn on full trust in Settings, General, About, Certificate Trust Settings.

Sign in as `tenant1` / `tenant1` (a tenant) or `vendor1` / `vendor1` (a vendor, who also sees Jobs),
test users in the Keycloak realm. The app asks for an offline token so it stays signed in; the realm
must allow it (pmp-backend: recreate Keycloak after pulling), or set `PMP_OIDC_SCOPE` without
`offline_access` in `Config/Local.xcconfig`.

## Configuration

`Config/Debug.xcconfig` and `Config/Release.xcconfig` set the API (`https://192.168.68.63`) and Keycloak
(`https://192.168.68.71:8443/realms/pmp`, client `pmp-ios`, redirect `com.pmp.app:/oauth2redirect`).
Overrides for your machine only go in `Config/Local.xcconfig` (ignored by Git). Debug builds offer
"Add a test bank account", which uses the API's fake payment provider.

## What is in it

| Tab | What |
|---|---|
| Home | the lease (opens straight into it when there is one): the address, what you owe, Pay, autopay with a limit, open charges, payments, notice to move out |
| Repairs | what you reported and how far it got; report a new problem with kind, urgency, details and up to 6 photos, or say it out loud and check the form it fills in (when the API has a speech server); on a request: its photos (add more), and stars for the vendor once it is fixed |
| Jobs | for someone who signs in for a vendor: open jobs first; accept or decline, directions, check in on site (location, once), mark as done with notes and an invoice; the reported photos, and adding your own while on the job; emergency offers show the time to accept by; invoices and money waiting to be collected |
| Find a home | for anyone, signed in or not: homes for rent on a map with price pins (move the map, then *Search this area*) or as a list; search by place, filters for bedrooms, rent, type, pets and amenities. A home's page: photos, video and floor plans, facts, amenities and policies, a map with nearby schools, groceries, transit, parks, health care and places to eat (OpenStreetMap), *Ask for a tour* (no account) and *Apply* (signs in first; *Register* on the sign-in page makes an account). *My applications* lists your own and lets you withdraw one still open |
| Inbox | everything the app told you here, newest first, unread ones marked (the tab and the app icon show how many); tapping one opens the job, repair or lease it is about; mark all read |
| Account | name and email, the property manager (switch if there are several), the bank account money owed to you goes to, notifications (email, quiet hours, what to leave out, on call for staff), sign out |

After upload the server scans each photo for malware (a few seconds, shown as "Checking") and makes
upright copies without metadata: lists load the 480 px copy, opening a photo the 1600 px one.
Photos are redrawn on the phone before they leave it: a plain JPEG, at most 2048 px, with no location
or camera details. They go straight to storage through a signed link; the token never goes with them.

Paying, adding a way to pay, autopay and payout accounts need a sign-in from the last 5 minutes: the
app stays signed in for weeks, so when the API asks (401 `insufficient_user_authentication`) it opens
Keycloak's sign-in sheet for the password again (and the second step, if set up), then finishes the
action. Cancelling does nothing.

## Paying and payouts

Cards and bank accounts are added in Stripe's own sheet when the API runs with Stripe (see the API's
README, "Stripe test mode on the LAN"): card numbers and bank logins go to Stripe, never to the API.
Test card `4242 4242 4242 4242` (any future date, any CVC); bank: "Test Institution". Payouts (vendors,
owners) go through Stripe's onboarding pages, opened in the app; when you come back, the app adds the
account once Stripe has it ready. With the API's fake provider (no Stripe keys), the same buttons add
test methods. The Stripe SDK comes from Swift Package Manager (`xcodegen generate` adds it; the first
build downloads it).

## Push notifications

Once signed in, the app asks once whether it may send notifications. If you allow it, the phone gets
its push token from Apple and tells the API (`PUT /v1/me/devices`); signing out removes it. Emergency
offers, payment reminders and repair updates then arrive as notifications, also as banners while the
app is open, and tapping one opens the job, repair or lease it is about, switching to its property
manager first if you have several. Opening it counts what was said about it as read.

Push needs a real iPhone (or a simulator on Apple silicon) and your own Apple identity, because a
bundle id is unique across all of Apple:

1. On developer.apple.com, Identifiers: register an App ID (for example `com.yourname.pmp`) with
   **Push Notifications** ticked. Your Team ID is under Membership details.
2. In `Config/Local.xcconfig` (not in Git):

   ```
   PMP_BUNDLE_ID = com.yourname.pmp
   PMP_DEVELOPMENT_TEAM = ABCDE12345
   ```

3. `xcodegen generate`, then run on your phone. Xcode signs with the push entitlement.
4. Give the backend the APNs key once (pmp-backend: `deploy/lan/apns-key.sh AuthKey_KEYID.p8 <TEAM_ID>
   com.yourname.pmp`).

Debug builds register as `sandbox`, Release builds (TestFlight, App Store) as `production`.

Paying sends one idempotency key per attempt: if the answer is lost and you tap Pay again, you are
not charged twice. A declined payment starts a new attempt.

Signed out, the tabs are *Find a home* and *Sign in*; signed in with no home yet, *Find a home* and
*Account*. Signing in from a home's *Apply* keeps you on that home.

## Not done yet

- Giving notice, documents.
- CI on GitHub's macOS runners.
