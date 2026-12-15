import SwiftUI

struct SettingsView: View {
    @State private var model: SettingsModel
    @State private var household: HouseholdModel
    @State private var confirmingRemove = false
    @FocusState private var keyFieldFocused: Bool
    @AppStorage(ClaudeSpend.limitKey) private var monthlyLimit = ClaudeSpend.defaultLimit
    @AppStorage(Feedback.soundsKey) private var soundsOn = true
    private let spendLedger: ClaudeSpendLedger
    @Environment(\.dismiss) private var dismiss
    @State private var showingGoal = false
    @State private var showingNotifications = false
    /// LARD-142: the Plus screens with stub data, for review. Off unless switched on below (debug builds).
    @AppStorage(Plus.flagKey) private var plusPreview = Plus.isPreviewOn()
    @State private var plusScreen: PlusScreenChoice?
    /// In the Settings tab (LARD-135) there's no Done button, and the title is on the band.
    private let isTab: Bool

    init(model: SettingsModel = SettingsModel(), household: HouseholdModel = HouseholdModel(),
         spendLedger: ClaudeSpendLedger = .shared, isTab: Bool = false) {
        self.isTab = isTab
        _model = State(initialValue: model)
        _household = State(initialValue: household)
        self.spendLedger = spendLedger
    }

