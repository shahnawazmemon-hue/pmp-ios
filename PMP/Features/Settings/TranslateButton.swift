import SwiftUI

/// "Translate" under a message: the assistant's translation shows under the original, which stays the one of record.
struct TranslateButton: View {
    @Environment(AppModel.self) private var model
    let text: String
    @State private var translation: Translation?
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        if let translation {
            VStack(alignment: .leading, spacing: 2) {
                Text("Translated by the assistant").font(.caption2).foregroundStyle(.secondary)
                Text(translation.text).font(.subheadline)
            }
            .padding(.leading, 8)
            .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor.opacity(0.5)).frame(width: 2) }
        } else {
            Button(busy ? "Translating…" : failed ? "Couldn't translate; try again" : "Translate") {
                Task { await go() }
            }
            .font(.caption).buttonStyle(.borderless).disabled(busy)
        }
    }

    private func go() async {
        busy = true
        defer { busy = false }
        do {
            translation = try await model.service.translate(text)
            failed = false
        } catch {
            failed = true
        }
    }
}

/// The language messages are translated into for me.
struct LanguageSection: View {
    @Environment(AppModel.self) private var model
    @State private var language = ""
    @State private var loaded = false

    static let languages: [(tag: String, name: String)] = [
        ("en", "English"), ("es", "Español"), ("zh-Hans", "中文（简体）"), ("zh-Hant", "中文（繁體）"), ("vi", "Tiếng Việt"),
        ("tl", "Tagalog"), ("ar", "العربية"), ("fr", "Français"), ("ko", "한국어"), ("ru", "Русский"), ("pt", "Português"),
        ("hi", "हिन्दी"), ("ur", "اردو"), ("pl", "Polski"),
    ]

    var body: some View {
        Section {
            Picker("My language", selection: $language) {
                Text("The phone's").tag("")
                ForEach(Self.languages, id: \.tag) { Text($0.name).tag($0.tag) }
            }
        } footer: {
            Text("Messages from your manager, tenants or vendors are translated into it when you tap Translate.")
        }
        .task {
            if let p = try? await model.service.myProfile() { language = p.language ?? "" }
            loaded = true
        }
        .onChange(of: language) { _, new in
            guard loaded else { return }
            let tag = new.isEmpty ? (Locale.current.language.languageCode?.identifier) : new
            Task { _ = try? await model.service.setLanguage(new.isEmpty ? tag : new) }
        }
    }
}
