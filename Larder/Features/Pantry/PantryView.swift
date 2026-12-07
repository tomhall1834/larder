import SwiftUI

/// Pantry: everything in the fridge, freezer and cupboard, grouped by location,
/// use-by soonest first. Every row has a "−1" button (long-press for an amount); tap a row to
/// edit or remove it; Select removes several at once. Every change can be undone for 10 s (LARD-71).
/// Unfolded (regular width) it shows two columns of groups side by side.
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
    @AppStorage("pantry.useHintSeen") private var hintSeen = false
    @AppStorage(PlanFromStock.key) private var planFromStock = false
    @Environment(\.openTab) private var openTab

    private var filter: StorageLocation? { StorageLocation(rawValue: filterRaw) }
    /// "Use soon" (LARD-90): only things to use in the next 3 days, wherever they are.
    private var soonOnly: Bool { filterRaw == "soon" }
    private var soonItems: [PantryItem] { PantrySorting.useSoon(store.pantry) }
    private var groups: [PantryGroup] {
        PantrySorting.groups(soonOnly ? soonItems : store.pantry, location: filter, search: search)
    }

    var body: some View {
        content
            .background(Color.bg)
            .navigationTitle("Larder")
            .searchable(text: $search, prompt: "Search \(store.pantry.count) items")
            .toolbar {
                addMenu
                selectButton
            }
            .environment(\.editMode, .constant(selecting ? .active : .inactive))
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    filterChips
                    if !hintSeen, !store.pantry.isEmpty, !selecting { useHint }
                }
                .background(Color.bg)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let undo { undoBar(undo) }
                    if selecting {
                        removeSelectedBar
                    } else if !store.pantry.isEmpty {
                        cookButton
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
            .fullScreenCover(isPresented: sheetBinding("scan")) {
                ScanView(location: filter ?? .fridge)
            }
            .sheet(isPresented: sheetBinding("barcode")) {
                BarcodeView(location: filter ?? .cupboard)
            }
            .alert("Couldn't save", isPresented: .constant(actionError != nil)) {
                Button("OK") { actionError = nil }
            } message: {
                Text(actionError ?? "")
            }
    }

    /// The design's main action: ideas from what's here, oldest things first. Beside it (LARD-95),
    /// "Plan meals" opens Plan my week set to cook from what's in.
    private var cookButton: some View {
        HStack(spacing: 10) {
            NavigationLink {
                IdeasView()
            } label: {
                Text("What can I cook?")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.onaccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.accent, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
            }
            Button {
                planFromStock = true
                openTab("week")
            } label: {
                Label("Plan meals", systemImage: "calendar")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .background(Color.accenttint, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
            }
            .accessibilityHint("Plans this week's meals from what's in, counting how much you've got")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    @ViewBuilder
    private var content: some View {
        if let error = store.loadError {
            ContentUnavailableView("Larder unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if store.pantry.isEmpty {
            emptyState
        } else if groups.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if sizeClass == .regular, groups.count > 1 {
            let (left, right) = PantrySorting.columns(groups)
            HStack(alignment: .top, spacing: 0) {
                list(left)
                list(right)
            }
        } else {
            list(groups)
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.muted)
                }
                .listRowBackground(Color.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("All", count: nil, selected: filterRaw.isEmpty) { filterRaw = "" }
                if !soonItems.isEmpty || soonOnly {
                    chip("Use soon", count: soonItems.count, selected: soonOnly, urgent: true) { filterRaw = "soon" }
                }
                ForEach(StorageLocation.allCases) { location in
                    chip(location.title, count: store.pantry.filter { $0.location == location }.count,
                         selected: filter == location) { filterRaw = location.rawValue }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .background(Color.bg)
    }

    private func chip(_ title: String, count: Int?, selected: Bool, urgent: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(count.map { "\(title) \($0)" } ?? title)
                .font(.subheadline.weight(selected || urgent ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : urgent ? Color.warntext : Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Color.hero : Color.surface, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var selectButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !store.pantry.isEmpty {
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
                .font(.body.weight(.semibold))
                .foregroundStyle(selection.isEmpty ? Color.muted : Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(selection.isEmpty ? Color.surface : Color.danger, in: .rect(cornerRadius: 14))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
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
                .font(.subheadline)
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation { hintSeen = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss tip")
        }
        .padding(.leading, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: 14))
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func undoBar(_ undo: PantryUndo) -> some View {
        HStack(spacing: 10) {
            Text(undo.message)
                .font(.subheadline)
                .foregroundStyle(Color.onaccent)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo") { performUndo(undo) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.hero, in: .rect(cornerRadius: 14))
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

    private func change(_ message: String, before: [PantryItem], _ action: () throws -> Void) {
        do {
            try action()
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

    private var addMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Scan fridge or cupboard", systemImage: "camera.viewfinder") { sheetRaw = "scan" }
                Button("Scan a barcode", systemImage: "barcode.viewfinder") { sheetRaw = "barcode" }
                Button("Add by hand", systemImage: "square.and.pencil") { sheetRaw = "add" }
            } label: {
                Label("Add to larder", systemImage: "plus")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing in the larder yet", systemImage: "refrigerator")
        } description: {
            Text("Scan your fridge, freezer or cupboard, or add things by hand.")
        } actions: {
            Button("Scan fridge") { sheetRaw = "scan" }
                .buttonStyle(.borderedProminent)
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
                    .buttonStyle(.plain)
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
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.ink)
                Text(item.quantityText)
                    .font(.caption)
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
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.accenttext)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 36)
                .background(Color.accenttint, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        } primaryAction: {
            onUse(step)
        }
        .buttonStyle(.plain)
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
            .font(.caption.weight(.semibold))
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
