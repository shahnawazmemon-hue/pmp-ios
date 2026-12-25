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
        // One tab bar for everyone, so signing in (to apply for a home, say) keeps the search where it was
        Group {
            if model.phase == .starting {
                ProgressView()
            } else {
                MainTabs()
            }
        }
        .tint(Theme.accent)
    }
}

/// Anyone can find a home. Signed in, Today comes first: a dashboard for whoever they are (manager, owner,
/// tenant, vendor, provider, reviewer, applicant). Tenants also see their home and repairs; someone who
/// signs in for a vendor their jobs; a provider their work. Signed out, the last tab signs in.
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .search

    private var member: Bool { model.phase == .signedIn && model.organization != nil }
    /// A homeowner's own house: no lease or tenant's repairs tabs.
    private var household: Bool { model.organization?.household == true }

    var body: some View {
        TabView(selection: $selection) {
            if model.phase == .signedIn {
                Tab("Today", systemImage: "square.grid.2x2", value: AppTab.today) { TodayView { selection = $0 } }
            }
            if model.phase == .signedIn && model.provider != nil {
                Tab("Work", systemImage: "wrench.adjustable", value: AppTab.work) { ProviderWorkView() }
            }
            if member {
                if !model.vendors.isEmpty {
                    Tab("Jobs", systemImage: "hammer", value: AppTab.jobs) { JobsView() }
                }
                if !household {
                    Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
                    Tab("Repairs", systemImage: "wrench.and.screwdriver", value: AppTab.repairs) { RequestsView() }
                } else {
                    Tab("Repairs", systemImage: "wrench.and.screwdriver", value: AppTab.repairs) { RequestsView(house: true) }
                }
            }
            Tab("Find a home", systemImage: "magnifyingglass", value: AppTab.search) { SearchView() }
            if member {
                Tab("Inbox", systemImage: "bell", value: AppTab.inbox) { InboxView() }
                    .badge(model.unread)
                Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) { AccountView() }
            } else if model.phase == .signedIn {
                Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) { NoOrganizationView() }
            } else {
                Tab("Sign in", systemImage: "person.crop.circle", value: AppTab.account) { SignInView() }
            }
        }
        // An admin or manager here, asked by the API to sign in with two steps
        .sheet(isPresented: Binding(get: { model.needsTwoStep && model.phase == .signedIn },
                                    set: { if !$0 { model.needsTwoStep = false } })) {
            TwoStepSheet()
        }
        // Signed in: their day first, whoever they are
        .onAppear {
            if model.phase == .signedIn { selection = .today }
            if model.route != nil { follow() }
        }
        // Signed in from the Sign in tab: on to their day. Signed in from a home's Apply: stay there.
        .onChange(of: model.phase) { _, phase in
            if phase == .signedIn && selection == .account { selection = .today }
            if phase == .signedOut { selection = .search }
        }
        .onChange(of: member) { _, now in
            if !now && model.phase != .signedIn && selection != .account { selection = .search }
        }
        // Just signed up as a provider: their work
        .onChange(of: model.provider?.id) { old, new in
            if new != nil && old == nil && selection == .account { selection = .work }
        }
        .onChange(of: model.vendors.isEmpty) { _, _ in
            if model.route != nil { follow() }
        }
        // A tapped notification or inbox message: its tab; the screen there opens the thing itself
        .onChange(of: model.route, initial: true) { _, _ in follow() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.refreshUnread() } }
    }

    /// Jobs exist only for someone who works for a vendor, and only once that has loaded.
    private func follow() {
        guard let tab = model.route?.tab else { return }
        if tab == .jobs && model.vendors.isEmpty && model.provider != nil {
            selection = .work   // a marketplace provider's job
        } else if tab != .jobs || !model.vendors.isEmpty {
            selection = tab
        }
    }
}
