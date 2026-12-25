import SwiftUI

/// One lease: what is owed now and a way to pay it, the open charges, and past payments.
struct LeaseView: View {
    @Environment(AppModel.self) private var model
    let lease: Lease

    @State private var home: Home?
    @State private var autopay: Autopay?
    @State private var autopayLoaded = false
    @State private var settingAutopay = false
    @State private var balance: LeaseBalance?
    @State private var charges: [Charge] = []
    @State private var payments: [Payment] = []
    @State private var error: String?
    @State private var paying = false
    @State private var assistant = false
    @State private var givingNotice = false
    /// Given just now, before the list of leases is loaded again.
    @State private var noticeFor: String?
    private var moveOut: String? { noticeFor ?? lease.moveOutDate }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("You owe").font(.subheadline).foregroundStyle(.secondary)
                    Text(balance.map { Format.money($0.amountDue) } ?? "…")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                    if let credit = balance?.unappliedCredit, credit.amount > 0 {
                        Text("\(Format.money(credit)) credit will go to your next charge")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let due = nextDue {
                        Text("Next: \(Format.money(due.amount)) due \(Format.day(due.dueDate))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        paying = true
                    } label: {
                        Text("Pay").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(lease.status != "ACTIVE" && (balance?.amountDue.amount ?? 0) <= 0)
                    .padding(.top, 4)
                }
                .padding(.vertical, 8)
            }

            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }

            Section {
                if !autopayLoaded {
                    ProgressView()
                } else if let autopay {
                    LabeledContent("Autopay", value: "On")
                    Text("Each rent charge is paid on its due day, up to \(Format.money(autopay.maxAmount)).")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Turn off autopay", role: .destructive) { Task { await stopAutopay() } }
                } else {
                    Button("Set up autopay") { settingAutopay = true }
                        .disabled(lease.status != "ACTIVE")
                }
            } header: {
                Text("Autopay")
            }

            Section("Your lease") {
                if let home {
                    LabeledContent("Address") {
                        VStack(alignment: .trailing) {
                            Text(home.street)
                            Text(home.town).foregroundStyle(.secondary)
                        }
                    }
                }
                LabeledContent("Rent", value: "\(Format.money(lease.monthlyRent)) on day \(lease.dueDay)")
                LabeledContent("Term", value: "\(Format.day(lease.startDate)) – \(Format.day(lease.endDate))")
                LabeledContent("Deposit", value: Format.money(lease.securityDeposit))
                if let moveOut {
                    LabeledContent("Moving out", value: Format.day(moveOut))
                } else if lease.status == "ACTIVE", lease.endDate >= Format.today() {
                    Button("Give notice to move out") { givingNotice = true }
                }
                LabeledContent("Status") { StatusBadge(status: lease.status) }
                if lease.status != "DRAFT" {
                    NavigationLink {
                        InspectionView(lease: lease, kind: "MOVE_IN")
                    } label: {
                        Label("Move-in photos", systemImage: "camera.viewfinder")
                    }
                    if moveOut != nil || lease.status == "ENDED" {
                        NavigationLink {
                            InspectionView(lease: lease, kind: "MOVE_OUT")
                        } label: {
                            Label("Move-out photos", systemImage: "door.left.hand.open")
                        }
                    }
                }
                if lease.status == "ACTIVE" { HomeGuideLink(leaseId: lease.id) }
                if assistant && lease.status != "DRAFT" {
                    NavigationLink {
                        AskHomeView(lease: lease)
                    } label: {
                        Label("Ask about your home", systemImage: "questionmark.bubble")
                    }
                }
            }

            if lease.status == "ACTIVE" { PaymentPlanSection(leaseId: lease.id) }

            let open = charges.filter { $0.status == "OPEN" || $0.status == "PARTIALLY_PAID" }
            if !open.isEmpty {
                Section("To pay") {
                    ForEach(open) { charge in ChargeRow(charge: charge) }
                }
            }

            if !charges.isEmpty {
                Section {
                    NavigationLink {
                        ExplainBillView(leaseId: lease.id)
                    } label: {
                        Label("Why is my bill what it is?", systemImage: "questionmark.circle")
                    }
                }
            }

            if !payments.isEmpty {
                Section("Payments") {
                    ForEach(payments) { payment in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(Format.money(payment.amount))
                                Text(Format.dateTime(payment.createdAt)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            StatusBadge(status: payment.status)
                        }
                    }
                }
            }
        }
        .navigationTitle(home?.street ?? "Your home")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            await load()
            assistant = await model.service.assistantEnabled()
        }
        .sheet(isPresented: $paying, onDismiss: { Task { await load() } }) {
            PayView(lease: lease, suggested: balance?.amountDue.amount ?? lease.monthlyRent.amount)
        }
        .sheet(isPresented: $givingNotice) {
            MoveOutNoticeView(lease: lease) { noticeFor = $0 }
        }
        .sheet(isPresented: $settingAutopay, onDismiss: { Task { await load() } }) {
            AutopayView(lease: lease)
        }
    }

    private func stopAutopay() async {
        do {
            try await model.service.stopAutopay(lease.id)
            autopay = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }

    private var nextDue: Charge? {
        charges.filter { $0.status == "OPEN" || $0.status == "PARTIALLY_PAID" }.min { $0.dueDate < $1.dueDate }
    }

    private func load() async {
        do {
            async let b = model.service.balance(lease.id)
            async let c = model.service.charges(lease.id)
            async let p = model.service.payments(lease.id)
            async let h = model.service.home(lease.id)
            async let a = model.service.autopay(lease.id)
            let (balance, charges, payments) = try await (b, c, p)
            home = try? await h
            autopay = try? await a
            autopayLoaded = true
            withAnimation {
                self.balance = balance
                self.charges = charges
                self.payments = payments.sorted { $0.createdAt > $1.createdAt }
            }
            error = nil
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

private struct ChargeRow: View {
    let charge: Charge

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(Format.label(charge.kind))
                Text("Due \(Format.day(charge.dueDate))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Format.money(charge.outstanding, currency: charge.amount.currency))
                .foregroundStyle(Format.calendarDate(charge.dueDate).map { $0 < .now } == true ? .red : .primary)
        }
    }
}
