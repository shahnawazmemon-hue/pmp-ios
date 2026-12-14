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
                .frame(width: 96, height: 96)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            VStack(spacing: 8) {
                Text("Nestly").font(.largeTitle.weight(.heavy))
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

    var body: some View {
        ContentUnavailableView {
            Label("No home yet", systemImage: "house")
        } description: {
            Text("You are signed in, but no property manager has added you yet. Open the invitation email from them on this phone, then try again. Meanwhile, Find a home shows homes for rent, and your applications.")
        } actions: {
            Button("Sign out") { model.signOut() }
        }
    }
}
