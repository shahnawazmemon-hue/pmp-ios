import SwiftUI

struct AccountView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name", value: model.profile.name ?? "—")
                    LabeledContent("Email", value: model.profile.email ?? "—")
                }
                if model.memberships.count > 1 {
                    Section("Property manager") {
                        ForEach(model.memberships) { membership in
                            Button {
                                model.choose(membership)
                            } label: {
                                HStack {
                                    Text(membership.orgName).foregroundStyle(.primary)
                                    Spacer()
                                    if membership.orgId == model.organization?.orgId {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                } else if let organization = model.organization {
                    Section("Property manager") { Text(organization.orgName) }
                }
                Section {
                    Button("Sign out", role: .destructive) { model.signOut() }
                }
                Section {
                    LabeledContent("Server", value: model.config.apiBaseURL.host() ?? "")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Account")
        }
    }
}
