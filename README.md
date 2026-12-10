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
xcodebuild test -project PMP.xcodeproj -scheme PMP -destination 'platform=iOS Simulator,name=iPhone 16'
```

Run `xcodegen generate` again after pulling changes that add or move files.

### Trust the LAN's certificate first

The app talks to the LAN cluster over HTTPS with certificates from the LAN's private CA
(pmp-backend: `deploy/lan/tls.sh`). The simulator or phone must trust that CA, or sign-in fails with
"does not trust the server's certificate".

- **Simulator** (once per simulator; boot it first):
  `xcrun simctl keychain booted add-root-cert "$(mkcert -CAROOT)/rootCA.pem"`
- **iPhone**: AirDrop `$(mkcert -CAROOT)/rootCA.pem` to the phone, install the profile (Settings,
  Profile Downloaded), then turn on full trust in Settings, General, About, Certificate Trust Settings.

Sign in as `tenant1` / `tenant1` (a test user in the Keycloak realm).

## Configuration

`Config/Debug.xcconfig` and `Config/Release.xcconfig` set the API (`https://192.168.68.63`) and Keycloak
(`https://192.168.68.71:8443/realms/pmp`, client `pmp-ios`, redirect `com.pmp.app:/oauth2redirect`).
Overrides for your machine only go in `Config/Local.xcconfig` (ignored by Git). Debug builds offer
"Add a test bank account", which uses the API's fake payment provider.

## What is in it

| Tab | What |
|---|---|
| Home | the lease (opens straight into it when there is one): what you owe, Pay, open charges, payments |
| Repairs | what you reported and how far it got; report a new problem with kind, urgency and details |
| Account | name and email, the property manager (switch if there are several), sign out |

Paying sends one idempotency key per attempt: if the answer is lost and you tap Pay again, you are
not charged twice. A declined payment starts a new attempt.

## Not done yet

- The property's address on the lease (the API does not give tenants the property yet).
- A real payment provider's sheet for adding cards and bank accounts (only the test account now), autopay.
- Photos with repair reports, notifications, giving notice, documents.
- CI on GitHub's macOS runners.
