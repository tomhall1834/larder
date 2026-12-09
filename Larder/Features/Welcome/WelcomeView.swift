import SwiftData
import SwiftUI

/// When the first run shows (LARD-127). A phone that already has a larder or a goal has been
/// set up, so it never sees the welcome; `-LarderWelcome` (DEBUG) shows it anyway.
enum Welcome {
    static let doneKey = "welcome.done"

    static func shouldShow(done: Bool, hasPantry: Bool, hasGoal: Bool, forced: Bool) -> Bool {
        if forced { return true }
        return !done && !hasPantry && !hasGoal
    }

    static var forced: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-LarderWelcome")
        #else
        false
        #endif
    }

    enum Step: Int, CaseIterable {
        case hello, health, goal, larder

        var symbol: String {
            switch self {
            case .hello: "refrigerator"
            case .health: "heart.text.square"
            case .goal: "target"
            case .larder: "camera.viewfinder"
            }
        }
    }
}

/// The first run (LARD-127, from the UX audit): four short screens, each skippable, that end on Today.
/// Folded it's one column; unfolded the picture sits beside the words. The step survives fold and unfold.
struct WelcomeView: View {
    @Environment(HealthModel.self) private var health
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var goals: [GoalRecord]

    @SceneStorage("welcome.step") private var stepRaw = 0
    @State private var settings = SettingsModel()
    @State private var showingGoal = false
    @State private var showingScan = false
    @State private var showingQuiz = false
    @State private var connecting = false

    /// Called when the person finishes or skips; the root then shows Today.
    let finish: () -> Void

