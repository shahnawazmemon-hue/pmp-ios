import StripePaymentSheet
import SwiftUI

/// The applicant's side of a screening: what will be checked and by whom, their details, the fee by
/// card (in Stripe's own sheet), consent and signature. Afterwards, the outcome and their own report.
struct ScreeningScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String

    @State private var screening: Loadable<MyScreening> = .loading

    var body: some View {
        NavigationStack {
            LoadableView(state: screening, retry: load) { s in
                content(s)
            }
            .navigationTitle("Screening")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func content(_ s: MyScreening) -> some View {
        if s.waitingForMe {
            ConsentFormView(screening: s) { updated in screening = .loaded(updated) }
        } else {
            List {
                Section { Text(s.listingTitle).font(.headline) }
                Section { Text(Self.statusText(s)) }
                if s.status == "COMPLETE" { ReportSection(id: s.id, contact: s.disclosure.providerContact) }
            }
            .refreshable { await load() }
            .task(id: s.status) {
                // Being prepared: look again until the report is back
                guard s.status == "PAID" || s.status == "ORDERED" else { return }
                try? await Task.sleep(for: .seconds(4))
                await load()
            }
        }
    }

    static func statusText(_ s: MyScreening) -> String {
        switch s.status {
        case "PAID", "ORDERED": "Thank you. The screening service is preparing the report."
        case "COMPLETE": "Complete. The property manager has the report and will be in touch."
        case "CANCELLED": "The property manager called this screening off. Nothing more is needed."
        case "EXPIRED": "This request expired. Ask the property manager for a new one if you still want to go ahead."
        default: "The screening could not be completed\(s.failure.map { " (\($0.lowercased()))" } ?? ""). The property manager has been told."
        }
    }

    private func load() async {
        do {
            screening = .loaded(try await model.service.myScreening(id))
        } catch {
            screening = .failed(AppModel.describe(error))
        }
    }
}

private struct ConsentFormView: View {
    @Environment(AppModel.self) private var model
    let screening: MyScreening
    let done: (MyScreening) -> Void

    @State private var form = ConsentForm()
    @State private var birth = Calendar.current.date(byAdding: .year, value: -30, to: .now) ?? .now
    @State private var cardToken: String?
    @State private var cardLabel: String?
    @State private var sheet: PaymentSheet?
    @State private var showingSheet = false
    @State private var pendingIntent: String?
    @State private var key = UUID().uuidString
    @State private var busy = false
    @State private var error: String?

    private var paid: Bool { screening.fee.amount > 0 }
    private var fee: String { Format.money(screening.fee) }

    var body: some View {
        Form {
            if screening.status == "PAYMENT_FAILED" {
                Section { Text((screening.failure ?? "The card was declined.") + " Try again, with another card if needed.")
                    .foregroundStyle(.red) }
            }
            Section("Disclosure") {
                Text(screening.disclosure.text).font(.callout)
                Text("Screening service: \(screening.disclosure.providerContact)").font(.caption).foregroundStyle(.secondary)
            }
            Section("Your details") {
                TextField("First name", text: $form.firstName).textContentType(.givenName)
                TextField("Middle name (if any)", text: $form.middleName).textContentType(.middleName)
                TextField("Last name", text: $form.lastName).textContentType(.familyName)
                DatePicker("Date of birth", selection: $birth, in: ...Date.now, displayedComponents: .date)
                SecureField("Social Security number", text: $form.ssn).keyboardType(.numberPad)
            }
            Section("Current address") {
                TextField("Street", text: $form.street).textContentType(.streetAddressLine1)
                TextField("City", text: $form.city).textContentType(.addressCity)
                TextField("State (2 letters)", text: $form.state).textContentType(.addressState)
                    .textInputAutocapitalization(.characters)
                TextField("ZIP", text: $form.postalCode).textContentType(.postalCode).keyboardType(.numberPad)
            }
            if paid {
                Section("Fee: \(fee)") {
                    if let cardLabel {
                        Label(cardLabel, systemImage: "creditcard")
                    } else {
                        Button("Add a card") { Task { await addCard() } }.disabled(busy)
                    }
                }
            }
            Section {
                Toggle("I have read the disclosure and authorize this screening", isOn: $form.agree)
                TextField("Sign by typing your full name", text: $form.signature).textContentType(.name)
            } footer: {
                Text("Your Social Security number goes to the screening service and is not kept here.")
            }
            Section {
                Button(busy ? "Sending…" : paid ? "Agree and pay \(fee)" : "Agree") { Task { await submit() } }
                    .disabled(busy || !form.agree || (paid && cardToken == nil))
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .background {
            if let sheet {
                Color.clear.paymentSheet(isPresented: $showingSheet, paymentSheet: sheet) { result in
                    switch result {
                    case .completed:
                        cardToken = pendingIntent
                        cardLabel = "Card added"
                    case .canceled: break
                    case .failed(let failure): error = failure.localizedDescription
                    }
                    self.sheet = nil
                }
            }
        }
    }

    private func addCard() async {
        busy = true
        defer { busy = false }
        error = nil
        do {
            let setup = try await model.service.screeningCardSetup(screening.id)
            guard setup.provider == "stripe" else {
                cardToken = "fake_tok_visa"          // the API's fake provider: a test card
                cardLabel = "Test card ending 4242"
                return
            }
            guard let secret = setup.clientSecret, let publishable = setup.publishableKey else {
                error = "The payment provider is not set up on the server."
                return
            }
            STPAPIClient.shared.publishableKey = publishable
            var configuration = PaymentSheet.Configuration()
            configuration.merchantDisplayName = screening.listingTitle
            configuration.returnURL = "com.pmp.app://stripe-redirect"
            pendingIntent = StripeSetup.setupIntentId(fromClientSecret: secret)
            sheet = PaymentSheet(setupIntentClientSecret: secret, configuration: configuration)
            showingSheet = true
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        error = nil
        var body = form
        body.dateOfBirth = Self.day.string(from: birth)
        body.providerToken = cardToken
        do {
            let updated = try await model.service.consent(screening.id, form: body, idempotencyKey: key)
            if updated.status == "PAYMENT_FAILED" {
                cardToken = nil              // try another card, as a new attempt
                cardLabel = nil
                key = UUID().uuidString
            }
            done(updated)
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// The applicant's own copy of the report, opened when asked for.
private struct ReportSection: View {
    @Environment(AppModel.self) private var model
    let id: String
    let contact: String
    @State private var report: ScreeningReport?
    @State private var error: String?

    var body: some View {
        Section("Your report") {
            if let r = report {
                if r.sample { Text("Sample report from the test screening service: nothing was pulled.").foregroundStyle(.orange) }
                if let i = r.identity { Text(i.verified ? "Identity checks out" : "Identity does not check out") }
                if let c = r.credit {
                    Text(c.score.map { "Credit score \($0)" } ?? (c.note ?? "No credit score"))
                    if c.collections > 0 { Text("\(c.collections) in collections (\(Format.money(c.collectionsOwed)))") }
                    ForEach(c.factors, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
                if let e = r.evictions {
                    Text(e.isEmpty ? "No evictions found" : "\(e.count) eviction record(s)")
                    ForEach(e, id: \.self) { Text("Filed \($0.filedOn) by \($0.plaintiff): \($0.outcome)").font(.caption) }
                }
                if let c = r.criminal {
                    Text(c.isEmpty ? "No convictions found" : "\(c.count) conviction(s)")
                    ForEach(c, id: \.self) { Text("\($0.offense), \($0.jurisdiction), \($0.offenseOn): \($0.disposition)").font(.caption) }
                }
                Text("If anything is wrong, dispute it with the screening service: \(contact)").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("See my report") { Task { await open() } }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
    }

    private func open() async {
        do {
            report = try await model.service.myScreeningReport(id)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