    var body: some View {
        NavigationStack {
            Form {
                goalSection
                apiKeySection
                spendSection
                householdSection
                notificationsSection
                feelSection
                dataSourcesSection
                if plusPreview { plusSection }
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .clearOfTabBars()
            .background(Color.bg)
            .navigationTitle("Settings")
            .toolbar(isTab ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if !isTab {
                    ToolbarItem(placement: .pinnedConfirm) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .modifier(SettingsBand(isTab: isTab))
            .sheet(isPresented: $showingGoal) { GoalView() }
            .sheet(item: $plusScreen) { screen in
                switch screen {
                case .subscription: SubscriptionView()
                case .paywall: PaywallView()
                case .friend: NavigationStack { FriendWelcomeView() }
                }
            }
            .sheet(isPresented: $showingNotifications) {
                NavigationStack {
                    NotificationSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .pinnedConfirm) { Button("Done") { showingNotifications = false } }
                        }
                }
            }
            .onQuickAction([.editGoal]) { _ in showingGoal = true }
        }
        .tint(.accent)
        .task { model.load() }
    }

    // MARK: Goal

    /// The goal used to open from Today's header (LARD-135).
    private var goalSection: some View {
        Section {
            Button { showingGoal = true } label: {
                Label("Your goal and body", systemImage: "target")
                    .frame(minHeight: 44)
            }
        } header: {
            Text("Goal")
        } footer: {
            Text("Goal weight, how fast, and the numbers your daily target comes from.")
        }
        .listRowBackground(Color.surface)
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

                // The system paste button: no "allow paste" prompt, and the key isn't shown.
                PasteButton(payloadType: String.self) { strings in
                    Task { @MainActor in model.paste(strings) }
                }
                .tint(.accent)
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

                Button("Copy key") { Task { await model.copyKey() } }
                    .frame(minHeight: 44)

                if let notice = model.copyNotice {
                    Text(notice)
                        .font(.dm(.footnote))
                        .foregroundStyle(.muted)
                }

                Button("Replace key") {
                    model.isEditingKey = true
                    keyFieldFocused = true
                }
                .frame(minHeight: 44)

                Button("Remove key", role: .destructive) { confirmingRemove = true }
                    .frame(minHeight: 44)
                    .confirmationDialog("Remove the Claude API key from your devices?",
                                        isPresented: $confirmingRemove, titleVisibility: .visible) {
                        Button("Remove key", role: .destructive, action: model.removeKey)
                    } message: {
                        Text("It goes from this phone and your other devices signed in to your Apple ID. Scans and meal ideas won't work until you add a key again.")
                    }
            }

            if let error = model.errorMessage {
                Text(error)
                    .font(.dm(.footnote))
                    .foregroundStyle(.dangertext)
            }
        } header: {
            Text("Claude")
        } footer: {
            if model.showsKeyField && !model.keyDraft.isEmpty && !model.draftLooksValid {
                Text("That doesn't look like a Claude API key. Keys start with “sk-ant-”.")
                    .foregroundStyle(.dangertext)
            } else {
                Text("Used for fridge scans, meal photos and recipe ideas. Kept in your iCloud Keychain, so it's on your other devices signed in to your Apple ID too. To give it to someone else, copy it and share it from the Passwords app.")
                    .foregroundStyle(.muted)
            }
        }
        .listRowBackground(Color.surface)
    }

    // MARK: Claude spending (LARD-68)

    private var spendSection: some View {
        let records = spendLedger.records()
        let spent = ClaudeSpend.monthToDate(records, now: .now)
        let byKind = ClaudeSpend.byKind(records, now: .now)
        let level = ClaudeSpend.level(spent: spent, limit: monthlyLimit)
        return Section {
            Picker("Monthly limit", selection: $monthlyLimit) {
                ForEach(limitChoices, id: \.self) { value in
                    Text(ClaudeSpend.format(value)).tag(value)
                }
            }
            .frame(minHeight: 44)

            LabeledContent("Spent this month", value: ClaudeSpend.format(spent))
                .frame(minHeight: 44)

            ForEach(ClaudeSpend.Kind.allCases, id: \.self) { kind in
                LabeledContent(kind.title, value: ClaudeSpend.format(byKind[kind] ?? 0))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }

            let reused = ClaudeSpend.reused(.mealIdeas, in: records, now: .now)
            if reused.count > 0 {
                LabeledContent("Saved meal ideas reused",
                               value: reused.dollars > 0
                                ? "\(reused.count)× · about \(ClaudeSpend.format(reused.dollars)) saved"
                                : "\(reused.count)×")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }

            switch level {
            case .ok: EmptyView()
            case .warning:
                Label("You've used over 80% of this month's limit.", systemImage: "exclamationmark.triangle")
                    .font(.dm(.footnote))
                    .foregroundStyle(.warntext)
            case .reached:
                Label("Limit reached. Scans, meal photos and meal ideas are paused until the 1st, or until you raise the limit.",
                      systemImage: "pause.circle")
                    .font(.dm(.footnote))
                    .foregroundStyle(.dangertext)
            }
        } header: {
            Text("Claude spending")
        } footer: {
            Text("An estimate from Anthropic's prices for each call, in US dollars as Anthropic bills. Resets on the 1st of each month. Kept on this phone only.")
                .foregroundStyle(.muted)
        }
        .listRowBackground(Color.surface)
    }

    private var limitChoices: [Double] {
        Array(Set(ClaudeSpend.limitChoices + [monthlyLimit])).sorted()
    }

    // MARK: Household

    private var householdSection: some View {
        Section {
            ForEach(household.members) { member in
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.dm(.title2))
                        .foregroundStyle(.accenttext)
                        .accessibilityHidden(true)
                    Text(member.name)
                        .foregroundStyle(.ink)
                    Spacer()
                    if member.isOwner {
                        Text("Owner")
                            .font(.dm(.footnote).weight(.semibold))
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
                 ? "Everyone in the household shares the larder, week plan, recipes and shopping list. Food logs, goals and Health data stay private."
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

    // MARK: Notifications

    /// LARD-139: each kind on or off, with quiet hours and the daily limit explained.
    private var notificationsSection: some View {
        Section {
            Button { showingNotifications = true } label: {
                HStack {
                    Label("Notifications", systemImage: "bell")
                        .foregroundStyle(.ink)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.dm(.footnote).weight(.semibold))
                        .foregroundStyle(.muted)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
        } footer: {
            Text("Nothing between 9 pm and 7 am, and no more than \(NotificationPlanner.dailyLimit) a day.")
        }
        .listRowBackground(Color.surface)
    }

    // MARK: About

    /// "1.0 (build 42)", so you can tell which TestFlight build is installed.
    /// LARD-81: tap sounds. The silent switch mutes them too; haptics follow the system setting.
    private var feelSection: some View {
        Section {
            Toggle("Sounds", isOn: $soundsOn)
                .foregroundStyle(.ink)
                .frame(minHeight: 44)
                .onChange(of: soundsOn) { _, on in if on { Feedback.play(.tap) } }
        } header: {
            Text("Sounds")
        } footer: {
            Text("Soft sounds when you tick things off, use something up or cook a meal. The silent switch mutes them.")
        }
        .listRowBackground(Color.surface)
    }

    // MARK: Plus (preview)

    enum PlusScreenChoice: String, Identifiable { case subscription, paywall, friend; var id: Self { self } }

    private var plusSection: some View {
        Section {
            Group {
                Button("Subscription", systemImage: "star") { plusScreen = .subscription }
                Button("Subscribe (paywall)", systemImage: "creditcard") { plusScreen = .paywall }
                Button("A friend opens your link", systemImage: "person.badge.plus") { plusScreen = .friend }
            }
            .foregroundStyle(.ink)
            .frame(minHeight: 44)
        } header: {
            Text("Stockfit Plus (preview)")
        } footer: {
            Text("Sample data only. Nothing is charged: subscriptions need the App Store version.")
        }
        .listRowBackground(Color.surface)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: Self.versionText)
                .foregroundStyle(.ink)
                .frame(minHeight: 44)
            #if DEBUG
            Toggle("Show Plus screens (preview)", isOn: $plusPreview)
                .foregroundStyle(.ink)
                .frame(minHeight: 44)
            #endif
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
                .font(.dm(.footnote))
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

private extension ClaudeSpendLedger {
    /// Preview-only: $4.20 of a $5 limit, so the 80% warning shows.
    static var nearLimitPreview: ClaudeSpendLedger {
        let defaults = UserDefaults(suiteName: "LarderSpendPreview")!
        defaults.removePersistentDomain(forName: "LarderSpendPreview")
        let ledger = ClaudeSpendLedger(defaults: defaults)
        ledger.add(.fridgeScan, costMicros: 2_100_000)
        ledger.add(.mealIdeas, costMicros: 1_500_000)
        ledger.add(.foodPhoto, costMicros: 600_000)
        return ledger
    }
}

#Preview("Spend near limit · light") {
    SettingsView(model: .preview(saved: true), spendLedger: .nearLimitPreview)
        .preferredColorScheme(.light)
}

#Preview("Spend near limit · dark") {
    SettingsView(model: .preview(saved: true), spendLedger: .nearLimitPreview)
        .preferredColorScheme(.dark)
}

/// The title band when Settings is a tab.
private struct SettingsBand: ViewModifier {
    let isTab: Bool
    func body(content: Content) -> some View {
        if isTab { content.titleBand("Settings") } else { content }
    }
}
