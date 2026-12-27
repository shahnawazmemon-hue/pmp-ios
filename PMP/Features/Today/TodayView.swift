import AuthenticationServices
import SwiftUI

/// Everyone's first tab: a section for each way they use the platform, the main one first. Managers can
/// approve or turn down repairs and bills right here; everything deeper is a tap away in its own tab, or
/// on the web.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    /// Opens another tab (a tenant's home, a vendor's jobs, a provider's work).
    let open: (AppTab) -> Void
    @State private var home: Loadable<HomeDashboard> = .loading
    /// A screening the applicant opened (from this page or a notification).
    @State private var screening: ScreeningLink?
    @State private var showingOwnerAccount = false

    var body: some View {
        NavigationStack {
            LoadableView(state: home, retry: load) { home in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(home.roles, id: \.self) { role in
                            section(role, home)
                        }
                        if !home.unavailable.isEmpty {
                            Text("Part of your page couldn't load just now. Pull down to try again.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                }
                .background(Theme.background)
                .refreshable { await load() }
            }
            .navigationTitle(model.organization?.orgName ?? "Today")
            .navigationDestination(isPresented: $showingOwnerAccount) { OwnerAccountView() }
        }
        .task(id: "\(model.organization?.orgId ?? "-")/\(model.signInRevision)") { await load() }
        .onChange(of: model.route, initial: true) { _, route in
            if case .screening(let id)? = route {
                model.route = nil
                screening = ScreeningLink(id: id)
                return
            }
            if route == .ownerAccount {
                model.route = nil
                showingOwnerAccount = true
                return
            }
            if route != nil { Task { await load() } }   // something happened: the numbers may have moved
        }
        .sheet(item: $screening, onDismiss: { Task { await load() } }) { link in
            ScreeningScreen(id: link.id)
        }
    }

    @ViewBuilder
    private func section(_ role: String, _ home: HomeDashboard) -> some View {
        let several = home.roles.count > 1
        VStack(alignment: .leading, spacing: 12) {
            if several, let title = Self.titles[role] { Text(title).font(.title3.bold()) }
            switch role {
            case "HOMEOWNER": if let h = home.homeowner { HomeownerSection(home: h, reload: load) }
            case "STAFF": if let s = home.staff { StaffSection(staff: s, reload: load) }
            case "OWNER": if let o = home.owner { OwnerSection(owner: o) { showingOwnerAccount = true } }
            case "TENANT": if let t = home.tenant { TenantSection(tenant: t, openHome: { open(.home) }, go: go) }
            case "VENDOR": if let v = home.vendor { VendorSection(vendor: v, openJobs: { open(.jobs) }, go: go) }
            case "PROVIDER": if let p = home.provider { ProviderSection(provider: p, openWork: { open(.work) }, go: go) }
            case "REVIEWER": if let r = home.reviewer { ReviewerSection(reviewer: r) }
            case "APPLICANT": if let a = home.applicant {
                if let waiting = a.screenings, !waiting.isEmpty {
                    ItemsCard(title: "Waiting for you: screening", items: waiting, empty: "") { item in
                        if let id = item.id { screening = ScreeningLink(id: id) }
                    }
                }
                ItemsCard(title: "Homes you applied for", items: a.applications, empty: "No applications yet.") { _ in open(.search) }
            }
            default: NewcomerSection { open(.search) }
            }
        }
    }

    /// Opens what a line is about, in its own tab: a lease, a repair request, a job.
    private func go(_ route: Route) {
        model.route = route
    }

    static let titles = [
        "STAFF": "Your organization", "OWNER": "Your properties", "TENANT": "Your home", "VENDOR": "Your jobs",
        "HOMEOWNER": "Your house", "PROVIDER": "Your marketplace work", "REVIEWER": "Marketplace review", "APPLICANT": "Your applications",
        "NEWCOMER": "Getting started",
    ]

    private func load() async {
        do {
            let fresh = try await model.service.home(inOrganization: model.organization != nil)
            home = .loaded(fresh)
        } catch {
            if home.value == nil { home = .failed(AppModel.describe(error)) }
        }
    }
}

// MARK: - Staff: glance and act

private struct StaffSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    let staff: HomeDashboard.Staff
    let reload: () async -> Void
    @State private var busy: String?
    @State private var error: String?
    @State private var turningDown: HomeItem?
    @State private var reason = ""

    var body: some View {
        Tiles {
            Tile(label: "Occupancy", value: "\(staff.occupancyPercent.map { "\($0)" } ?? "0")%",
                 hint: "\(staff.occupied + staff.onNotice) of \(staff.units) units · \(staff.vacant) vacant")
            Tile(label: "Owed by tenants", value: Format.money(byCurrency: staff.owed, empty: "Nothing"),
                 hint: "\(staff.leasesOwing) \(staff.leasesOwing == 1 ? "lease" : "leases") behind", alert: !staff.owed.isEmpty)
            Tile(label: "Open repairs", value: "\(staff.openRepairs)",
                 hint: staff.emergencies > 0 ? "\(staff.emergencies) emergency" : "No emergencies", alert: staff.emergencies > 0)
            Tile(label: "Leases ending", value: "\(staff.leasesEnding)", hint: "Next 90 days")
        }
        if staff.repairsAwaiting + staff.billsAwaiting > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Waiting for you").font(.headline)
                ForEach(Array((staff.repairsToApprove + staff.billsToApprove).enumerated()), id: \.offset) { _, item in
                    decision(item)
                    Divider()
                }
                if staff.repairsAwaiting > staff.repairsToApprove.count || staff.billsAwaiting > staff.billsToApprove.count {
                    Text("More on the web console.").font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .card()
        }
        if let flags = staff.riskFlags, !flags.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Possible fraud (\(staff.riskOpen ?? flags.count))", systemImage: "exclamationmark.shield")
                    .font(.headline).foregroundStyle((staff.riskHigh ?? 0) > 0 ? Theme.coral : .primary)
                Text("Found by fixed checks and the assistant; nothing has been blocked. Review them in Fraud review on the web.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ItemsCard(title: "", items: flags, empty: "")
        }
        if !staff.topWarnings.isEmpty {
            ItemsCard(title: "Early warnings (\(staff.warnings))", items: staff.topWarnings, empty: "")
        }
        ItemsCard(title: "Leases ending soon", items: staff.endingSoon, empty: "No lease ends in the next 90 days.")
            .alert(turningDown?.kind == "BILL" ? "Turn down this bill?" : "Turn down this repair?",
                   isPresented: Binding(get: { turningDown != nil }, set: { if !$0 { turningDown = nil } })) {
                TextField("Why (the reporter or vendor sees this)", text: $reason)
                Button("Turn down", role: .destructive) {
                    if let item = turningDown { Task { await act(item, approve: false) } }
                }
                Button("Cancel", role: .cancel) { turningDown = nil }
            }
    }

    @ViewBuilder
    private func decision(_ item: HomeItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: item.kind == "BILL" ? "doc.text" : "wrench.and.screwdriver")
                    .foregroundStyle(item.status == "EMERGENCY" ? Theme.coral : Theme.accent)
                VStack(alignment: .leading) {
                    Text(item.kind == "BILL" ? "Bill: \(item.title)" : item.title).font(.subheadline.weight(.semibold))
                    if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if let amount = item.amount { Text(Format.money(amount)).font(.subheadline.monospacedDigit()) }
            }
            if staff.canApprove, let id = item.id {
                HStack {
                    Button("Approve") { Task { await act(item, approve: true) } }
                        .buttonStyle(.borderedProminent)
                    Button("Turn down") { reason = ""; turningDown = item }
                        .buttonStyle(.bordered)
                    if busy == id { ProgressView() }
                }
                .disabled(busy != nil)
                .controlSize(.small)
            }
        }
    }

    private func act(_ item: HomeItem, approve: Bool) async {
        guard let id = item.id else { return }
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !approve && why.isEmpty { error = "Say why, so they know."; turningDown = nil; return }
        busy = id
        error = nil
        turningDown = nil
        defer { busy = nil }
        do {
            switch (item.kind, approve) {
            case ("BILL", true):
                _ = try await model.withRecentSignIn(authenticate: signInSheet) { try await model.service.approveBill(id) }
            case ("BILL", false):
                _ = try await model.withRecentSignIn(authenticate: signInSheet) { try await model.service.rejectBill(id, reason: why) }
            case (_, true):
                _ = try await model.service.approveRepair(id)
            default:
                _ = try await model.service.rejectRepair(id, reason: why)
            }
            await reload()
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private func signInSheet(_ url: URL) async throws -> URL {
        try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: "com.pmp.app",
                                                        preferredBrowserSession: .ephemeral)
    }
}

