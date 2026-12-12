import SwiftUI

/// The Spice rack filter in Larder (LARD-140): staples by status, Have, Low or Out, never a quantity.
/// Out puts it on the shopping list under Staples. The first time it opens with nothing in it, it asks
/// "Which of these do you keep?".
struct SpiceRackView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("spiceRack.asked") private var asked = false
    @State private var picking = false
    @State private var scanning = false
    @State private var newName = ""
    @State private var actionError: String?
    @FocusState private var adding: Bool

    var body: some View {
        List {
            // Empty: said in the list, not over it, so "Add a staple" can still be tapped (Tommy, 12/12).
            if store.staples.isEmpty, asked {
                Section {
                    VStack(spacing: 6) {
                        Image(systemName: "takeoutbag.and.cup.and.straw")
                            .font(.dm(.title2))
                            .foregroundStyle(.muted)
                            .accessibilityHidden(true)
                        Text("Nothing in the spice rack")
                            .font(.dm(.headline))
                            .foregroundStyle(.ink)
                        Text("Add salt, oils, herbs and spices to keep track of them: type one below, scan the rack, or pick from the usual staples.")
                            .font(.dm(.subheadline))
                            .foregroundStyle(.muted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(store.staples) { item in
                    StapleRow(item: item) { status in set(item.name, status) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                save { try store.delete(item.id) }
                            }
                            .tint(.danger)
                        }
                }
                addRow
            } header: {
                Text("SPICE RACK")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
            } footer: {
                Text("Tracked as Have, Low or Out, never by amount. Anything Out goes on the shopping list under Staples.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .listRowBackground(Color.surface)
            Section {
                Button("Scan the spice rack…", systemImage: "camera.viewfinder") { scanning = true }
                    .frame(minHeight: 44)
                Button("Pick from the usual staples…", systemImage: "checklist") { picking = true }
                    .frame(minHeight: 44)
            } footer: {
                Text("A photo of each shelf, or a slow video with the labels facing you.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .font(.dm(.body))
            .foregroundStyle(.accenttext)
            .listRowBackground(Color.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .clearOfTabBars()
        .onAppear { if !asked, store.staples.isEmpty { picking = true } }
        .fullScreenCover(isPresented: $scanning, onDismiss: { asked = true }) {
            ScanView { names in
                try withLarderAnimation { try store.addStaples(names) }
                Feedback.play(.tick)
            }
        }
        .sheet(isPresented: $picking, onDismiss: { asked = true }) {
            StaplePicker(have: Set(store.staples.map { RecipeMatching.normalised($0.name) })) { names in
                save { try store.addStaples(names) }
            }
        }
        .alert("Couldn't save", isPresented: .constant(actionError != nil)) {
            Button("OK") { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }

    private var addRow: some View {
        HStack {
            TextField("Add a staple", text: $newName)
                .font(.dm(.body))
                .focused($adding)
                .submitLabel(.done)
                .onSubmit(addNew)
            if !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: addNew)
                    .font(.dm(.body).weight(.semibold))
                    .foregroundStyle(.accenttext)
            }
        }
        .frame(minHeight: 44)
    }

    private func addNew() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        set(name, .have)
        newName = ""
    }

    private func set(_ name: String, _ status: StapleStatus) {
        save { try store.setStaple(name, status) }
    }

    private func save(_ change: () throws -> Void) {
        do {
            try withLarderAnimation { try change() }
            Feedback.play(.tick)
        } catch {
            actionError = error.localizedDescription
            Feedback.play(.error)
        }
    }
}

/// One staple with its Have / Low / Out control.
struct StapleRow: View {
    let item: PantryItem
    var set: (StapleStatus) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                name
                Spacer(minLength: 8)
                StapleStatusControl(status: item.staple ?? .have, name: item.name, set: set)
            }
            VStack(alignment: .leading, spacing: 8) {
                name
                StapleStatusControl(status: item.staple ?? .have, name: item.name, set: set)
            }
        }
        .padding(.vertical, 4)
    }

    private var name: some View {
        Text(item.name)
            .font(.dm(.body))
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Three small buttons: Have, Low, Out. The chosen one is filled.
struct StapleStatusControl: View {
    let status: StapleStatus
    let name: String
    var set: (StapleStatus) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(StapleStatus.allCases) { option in
                let selected = option == status
                Button { if !selected { set(option) } } label: {
                    Text(option.title)
                        .font(.dm(.caption).weight(.bold))
                        .foregroundStyle(selected ? foreground(option) : Color.ink)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 48, minHeight: 32)
                        .background(selected ? background(option) : Color.surface)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("\(name): \(option.title)")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .mask(RoundedRectangle(cornerRadius: 6).padding(.vertical, 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.linestrong, lineWidth: StyleC.border).padding(.vertical, 6))
        .fixedSize()
    }

    private func foreground(_ option: StapleStatus) -> Color {
        switch option {
        case .have: .onband
        case .low: .warntext
        case .out: .dangertext
        }
    }

    private func background(_ option: StapleStatus) -> Color {
        switch option {
        case .have: .band
        case .low: .warntint
        case .out: .dangertint
        }
    }
}

/// "Which of these do you keep?": tick the staples to put in the rack as Have.
struct StaplePicker: View {
    let have: Set<String>
    var add: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []

    private var options: [String] {
        SpiceRack.common.filter { !have.contains(RecipeMatching.normalised($0)) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options, id: \.self) { name in
                        Button {
                            if picked.contains(name) { picked.remove(name) } else { picked.insert(name) }
                        } label: {
                            HStack {
                                Text(name).font(.dm(.body)).foregroundStyle(.ink)
                                Spacer()
                                Image(systemName: picked.contains(name) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(name) ? Color.accenttext : Color.muted)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityAddTraits(picked.contains(name) ? .isSelected : [])
                    }
                } header: {
                    Text("Which of these do you keep? Tick what's in the cupboard now; you can add others later.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                        .textCase(nil)
                }
                .listRowBackground(Color.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Your staples")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) {
                    Button(picked.isEmpty ? "Done" : "Add \(picked.count)") {
                        add(options.filter { picked.contains($0) })
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

#Preview("Spice rack, light") {
    let store = HouseholdStore.preview(PantryItem.samples + PantryItem.stapleSamples)
    return NavigationStack { SpiceRackView() }
        .environment(store)
        .background(Color.bg)
        .preferredColorScheme(.light)
}

#Preview("Spice rack, dark") {
    let store = HouseholdStore.preview(PantryItem.samples + PantryItem.stapleSamples)
    return NavigationStack { SpiceRackView() }
        .environment(store)
        .background(Color.bg)
        .preferredColorScheme(.dark)
}

#Preview("Picker") {
    StaplePicker(have: []) { _ in }
}
