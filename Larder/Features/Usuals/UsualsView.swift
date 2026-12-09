import SwiftData
import SwiftUI

/// Your usuals, as in the design: saved meals, snacks and combos, each logged with one tap.
/// Unfolded, the groups sit in two columns.
struct UsualsView: View {
    @Environment(HealthModel.self) private var health
    @Environment(HouseholdStore.self) private var store
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query private var usuals: [Usual]

    @State private var meal: Meal
    @State private var filter: UsualKind?
    @State private var editing: EditTarget?
    @State private var logged: String?
    @State private var problem: String?
    @State private var deleting: Usual?
    @State private var showingQuiz = false

    init(meal: Meal = .likely()) {
        _meal = State(initialValue: meal)
    }

    private enum EditTarget: Identifiable {
        case new
        case existing(Usual)

        var id: String {
            switch self {
            case .new: "new"
            case .existing(let usual): "\(usual.persistentModelID.hashValue)"
            }
        }
    }

    private var groups: [(kind: UsualKind, usuals: [Usual])] { UsualBook.groups(usuals, showing: filter) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Saved once, then logged in one tap")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                filters
                if usuals.isEmpty {
                    emptyState
                } else if groups.isEmpty {
                    Text("No \(filter?.plural.lowercased() ?? "usuals") yet.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                        .padding(.vertical, 8)
                } else if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 16) {
                        column(Array(groups.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)))
                        column(Array(groups.enumerated().filter { !$0.offset.isMultiple(of: 2) }.map(\.element)))
                    }
                } else {
                    column(groups)
                }
                Text("Recipes you cook from your meal plan are saved automatically, with calories per portion. You can also save any photo or barcode entry.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(Color.bg)
        .navigationTitle("Your usuals")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Log as", selection: $meal) {
                        ForEach(Meal.allCases) { Text($0.title).tag($0) }
                    }
                    Button("Quick add quiz", systemImage: "checklist") { showingQuiz = true }
                } label: {
                    Label("Log as \(meal.title)", systemImage: "fork.knife")
                }
                .accessibilityLabel("Logs as \(meal.title). Change meal")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { editing = .new } label: {
                    Image(systemName: "plus")
                        .font(.dm(.body).weight(.bold))
                        .foregroundStyle(Color.onaccent)
                        .frame(width: 34, height: 34)
                        .background(Color.accent, in: .circle)
                }
                .accessibilityLabel("Add a usual")
            }
        }
        .overlay(alignment: .bottom) {
            if let logged {
                Text(logged)
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(Color.onaccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.hero, in: .capsule)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.default, value: logged)
        .sheet(isPresented: $showingQuiz) { QuickAddQuizView() }
        .sheet(item: $editing) { target in
            switch target {
            case .new: UsualEditorView(usual: nil)
            case .existing(let usual): UsualEditorView(usual: usual)
            }
        }
        .alert("Couldn't log that", isPresented: .constant(problem != nil)) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: Parts

    private var filters: some View {
        HStack(spacing: 6) {
            filterChip("All", value: nil)
            filterChip("Meals", value: .meal)
            filterChip("Snacks", value: .snack)
            filterChip("Combos", value: .combo)
        }
    }

    private func filterChip(_ title: String, value: UsualKind?) -> some View {
        let selected = filter == value
        return Button { filter = value } label: {
            Text(title)
                .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : Color.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(selected ? Color.hero : Color.surface, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func column(_ groups: [(kind: UsualKind, usuals: [Usual])]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.kind.plural.uppercased())
                        .font(.dm(.caption).weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.muted)
                    VStack(spacing: 0) {
                        ForEach(group.usuals) { usual in
                            row(usual)
                            if usual.id != group.usuals.last?.id {
                                Divider().overlay(Color.linesoft)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .styleCCard(padding: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ usual: Usual) -> some View {
        HStack(spacing: 10) {
            Button { editing = .existing(usual) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(usual.name)
                            .font(.dm(.subheadline).weight(.medium))
                            .foregroundStyle(.ink)
                        if !usual.fullDetail.isEmpty {
                            Text(usual.fullDetail)
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(usual.kcal.formatted())
                        .font(.dm(.subheadline).weight(.semibold).monospacedDigit())
                        .foregroundStyle(.ink)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(usual.name), \(usual.kcal) kcal")
            .accessibilityHint("Edit this usual")

            Button { log(usual) } label: {
                Image(systemName: "plus")
                    .font(.dm(.subheadline).weight(.bold))
                    .foregroundStyle(.accenttext)
                    .frame(width: 36, height: 36)
                    .background(Color.accenttint, in: .circle)
                    .overlay(Circle().strokeBorder(Color.accentline))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Log \(usual.name) as \(meal.rawValue)")
        }
        .frame(minHeight: 56)
        .padding(.vertical, 2)
        .contextMenu {
            Button("Log as \(meal.rawValue)", systemImage: "plus") { log(usual) }
            Button("Edit", systemImage: "pencil") { editing = .existing(usual) }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = usual }
        }
        .accessibilityAction(named: "Delete") { deleting = usual }
        .confirmationDialog("Delete \(usual.name)?",
                            isPresented: Binding(get: { deleting?.id == usual.id },
                                                 set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete(usual) }
        } message: {
            Text("Anything you've already logged stays in your log.")
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nothing saved yet")
                .font(.dm(.headline))
                .foregroundStyle(.ink)
            Text("Tap + to add one, or turn on \"Save as a usual\" when you log a photo or barcode.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .styleCCard(padding: 0)
    }

    // MARK: Actions

    private func log(_ usual: Usual) {
        do throws(UsualLogging.Failure) {
            try UsualLogging.log(usual, meal: meal, context: context, health: health)
            let larder = UsualLogging.takeFromLarder(usual, store: store)
            let message = "Logged \(usual.name) as \(meal.rawValue)" + (larder.isEmpty ? "" : ", larder updated")
            logged = message
            Task {
                try? await Task.sleep(for: .seconds(2))
                if logged == message { logged = nil }
            }
        } catch {
            problem = "It wasn't saved. Please try again."
        }
    }

    private func delete(_ usual: Usual) {
        deleting = nil
        context.delete(usual)
        try? context.save()
    }
}

#Preview("Usuals · light") {
    NavigationStack { UsualsView(meal: .lunch) }
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Usuals · dark") {
    NavigationStack { UsualsView(meal: .lunch) }
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Usuals · empty") {
    NavigationStack { UsualsView() }
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview(withUsuals: false))
}
