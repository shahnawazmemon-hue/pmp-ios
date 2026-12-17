import AuthenticationServices
import SwiftUI

/// A tour request: no account needed, the property manager answers by email or phone.
struct TourSheet: View {
    let listing: Listing
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var times = ""
    @State private var message = ""
    @State private var busy = false
    @State private var error: String?
    @State private var sent = false

    var body: some View {
        NavigationStack {
            if sent {
                ContentUnavailableView {
                    Label("Tour requested", systemImage: "checkmark.circle")
                } description: {
                    Text("The property manager has your request and will contact you.")
                } actions: {
                    Button("Done") { dismiss() }
                }
            } else {
                Form {
                    Section {
                        TextField("Name", text: $name).textContentType(.name)
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        TextField("Phone (optional)", text: $phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                    }
                    Section("When suits you") {
                        TextField("Weekday evenings, Saturday morning", text: $times)
                    }
                    Section("Message (optional)") {
                        TextField("Anything they should know", text: $message, axis: .vertical).lineLimit(3...6)
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .navigationTitle("Ask for a tour")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }
                            .disabled(busy || name.trimmed.isEmpty || !email.contains("@"))
                    }
                }
                .onAppear {
                    if name.isEmpty { name = model.profile.name ?? "" }
                    if email.isEmpty { email = model.profile.email ?? "" }
                }
            }
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        do {
            try await model.service.requestTour(listing.id, TourRequest(
                name: name.trimmed, email: email.trimmed, phone: phone.trimmed.nilIfEmpty,
                preferredTimes: times.trimmed.nilIfEmpty, message: message.trimmed.nilIfEmpty))
            sent = true
        } catch let failure as APIError where failure.status == 429 {
            error = "Too many requests from here; try again later."
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// An application to rent: the person signs in first (or creates an account), so they can follow it.
struct ApplySheet: View {
    let listing: Listing
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var moveIn = Date.now
    @State private var hasMoveIn = false
    @State private var occupants = 1
    @State private var pets = ""
    @State private var income = ""
    @State private var employer = ""
    @State private var currentAddress = ""
    @State private var message = ""
    @State private var busy = false
    @State private var error: String?
    @State private var sent = false

    var body: some View {
        NavigationStack {
            Group {
                if model.phase != .signedIn {
                    signIn
                } else if sent {
                    ContentUnavailableView {
                        Label("Application sent", systemImage: "checkmark.circle")
                    } description: {
                        Text("The property manager will review it and email you their decision. You can follow it under My applications.")
                    } actions: {
                        Button("Done") { dismiss() }
                    }
                } else {
                    form
                }
            }
            .navigationTitle("Apply to rent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "Close" : "Cancel") { dismiss() } }
                if model.phase == .signedIn && !sent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }.disabled(busy || name.trimmed.isEmpty)
                    }
                }
            }
        }
    }

    private var signIn: some View {
        ContentUnavailableView {
            Label("Sign in to apply", systemImage: "person.crop.circle")
        } description: {
            Text("An account lets you follow your application. New here? Choose Register on the sign-in page.")
            if let error = model.signInError { Text(error).foregroundStyle(.red) }
        } actions: {
            Button("Sign in") {
                Task {
                    await model.signIn { url in
                        try await webAuthenticationSession.authenticate(
                            using: url, callbackURLScheme: "com.pmp.app", preferredBrowserSession: .ephemeral)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var form: some View {
        Form {
            Section(listing.title) {
                TextField("Full name", text: $name).textContentType(.name)
                TextField("Email", text: $email)
                    .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                TextField("Phone", text: $phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
            }
            Section("Moving in") {
                Toggle("I have a move-in date", isOn: $hasMoveIn)
                if hasMoveIn { DatePicker("Move-in date", selection: $moveIn, in: Date.now..., displayedComponents: .date) }
                Stepper("People living there: \(occupants)", value: $occupants, in: 1...20)
                TextField("Pets (none, or e.g. one cat)", text: $pets)
            }
            Section("Income") {
                TextField("Monthly income (\(listing.currency ?? "USD"))", text: $income).keyboardType(.decimalPad)
                TextField("Employer", text: $employer)
                TextField("Current address", text: $currentAddress).textContentType(.fullStreetAddress)
            }
            Section("Anything else") {
                TextField("Message", text: $message, axis: .vertical).lineLimit(3...6)
            }
            Section {
                Text("Your application goes only to this home's property manager.").font(.footnote).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .onAppear {
            if name.isEmpty { name = model.profile.name ?? "" }
            if email.isEmpty { email = model.profile.email ?? "" }
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        let amount = Decimal(string: income.trimmed.replacingOccurrences(of: ",", with: ""))
        let day = hasMoveIn ? moveIn.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) : nil
        do {
            _ = try await model.service.apply(ApplicationForm(
                unitId: listing.id, name: name.trimmed, email: email.trimmed.nilIfEmpty, phone: phone.trimmed.nilIfEmpty,
                moveIn: day, occupants: occupants, pets: pets.trimmed.nilIfEmpty, monthlyIncome: amount,
                currency: amount == nil ? nil : (listing.currency ?? "USD"), employer: employer.trimmed.nilIfEmpty,
                currentAddress: currentAddress.trimmed.nilIfEmpty, message: message.trimmed.nilIfEmpty))
            sent = true
        } catch let failure as APIError where failure.status == 409 {
            error = "You already have an open application for this home."
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// The person's own applications, whichever organization manages each home.
struct MyApplicationsView: View {
    @Environment(AppModel.self) private var model
    @State private var applications: Loadable<[MyApplication]> = .loading
    @State private var error: String?

    var body: some View {
        LoadableView(state: applications, retry: load) { applications in
            if applications.isEmpty {
                ContentUnavailableView("No applications yet", systemImage: "doc.text",
                                       description: Text("Apply from a home's page in Find a home."))
            } else {
                List {
                    if let error { Text(error).foregroundStyle(.red) }
                    ForEach(applications) { a in
                        NavigationLink(value: a.unitId) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(a.listingTitle).font(.headline)
                                    Spacer()
                                    StatusBadge(status: a.status)
                                }
                                Text("Sent \(Format.dateTime(a.createdAt))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if a.status == "SUBMITTED" || a.status == "REVIEWING" {
                                Button("Withdraw", role: .destructive) { Task { await withdraw(a) } }
                            }
                        }
                    }
                }
                .refreshable { await load() }
            }
        }
        .navigationTitle("My applications")
        .task { await load() }
    }

    private func load() async {
        do {
            applications = .loaded(try await model.service.myApplications())
        } catch {
            applications = .failed(AppModel.describe(error))
        }
    }

    private func withdraw(_ application: MyApplication) async {
        do {
            try await model.service.withdraw(application.id)
            await load()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
