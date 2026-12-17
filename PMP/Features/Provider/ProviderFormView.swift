import SwiftUI

/// Signing up as a marketplace provider, or changing the profile: business, trades, where they work,
/// licence and insurance. Changing licence or insurance details sends a verified profile back for review.
struct ProviderFormView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existing: Provider?

    @State private var form = ProviderForm()
    @State private var licenseExpires = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var insuranceExpires = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var locating = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Business name", text: $form.businessName).textContentType(.organizationName)
                    TextField("Your name (optional)", text: $form.contactName).textContentType(.name)
                    TextField("Phone", text: $form.phone).textContentType(.telephoneNumber).keyboardType(.phonePad)
                    TextField("Email (optional)", text: $form.email).textContentType(.emailAddress)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                } header: {
                    Text("Your business")
                } footer: {
                    if existing == nil {
                        Text("Property managers see these when you take one of their jobs.")
                    }
                }

                Section("What you do") {
                    ForEach(ProviderTrade.allCases) { trade in
                        Toggle(trade.title, isOn: Binding(
                            get: { form.trades.contains(trade.rawValue) },
                            set: { on in if on { form.trades.insert(trade.rawValue) } else { form.trades.remove(trade.rawValue) } }))
                    }
                }

                Section {
                    Button {
                        Task { await locate() }
                    } label: {
                        Label(locating ? "Finding your position…"
                              : form.baseLatitude == nil ? "Use where I am now" : "Use where I am now instead",
                              systemImage: "location")
                    }
                    .disabled(locating)
                    if let lat = form.baseLatitude, let lng = form.baseLongitude {
                        Text("Base: \(lat.formatted(.number.precision(.fractionLength(4)))), \(lng.formatted(.number.precision(.fractionLength(4))))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Stepper("Up to \(Int(form.serviceRadiusKm)) km away", value: $form.serviceRadiusKm, in: 5...100, step: 5)
                } header: {
                    Text("Where you work")
                } footer: {
                    Text("You're offered jobs within this distance of your base.")
                }

                Section("Licence") {
                    TextField("Licence number", text: $form.licenseNumber).textInputAutocapitalization(.characters)
                    TextField("Issued by (state or board, optional)", text: $form.licenseRegion)
                    DatePicker("Expires", selection: $licenseExpires, in: Date.now..., displayedComponents: .date)
                }

                Section {
                    TextField("Insurer", text: $form.insuranceCarrier)
                    TextField("Policy number", text: $form.insurancePolicy).textInputAutocapitalization(.characters)
                    DatePicker("Expires", selection: $insuranceExpires, in: Date.now..., displayedComponents: .date)
                } header: {
                    Text("Liability insurance")
                } footer: {
                    Text("The platform checks your licence and insurance before you can take jobs.")
                }

                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(existing == nil ? "Become a provider" : "Your profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Send" : "Save") { Task { await save() } }.disabled(saving)
                }
            }
            .onAppear {
                guard let existing else { return }
                form = ProviderForm(existing)
                licenseExpires = Self.date(existing.licenseExpiresOn) ?? licenseExpires
                insuranceExpires = Self.date(existing.insuranceExpiresOn) ?? insuranceExpires
            }
        }
    }

    private func locate() async {
        locating = true
        defer { locating = false }
        do {
            let here = try await CurrentLocation.once()
            form.baseLatitude = here.coordinate.latitude
            form.baseLongitude = here.coordinate.longitude
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func save() async {
        form.licenseExpiresOn = Self.day(licenseExpires)
        form.insuranceExpiresOn = Self.day(insuranceExpires)
        if let missing = form.missing {
            error = "Add \(missing)."
            return
        }
        saving = true
        defer { saving = false }
        do {
            let saved = existing == nil ? try await model.service.signUpProvider(form)
                                        : try await model.service.updateProvider(form)
            model.providerChanged(saved)
            dismiss()
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    /// The picked day as "yyyy-MM-dd", in the phone's calendar.
    static func day(_ date: Date) -> String {
        Format.today(date)
    }

    /// "yyyy-MM-dd" as that day in the phone's calendar, so the picker shows the same day it saves.
    static func date(_ iso: String) -> Date? {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}
