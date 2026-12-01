import SwiftUI

struct SettingsView: View {
    @State private var model: SettingsModel
    @State private var household: HouseholdModel
    @State private var confirmingRemove = false
    @FocusState private var keyFieldFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: SettingsModel = SettingsModel(), household: HouseholdModel = HouseholdModel()) {
        _model = State(initialValue: model)
        _household = State(initialValue: household)
    }

    var body: some View {
        NavigationStack {
            Form {
                apiKeySection
                householdSection
                dataSourcesSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(.accent)
        .task { model.load() }
    }

    // MARK: Claude API key

    private var apiKeySection: some View {
        Section {
            if model.showsKeyField {
                SecureField("sk-ant-…", text: $model.keyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($keyFieldFocused)
                    .submitLabel(.done)
                    .onSubmit(model.saveKey)
                    .frame(minHeight: 44)

                Button("Save key", action: model.saveKey)
                    .disabled(!model.draftLooksValid)
                    .frame(minHeight: 44)

                if model.isEditingKey {
                    Button("Cancel", role: .cancel, action: model.cancelEditing)
                        .frame(minHeight: 44)
                }
            } else {
                LabeledContent {
                    Text("Saved in Keychain")
                        .foregroundStyle(.muted)
                } label: {
                    Label("Claude API key", systemImage: "key")
                        .foregroundStyle(.ink)
                }
                .frame(minHeight: 44)

                Button("Replace key") {
                    model.isEditingKey = true
                    keyFieldFocused = true
                }
                .frame(minHeight: 44)

                Button("Remove key", role: .destructive) { confirmingRemove = true }
                    .frame(minHeight: 44)
                    .confirmationDialog("Remove the Claude API key from this phone?",
                                        isPresented: $confirmingRemove, titleVisibility: .visible) {
                        Button("Remove key", role: .destructive, action: model.removeKey)
                    } message: {
                        Text("Scans and meal ideas won't work until you add a key again.")
                    }
            }

            if let error = model.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.dangertext)
            }
        } header: {
            Text("Claude")
        } footer: {
            if model.showsKeyField && !model.keyDraft.isEmpty && !model.draftLooksValid {
                Text("That doesn't look like a Claude API key. Keys start with “sk-ant-”.")
                    .foregroundStyle(.dangertext)
            } else {
                Text("Used for fridge scans, meal photos and recipe ideas. Stored only in this phone's Keychain.")
                    .foregroundStyle(.muted)
            }
        }
        .listRowBackground(Color.surface)
    }

    // MARK: Household

    private var householdSection: some View {
        Section {
            ForEach(household.members) { member in
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.accenttext)
                        .accessibilityHidden(true)
                    Text(member.name)
                        .foregroundStyle(.ink)
                    Spacer()
                    if member.isOwner {
                        Text("Owner")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accenttint, in: .capsule)
                    }
                }
                .frame(minHeight: 44)
            }

            Button {
                // Presents UICloudSharingController once sharing is wired up.
            } label: {
                Label("Invite someone", systemImage: "person.badge.plus")
                    .foregroundStyle(household.canInvite ? Color.accenttext : Color.muted)
            }
            .disabled(!household.canInvite)
            .frame(minHeight: 44)

            if household.canLeave {
                Button("Leave household", role: .destructive) {}
                    .frame(minHeight: 44)
            }
        } header: {
            Text("Household")
        } footer: {
            Text(household.sharingAvailable
                 ? "Everyone in the household shares the pantry, week plan, recipes and shopping list. Food logs, goals and Health data stay private."
                 : "Sharing with your household turns on once iCloud sync is set up. Food logs, goals and Health data always stay private.")
                .foregroundStyle(.muted)
        }
        .listRowBackground(Color.surface)
    }

    // MARK: Data sources

    private var dataSourcesSection: some View {
        Section {
            Link(destination: URL(string: "https://world.openfoodfacts.org")!) {
                attribution(title: "Open Food Facts",
                            detail: "Barcode data © Open Food Facts contributors, under the Open Database Licence (ODbL).")
            }
            Link(destination: URL(string: "https://www.gov.uk/government/publications/composition-of-foods-integrated-dataset-cofid")!) {
                attribution(title: "UK CoFID (McCance and Widdowson's)",
                            detail: "Contains public sector information licensed under the Open Government Licence v3.0.")
            }
        } header: {
            Text("Data sources")
        }
        .listRowBackground(Color.surface)
    }

    // MARK: About

    /// "1.0 (build 42)", so you can tell which TestFlight build is installed.
    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: Self.versionText)
                .foregroundStyle(.ink)
                .frame(minHeight: 44)
        } header: {
            Text("About")
        }
        .listRowBackground(Color.surface)
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (build \(build))"
    }

    private func attribution(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .foregroundStyle(.ink)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.muted)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }
}

// MARK: - Previews

private extension SettingsModel {
    /// Preview-only: an in-memory-ish store under a separate Keychain service.
    static func preview(saved: Bool) -> SettingsModel {
        let key = ClaudeAPIKey(keychain: KeychainStore(service: "com.tommyhall.Larder.preview"))
        if saved { try? key.save("sk-ant-preview-0000000000000000") } else { try? key.remove() }
        return SettingsModel(apiKey: key)
    }
}

private extension HouseholdModel {
    static let sharedPreview = HouseholdModel(
        members: [.you, HouseholdMember(id: "partner", name: "Sam", isOwner: false, isYou: false)],
        sharingAvailable: true
    )
}

#Preview("No key · light") {
    SettingsView(model: .preview(saved: false))
        .preferredColorScheme(.light)
}

#Preview("No key · dark") {
    SettingsView(model: .preview(saved: false))
        .preferredColorScheme(.dark)
}

#Preview("Saved, shared · light") {
    SettingsView(model: .preview(saved: true), household: .sharedPreview)
        .preferredColorScheme(.light)
}

#Preview("Saved, shared · dark") {
    SettingsView(model: .preview(saved: true), household: .sharedPreview)
        .preferredColorScheme(.dark)
}
