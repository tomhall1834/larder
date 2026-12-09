import SwiftUI

/// Above every recipe and batch (Tommy, 09/12): grams or pounds for the amounts, and Keep screen on.
struct RecipeControls: View {
    let awake: ScreenAwake
    @AppStorage(WeightSystem.defaultsKey) private var system: WeightSystem = .metric

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { units; Spacer(minLength: 8); keepOn }
            VStack(alignment: .leading, spacing: 8) { units; keepOn }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .styleCCard(padding: 0)
    }

    private var units: some View {
        Picker("Amounts in", selection: $system) {
            ForEach(WeightSystem.allCases) { option in
                Text(option.label).tag(option).accessibilityLabel(option.accessibilityName)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .frame(minHeight: 44)
        .accessibilityLabel("Amounts in")
    }

    private var keepOn: some View {
        Toggle(isOn: Binding(get: { awake.isOn }, set: { if $0 != awake.isOn { awake.toggle() } })) {
            Label("Keep screen on", systemImage: awake.isOn ? "sun.max.fill" : "sun.max")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
        }
        .fixedSize()
        .frame(minHeight: 44)
        .accessibilityHint(awake.isOn ? "Lets the screen lock as usual" : "Keeps the screen on while you cook")
    }
}

extension View {
    /// Keeps the screen on while this recipe is showing and the app is open (LARD-77).
    func keepsScreenAwake(_ awake: ScreenAwake) -> some View {
        modifier(KeepsScreenAwake(awake: awake))
    }
}

private struct KeepsScreenAwake: ViewModifier {
    let awake: ScreenAwake
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { awake.recipeAppeared() }
            .onDisappear { awake.recipeDisappeared() }
            .onChange(of: scenePhase) { _, phase in awake.appActive(phase == .active) }
    }
}

#Preview("Light") {
    RecipeControls(awake: ScreenAwake(apply: { _ in })).padding().background(Color.bg).preferredColorScheme(.light)
}

#Preview("Dark") {
    RecipeControls(awake: ScreenAwake(apply: { _ in })).padding().background(Color.bg).preferredColorScheme(.dark)
}
