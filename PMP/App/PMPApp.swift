import StripePaymentSheet
import SwiftUI

@main
struct PMPApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var push
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    push.model = model
                    await model.start()
                }
                // Bank sign-ins in Stripe's sheet come back to the app through this address
                .onOpenURL { url in _ = StripeAPI.handleURLCallback(with: url) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .starting:
            ProgressView()
        case .signedOut:
            SignInView()
        case .signedIn:
            if model.organization == nil {
                NoOrganizationView()
            } else {
                MainTabs()
            }
        }
    }
}

/// Tenants see their home and repairs; someone who signs in for a vendor also sees their jobs
/// (first, when they have no home here).
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .home

    var body: some View {
        TabView(selection: $selection) {
            if !model.vendors.isEmpty {
                Tab("Jobs", systemImage: "hammer", value: AppTab.jobs) { JobsView() }
            }
            Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
            Tab("Repairs", systemImage: "wrench.and.screwdriver", value: AppTab.repairs) { RequestsView() }
            Tab("Inbox", systemImage: "bell", value: AppTab.inbox) { InboxView() }
                .badge(model.unread)
            Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) { AccountView() }
        }
        .onAppear { if !model.vendors.isEmpty && model.route == nil { selection = .jobs } }
        .onChange(of: model.vendors.isEmpty) { _, none in
            if model.route != nil { follow() } else if !none && selection == .home { selection = .jobs }
        }
        // A tapped notification or inbox message: its tab; the screen there opens the thing itself
        .onChange(of: model.route, initial: true) { _, _ in follow() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.refreshUnread() } }
    }

    /// Jobs exist only for someone who works for a vendor, and only once that has loaded.
    private func follow() {
        guard let tab = model.route?.tab else { return }
        if tab != .jobs || !model.vendors.isEmpty { selection = tab }
    }
}
