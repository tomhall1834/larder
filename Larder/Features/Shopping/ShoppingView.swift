import SwiftUI

/// The shared shopping list: what this week's plan needs that the pantry doesn't have,
/// plus anything typed in. Grouped by aisle. Ticked items go into the pantry.
/// "Send to Reminders" keeps a Reminders list in step, both ways.
/// Unfolded, the aisles split into two columns.
struct ShoppingView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(ShoppingReminders.self) private var reminders
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @SceneStorage("shopping.draft") private var draft = ""
    @FocusState private var adding: Bool
    @State private var saveError: String?

    private var active: [ShoppingItem] { store.shopping.filter(\.isActive) }
    private var basket: [ShoppingItem] { store.shopping.filter(\.isBought).sorted { ($0.boughtAt ?? .distantPast) > ($1.boughtAt ?? .distantPast) } }

    private var aisles: [(aisle: ShoppingAisle, items: [ShoppingItem])] {
        ShoppingAisle.allCases.compactMap { aisle in
            let items = active.filter { $0.aisle == aisle }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return items.isEmpty ? nil : (aisle, items)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sizeClass == .regular {
                    let split = ColumnSplit.index(aisles.map { $0.items.count + 1 })
                    HStack(alignment: .top, spacing: 0) {
                        list(aisles: Array(aisles.prefix(split)), header: true, basket: false)
                        // Line the second column up with the first one's aisles, below its title.
                        list(aisles: Array(aisles.dropFirst(split)), header: false, basket: true)
                            .contentMargins(.top, 64, for: .scrollContent)
                    }
                } else {
                    list(aisles: aisles, header: true, basket: true)
                }
            }
            .background(Color.bg)
            .safeAreaInset(edge: .bottom) { remindersBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(.accent)
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .alert("Couldn't update the list", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func list(aisles: [(aisle: ShoppingAisle, items: [ShoppingItem])], header: Bool, basket showBasket: Bool) -> some View {
        List {
            if header {
                Section {
                    headerView
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                Section {
                    addRow
                }
                .listRowBackground(Color.surface)
            }

            ForEach(aisles, id: \.aisle) { group in
                Section {
                    ForEach(group.items) { item in
                        ShoppingRow(item: item) { toggle(item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    change { try store.removeFromShopping(item.id) }
                                }
                                .tint(.danger)
                            }
                    }
                } header: {
                    Text(group.aisle.title.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
            }

            if header, active.isEmpty {
                Section {
                    Text(store.plan.isEmpty
                         ? "Nothing to buy yet. Plan some meals, or add things above."
                         : "Nothing to buy for this week's plan.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
            }

            if header, !store.shoppingCovered.isEmpty {
                Section {
                    Text(coveredText)
                        .font(.footnote)
                        .foregroundStyle(.accenttext)
                        .padding(.vertical, 2)
                }
                .listRowBackground(Color.accenttint)
            }

            if showBasket, !basket.isEmpty {
                Section {
                    ForEach(basket) { item in
                        ShoppingRow(item: item) { toggle(item) }
                    }
                } header: {
                    HStack {
                        Text("IN THE BASKET · ADDED TO THE PANTRY")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.muted)
                        Spacer()
                        Button("Clear") { change { try store.clearBought() } }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                            .accessibilityLabel("Clear the basket")
                    }
                }
                .listRowBackground(Color.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var headerView: some View {
        ScreenHeader {
            VStack(alignment: .leading, spacing: 2) {
                Text("Shopping list")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
                Text("For this week's plan · \(active.count) item\(active.count == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
        } actions: {
            optionsMenu
        }
    }

    private var optionsMenu: some View {
        Menu {
            Button("Update from the plan", systemImage: "arrow.clockwise") {
                change { try store.updateShoppingFromPlan() }
            }
            if reminders.permission == .granted, !reminders.lists.isEmpty {
                Picker("Reminders list", selection: Binding(
                    get: { reminders.selectedList?.id ?? "" },
                    set: { id in if let list = reminders.lists.first(where: { $0.id == id }) { reminders.choose(list) } }
                )) {
                    ForEach(reminders.lists) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.ink)
                .frame(width: 44, height: 44)
                .background(Color.surface, in: .circle)
        }
        .accessibilityLabel("Shopping options")
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .foregroundStyle(.accenttext)
                .accessibilityHidden(true)
            TextField("Add something", text: $draft)
                .focused($adding)
                .submitLabel(.done)
                .onSubmit(addDraft)
                .frame(minHeight: 44)
            if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: addDraft)
                    .fontWeight(.semibold)
            }
        }
    }

    private var coveredText: String {
        let names = Array(store.shoppingCovered.prefix(3))
        let list = names.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        return store.shoppingCovered.count > 3
            ? "Leaving out things you already have, such as \(list)."
            : "Leaving out things you already have: \(list)."
    }

    private var remindersBar: some View {
        VStack(spacing: 6) {
            if reminders.permission == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("Allow Reminders in Settings to send the list")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentline))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.accenttext)
            } else {
                Button {
                    Task { await reminders.sync(store) }
                } label: {
                    HStack(spacing: 8) {
                        if reminders.isSyncing {
                            ProgressView().tint(Color.onaccent)
                        } else {
                            Image(systemName: "checkmark")
                        }
                        Text("Send to Reminders · \u{201C}\(reminders.listName)\u{201D}")
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.onaccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.accent, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(reminders.isSyncing)
            }
            Text(reminders.lastMessage ?? "Share that list in Reminders so you both see it. Ticked items get added to the pantry.")
                .font(.caption)
                .foregroundStyle(.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color.bg)
    }

    private func addDraft() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change {
            try store.addToShopping([ShoppingItem(name: String(name.prefix(80)), aisle: ShoppingAisle.classify(name))])
        }
        draft = ""
        adding = true
    }

    private func toggle(_ item: ShoppingItem) {
        let bought = !item.isBought
        Feedback.play(bought ? .tick : .tap)
        withLarderAnimation { change { try store.setBought(item.id, bought) } }
        reminders.setCompleted(item, bought)
    }

    private func refresh() async {
        change { try store.updateShoppingFromPlan() }
        if reminders.isEnabled { await reminders.sync(store) }
    }

    private func change(_ action: () throws -> Void) {
        do { try action() } catch { saveError = "Your shopping list wasn't changed. Please try again." }
    }
}

private struct ShoppingRow: View {
    let item: ShoppingItem
    var toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(item.isBought ? Color.accent : Color.linestrong, lineWidth: 2)
                        .background(item.isBought ? Color.accent : Color.clear, in: .rect(cornerRadius: 6))
                    if item.isBought {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(Color.onaccent)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .frame(width: 22, height: 22)
                .animation(.larder(reduceMotion) ?? .default, value: item.isBought)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(item.isBought ? Color.muted : Color.ink)
                        .strikethrough(item.isBought)
                    if let note = item.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item.isBought ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(item.isBought ? "Takes it back out of the pantry" : "Ticks it off and adds it to the pantry")
    }
}

/// Where to split a list of groups into two columns so the rows are roughly even.
enum ColumnSplit {
    static func index(_ sizes: [Int]) -> Int {
        guard sizes.count > 1 else { return sizes.count }
        let total = sizes.reduce(0, +)
        return (1..<sizes.count).min { a, b in
            abs(2 * sizes[..<a].reduce(0, +) - total) < abs(2 * sizes[..<b].reduce(0, +) - total)
        } ?? 1
    }
}

#Preview("Shopping · light") {
    ShoppingView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(ShoppingReminders())
        .preferredColorScheme(.light)
}

#Preview("Shopping · dark") {
    ShoppingView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(ShoppingReminders())
        .preferredColorScheme(.dark)
}
