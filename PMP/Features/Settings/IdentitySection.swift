import SwiftUI

/// Verify your identity: on the ID service's page, then back here. Badges show on your listings.
struct IdentitySection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var identity: MyIdentity?
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Section {
            if let identity, identity.status == "VERIFIED" {
                Label("Verified as \(identity.verifiedName ?? "you")", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                if identity.test { Text("Test check: nothing was checked").font(.caption).foregroundStyle(.orange) }
            } else {
                TextField("Your name as on your ID", text: $name).textContentType(.name)
                Button {
                    Task { await start() }
                } label: {
                    Label(busy ? "Starting…" : "Verify my identity", systemImage: "person.text.rectangle")
                }
                .disabled(busy || identity?.status == "PROCESSING")
                if identity?.status == "PROCESSING" { Text("Being reviewed; usually a few minutes.").font(.caption) }
                if identity?.status == "REQUIRES_INPUT" { Text("That didn't work. Please try again.").font(.caption).foregroundStyle(.orange) }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        } header: {
            Text("Identity")
        } footer: {
            Text("You photograph an ID and take a selfie on our ID partner's secure page. We keep only that you were verified and the name on the ID.")
        }
        .task { identity = try? await model.service.myIdentity() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, identity?.status == "PENDING" || identity?.status == "PROCESSING" {
                Task { identity = try? await model.service.refreshIdentity() }
            }
        }
    }

    private func start() async {
        busy = true
        defer { busy = false }
        do {
            let s = try await model.service.startIdentity(name: name.isEmpty ? nil : name)
            if let url = s.url { openURL(url) }
            identity = try await model.service.myIdentity()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
