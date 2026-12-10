import SwiftUI

@main
struct PMPApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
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

    var body: some View {
        TabView {
            if !model.vendors.isEmpty {
                Tab("Jobs", systemImage: "hammer") { JobsView() }
            }
            Tab("Home", systemImage: "house") { HomeView() }
            Tab("Repairs", systemImage: "wrench.and.screwdriver") { RequestsView() }
            Tab("Account", systemImage: "person.crop.circle") { AccountView() }
        }
    }
}
