import SwiftUI

/// Plan a batch (prep and bake): what you're making, the day, how much it makes and where it goes.
/// Claude suggests three ways to make it, then writes the one picked for that many portions.
struct PlanBatchSheet: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var text = ""
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var portions = 6
    @State private var location = StorageLocation.freezer
    @State private var locationTouched = false
    @State private var options: [Recipe] = []
    @State private var asked: String?
    @State private var isAsking = false
    @State private var writing: Recipe.ID?
    @State private var message: String?
    @FocusState private var focused: Bool

    private let ideas: any MealIdeasService
    private let details: any RecipeDetailService

    init() {
        let fixture = ClaudeFixtures.enabled("-LarderIdeasFixture")
        ideas = fixture ? FixtureMealIdeasService() : ClaudeMealIdeasService()
        details = fixture ? FixtureRecipeDetailService() : ClaudeRecipeDetailService()
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var days: ClosedRange<Date> {
        let today = Calendar.current.startOfDay(for: .now)
        return today...(Calendar.current.date(byAdding: .day, value: 13, to: today) ?? today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) { details_; results }
                    } else {
                        details_
                        results
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Color.bg)
            .navigationTitle("Plan a batch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { focused = true }
        }
    }

    private var details_: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("WHAT ARE YOU MAKING?")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.muted)
                TextField("e.g. Sourdough loaf, leek & potato soup", text: $text)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit(ask)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Color.surface, in: .rect(cornerRadius: 12))
                    .onChange(of: text) { _, value in
                        if !locationTouched { location = Batches.suggestedLocation(for: value) }
                    }
            }
            VStack(spacing: 0) {
                DatePicker("Making it on", selection: $day, in: days, displayedComponents: .date)
                    .frame(minHeight: 48)
                Divider().overlay(Color.linesoft)
                Stepper("Makes \(portions) portion\(portions == 1 ? "" : "s")", value: $portions, in: 1...24)
                    .frame(minHeight: 48)
                Divider().overlay(Color.linesoft)
                HStack {
                    Text("Keep it in")
                    Spacer()
                    Picker("Keep it in", selection: Binding(get: { location }, set: { location = $0; locationTouched = true })) {
                        ForEach(StorageLocation.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                .frame(minHeight: 48)
            }
            .padding(.horizontal, 14)
            .background(Color.surface, in: .rect(cornerRadius: 14))
            Text("Portions are what it makes: bowls of soup, slices of bread. They go in the larder when you tap Made it.")
                .font(.caption)
                .foregroundStyle(.muted)
            Button(action: ask) {
                Label(isAsking ? "Finding recipes…" : options.isEmpty ? "Find recipes" : "Find others", systemImage: "sparkles")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(trimmed.isEmpty ? Color.muted : Color.onaccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(trimmed.isEmpty ? Color.seg : Color.accent, in: .rect(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(trimmed.isEmpty || isAsking || writing != nil)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.dangertext)
            }
            if !options.isEmpty {
                Text("PICK ONE")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.muted)
            }
            ForEach(options) { option in optionCard(option) }
            if isAsking {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func optionCard(_ option: Recipe) -> some View {
        Button { pick(option) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(option.title)
                        .font(.headline)
                        .foregroundStyle(.ink)
                    Spacer()
                    if writing == option.id { ProgressView() }
                }
                if let pitch = option.pitch {
                    Text(pitch).font(.subheadline).foregroundStyle(.ink2)
                }
                Text([option.timeAndKcal, option.difficulty?.capitalized, RecipeMatching.needLine(for: option, in: store.pantry)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.muted)
                if writing == option.id {
                    Text("Writing the recipe for \(portions)…")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.accenttext)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.surface, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(writing != nil)
    }

    private func ask() {
        guard !trimmed.isEmpty, !isAsking else { return }
        focused = false
        let text = trimmed
        let previous = asked == text ? options.map(\.title) : []
        let request = IdeasRequest(pantry: store.pantry, servings: portions, filters: [], alreadySuggested: previous,
                                   count: 3, ask: text)
        isAsking = true
        message = nil
        if asked != text { options = [] }
        asked = text
        Task {
            defer { isAsking = false }
            do throws(MealIdeasError) {
                let result = try await ideas.ideas(for: request) { _ in }
                let fresh = result.ideas.filter { idea in !options.contains { $0.title == idea.title } }
                withLarderAnimation { options += fresh }
                if fresh.isEmpty { message = "Claude couldn't suggest that. Try a dish, like \u{201C}sourdough loaf\u{201D}." }
            } catch {
                message = error.message
            }
        }
    }

    private func pick(_ option: Recipe) {
        var outline = option
        outline.servings = portions
        writing = option.id
        message = nil
        Task {
            defer { writing = nil }
            do {
                var recipe = option.isOutline ? try await details.details(for: outline, pantry: store.pantry) : outline
                recipe.servings = portions
                try store.addBatch(recipe, on: day, location: location)
                _ = try? store.updateShoppingFromPlan()
                dismiss()
            } catch let error as MealIdeasError {
                message = error.message
            } catch {
                message = "Couldn't save the batch. Try again."
            }
        }
    }
}

#Preview("Plan a batch · light") {
    PlanBatchSheet()
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Plan a batch · dark") {
    PlanBatchSheet()
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}