    private var step: Welcome.Step { Welcome.Step(rawValue: stepRaw) ?? .hello }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if sizeClass == .regular {
                        HStack(alignment: .center, spacing: 32) {
                            picture.frame(maxWidth: .infinity)
                            words.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.top, 40)
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            picture.frame(maxWidth: .infinity, alignment: .leading)
                            words
                        }
                        .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .id(step)
                .transition(.opacity)
            }
            .background(Color.bg)
            .navyStatusArea()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step != .hello {
                        Button("Back") { move(to: step.rawValue - 1) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip all") { finish() }
                        .accessibilityHint("Goes straight to Today. You can do all of this later.")
                }
            }
            .safeAreaInset(edge: .bottom) { buttons.dynamicTypeSize(...DynamicTypeSize.accessibility2) }
        }
        .tint(.accent)
        .sheet(isPresented: $showingGoal) { GoalView() }
        .fullScreenCover(isPresented: $showingScan) { ScanView(location: .fridge) }
        .sheet(isPresented: $showingQuiz) { QuickAddQuizView() }
        .onAppear { settings.load() }
    }

    // MARK: Pieces

    private var picture: some View {
        Image(systemName: step.symbol)
            .font(.system(size: sizeClass == .regular ? 96 : 44, weight: .regular))
            .foregroundStyle(.accenttext)
            .frame(width: sizeClass == .regular ? 200 : 84, height: sizeClass == .regular ? 200 : 84)
            .background(Color.accenttint, in: .rect(cornerRadius: sizeClass == .regular ? 40 : 20))
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("STEP \(step.rawValue + 1) OF \(Welcome.Step.allCases.count)")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            Text(title)
                .font(.dm(.largeTitle).weight(.bold))
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(lead)
                .font(.dm(.body))
                .foregroundStyle(.ink2)
                .fixedSize(horizontal: false, vertical: true)
            extra
        }
    }

    private var title: String {
        switch step {
        case .hello: "Welcome to Stockfit"
        case .health: "Apple Health"
        case .goal: "Your goal"
        case .larder: "What's in your kitchen?"
        }
    }

    private var lead: String {
        switch step {
        case .hello:
            "Stockfit plans your meals from what's already in your kitchen, builds the shopping list, and keeps track of your food and training. Your household shares the larder, the week and the shopping; your food log, goal and weight stay yours."
        case .health:
            "Stockfit reads your weight, height, age, activity and workouts so your calorie target fits you, and writes what you eat back to Health. You choose exactly what to share, and you can change it any time in the Health app."
        case .goal:
            "Set a target weight and a steady pace. Stockfit never plans losing more than about 0.75 kg a week, and never sets a daily target below a safe minimum."
        case .larder:
            "Take a photo of the fridge or a cupboard and Claude lists what's there, ready to check. Or start with the drinks and snacks you have most weeks, so logging them is one tap."
        }
    }

    @ViewBuilder
    private var extra: some View {
        switch step {
        case .hello:
            keyNote
        case .health:
            if health.status == .asked {
                done("Apple Health is connected.")
            } else if health.status == .unavailable {
                note("Apple Health isn't available on this device. You can still log food and set a goal by hand.")
            }
        case .goal:
            if !goals.isEmpty {
                done("Goal saved. You can change it from Today.")
            } else {
                note("Paces on offer: 0.25, 0.5 (recommended) or 0.75 kg a week. Weight shows as weekly averages, not daily swings.")
            }
        case .larder:
            note("Nothing goes in the larder until you've checked it. You can scan the freezer and cupboards later from the Larder tab.")
        }
    }

    /// Until the Claude proxy exists (LARD-122), the AI features need the person's own key.
    @ViewBuilder
    private var keyNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Scanning, recipes and plans use Claude", systemImage: "sparkles")
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(.ink)
            if settings.keyState == .saved {
                done("Your Claude API key is saved.")
            } else {
                Text("For now they need your own Claude API key (console.anthropic.com). Paste it here or later in Settings; everything else works without it.")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SecureField("Claude API key", text: $settings.keyDraft)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.bg, in: .rect(cornerRadius: StyleC.radius))
                    Button("Save") { settings.saveKey(); Feedback.play(.success) }
                        .font(.dm(.subheadline).weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .disabled(!settings.draftLooksValid)
                }
                if let error = settings.errorMessage {
                    Text(error).font(.dm(.caption)).foregroundStyle(.dangertext)
                }
            }
        }
        .padding(14)
        .styleCCard(padding: 0)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.dm(.subheadline))
            .foregroundStyle(.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard(padding: 0)
    }

    private func done(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.dm(.subheadline).weight(.semibold))
            .foregroundStyle(.accenttext)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    // MARK: Buttons

    private var buttons: some View {
        VStack(spacing: 8) {
            switch step {
            case .hello:
                primary("Get started") { move(to: 1) }
            case .health:
                if health.status == .notAsked {
                    primary(connecting ? "Connecting…" : "Connect Apple Health") { connect() }
                    secondary("Not now") { move(to: 2) }
                } else {
                    primary("Next") { move(to: 2) }
                }
            case .goal:
                if goals.isEmpty {
                    primary("Set your goal") { showingGoal = true }
                    secondary("Not now") { move(to: 3) }
                } else {
                    primary("Next") { move(to: 3) }
                }
            case .larder:
                primary("Scan the fridge") { showingScan = true }
                secondary("Pick my usual snacks and drinks") { showingQuiz = true }
                secondary("Go to Today") { finish() }
            }
            dots
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button { Feedback.play(.tap); action() } label: {
            Text(title)
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(connecting)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(.accenttext)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(Welcome.Step.allCases, id: \.self) { item in
                Capsule()
                    .fill(item == step ? Color.accent : Color.linestrong)
                    .frame(width: item == step ? 20 : 8, height: 8)
            }
        }
        .padding(.top, 4)
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Welcome.Step.allCases.count)")
    }

    private func move(to raw: Int) {
        let target = min(max(raw, 0), Welcome.Step.allCases.count - 1)
        withAnimation(Animation.larder(reduceMotion)) { stepRaw = target }
    }

    private func connect() {
        connecting = true
        Task {
            await health.connect()
            connecting = false
            Feedback.play(.success)
            move(to: 2)
        }
    }
}

#Preview("Welcome · light") {
    WelcomeView {}
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview([]))
        .modelContainer(PrivateStore.preview(withGoal: false, withLogs: false, withUsuals: false))
        .preferredColorScheme(.light)
}

#Preview("Welcome · dark") {
    WelcomeView {}
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview([]))
        .modelContainer(PrivateStore.preview(withGoal: false, withLogs: false, withUsuals: false))
        .preferredColorScheme(.dark)
}
