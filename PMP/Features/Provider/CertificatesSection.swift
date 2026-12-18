import PhotosUI
import SwiftUI

/// "Licence and insurance": the provider sends the platform their certificates (a PDF or a photo), which
/// the reviewers check before verifying them. Only the provider and the reviewers can see them.
struct CertificatesSection: View {
    @Environment(AppModel.self) private var model
    @State private var certificates: [ProviderCertificate] = []
    @State private var kind = "LICENSE"
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(certificates) { cert in
                HStack {
                    VStack(alignment: .leading) {
                        Text(cert.kind == "LICENSE" ? "Licence" : "Insurance")
                        Text(cert.fileName).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(state(cert.status)).font(.caption).foregroundStyle(cert.status == "REJECTED" ? .red : .secondary)
                }
            }
            Picker("Adding", selection: $kind) {
                Text("Licence").tag("LICENSE")
                Text("Insurance").tag("INSURANCE")
            }
            .pickerStyle(.segmented)
            HStack {
                PhotosPicker(selection: $photo, matching: .images) { Label("Photo", systemImage: "camera") }
                Spacer()
                Button { importing = true } label: { Label("PDF", systemImage: "doc") }
            }
            .buttonStyle(.borderless)
            .disabled(busy)
            if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Licence and insurance")
        } footer: {
            Text("The platform checks these against the details in your profile before verifying you. Only the platform's reviewers see them.")
        }
        .task { await load() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let jpeg = await PhotoPrep.load([item]).first else { error = "That photo could not be read"; return }
                await send(jpeg, "image/jpeg", kind == "LICENSE" ? "licence.jpg" : "insurance.jpg")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let open = url.startAccessingSecurityScopedResource()
                defer { if open { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { error = "That file could not be opened"; return }
                await send(data, "application/pdf", url.lastPathComponent)
            }
        }
    }

    private func state(_ status: String) -> String {
        switch status {
        case "AVAILABLE": "Sent"
        case "PROCESSING", "PENDING_UPLOAD": "Checking…"
        default: "Not accepted; send it again"
        }
    }

    private func load() async {
        certificates = (try? await model.service.myCertificates()) ?? certificates
    }

    private func send(_ data: Data, _ type: String, _ name: String) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await model.service.uploadCertificate(data, kind: kind, contentType: type, name: name)
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
