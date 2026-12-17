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

/// Anyone can find a home. Tenants also see their home and repairs; someone who signs in for a vendor
/// also sees their jobs (first, when they have no home here). Signed out, the last tab signs in.
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .search

    private var member: Bool { model.phase == .signedIn && model.organization != nil }

    var body: some View {
        TabView(selection: $selection) {
            if model.phase == .signedIn && model.provider != nil {
                Tab("Work", systemImage: "wrench.adjustable", value: AppTab.work) { ProviderWorkView() }
            }
            if member {
                if !model.vendors.isEmpty {
                    Tab("Jobs", systemImage: "hammer", value: AppTab.jobs) { JobsView() }
                }
                Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
                Tab("Repairs", systemImage: "wrench.and.screwdriver", value: AppTab.repairs) { RequestsView() }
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
        .onAppear {
            if member { selection = model.vendors.isEmpty ? .home : .jobs }
            if !member && model.provider != nil { selection = .work }
            if model.route != nil { follow() }
        }
        // Signed in from the Sign in tab: on to their home. Signed in from a home's Apply: stay there.
        .onChange(of: member) { _, now in
            if now && selection == .account { selection = .home }
            if !now && selection != .account { selection = .search }
        }
        // Just signed up as a provider, or signed in as one: their work
        .onChange(of: model.provider?.id) { old, new in
            if new != nil && (old == nil || !member) { selection = .work }
        }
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
        if tab == .jobs && model.vendors.isEmpty && model.provider != nil {
            selection = .work   // a marketplace provider's job
        } else if tab != .jobs || !model.vendors.isEmpty {
            selection = tab
        }
    }
}
