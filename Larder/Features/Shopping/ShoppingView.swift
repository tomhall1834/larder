import SwiftUI

/// The shared shopping list: what this week's plan needs that the pantry doesn't have,
/// plus anything typed in. Grouped by aisle. Ticked items are bought; "Add to larder" puts them in
/// the larder, or they can be scanned in (Tommy, 12/12).
/// "Send to Reminders" keeps a Reminders list in step, both ways.
/// Unfolded, it's one list with a fixed panel beside it: the count, adding, and the aisles to jump to.
struct ShoppingView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(ShoppingReminders.self) private var reminders
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @SceneStorage("shopping.draft") private var draft = ""
    @FocusState private var adding: Bool
    @State private var saveError: String?
    @State private var scanning = false

    private var active: [ShoppingItem] { store.shopping.filter(\.isActive) }
    private var basket: [ShoppingItem] { store.shopping.filter(\.isBought).sorted { ($0.boughtAt ?? .distantPast) > ($1.boughtAt ?? .distantPast) } }
    /// Bought, not in the larder yet.
    private var toPutAway: [ShoppingItem] { basket.filter { $0.pantryItemID == nil } }

    private var aisles: [(aisle: ShoppingAisle, items: [ShoppingItem])] {
        ShoppingAisle.allCases.compactMap { aisle in
            let items = active.filter { $0.aisle == aisle }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return items.isEmpty ? nil : (aisle, items)
        }
    }

    @State private var shoppingTrip = false

    var body: some View {
        NavigationStack {
            Group {
                if sizeClass == .regular {
                    // One list, and a panel beside it that doesn't scroll (Tommy, 21/12): the count,
                    // adding, and the aisles to jump to.
                    ScrollViewReader { proxy in
                        list(aisles: aisles, header: false, basket: true)
                            .padding(.trailing, SidePanelMetrics.width)
                            .overlay(alignment: .trailing) { SidePanel { sidePanel(proxy) } }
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
        .fullScreenCover(isPresented: $scanning) { ScanSheet() }
        .onQuickAction([.sendToReminders, .addToList]) { action in
            switch action {
            case .sendToReminders: Task { await reminders.sync(store) }
            default: adding = true
            }
        }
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
                        ShoppingRow(item: item, toggle: { toggle(item) }, addToLarder: { addToLarder([item]) })
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    change { try store.removeFromShopping(item.id) }
                                }
                                .tint(.danger)
                            }
                    }
                } header: {
                    Text(group.aisle.title.uppercased())
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
                .id(group.aisle.rawValue)
            }

            if header, active.isEmpty {
                Section {
                    Text(store.plan.isEmpty
                         ? "Nothing to buy yet. Plan some meals, or add things above."
                         : "Nothing to buy for this week's plan.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
            }

            if header, !store.shoppingCovered.isEmpty {
                Section {
                    Text(coveredText)
                        .font(.dm(.footnote))
                        .foregroundStyle(.accenttext)
                        .padding(.vertical, 2)
                }
                .listRowBackground(Color.accenttint)
            }

            if showBasket, !basket.isEmpty {
                Section {
                    ForEach(basket) { item in
                        ShoppingRow(item: item, toggle: { toggle(item) }, addToLarder: { addToLarder([item]) })
                    }
                    if !toPutAway.isEmpty {
                        AdaptiveStack(spacing: 10) {
                            Button {
                                addToLarder(toPutAway)
                            } label: {
                                Label(toPutAway.count == 1 ? "Add it to larder" : "Add all \(toPutAway.count) to larder", systemImage: "tray.and.arrow.down")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.styleCOutline)
                            Button {
                                scanning = true
                            } label: {
                                Label("Scan it in", systemImage: "camera.viewfinder")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.styleCOutline)
                        }
                        .font(.dm(.subheadline).weight(.semibold))
                        .padding(.vertical, 6)
                    }
                } header: {
                    HStack {
                        Text("IN THE BASKET")
                            .font(.dm(.caption).weight(.semibold))
                            .foregroundStyle(.muted)
                        Spacer()
                        Button("Clear") { change { try store.clearBought() } }
                            .font(.dm(.caption).weight(.semibold))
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
        .listSectionSpacing(10)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .clearOfTabBars()
        .scrollDismissesKeyboard(.interactively)
    }

    /// Unfolded: what's left to buy, adding, and each aisle to jump to. Parts drop out when the window
    /// is short, so the panel never needs to scroll.
    private func sidePanel(_ proxy: ScrollViewProxy) -> some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 12) { panelTop; aisleLinks(proxy); coveredNote }
            VStack(alignment: .leading, spacing: 12) { panelTop; aisleLinks(proxy) }
            VStack(alignment: .leading, spacing: 12) { panelTop }
        }
    }

    private var panelTop: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(active.isEmpty
                     ? (store.plan.isEmpty ? "Nothing to buy yet. Plan some meals, or add things here." : "Nothing to buy for this week's plan.")
                     : "For this week's plan · \(active.count) item\(active.count == 1 ? "" : "s")")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    shoppingTripButton
                    Spacer(minLength: 0)
                    if reminders.permission == .granted, !reminders.lists.isEmpty { optionsMenu }
                }
            }
            addRow
                .padding(.horizontal, 12)
                .background(Color.surface, in: .rect(cornerRadius: StyleC.radius))
        }
    }

    @ViewBuilder
    private func aisleLinks(_ proxy: ScrollViewProxy) -> some View {
        if !aisles.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                SidePanelHeading(text: "Aisles")
                ForEach(aisles, id: \.aisle) { group in
                    Button {
                        Feedback.play(.tap)
                        withAnimation { proxy.scrollTo(group.aisle.rawValue, anchor: .top) }
                    } label: {
                        HStack {
                            Text(group.aisle.title).foregroundStyle(.ink)
                            Spacer()
                            Text("\(group.items.count)").monospacedDigit().foregroundStyle(.muted)
                        }
                        .font(.dm(.subheadline))
                        .frame(minHeight: 34)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("\(group.aisle.title), \(group.items.count) to buy")
                    .accessibilityHint("Scrolls the list to this aisle")
                }
            }
        }
    }

    @ViewBuilder
    private var coveredNote: some View {
        if !store.shoppingCovered.isEmpty {
            Text(coveredText)
                .font(.dm(.footnote))
                .foregroundStyle(.accenttext)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
        }
    }

    private var headerView: some View {
        HStack {
            Text("For this week's plan · \(active.count) item\(active.count == 1 ? "" : "s")")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
            Spacer(minLength: 0)
            shoppingTripButton
            // Which Reminders list to use; the list updates from the plan by itself (LARD-137).
            if reminders.permission == .granted, !reminders.lists.isEmpty { optionsMenu }
        }
    }

    /// "I'm shopping" puts the list on the Lock Screen, ticking off as you go (LARD-150).
    @ViewBuilder
    private var shoppingTripButton: some View {
        if !active.isEmpty, LiveActivityCenter.shared.isAllowed {
            Button {
                if shoppingTrip { LiveActivityCenter.shared.stopShopping() } else { LiveActivityCenter.shared.startShopping() }
                shoppingTrip.toggle()
            } label: {
                Label(shoppingTrip ? "Done shopping" : "I'm shopping", systemImage: shoppingTrip ? "checkmark" : "cart")
                    .font(.dm(.subheadline).weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.styleCOutline)
            .accessibilityHint(shoppingTrip ? "Takes the list off the Lock Screen" : "Shows the list on the Lock Screen and in the Dynamic Island")
            .onAppear { shoppingTrip = LiveActivityCenter.shared.isShopping }
        }
    }

    private var optionsMenu: some View {
        Menu {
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
                .font(.dm(.body).weight(.semibold))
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

    /// Under the list: Reminders permission or the last sync. "Send to Reminders" is the quick action
    /// above the tab bar (LARD-135).
    private var remindersBar: some View {
        VStack(spacing: 6) {
            if reminders.permission == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("Allow Reminders in Settings to send the list")
                        .font(.dm(.subheadline).weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.pressable)
                .foregroundStyle(.accenttext)
            } else if reminders.isSyncing {
                ProgressView("Sending to \u{201C}\(reminders.listName)\u{201D}…")
                    .font(.dm(.caption))
            }
            Text(reminders.lastMessage ?? "Send to Reminders puts this list in \u{201C}\(reminders.listName)\u{201D}. Share that list so you both see it; ticked items show here as bought.")
                .font(.dm(.caption))
                .foregroundStyle(.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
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

    private func addToLarder(_ items: [ShoppingItem]) {
        let fresh = items.filter { !$0.isBought }
        Feedback.play(.tick)
        withLarderAnimation { change { try store.addBoughtToLarder(items.map(\.id)) } }
        for item in fresh { reminders.setCompleted(item, true) }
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
    var addToLarder: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var inLarder: Bool { item.pantryItemID != nil }

    var body: some View {
        HStack(spacing: 8) {
            tickButton
            if inLarder {
                Label("In larder", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .accessibilityLabel("In the larder")
            } else {
                Button(action: addToLarder) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.dm(.body).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Add \(item.name) to larder")
                .accessibilityHint("Marks it bought and puts it in the larder")
            }
        }
    }

    private var tickButton: some View {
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
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(item.isBought ? Color.muted : Color.ink)
                        .strikethrough(item.isBought)
                    if let note = item.note {
                        Text(note)
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item.isBought ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(item.isBought
                           ? (inLarder ? "Unticks it and takes it back out of the larder" : "Unticks it")
                           : "Ticks it off as bought. It isn't added to the larder until you add or scan it.")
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