// MARK: - Owner

private struct OwnerSection: View {
    let owner: HomeDashboard.Owner
    let openAccount: () -> Void

    var body: some View {
        if let owed = owner.payoutBalance {
            Button(action: openAccount) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Owed to you").font(.caption).foregroundStyle(.secondary)
                        Text(Format.money(owed)).font(.title2.bold())
                        Text(owner.payoutAccount == true ? "Statements and payments" : "Choose where to be paid")
                            .font(.caption).foregroundStyle(owner.payoutAccount == true ? Color.secondary : Color.orange)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .card()
        }
        Tiles {
            Tile(label: "Your share this month", value: Format.money(owner.monthNet),
                 hint: "\(Format.money(owner.month)) in · \(Format.money(owner.monthExpenses)) out")
            Tile(label: "Year to date", value: Format.money(owner.yearNet), hint: "\(Format.money(owner.yearCollected)) collected")
            Tile(label: "Occupancy", value: "\(owner.occupancyPercent.map { "\($0)" } ?? "0")%",
                 hint: "\(owner.occupied) of \(owner.units) units")
            Tile(label: "Repairs this year", value: Format.money(owner.repairCostsThisYear), hint: "\(owner.openRepairs.count) open now")
        }
        ItemsCard(title: "Leases ending soon", items: owner.leasesEnding, empty: "No lease ends in the next 90 days.")
        ItemsCard(title: "Open repairs", items: owner.openRepairs, empty: "No repairs open on your properties.")
        RecentAnalysesCard()
        VStack(alignment: .leading, spacing: 8) {
            Text("Monthly letters").font(.headline)
            if owner.letters.isEmpty {
                Text("Your property manager's monthly letters will appear here.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(owner.letters.enumerated()), id: \.offset) { _, letter in
                DisclosureGroup {
                    Text(letter.detail ?? "").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    HStack {
                        Text(letter.title).font(.subheadline.weight(letter.status == "UNREAD" ? .semibold : .regular))
                        Spacer()
                        Text(Format.day(letter.date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card()
    }
}

// MARK: - Tenant

private struct TenantSection: View {
    let tenant: HomeDashboard.Tenant
    let openHome: () -> Void
    let go: (Route) -> Void

    var body: some View {
        ForEach(tenant.homes) { home in
            VStack(alignment: .leading, spacing: 8) {
                Text([home.unit, home.address].compactMap { $0 }.joined(separator: " · ")).font(.headline)
                FactRow(name: "You owe", value: Format.money(home.owed))
                if let next = home.nextCharge {
                    FactRow(name: next.status == "LATE" ? "Overdue since" : "Next due",
                            value: "\(Format.day(next.date)) · \(Format.money(next.amount))")
                } else {
                    FactRow(name: "Next due", value: "Nothing due")
                }
                FactRow(name: "Autopay", value: home.autopay ? "On" : "Off")
                FactRow(name: home.moveOut != nil ? "Moving out" : "Lease ends", value: Format.day(home.moveOut ?? home.leaseEnds))
                Button("Pay or see my home") { go(.lease(home.leaseId)) }.buttonStyle(PillButtonStyle())
            }
            .card()
            .contentShape(Rectangle())
            .onTapGesture { go(.lease(home.leaseId)) }
        }
        ItemsCard(title: "Your repair requests", items: tenant.openRequests, empty: "No repairs open.") { item in
            if let id = item.id { go(.request(id)) }
        }
    }
}

// MARK: - Vendor and provider

private struct VendorSection: View {
    let vendor: HomeDashboard.Vendor
    let openJobs: () -> Void
    let go: (Route) -> Void

    var body: some View {
        Tiles {
            Tile(label: "Offered to you", value: "\(vendor.offered)", hint: vendor.names.joined(separator: ", "),
                 alert: vendor.offered > 0, action: openJobs)
            Tile(label: "Under way", value: "\(vendor.activeJobs.count)", hint: "\(vendor.jobsDoneThisYear) done this year",
                 action: openJobs)
            Tile(label: "Bills not yet paid", value: Format.money(byCurrency: vendor.billedUnpaid), hint: "\(vendor.billsUnpaid) bills",
                 action: openJobs)
            Tile(label: "Payouts on the way", value: Format.money(byCurrency: vendor.payoutsOnTheWay), action: openJobs)
        }
        ItemsCard(title: "Jobs under way", items: vendor.activeJobs, empty: "No jobs under way.") { item in
            if let id = item.id { go(.job(id)) }
        }
        Button("Open my jobs", action: openJobs).buttonStyle(PillButtonStyle(filled: false))
    }
}

private struct ProviderSection: View {
    let provider: HomeDashboard.ProviderWork
    let openWork: () -> Void
    let go: (Route) -> Void

    private var status: String {
        switch provider.status {
        case "VERIFIED": provider.available ? "Verified · online" : "Verified · offline"
        case "SUBMITTED": "Waiting for review"
        case "REJECTED": "Not approved"
        case "SUSPENDED": "Paused"
        default: provider.status
        }
    }

    var body: some View {
        Tiles {
            Tile(label: provider.businessName, value: status, hint: provider.status == "VERIFIED" ? nil : provider.reviewNote,
                 alert: provider.status == "REJECTED" || provider.status == "SUSPENDED", action: openWork)
            Tile(label: "Jobs", value: "\(provider.offered) offered", hint: "\(provider.activeJobs.count) under way · \(provider.jobsDoneThisYear) done",
                 action: openWork)
            Tile(label: "Received this year", value: Format.money(byCurrency: provider.receivedThisYear),
                 hint: "Fees \(Format.money(byCurrency: provider.feesThisYear))", action: openWork)
            Tile(label: "On the way", value: Format.money(byCurrency: provider.onTheWay), action: openWork)
        }
        if let warning = expiring {
            Label(warning, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.coral).card()
        }
        ItemsCard(title: "Jobs under way", items: provider.activeJobs, empty: "No jobs under way.") { item in
            if let id = item.id { go(.job(id)) }
        }
        Button("Open my work", action: openWork).buttonStyle(PillButtonStyle(filled: false))
    }

    /// A licence or insurance that runs out within 30 days.
    private var expiring: String? {
        let soon = Calendar(identifier: .gregorian).date(byAdding: .day, value: 30, to: .now)!
        let limit = soon.formatted(.iso8601.year().month().day())
        var parts: [String] = []
        if let l = provider.licenceExpires, l <= limit { parts.append("Your licence expires \(Format.day(l)).") }
        if let i = provider.insuranceExpires, i <= limit { parts.append("Your insurance expires \(Format.day(i)).") }
        return parts.isEmpty ? nil : (parts + ["Send the new certificate from Work."]).joined(separator: " ")
    }
}

private struct ReviewerSection: View {
    let reviewer: HomeDashboard.Reviewer

    var body: some View {
        Tiles {
            Tile(label: "Waiting for review", value: "\(reviewer.waiting)", hint: "Review on the web console", alert: reviewer.waiting > 0)
            Tile(label: "Verified providers", value: "\(reviewer.verified)")
            Tile(label: "Fees this month", value: Format.money(byCurrency: reviewer.feesThisMonth), hint: "\(reviewer.payoutsThisMonth) payouts")
        }
    }
}

private struct NewcomerSection: View {
    let findAHome: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing here yet").font(.headline)
            Text("When your landlord, property manager or a company you work for connects you, your home, properties or jobs show here.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Find a home", action: findAHome).buttonStyle(PillButtonStyle())
        }
        .card()
    }
}

// MARK: - Pieces

/// Two tiles to a row.
private struct Tiles<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) { content }
    }
}

private struct Tile: View {
    let label: String
    let value: String
    var hint: String?
    var alert = false
    /// Tapping the tile opens where its number comes from.
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { content.overlay(alignment: .topTrailing) { chevron } }
                .buttonStyle(.plain)
                .accessibilityHint("Opens it")
        } else {
            content
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(12)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(alert ? Theme.coral : .primary)
                .lineLimit(2).minimumScaleFactor(0.7)
            if let hint { Text(hint).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .card(padding: 12)
        .accessibilityElement(children: .combine)
    }
}

private struct ItemsCard: View {
    let title: String
    let items: [HomeItem]
    let empty: String
    /// Tapping a line opens what it is about; nil: the lines are only to read.
    var onOpen: ((HomeItem) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(title).font(.headline) }
            if items.isEmpty && !empty.isEmpty {
                Text(empty).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let onOpen {
                    Button { onOpen(item) } label: { row(item, link: true) }
                        .buttonStyle(.plain)
                } else {
                    row(item, link: false)
                }
            }
        }
        .card()
    }

    private func row(_ item: HomeItem, link: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline)
                if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let amount = item.amount { Text(Format.money(amount)).font(.subheadline.monospacedDigit()) }
                if let date = item.date { Text(Format.day(date)).font(.caption).foregroundStyle(.secondary) }
                if let status = item.status { PillTag(text: Self.label(status), coral: ["EMERGENCY", "LATE", "HIGH"].contains(status)) }
            }
            if link { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    static func label(_ constant: String) -> String {
        constant.replacingOccurrences(of: "_", with: " ").lowercased().capitalized(with: nil)
    }
}

/// Which screening sheet is open.
private struct ScreeningLink: Identifiable, Hashable {
    let id: String
}
