import SwiftUI

/// The lease's payment plan, if there is one: agree to it, then see how it's going.
struct PaymentPlanSection: View {
    @Environment(AppModel.self) private var model
    let leaseId: String

    @State private var plan: PaymentPlan?
    @State private var agreeing = false
    @State private var error: String?

    var body: some View {
        Group {
            if let plan, plan.status == "PROPOSED" || plan.status == "ACTIVE" {
                Section {
                    if let note = plan.note { Text(note) }
                    ForEach(plan.installments, id: \.due) { i in
                        LabeledContent(Format.day(i.due), value: Format.money(i.amount, currency: plan.currency))
                    }
                    if plan.status == "ACTIVE" {
                        LabeledContent("Paid so far", value: Format.money(plan.paid ?? 0, currency: plan.currency))
                        if let next = plan.nextDue { LabeledContent("Next payment", value: Format.day(next)) }
                    } else {
                        Button {
                            Task { await agree(plan) }
                        } label: {
                            Label(agreeing ? "Agreeing…" : "I agree to this plan", systemImage: "checkmark.seal")
                        }
                        .disabled(agreeing)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text(plan.status == "PROPOSED" ? "Payment plan offered" : "Payment plan")
                } footer: {
                    Text("\(Format.money(plan.total, currency: plan.currency)) in \(plan.installments.count) payments. You'll get a reminder before each one.")
                }
            }
        }
        .task { plan = try? await model.service.paymentPlan(leaseId: leaseId) }
    }

    private func agree(_ p: PaymentPlan) async {
        agreeing = true
        defer { agreeing = false }
        do {
            plan = try await model.service.acceptPaymentPlan(leaseId: leaseId, planId: p.id)
            plan = try? await model.service.paymentPlan(leaseId: leaseId)
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}
