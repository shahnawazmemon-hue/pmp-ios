import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var busy = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "house.fill")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            VStack(spacing: 8) {
                Text("Ledger").font(.largeTitle.bold())
                Text("Your home, in one place").font(.title3.bold())
                Text("Pay rent, see what you owe, and report repairs. Looking for a place? Find a home needs no account.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            if let error = model.signInError {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button {
                busy = true
                Task {
                    await model.signIn { url in
                        try await webAuthenticationSession.authenticate(
                            using: url, callbackURLScheme: "com.pmp.app", preferredBrowserSession: .ephemeral)
                    }
                    busy = false
                }
            } label: {
                Group {
                    if busy { ProgressView() } else { Text("Sign in") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle())
            .disabled(busy)
        }
        .padding(24)
    }
}

struct NoOrganizationView: View {
    @Environment(AppModel.self) private var model
    @State private var becomingProvider = false

    var body: some View {
        ContentUnavailableView {
            if model.provider != nil {
                Label(model.provider?.businessName ?? "Your account", systemImage: "person.crop.circle")
            } else {
                Label("No home yet", systemImage: "house")
            }
        } description: {
            if model.provider != nil {
                Text("You work as a repair provider: your jobs are under Work.")
            } else {
                Text("You are signed in, but no property manager has added you yet. Open the invitation email from them on this phone, then try again. Meanwhile, Find a home shows homes for rent, and your applications.")
            }
        } actions: {
            if model.provider == nil {
                Button("Work as a repair provider") { becomingProvider = true }
                    .buttonStyle(.borderedProminent)
            }
            Button("Sign out") { model.signOut() }
        }
        .sheet(isPresented: $becomingProvider) { ProviderFormView(existing: nil) }
    }
}
