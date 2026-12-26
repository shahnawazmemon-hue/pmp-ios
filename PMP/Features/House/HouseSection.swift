import PhotosUI
import SwiftUI

/// A homeowner's Today: what the house cost this month and year, bills due soon (mark them paid), and
/// adding a bill from a photo or PDF. Repairs have their own tab; taxes and recurring costs are on the web.
struct HomeownerSection: View {
    @Environment(AppModel.self) private var model
    let home: HomeDashboard.Homeowner
    let reload: () async -> Void
    @State private var adding = false
    @State private var error: String?
    @State private var spikes: [UsageSpike] = []
    @State private var energy: HouseEnergy?

    /// Repairs wait under Repairs for them to choose a pro; repair bills are paid on the web.
    static func waiting(_ items: [HomeItem]) -> String {
        let repairs = items.count { $0.kind == "REPAIR" }, bills = items.count - repairs
        var parts: [String] = []
        if repairs > 0 { parts.append("\(repairs) repair\(repairs == 1 ? "" : "s") to choose a pro for, under Repairs.") }
        if bills > 0 { parts.append("\(bills) repair bill\(bills == 1 ? "" : "s") to pay on the web.") }
        return parts.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if home.houseId == nil {
                Text("Add your house on the web (Home → Add my house): its address lets repair pros nearby find it.")
                    .font(.subheadline).card()
            } else {
                if let address = home.address { Text(address).font(.subheadline).foregroundStyle(.secondary) }
                HStack(spacing: 12) {
                    Tile(title: "This month", value: Format.money(home.thisMonth, currency: home.currency))
                    Tile(title: "This year", value: Format.money(home.thisYear, currency: home.currency))
                }
                HStack(spacing: 12) {
                    Tile(title: "Unpaid bills", value: "\(home.unpaid)")
                    Tile(title: "Open repairs", value: "\(home.openRepairs)")
                }
                ForEach(spikes, id: \.costId) { spike in
                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(HouseCost.label(spike.category)) up \(spike.percentAbove)%", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(.orange)
                        Text(spike.summary).font(.subheadline)
                        ForEach(spike.whatToCheck, id: \.self) { tip in
                            Text("• " + tip).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .card()
                }
                Button { adding = true } label: { Label("Add a bill", systemImage: "doc.viewfinder") }
                    .buttonStyle(.borderedProminent)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Due soon").font(.headline)
                    if home.dueSoon.isEmpty {
                        Text("Nothing due in the next 30 days.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(home.dueSoon.enumerated()), id: \.offset) { _, item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline)
                                Text([item.detail.map(HouseCost.label), item.date.map { "due \($0)" }].compactMap { $0 }
                                    .joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let amount = item.amount { Text(Format.money(amount)).font(.subheadline) }
                            if item.kind == "HOUSE_COST", let id = item.id {
                                Button("Paid") { Task { await paid(id) } }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                }
                .card()
                if let energy, !energy.ideas.isEmpty { EnergyCard(energy: energy) }
                if !home.toApprove.isEmpty {
                    Text(Self.waiting(home.toApprove))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: home.thisMonth) { await loadSpikes(); await loadEnergy() }
        .sheet(isPresented: $adding, onDismiss: { Task { await reload(); await loadSpikes() } }) {
            if let house = home.houseId { AddBillView(houseId: house) }
        }
    }

    /// Recent ones only: an old spike has been dealt with.
    private func loadSpikes() async {
        guard home.houseId != nil, let usage = try? await model.service.houseUsage() else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -120, to: .now) ?? .now
        let since = ISO8601DateFormatter.string(from: cutoff, timeZone: .current, formatOptions: [.withFullDate])
        spikes = usage.flatMap(\.spikes).filter { $0.billDate >= since }
    }

    /// A server without it, or no bills yet: nothing shows.
    private func loadEnergy() async {
        guard home.houseId != nil else { return }
        energy = try? await model.service.houseEnergy()
    }

    private func paid(_ id: String) async {
        do {
            _ = try await model.service.markPaid(id)
            await reload()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

private struct EnergyCard: View {
    let energy: HouseEnergy

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Save on energy", systemImage: "leaf").font(.headline)
            ForEach(energy.ideas, id: \.title) { idea in
                VStack(alignment: .leading, spacing: 3) {
                    Text(idea.title).font(.subheadline.bold())
                    if let saves = idea.saves(energy.currency) { Text(saves).font(.subheadline).foregroundStyle(.green) }
                    Text(idea.detail).font(.caption).foregroundStyle(.secondary)
                    if let source = idea.source, let link = idea.sourceUrl.flatMap(URL.init(string:)), link.scheme == "https" {
                        Link(source, destination: link).font(.caption)
                    }
                }
            }
            ForEach(energy.needs, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
        .card()
    }
}

private struct Tile: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// A bill from a photo or PDF, read by the assistant into the form; or typed in. Saved only when the
/// homeowner taps Save, after checking it.
struct AddBillView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let houseId: String

    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var reading = false
    @State private var saving = false
    @State private var error: String?
    @State private var notes: [String] = []
    @State private var documentId: String?
    @State private var wasRead = false

    @State private var category = "ELECTRICITY"
    @State private var payee = ""
    @State private var amount: Decimal?
    @State private var billDate = Date.now
    @State private var hasDue = false
    @State private var dueOn = Date.now
    @State private var paidAlready = false
    @State private var taxPart: Decimal?
    @State private var note = ""
    /// For several utilities on one bill, what each came to; lines without an amount are left out
    @State private var parts = Self.usualParts

    struct PartLine: Identifiable {
        let id = UUID()
        var category: String
        var amount: Decimal?
        var usage: Decimal?
        var usageUnit: String?
    }

    /// What most cities put on one bill.
    private static var usualParts: [PartLine] {
        [PartLine(category: "ELECTRICITY"), PartLine(category: "WATER"), PartLine(category: "SEWER_TRASH")]
    }

    @State private var fillingLines = false
    @State private var linesSaid: String?

    /// The assistant reads only the lines, from the bill already kept.
    private func fillLines() async {
        guard let documentId, !fillingLines else { return }
        fillingLines = true
        defer { fillingLines = false }
        do {
            let found = try await model.service.readBillParts(documentId)
            if found.parts.isEmpty {
                linesSaid = "The lines couldn't be read from this bill. Try a sharper photo or the PDF, or type them in."
            } else {
                parts = found.parts.map { PartLine(category: $0.category, amount: $0.amount, usage: $0.usage, usageUnit: $0.usageUnit) }
                linesSaid = (["Filled in from your bill. Check each line."] + found.notes).joined(separator: " ")
            }
        } catch {
            linesSaid = AppModel.describe(error)
        }
    }

    private var billParts: [BillPart] {
        parts.compactMap { line in
            guard let amount = line.amount, amount > 0 else { return nil }
            return BillPart(category: line.category, amount: amount, usage: line.usage, usageUnit: line.usageUnit)
        }
    }

    private var partsTooMuch: Bool { category == "UTILITIES" && BillPart.total(billParts) > (amount ?? 0) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $photo, matching: .images) { Label("Read a photo of the bill", systemImage: "camera") }
                    Button { importing = true } label: { Label("Read a PDF", systemImage: "doc") }
                    if reading { ProgressView("Reading…") }
                } footer: {
                    Text("The assistant fills the form; check it before saving.")
                }
                if wasRead {
                    Section { Text(notes.isEmpty ? "Read from your bill. Check every value." : "To check: " + notes.joined(separator: "; "))
                        .font(.footnote) }
                }
                Section("The bill") {
                    Picker("Kind", selection: $category) {
                        ForEach(HouseCost.categories, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    TextField("Paid to", text: $payee)
                    TextField("Amount", value: $amount, format: .number).keyboardType(.decimalPad)
                    DatePicker("Bill date", selection: $billDate, displayedComponents: .date)
                    Toggle("Has a due date", isOn: $hasDue)
                    if hasDue { DatePicker("Due", selection: $dueOn, displayedComponents: .date) }
                    Toggle("Already paid", isOn: $paidAlready)
                    if category == "MORTGAGE" {
                        TextField("Interest part (for tax)", value: $taxPart, format: .number).keyboardType(.decimalPad)
                    }
                    TextField("Note", text: $note)
                }
                if category == "UTILITIES" { partsSection }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Add a bill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(saving || reading || payee.trimmingCharacters(in: .whitespaces).isEmpty || (amount ?? 0) <= 0 || partsTooMuch || fillingLines)
                }
            }
            .onChange(of: category) { _, kind in
                // Called something else at first: now its lines are wanted
                if kind == "UTILITIES", !reading, documentId != nil, billParts.isEmpty { Task { await fillLines() } }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task {
                    guard let jpeg = await PhotoPrep.load([item]).first else { error = "That photo could not be read"; return }
                    await read(jpeg, "image/jpeg", "bill.jpg")
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let open = url.startAccessingSecurityScopedResource()
                    defer { if open { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { error = "That file could not be opened"; return }
                    await read(data, "application/pdf", url.lastPathComponent)
                }
            }
        }
    }

    private var partsSection: some View {
        Section {
            ForEach($parts) { $line in
                HStack {
                    Picker("Utility", selection: $line.category) {
                        ForEach(HouseCost.partCategories, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    .labelsHidden()
                    TextField("Amount", value: $line.amount, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                if let usage = line.usage {
                    Text("\(usage) \(line.usageUnit ?? "") used").font(.caption).foregroundStyle(.secondary)
                }
            }
            .onDelete { parts.remove(atOffsets: $0) }
            Button("Add a line") { parts.append(PartLine(category: "SEWER_TRASH")) }
            if documentId != nil {
                Button(fillingLines ? "Reading the lines…" : "Fill these from the bill") { Task { await fillLines() } }
                    .disabled(fillingLines)
            }
            if let linesSaid { Text(linesSaid).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("What each utility came to")
        } footer: {
            if partsTooMuch {
                Text("These add up to more than the bill. Correct one before saving.").foregroundStyle(.red)
            } else {
                Text("So the app can tell you when your electricity or water is higher than usual. Leave a line empty if it isn't on your bill.")
            }
        }
    }

    private func read(_ data: Data, _ type: String, _ name: String) async {
        reading = true
        defer { reading = false }
        error = nil
        linesSaid = nil
        do {
            let (id, d) = try await model.service.readHouseBill(data, contentType: type, name: name, houseId: houseId)
            documentId = id
            wasRead = true
            notes = d.notes
            if let c = d.category { category = c }
            let read = (d.parts ?? []).map { PartLine(category: $0.category, amount: $0.amount, usage: $0.usage, usageUnit: $0.usageUnit) }
            parts = read.isEmpty ? Self.usualParts : read
            if let p = d.payee { payee = p }
            if let t = d.total { amount = t.amount }
            if let b = d.billDate.flatMap(Self.parse) { billDate = b }
            if let due = d.dueDate.flatMap(Self.parse) { dueOn = due; hasDue = true }
            taxPart = d.category == "MORTGAGE" ? d.taxPart?.amount : nil
            if let a = d.accountEnding { note = "Account ending \(a)" }
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func save() async {
        guard let amount else { return }
        saving = true
        defer { saving = false }
        let tag: String? = category == "MORTGAGE" && taxPart != nil ? "MORTGAGE_INTEREST" : nil
        let input = CostInput(category: category, payee: payee.trimmingCharacters(in: .whitespaces),
                              description: note.isEmpty ? nil : note, amount: amount, currency: "USD",
                              billDate: Self.day.string(from: billDate), dueOn: hasDue ? Self.day.string(from: dueOn) : nil,
                              paidOn: paidAlready ? Self.day.string(from: .now) : nil, usage: nil, usageUnit: nil,
                              taxTag: tag, taxAmount: tag == nil ? nil : taxPart, documentId: documentId, read: wasRead,
                              parts: category == "UTILITIES" ? billParts : nil)
        do {
            _ = try await model.service.addCost(input)
            dismiss()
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

    private static func parse(_ s: String) -> Date? { day.date(from: s) }
}
