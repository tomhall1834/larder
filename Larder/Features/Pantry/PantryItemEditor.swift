import SwiftUI

/// Add or edit one pantry item. Used for manual add, swipe-to-edit,
/// and for fixing an item on the scan confirm screen.
struct PantryItemEditor: View {
    enum Mode {
        case add, edit, reviewScan
    }

    let mode: Mode
    var onSave: (PantryItem) -> Void
    var onDelete: (() -> Void)?

    @State private var draft: PantryItem
    @State private var hasUseBy: Bool
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    init(item: PantryItem, mode: Mode, onSave: @escaping (PantryItem) -> Void, onDelete: (() -> Void)? = nil) {
        self.mode = mode
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: item)
        _hasUseBy = State(initialValue: item.useBy != nil)
    }

    private var title: String {
        switch mode {
        case .add: "Add item"
        case .edit: "Edit item"
        case .reviewScan: "Check item"
        }
    }

    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Chicken thighs", text: $draft.name)
                        .focused($nameFocused)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .frame(minHeight: 44)

                    Picker("Where", selection: $draft.location) {
                        ForEach(StorageLocation.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                }
                .listRowBackground(Color.surface)

                Section("Amount") {
                    HStack {
                        TextField("Quantity", value: $draft.quantity, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .frame(minHeight: 44)
                        Stepper("Quantity", value: $draft.quantity, in: 0...10_000, step: stepSize)
                            .labelsHidden()
                    }
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(PantryUnit.allCases) { Text($0.title).tag($0) }
                    }
                    .frame(minHeight: 44)
                }
                .listRowBackground(Color.surface)

                Section {
                    Toggle("Use-by date", isOn: $hasUseBy.animation())
                        .frame(minHeight: 44)
                    if hasUseBy {
                        DatePicker("Use by", selection: useByBinding, displayedComponents: .date)
                            .frame(minHeight: 44)
                    }
                } footer: {
                    if mode == .reviewScan, draft.useBy != nil {
                        Text("Date suggested from typical shelf life. Check the packet.")
                            .foregroundStyle(.muted)
                    }
                }
                .listRowBackground(Color.surface)

                if let onDelete {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label(mode == .reviewScan ? "Remove from scan" : "Remove from larder", systemImage: "trash")
                                .font(.dm(.body).weight(.semibold))
                                .foregroundStyle(.dangertext)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .listRowBackground(Color.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .add ? "Add" : "Done") {
                        var item = draft
                        item.name = trimmedName
                        if !hasUseBy { item.useBy = nil }
                        onSave(item)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty || draft.quantity <= 0)
                }
            }
            .onAppear { if mode == .add { nameFocused = true } }
            .onChange(of: hasUseBy) { _, isOn in
                if isOn, draft.useBy == nil { draft.useBy = useByBinding.wrappedValue }
            }
        }
        .tint(.accent)
    }

    private var stepSize: Double {
        switch draft.unit {
        case .g, .ml: 50
        case .kg, .l: 0.5
        default: 1
        }
    }

    private var useByBinding: Binding<Date> {
        Binding(
            get: { draft.useBy ?? Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now },
            set: { draft.useBy = $0 }
        )
    }
}

#Preview("Add · light") {
    PantryItemEditor(item: PantryItem(name: "", location: .fridge), mode: .add) { _ in }
        .preferredColorScheme(.light)
}

#Preview("Edit · dark") {
    PantryItemEditor(item: PantryItem.samples[0], mode: .edit, onSave: { _ in }, onDelete: {})
        .preferredColorScheme(.dark)
}
