import SwiftData
import SwiftUI

/// Add or edit a usual. A combo is two or more usuals logged together, e.g. porridge and a flat white.
struct UsualEditorView: View {
    let usual: Usual?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var usuals: [Usual]
    @State private var draft: UsualDraft
    @State private var saveError: String?
    @State private var confirmingDelete = false

    init(usual: Usual?) {
        self.usual = usual
        _draft = State(initialValue: usual.map(UsualDraft.init) ?? UsualDraft())
    }

    /// What a combo can be made of: any meal or snack except this one.
    private var choices: [Usual] {
        UsualBook.byUse(usuals.filter { $0.kind != .combo && $0.persistentModelID != usual?.persistentModelID })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                        .accessibilityLabel("Name")
                    Picker("Type", selection: $draft.kind) {
                        ForEach([UsualKind.meal, .snack, .combo]) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.surface)
                    if draft.kind != .combo {
                        // Where it sits on Log food's list (Tommy, 14/12).
                        Picker("Group", selection: $draft.group) {
                            Text("Automatic (\(UsualGroup.guess(name: draft.name, amount: usual?.amount, kind: draft.kind).title))")
                                .tag(UsualGroup?.none)
                            ForEach(UsualGroup.allCases) { Text($0.title).tag(UsualGroup?.some($0)) }
                        }
                    }
                }
                .listRowBackground(Color.surface)

                if draft.kind == .combo {
                    comboSection
                } else {
                    Section {
                        numberRow("Calories", unit: "kcal", value: $draft.kcal)
                        numberRow("Protein", unit: "g", value: $draft.proteinG)
                        numberRow("Carbs", unit: "g", value: $draft.carbsG)
                        numberRow("Fat", unit: "g", value: $draft.fatG)
                        TextField("Note, e.g. 1 pot or semi-skimmed", text: $draft.detail)
                    } footer: {
                        if let confidence = draft.confidence {
                            Text("From a photo estimate (\(confidence) confidence). Change anything that looks wrong. Macros are optional.")
                        } else {
                            Text("Macros are optional.")
                        }
                    }
                    .listRowBackground(Color.surface)
                }

                if let usual {
                    Section {
                        Button("Delete usual", role: .destructive) { confirmingDelete = true }
                    }
                    .listRowBackground(Color.surface)
                    .confirmationDialog("Delete \(usual.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { delete(usual) }
                    } message: {
                        Text("Anything you've already logged stays in your log.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle(usual == nil ? "New usual" : "Edit usual")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) {
                    Button("Save", action: save).disabled(draft.problem != nil)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let problem = draft.problem, !draft.trimmedName.isEmpty {
                    Text(problem)
                        .font(.dm(.footnote))
                        .foregroundStyle(.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.bg)
                }
            }
        }
        .tint(.accent)
        .alert("Couldn't save that", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    @ViewBuilder
    private var comboSection: some View {
        Section {
            if choices.isEmpty {
                Text("Save a few meals or snacks first, then put them together here.")
                    .foregroundStyle(.muted)
            }
            ForEach(choices) { choice in
                let picked = draft.parts.contains { UsualBook.key($0.name) == UsualBook.key(choice.name) }
                Button { toggle(choice) } label: {
                    HStack {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(picked ? Color.accent : Color.linestrong)
                        Text(choice.name).foregroundStyle(.ink)
                        Spacer()
                        Text("\(choice.kcal) kcal").foregroundStyle(.muted).monospacedDigit()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
            }
        } header: {
            Text("Logged together")
        } footer: {
            Text(draft.parts.isEmpty ? "Pick two or more." : "\(draft.comboDetail) · \(draft.nutrition.roundedKcal.formatted()) kcal")
        }
        .listRowBackground(Color.surface)
    }

    private func numberRow(_ title: String, unit: String, value: Binding<Double?>) -> some View {
        HStack {
            Text(title).layoutPriority(1)
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("\(title) in \(unit)")
            Text(unit).foregroundStyle(.muted)
        }
    }

    private func numberRow(_ title: String, unit: String, value: Binding<Int?>) -> some View {
        HStack {
            Text(title).layoutPriority(1)
            TextField("0", value: value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("\(title) in \(unit)")
            Text(unit).foregroundStyle(.muted)
        }
    }

    private func toggle(_ choice: Usual) {
        let key = UsualBook.key(choice.name)
        if let index = draft.parts.firstIndex(where: { UsualBook.key($0.name) == key }) {
            draft.parts.remove(at: index)
        } else {
            draft.parts.append(choice.asPart)
        }
    }

    private func save() {
        guard draft.problem == nil else { return }
        if let usual {
            draft.apply(to: usual)
        } else {
            context.insert(draft.makeUsual())
        }
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            saveError = "It wasn't saved. Please try again."
        }
    }

    private func delete(_ usual: Usual) {
        context.delete(usual)
        try? context.save()
        dismiss()
    }
}

#Preview("New usual · light") {
    UsualEditorView(usual: nil)
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Edit usual · dark") {
    let container = PrivateStore.preview()
    let usual = try? container.mainContext.fetch(FetchDescriptor<Usual>()).first { $0.kind == .combo }
    return UsualEditorView(usual: usual)
        .modelContainer(container)
        .preferredColorScheme(.dark)
}
