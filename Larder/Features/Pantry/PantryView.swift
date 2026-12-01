import SwiftUI

/// Pantry: everything in the fridge, freezer and cupboard, grouped by location,
/// use-by soonest first. Swipe a row to edit or delete it.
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

    private var filter: StorageLocation? { StorageLocation(rawValue: filterRaw) }
    private var groups: [PantryGroup] { PantrySorting.groups(store.pantry, location: filter, search: search) }

    var body: some View {
        content
            .background(Color.bg)
            .navigationTitle("Pantry")
            .searchable(text: $search, prompt: "Search \(store.pantry.count) items")
            .toolbar { addMenu }
            .safeAreaInset(edge: .top, spacing: 0) { filterChips }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !store.pantry.isEmpty { cookButton }
            }
            .sheet(item: $editing) { item in
                PantryItemEditor(item: item, mode: .edit, onSave: { edited in save { try store.update(edited) } },
                                 onDelete: { save { try store.delete(item.id) } })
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

    /// The design's main action: ideas from what's here, oldest things first.
    private var cookButton: some View {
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
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    @ViewBuilder
    private var content: some View {
        if let error = store.loadError {
            ContentUnavailableView("Pantry unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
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
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { item in
                        PantryRow(item: item)
                            .contentShape(.rect)
                            .onTapGesture { editing = item }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    save { try store.delete(item.id) }
                                }
                                .tint(.danger)
                                Button("Edit", systemImage: "pencil") { editing = item }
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
                chip("All", count: nil, selected: filter == nil) { filterRaw = "" }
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

    private func chip(_ title: String, count: Int?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(count.map { "\(title) \($0)" } ?? title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Color.hero : Color.surface, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var addMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Scan fridge or cupboard", systemImage: "camera.viewfinder") { sheetRaw = "scan" }
                Button("Scan a barcode", systemImage: "barcode.viewfinder") { sheetRaw = "barcode" }
                Button("Add by hand", systemImage: "square.and.pencil") { sheetRaw = "add" }
            } label: {
                Label("Add to pantry", systemImage: "plus")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing in the pantry yet", systemImage: "refrigerator")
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

struct PantryRow: View {
    let item: PantryItem

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.ink)
                Text(item.quantityText)
                    .font(.caption)
                    .foregroundStyle(.muted)
            }
            Spacer(minLength: 8)
            UseByBadge(item: item)
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }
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

#Preview("Pantry empty · dark") {
    NavigationStack { PantryView() }
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.dark)
}
