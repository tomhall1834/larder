import SwiftUI

/// Pantry: everything in the fridge, freezer and cupboard, grouped by location,
/// use-by soonest first. Every row has a "−1" button (long-press for an amount); tap a row to
/// edit or remove it; Select removes several at once. Every change can be undone for 10 s (LARD-71).
/// Unfolded (regular width) it's one list, with a fixed panel beside it: what to use soon, and where things are.
struct PantryView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass

    // SceneStorage keeps these across fold/unfold and relaunch.
    @SceneStorage("pantry.filter") private var filterRaw = ""
    @SceneStorage("pantry.search") private var search = ""
    @SceneStorage("pantry.sheet") private var sheetRaw = ""

    @State private var editing: PantryItem?
    @State private var actionError: String?
    @State private var selecting = false
    @State private var selection = Set<PantryItem.ID>()
    @State private var confirmingRemoveSelected = false
    @State private var usingUp: PantryItem?
    @State private var undo: PantryUndo?
    /// "Cook?" from the quick actions (LARD-135).
    @State private var showingIdeas = false
    @AppStorage("pantry.useHintSeen") private var hintSeen = false
    @AppStorage(PlanFromStock.key) private var planFromStock = false
    @Environment(\.openTab) private var openTab

    private var filter: StorageLocation? { StorageLocation(rawValue: filterRaw) }
    /// "Use soon" (LARD-90): only things to use in the next 3 days, wherever they are.
    private var soonOnly: Bool { filterRaw == "soon" }
    private var soonItems: [PantryItem] { PantrySorting.useSoon(store.pantry) }
    /// The Spice rack chip (LARD-140): staples by status.
    private var rackOnly: Bool { filterRaw == "rack" }
    /// Everything but the spice rack.
    private var food: [PantryItem] { store.pantry.filter { !$0.isStaple } }
    private var groups: [PantryGroup] {
        PantrySorting.groups(soonOnly ? soonItems : store.pantry, location: filter, search: search)
    }

    var body: some View {
        content
            .background(Color.bg)
            .navigationTitle("Larder")
            // The title band above shows "Larder"; the bar keeps search and Select.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(food.count) items")
            .navigationDestination(isPresented: $showingIdeas) { IdeasView() }
            .onQuickAction([.scan, .addItem, .cook]) { action in
                switch action {
                case .scan: sheetRaw = "scan"
                case .addItem: sheetRaw = "add"
                default: showingIdeas = true
                }
            }
            .toolbar {
                selectButton
            }
            .environment(\.editMode, .constant(selecting ? .active : .inactive))
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    filterChips
                    if !hintSeen, !food.isEmpty, !selecting, !rackOnly { useHint }
                }
                .background(Color.bg)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let undo { undoBar(undo) }
                    if selecting {
                        removeSelectedBar
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .sheet(item: $editing) { item in
                PantryItemEditor(item: item, mode: .edit,
                                 onSave: { edited in change("Updated \(edited.name)", before: [item]) { try store.update(edited) } },
                                 onDelete: { remove([item]) })
            }
            .confirmationDialog(usingUp.map { "That's the last of the \($0.name.lowercased())" } ?? "",
                                isPresented: Binding(get: { usingUp != nil }, set: { if !$0 { usingUp = nil } }),
                                titleVisibility: .visible, presenting: usingUp) { item in
                Button("Remove from larder", role: .destructive) { remove([item]) }
                Button("Keep it", role: .cancel) {}
            } message: { _ in
                Text("Nothing would be left, so it comes out of the larder. You can undo this.")
            }
            .confirmationDialog("Remove \(selection.count) item\(selection.count == 1 ? "" : "s") from the larder?",
                                isPresented: $confirmingRemoveSelected, titleVisibility: .visible) {
                Button("Remove \(selection.count)", role: .destructive) {
                    remove(store.pantry.filter { selection.contains($0.id) })
                    selection = []
                    selecting = false
                }
            } message: {
                Text("You can undo this for 10 seconds.")
            }
            .sheet(isPresented: sheetBinding("add")) {
                PantryItemEditor(item: PantryItem(name: "", location: filter ?? .fridge), mode: .add) { item in
                    save { try store.add(item) }
                }
            }
            // One Scan sheet: shelf, barcode or meal (LARD-137).
            .fullScreenCover(isPresented: sheetBinding("scan")) {
                ScanSheet(location: filter)
            }
            .alert("Couldn't save", isPresented: .constant(actionError != nil)) {
                Button("OK") { actionError = nil }
            } message: {
                Text(actionError ?? "")
            }
    }

    /// The design's main action: ideas from what's here, oldest things first. Beside it (LARD-95),
    /// "Plan meals" opens Plan my week set to cook from what's in.
    @ViewBuilder
    private var content: some View {
        if let error = store.loadError {
            ContentUnavailableView("Larder unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if rackOnly {
            SpiceRackView()
        } else if food.isEmpty {
            emptyState
        } else if groups.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if sizeClass == .regular {
            // One list, and a panel beside it that doesn't scroll (Tommy, 21/12).
            // In the list's trailing inset, so the navigation bar and search still track the one list.
            list(groups)
                .padding(.trailing, SidePanelMetrics.width)
                .overlay(alignment: .trailing) { SidePanel { sidePanel } }
        } else {
            list(groups)
        }
    }

    /// Unfolded: what to use soon. It shows fewer items when the window is short, so it never needs to
    /// scroll; the filter chips above already pick a place, and Cook? sits in the bar below.
    private var sidePanel: some View {
        ViewThatFits(in: .vertical) {
            soonPanel(showing: 8)
            soonPanel(showing: 5)
            soonPanel(showing: 3)
            soonPanel(showing: 1)
        }
    }

    @ViewBuilder
    private func soonPanel(showing limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SidePanelHeading(text: "Use soon")
                Spacer(minLength: 6)
                if soonItems.count > limit, !soonOnly {
                    Button("All \(soonItems.count)") { filterRaw = "soon" }
                        .font(.dm(.subheadline).weight(.semibold))
                        .frame(minHeight: 34)
                        .accessibilityLabel("Show all \(soonItems.count) to use soon")
                }
            }
            if soonItems.isEmpty {
                Text("Nothing needs using in the next 3 days.")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(soonItems.prefix(limit)) { item in
                        Button { editing = item } label: {
                            HStack {
                                Text(item.name).foregroundStyle(.ink).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(UseByLabel.text(useBy: item.useBy, addedAt: item.addedAt, location: item.location))
                                    .font(.dm(.caption).weight(.semibold))
                                    .foregroundStyle(.warntext)
                            }
                            .font(.dm(.subheadline))
                            .frame(minHeight: 34)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
        }
    }

    private func list(_ groups: [PantryGroup]) -> some View {
        List(selection: $selection) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { item in
                        PantryRow(item: item, showsUse: !selecting,
                                  onUse: { use($0, of: item) },
                                  onOpen: { editing = item },
                                  onRemove: { remove([item]) })
                            .tag(item.id)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Delete", systemImage: "trash", role: .destructive) { remove([item]) }
                                    .tint(.danger)
                                Button("Used some", systemImage: "minus.circle") { editing = item }
                                    .tint(.accent)
                            }
                    }
                } header: {
                    Text(group.location.title.uppercased())
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .clearOfTabBars()
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", count: nil, selected: filterRaw.isEmpty) { filterRaw = "" }
                if !soonItems.isEmpty || soonOnly {
                    chip("Use soon", count: soonItems.count, selected: soonOnly, urgent: true) { filterRaw = "soon" }
                }
                ForEach(StorageLocation.allCases) { location in
                    chip(location.title, count: food.filter { $0.location == location }.count,
                         selected: filter == location) { filterRaw = location.rawValue }
                }
                chip("Spice rack", count: rackAttention, selected: rackOnly, urgent: rackAttention != nil) {
                    filterRaw = "rack"
                    selecting = false
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .background(Color.bg)
    }

    /// Staples marked Low or Out, shown on the chip; nil when there are none.
    private var rackAttention: Int? {
        let count = store.staples.filter { $0.staple != .have }.count
        return count == 0 ? nil : count
    }

    private func chip(_ title: String, count: Int?, selected: Bool, urgent: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(count.map { "\(title) \($0)" } ?? title)
                .font(.dm(.subheadline).weight(selected || urgent ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : urgent ? Color.warntext : Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Color.hero : Color.surface, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var selectButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !food.isEmpty, !rackOnly {
                Button(selecting ? "Done" : "Select") {
                    withAnimation {
                        selecting.toggle()
                        selection = []
                    }
                }
            }
        }
    }

    private var removeSelectedBar: some View {
        Button {
            confirmingRemoveSelected = true
        } label: {
            Text(selection.isEmpty ? "Tick items to remove" : "Remove \(selection.count)")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(selection.isEmpty ? Color.muted : Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(selection.isEmpty ? Color.surface : Color.danger, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(selection.isEmpty)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    private var useHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.tap")
                .foregroundStyle(.accenttext)
            Text("Tap −1 when you use something. Tap an item to change or remove it.")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation { hintSeen = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Dismiss tip")
        }
        .padding(.leading, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func undoBar(_ undo: PantryUndo) -> some View {
        HStack(spacing: 10) {
            Text(undo.message)
                .font(.dm(.subheadline))
                .foregroundStyle(Color.onaccent)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") { performUndo(undo) }
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.hero, in: .rect(cornerRadius: StyleC.radius))
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Undo") { performUndo(undo) }
    }

    // MARK: Changes, each undoable for 10 s

    private func use(_ amount: Double, of item: PantryItem) {
        hintSeen = true
        switch PantryUse.use(amount, of: item) {
        case .updated(let updated):
            Feedback.play(.use)
            change("Used \(PantryUse.amountText(amount, unit: item.unit)) · \(item.name), \(updated.quantityText) left",
                   before: [item]) { try store.update(updated) }
        case .usedUp:
            Feedback.play(.tap)
            usingUp = item
        }
    }

    private func remove(_ items: [PantryItem]) {
        guard !items.isEmpty else { return }
        let message = items.count == 1 ? "Removed \(items[0].name)" : "Removed \(items.count) items"
        change(message, before: items) { try store.delete(items.map(\.id)) }
    }

    private func change(_ message: String, before: [PantryItem], _ action: () throws -> ShoppingChanges) {
        do {
            let shopping = try action()
            let message = message + PantryShoppingNote.text(shopping)
            let note = PantryUndo(message: message, before: before)
            withAnimation { undo = note }
            Task {
                try? await Task.sleep(for: .seconds(10))
                if undo?.id == note.id { withAnimation { undo = nil } }
            }
            UIAccessibility.post(notification: .announcement, argument: message)
        } catch {
            actionError = "Your change wasn't saved. Please try again."
        }
    }

    private func performUndo(_ note: PantryUndo) {
        save { try store.restore(note.before) }
        withAnimation { undo = nil }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing in the larder yet", systemImage: "refrigerator")
        } description: {
            Text("Scan your fridge, freezer or cupboard, or add things by hand.")
        } actions: {
            Button("Scan fridge") { sheetRaw = "scan" }
                .buttonStyle(.styleCFilled)
            Button("Add by hand") { sheetRaw = "add" }
        }
    }

    private func sheetBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { sheetRaw == name }, set: { if !$0, sheetRaw == name { sheetRaw = "" } })
    }

    private func save(_ change: () throws -> Void) {
        do { try change() } catch { actionError = "Your change wasn't saved. Please try again." }
    }
}

/// One pantry row: name, amount, use-by, and a "−1" button. Tap the button to use one;
/// long-press it to choose how much. Tap the rest of the row to edit or remove.
struct PantryRow: View {
    let item: PantryItem
    var showsUse = true
    var onUse: (Double) -> Void = { _ in }
    var onOpen: () -> Void = {}
    var onRemove: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AdaptiveStack(spacing: 10) {
            if showsUse {
                Button(action: onOpen) { details }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the item to change or remove it")
                    .accessibilityAction(named: "Use one") { onUse(PantryUse.step(for: item.unit)) }
                    .accessibilityAction(named: "Remove") { onRemove() }
                useButton
            } else {
                // Selecting: the list handles taps.
                details.accessibilityElement(children: .combine)
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var details: some View {
        AdaptiveStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.ink)
                Text(item.quantityText)
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
                    .contentTransition(.numericText(value: item.quantity))
                    .animation(.larder(reduceMotion), value: item.quantity)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            UseByBadge(item: item)
        }
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(.rect)
    }

    private var useButton: some View {
        let step = PantryUse.step(for: item.unit)
        return Menu {
            Section("Use how much?") {
                ForEach(PantryUse.choices(for: item), id: \.self) { amount in
                    Button(PantryUse.amountText(amount, unit: item.unit)) { onUse(amount) }
                }
                Button("All of it (\(item.quantityText))") { onUse(item.quantity) }
            }
            Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
        } label: {
            Text(PantryUse.buttonTitle(for: item.unit))
                .font(.dm(.subheadline).weight(.semibold).monospacedDigit())
                .foregroundStyle(.accenttext)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .background(Color.accenttint, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        } primaryAction: {
            onUse(step)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Use \(PantryUse.amountText(step, unit: item.unit)) of \(item.name)")
        .accessibilityHint("Touch and hold to choose how much")
    }
}

/// The last pantry change, kept for 10 s so it can be undone.
struct PantryUndo: Identifiable, Equatable {
    let id = UUID()
    let message: String
    /// The items as they were before the change.
    let before: [PantryItem]
}

struct UseByBadge: View {
    let item: PantryItem

    var body: some View {
        let status = UseByStatus(useBy: item.useBy)
        Text(UseByLabel.text(useBy: item.useBy, addedAt: item.addedAt, location: item.location))
            .font(.dm(.caption).weight(.semibold))
            .foregroundStyle(foreground(status))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background(status), in: .rect(cornerRadius: 8))
    }

    private func foreground(_ status: UseByStatus) -> Color {
        switch status {
        case .pastDate, .urgent: .dangertext
        case .soon: .warntext
        case .fine: .accenttext
        }
    }

    private func background(_ status: UseByStatus) -> Color {
        switch status {
        case .pastDate, .urgent: .dangertint
        case .soon: .warntint
        case .fine: .accenttint
        }
    }
}

#Preview("Pantry · light") {
    NavigationStack { PantryView() }
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Pantry · dark") {
    NavigationStack { PantryView() }
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Pantry · largest text") {
    NavigationStack { PantryView() }
        .environment(HouseholdStore.preview())
        .dynamicTypeSize(.accessibility5)
}

#Preview("Pantry empty · dark") {
    NavigationStack { PantryView() }
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.dark)
}
