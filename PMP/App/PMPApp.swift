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
    @State private var selection: AppTab = .home

    var body: some View {
        TabView(selection: $selection) {
            if !model.vendors.isEmpty {
                Tab("Jobs", systemImage: "hammer", value: AppTab.jobs) { JobsView() }
            }
            Tab("Home", systemImage: "house", value: AppTab.home) { HomeView() }
            Tab("Repairs", systemImage: "wrench.and.screwdriver", value: AppTab.repairs) { RequestsView() }
            Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) { AccountView() }
        }
        .onAppear { if !model.vendors.isEmpty && model.openedTab == nil { selection = .jobs } }
        .onChange(of: model.vendors.isEmpty) { _, none in if !none && selection == .home { selection = .jobs } }
        // A tapped notification: its tab (the screen there loads fresh data when it appears)
        .onChange(of: model.openedTab, initial: true) { _, tab in
            guard let tab else { return }
            if tab != .jobs || !model.vendors.isEmpty { selection = tab }
            model.openedTab = nil
        }
    }
}
