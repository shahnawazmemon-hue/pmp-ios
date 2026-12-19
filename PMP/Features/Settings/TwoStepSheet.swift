import AuthenticationServices
import SwiftUI

/// Shown when the API asks this person, an admin or manager of the organization, to sign in with two
/// steps: their password and a code from an authenticator app. Keycloak asks for the code, or the first
/// time helps them add an authenticator (scan a QR code with Google Authenticator, 1Password and so on).
struct TwoStepSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "lock.shield").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text("Sign in with two steps").font(.title2.bold())
                Text("Admins and managers approve repairs, bills and payouts and see every tenant, so \(model.organization?.orgName ?? "your organization") asks for a code from an authenticator app as well as your password.")
                    .foregroundStyle(.secondary)
                Text("The first time, you'll scan a QR code with an authenticator app (Google Authenticator, Microsoft Authenticator, 1Password or Apple Passwords). After that, enter the 6-digit code it shows. It's asked again every 12 hours.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Spacer()
                Button {
                    Task { await signIn() }
                } label: {
                    Label(busy ? "Signing in…" : "Continue", systemImage: "key.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle())
                .disabled(busy)
                Button("Not now") { dismiss() }.frame(maxWidth: .infinity)
            }
            .padding(24)
        }
        .interactiveDismissDisabled(busy)
    }

    private func signIn() async {
        busy = true
        defer { busy = false }
        do {
            try await model.signInAgain(twoSteps: true) { url in
                try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                                preferredBrowserSession: .ephemeral)
            }
            dismiss()
        } catch let cancelled as ASWebAuthenticationSessionError where cancelled.code == .canceledLogin {
            // Closed the sheet: try again or leave it for now
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
