import SwiftData
import SwiftUI

/// Snacks and drinks on Today (LARD-114): what you have most, one tap each, plus search, barcode
/// or photo for anything else. The buttons come from your usuals; the quick-add quiz fills them.
struct SnackCard: View {
    /// Today's snack entries.
    let snacks: [FoodLogEntry]

    @Environment(\.modelContext) private var context
    @Environment(HealthModel.self) private var health
    @Environment(HouseholdStore.self) private var store
    @Query private var usuals: [Usual]
    @State private var showingQuiz = false
    @State private var showingLog = false
    /// Just logged, for a few seconds' Undo.
    @State private var justLogged: (usual: Usual, entries: [FoodLogEntry], larder: [PantryItem])?
    @State private var problem = false

    private var quick: [Usual] { UsualBook.quickAdd(usuals) }
    private var total: Int { snacks.reduce(0) { $0 + $1.kcal } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("SNACKS & DRINKS")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                Spacer()
                if total > 0 {
                    Text("\(total.formatted()) kcal today")
                        .font(.dm(.caption).monospacedDigit())
                        .foregroundStyle(.muted)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if quick.isEmpty {
                    Text("Add the things you have most, like coffees and yoghurts, and they'll be one tap here.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink2)
                    Button { showingQuiz = true } label: {
                        Label("Pick your usuals", systemImage: "checklist")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(Color.onaccent)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Color.accent, in: .capsule)
                    }
                    .buttonStyle(.plain)
                } else {
                    if !snacks.isEmpty {
                        Text(UsualBook.comboName(snacks.map(\.name)))
                            .font(.dm(.subheadline).weight(.medium))
                            .foregroundStyle(.ink)
                    }
                    FlowLayout(spacing: 6) {
                        ForEach(quick) { usual in
                            UsualChip(usual: usual) { log(usual, as: .snack) }
                                .contextMenu {
                                    ForEach(Meal.allCases.filter { $0 != .snack }) { meal in
                                        Button("Log as \(meal.rawValue)") { log(usual, as: meal) }
                                    }
                                }
                        }
                    }
                    if let justLogged { undoLine(justLogged.usual) }
                }
                HStack(spacing: 16) {
                    Button { showingLog = true } label: {
                        Label("Search, scan or photo", systemImage: "magnifyingglass")
                    }
                    if !quick.isEmpty {
                        Button { showingQuiz = true } label: {
                            Label("Add more", systemImage: "checklist")
                        }
                    }
                }
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(.accenttext)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard(padding: 0)
        }
        .sheet(isPresented: $showingQuiz) { QuickAddQuizView() }
        .sheet(isPresented: $showingLog) { LogFoodView(method: .search, meal: .snack) }
        .alert("Couldn't log that", isPresented: $problem) {
            Button("OK") {}
        } message: {
            Text("Try again in a moment.")
        }
    }

    private func undoLine(_ usual: Usual) -> some View {
        HStack {
            Text(justLogged?.larder.isEmpty == false ? "Logged \(usual.name) and updated the larder." : "Logged \(usual.name).")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
            Spacer()
            Button("Undo", action: undo)
                .font(.dm(.subheadline).weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
        .task(id: ObjectIdentifier(usual)) {
            try? await Task.sleep(for: .seconds(8))
            if justLogged?.usual === usual { withLarderAnimation { justLogged = nil } }
        }
    }

    private func log(_ usual: Usual, as meal: Meal) {
        do throws(UsualLogging.Failure) {
            let entries = try UsualLogging.log(usual, meal: meal, context: context, health: health)
            let larder = UsualLogging.takeFromLarder(usual, store: store)
            withLarderAnimation { justLogged = (usual, entries, larder) }
        } catch {
            problem = true
        }
    }

    private func undo() {
        guard let (usual, entries, larder) = justLogged else { return }
        withLarderAnimation { justLogged = nil }
        UsualLogging.undo(entries, of: usual, context: context, health: health)
        if !larder.isEmpty { try? store.restore(larder) }
    }
}

extension UsualLogging {
    /// Takes back a one-tap log: removes its entries here and in Apple Health, and the use it counted.
    static func undo(_ entries: [FoodLogEntry], of usual: Usual, context: ModelContext, health: HealthModel) {
        let ids = entries.map(\.healthID)
        entries.forEach(context.delete)
        usual.timesLogged = max(0, usual.timesLogged - 1)
        do { try context.save() } catch { context.rollback(); return }
        Task { for id in ids { await health.remove(healthID: id) } }
    }
}

#Preview("Snacks · light") {
    SnackCard(snacks: [])
        .padding()
        .background(Color.bg)
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Snacks · dark") {
    SnackCard(snacks: [])
        .padding()
        .background(Color.bg)
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Snacks · empty") {
    SnackCard(snacks: [])
        .padding()
        .background(Color.bg)
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview())
        .modelContainer(PrivateStore.preview(withUsuals: false))
}
