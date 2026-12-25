import SwiftUI

/// Email, quiet hours and what to leave out; for staff, being on call.
struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var settings: NotificationSettings?
    @State private var quiet = false
    @State private var from = NotificationSettings.time("22:00") ?? .now
    @State private var until = NotificationSettings.time("07:00") ?? .now
    @State private var busy = false
    @State private var saved = false
    @State private var error: String?

    private static let kinds = [("REMINDER", "Reminders"), ("CONVERSATION", "Messages about repairs and visits"),
                                ("PRODUCT", "News about the product")]
    private var staff: Bool { ["ADMIN", "MANAGER", "STAFF"].contains(model.organization?.role ?? "") }

    var body: some View {
        Form {
            if let current = settings {
                Section {
                    TextField("Email", text: bind(\.email, or: ""))
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Toggle("Notify this iPhone", isOn: bind(\.pushEnabled))
                } footer: {
                    Text("Leave the email empty to get none. Everything also lands in your inbox here.")
                }
                Section {
                    Toggle("Quiet hours", isOn: $quiet)
                    if quiet {
                        DatePicker("From", selection: $from, displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: $until, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("Emergencies and legal notices still come through.")
                }
                Section {
                    ForEach(Self.kinds, id: \.0) { kind, title in
                        Toggle(title, isOn: Binding(get: { current.receives(kind) },
                                                    set: { settings?.setReceives(kind, $0); saved = false }))
                    }
                } header: {
                    Text("Send me")
                } footer: {
                    Text("Payments, leases, legal notices and emergencies are always sent.")
                }
                if staff {
                    Section {
                        Toggle("I'm on call", isOn: bind(\.onCall))
                    } footer: {
                        Text("Sends you emergencies and repairs waiting for approval. With nobody on call, every manager gets them.")
                    }
                }
                if saved { Section { Label("Saved", systemImage: "checkmark.circle").foregroundStyle(.green) } }
            } else if error == nil {
                ProgressView()
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "Saving…" : "Save") { Task { await save() } }.disabled(busy || settings == nil)
            }
        }
        .task { await load() }
    }

    private func bind<T>(_ path: WritableKeyPath<NotificationSettings, T>) -> Binding<T> {
        Binding(get: { settings![keyPath: path] }, set: { settings?[keyPath: path] = $0; saved = false })
    }

    private func bind(_ path: WritableKeyPath<NotificationSettings, String?>, or empty: String) -> Binding<String> {
        Binding(get: { settings?[keyPath: path] ?? empty }, set: { settings?[keyPath: path] = $0; saved = false })
    }

    private func load() async {
        do {
            show(try await model.service.notificationSettings() ?? .first(email: model.profile.email))
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func show(_ s: NotificationSettings) {
        settings = s
        quiet = s.quietStart != nil
        if let start = NotificationSettings.time(s.quietStart) { from = start }
        if let end = NotificationSettings.time(s.quietEnd) { until = end }
    }

    private func save() async {
        guard var s = settings else { return }
        busy = true
        defer { busy = false }
        let email = (s.email ?? "").trimmingCharacters(in: .whitespaces)
        s.email = email.isEmpty ? nil : email
        s.quietStart = quiet ? NotificationSettings.text(from) : nil
        s.quietEnd = quiet ? NotificationSettings.text(until) : nil
        s.onCall = staff && s.onCall
        do {
            show(try await model.service.save(s))
            saved = true
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
