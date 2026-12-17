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

/// Signed in, in no organization yet: asked once what brings them here, then set up for it. Anyone a
/// landlord invited by their verified email address has already been connected when they signed in.
struct NoOrganizationView: View {
    @Environment(AppModel.self) private var model
    @State private var intent: Intent?
    @State private var loaded = false
    @State private var becomingProvider = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if model.provider != nil {
                    ContentUnavailableView {
                        Label(model.provider?.businessName ?? "Your account", systemImage: "person.crop.circle")
                    } description: {
                        Text("You work as a repair provider: your jobs are under Work.")
                    } actions: {
                        Button("Sign out") { model.signOut() }
                    }
                } else if !loaded {
                    ProgressView()
                } else if let intent {
                    SetUp(intent: intent, becomingProvider: $becomingProvider) { self.intent = nil }
                } else {
                    List {
                        Section {
                            ForEach(Intent.allCases) { choice in
                                Button {
                                    Task { await pick(choice) }
                                } label: {
                                    Label {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(choice.title).foregroundStyle(.primary)
                                            Text(choice.detail).font(.caption).foregroundStyle(.secondary)
                                        }
                                    } icon: {
                                        Image(systemName: choice.symbol)
                                    }
                                }
                            }
                        } header: {
                            Text("What brings you here?")
                        }
                        if let error { Section { Text(error).foregroundStyle(.red) } }
                        Section { Button("Sign out", role: .destructive) { model.signOut() } }
                    }
                }
            }
            .navigationTitle("Welcome")
        }
        .task {
            intent = (try? await model.service.profile())?.intent
            loaded = true
        }
        .sheet(isPresented: $becomingProvider) { ProviderFormView(existing: nil) }
    }

    private func pick(_ choice: Intent) async {
        do {
            intent = try await model.service.setIntent(choice).intent
            error = nil
            if choice == .PROVIDER { becomingProvider = true }
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// Setting someone up for what they said brings them here.
private struct SetUp: View {
    @Environment(AppModel.self) private var model
    let intent: Intent
    @Binding var becomingProvider: Bool
    let somethingElse: () -> Void

    @State private var name = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            switch intent {
            case .MANAGER:
                Section {
                    TextField("Organization name", text: $name).textContentType(.organizationName)
                    Button(busy ? "Creating…" : "Create organization") { Task { await create() } }
                        .disabled(busy || name.trimmed.isEmpty)
                } header: {
                    Text("Your organization")
                } footer: {
                    Text("Your company, or just your own properties. You'll be its admin; the web console has everything for managing.")
                }
            case .TENANT, .OWNER:
                Section {
                    TextField("Join code, like K7MQ-4XRP", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    Button(busy ? "Joining…" : "Join") { Task { await join() } }
                        .disabled(busy || code.trimmed.isEmpty)
                } header: {
                    Text(intent == .TENANT ? "Connect to your home" : "Connect to your property")
                } footer: {
                    Text("Invited by email? You're connected as soon as you sign in with that address, once it's verified. Otherwise enter the code your \(intent == .TENANT ? "landlord" : "property manager") gave you.")
                }
            case .PROSPECT:
                Section {
                    Label("Open Find a home below to browse homes for rent and apply.", systemImage: "magnifyingglass")
                }
            case .PROVIDER:
                Section {
                    Button("Sign up as a repair provider") { becomingProvider = true }
                } footer: {
                    Text("The platform checks your licence and insurance, then you go online for jobs near you.")
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            Section {
                Button("Something else", action: somethingElse)
                Button("Sign out", role: .destructive) { model.signOut() }
            }
        }
    }

    private func create() async {
        busy = true
        defer { busy = false }
        do {
            let org = try await model.service.createOrganization(name.trimmed)
            await model.joined(org.id)
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func join() async {
        busy = true
        defer { busy = false }
        do {
            let membership = try await model.service.acceptCode(code.trimmed)
            await model.joined(membership.orgId)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
