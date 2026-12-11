import SwiftUI

/// A move waiting for "Move anyway" because something fresh goes off first (LARD-80).
struct PendingMove {
    var moves: [PlanMove]
    var warnings: [UseByWarning]
}

/// One day on the Week tab (LARD-80, LARD-90): breakfast, lunch and dinner, then the day's exercise.
/// Today is highlighted.
struct PlanDayCard: View {
    let day: Date
    let isToday: Bool
    /// One per `MealSlot.allCases`, in order.
    let entries: [PlanEntry?]
    let pantry: [PantryItem]
    /// Recipes Claude is still writing after a swap (LARD-88).
    var writing: Set<Recipe.ID> = []
    /// What's been logged for each meal that day (Tommy, 11/12).
    var logged: [MealSlot: LoggedMeal] = [:]
    /// The day's training session, if there's a plan.
    var exercise: (day: PlannedDay, state: DayState)?
    var openExercise: (PlannedDay) -> Void = { _ in }
    var open: (PlanEntry) -> Void
    /// Opens the swap sheet: for an empty meal, to plan one; for a planned one, to swap it.
    var add: (MealSlot) -> Void
    var move: (PlanEntry) -> Void
    /// A meal dropped on a slot. Returns whether it moved.
    var drop: (PlanEntry.ID, MealSlot) -> Bool
    var eatOut: (PlanEntry) -> Void
    var remove: (PlanEntry) -> Void
    /// "Move to" a day in one tap (Tommy, 11/12): the week's days and what's on each.
    var week: [Date] = []
    var plannedTitle: (Date, MealSlot) -> String? = { _, _ in nil }
    var moveToDay: (PlanEntry, Date) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                Text(day.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                Spacer(minLength: 0)
                if isToday {
                    Text("Today")
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accenttint, in: .capsule)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 4)

            ForEach(Array(zip(MealSlot.allCases, entries)), id: \.0) { slot, entry in
                PlanMealRow(day: day, slot: slot, entry: entry, logged: logged[slot], pantry: pantry, writing: writing,
                            open: open, add: add, move: move, drop: drop, eatOut: eatOut, remove: remove,
                            week: week, plannedTitle: plannedTitle, moveToDay: moveToDay)
            }
            if let exercise {
                Divider().overlay(Color.linesoft).padding(.vertical, 2)
                ExerciseRow(day: exercise.day, state: exercise.state) { openExercise(exercise.day) }
                DayExtras(date: day, main: exercise.day)
            }
        }
        .padding(14)
        .styleCCard(padding: 0)
        .overlay {
            RoundedRectangle(cornerRadius: StyleC.radius)
                .strokeBorder(isToday ? Color.accent : Color.linesoft, lineWidth: isToday ? 2 : 1)
        }
    }
}

extension EnvironmentValues {
    /// The Plan tab's namespace, so a moved meal slides between day cards (LARD-81).
    @Entry var planRows: Namespace.ID?
}

private struct SlidesBetweenRows: ViewModifier {
    let id: PlanEntry.ID
    @Environment(\.planRows) private var namespace

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct PlanMealRow: View {
    let day: Date
    let slot: MealSlot
    let entry: PlanEntry?
    /// Food logged for this meal, with or without a plan.
    let logged: LoggedMeal?
    let pantry: [PantryItem]
    let writing: Set<Recipe.ID>
    var open: (PlanEntry) -> Void
    var add: (MealSlot) -> Void
    var move: (PlanEntry) -> Void
    var drop: (PlanEntry.ID, MealSlot) -> Bool
    var eatOut: (PlanEntry) -> Void
    var remove: (PlanEntry) -> Void
    var week: [Date] = []
    var plannedTitle: (Date, MealSlot) -> String? = { _, _ in nil }
    var moveToDay: (PlanEntry, Date) -> Void = { _, _ in }

    @State private var isTargeted = false

    var body: some View {
        content
            .frame(minHeight: 48)
            .padding(.horizontal, 6)
            .background {
                RoundedRectangle(cornerRadius: StyleC.radius)
                    .fill(isTargeted ? Color.accenttint : Color.clear)
            }
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)), id != entry?.id else { return false }
                return drop(id, slot)
            } isTargeted: { isTargeted = $0 }
    }

    @ViewBuilder
    private var content: some View {
        if let entry {
            HStack(spacing: 4) {
                Button { open(entry) } label: {
                    filled(entry)
                        .modifier(SlidesBetweenRows(id: entry.id))
                }
                .buttonStyle(.pressable)
                if !isEaten(entry) {
                    // One tap for Move to a day, Swap and the rest (Tommy, 11/12; Swap was LARD-88).
                    Menu {
                        actions(entry)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Move or swap \(day.formatted(.dateTime.weekday(.wide))) \(slot.singular)")
                }
            }
                .draggable(entry.id.uuidString) {
                    Text(entry.title)
                        .font(.dm(.subheadline).weight(.semibold))
                        .padding(10)
                        .styleCCard(padding: 0)
                }
                .contextMenu { actions(entry) }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(label(entry))
                .accessibilityHint(entry.recipe != nil ? "Opens the recipe" : "")
                .accessibilityAction { open(entry) }
                .accessibilityAction(named: "Swap") { add(slot) }
                .accessibilityAction(named: "Move to…") { move(entry) }
                .accessibilityAction(named: "Remove") { remove(entry) }
        } else if let logged {
            // Logged with nothing planned: shown as eaten, like Today (LARD-104).
            HStack(spacing: 12) {
                slotIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.label.uppercased())
                        .font(.dm(.caption2).weight(.semibold))
                        .foregroundStyle(.muted)
                    Text(logged.title)
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(.ink)
                    Text(logged.detail)
                        .font(.dm(.caption))
                        .foregroundStyle(.accenttext)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.accenttext)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))) \(slot.singular): \(logged.title). \(logged.detail)")
        } else {
            Button { add(slot) } label: {
                HStack(spacing: 12) {
                    slotIcon
                    Text(slot.label)
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                    Spacer(minLength: 8)
                    Label("Add", systemImage: "plus")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))) \(slot.singular): nothing planned")
            .accessibilityHint("Adds a meal")
        }
    }

    private var slotIcon: some View {
        Image(systemName: slot.symbol)
            .font(.dm(.subheadline))
            .foregroundStyle(entry?.recipe != nil || logged != nil ? Color.accenttext : Color.muted)
            .frame(width: 36, height: 36)
            .background(entry?.recipe != nil || logged != nil ? Color.accenttint : Color.bg, in: .rect(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func filled(_ entry: PlanEntry) -> some View {
        AdaptiveStack(spacing: 12) {
            slotIcon
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.label.uppercased())
                    .font(.dm(.caption2).weight(.semibold))
                    .foregroundStyle(.muted)
                Text(entry.title)
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(entry.recipe != nil ? Color.ink : Color.muted)
                if let note = note(entry) {
                    Text(note.text)
                        .font(.dm(.caption))
                        .foregroundStyle(note.colour)
                }
                if let defrost = defrost(entry) {
                    Label(defrost, systemImage: "snowflake")
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isEaten(entry) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.accenttext)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(.rect)
    }

    private func note(_ entry: PlanEntry) -> (text: String, colour: Color)? {
        guard let recipe = entry.recipe else { return nil }
        if recipe.isOutline {
            let state = writing.contains(recipe.id) ? "Writing the recipe…" : "Open to finish the recipe"
            return ([recipe.timeAndKcal, state].compactMap { $0 }.joined(separator: " · "), .muted)
        }
        if entry.cookedAt != nil { return (["Logged", recipe.kcalText].compactMap { $0 }.joined(separator: " · "), .accenttext) }
        if let logged { return (logged.detail, .accenttext) }
        let need = RecipeMatching.needLine(recipe.ingredients, in: pantry)
        let time = recipe.timeAndKcal
        let text = [time, need].compactMap { $0 }.joined(separator: " · ")
        return (text, need == "Nothing to buy" ? .muted : .dangertext)
    }

    /// Marked cooked from the plan, or logged with Log food (Tommy, 11/12).
    private func isEaten(_ entry: PlanEntry) -> Bool { entry.cookedAt != nil || logged != nil }

    /// Move to another day (same meal, swapping with what's there), Swap, and the rest.
    @ViewBuilder
    private func actions(_ entry: PlanEntry) -> some View {
        let others = week.filter { !Calendar.current.isDate($0, inSameDayAs: day) }
        if !others.isEmpty {
            Section("Move \(slot.singular) to") {
                ForEach(others, id: \.self) { other in
                    Button { moveToDay(entry, other) } label: {
                        Text(Calendar.current.isDateInToday(other) ? "Today" : other.formatted(.dateTime.weekday(.wide)))
                        Text(plannedTitle(other, slot).map { "Swaps with \($0)" } ?? "Empty")
                    }
                }
            }
        }
        Button("Swap for something else", systemImage: "arrow.triangle.2.circlepath") { add(slot) }
        Button("Move to another meal…", systemImage: "arrow.up.arrow.down") { move(entry) }
        if entry.recipe != nil {
            Button("Eating out instead", systemImage: "fork.knife") { eatOut(entry) }
        }
        Button("Remove", systemImage: "trash", role: .destructive) { remove(entry) }
    }

    private func defrost(_ entry: PlanEntry) -> String? {
        guard let recipe = entry.recipe, !isEaten(entry) else { return nil }
        return RecipeMatching.defrostLine(recipe.ingredients, in: pantry, cookingOn: day)
    }

    private func label(_ entry: PlanEntry) -> String {
        var parts = ["\(day.formatted(.dateTime.weekday(.wide))) \(slot.singular): \(entry.title)"]
        if let note = note(entry) { parts.append(note.text) }
        if let defrost = defrost(entry) { parts.append(defrost) }
        return parts.joined(separator: ". ")
    }
}

/// "Not cooked?": the oldest meal from the last few days that wasn't marked cooked (LARD-80).
struct NotCookedBanner: View {
    let entry: PlanEntry
    let more: Int
    let canMoveToToday: Bool
    var moveToToday: () -> Void
    var pickDay: () -> Void
    var skip: () -> Void
    var cooked: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Not cooked?")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.ink)
                Text("\(entry.day.formatted(.dateTime.weekday(.wide)))'s \(entry.slot.singular), \(entry.title), isn't logged.\(more > 0 ? " \(more) more after this." : "")")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        if canMoveToToday { button("Move to today", primary: true, action: moveToToday) }
                        button("Pick a day", action: pickDay)
                    }
                    GridRow {
                        button("Log it", action: cooked)
                        button("Skip it", action: skip)
                    }
                }
                VStack(spacing: 8) { buttons }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warntint, in: .rect(cornerRadius: StyleC.radius))
    }

    @ViewBuilder
    private var buttons: some View {
        if canMoveToToday {
            button("Move to today", primary: true, action: moveToToday)
        }
        button("Pick a day", action: pickDay)
        button("Log it", action: cooked)
        button("Skip it", action: skip)
    }

    private func button(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.dm(.subheadline).weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(primary ? Color.onaccent : Color.ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? Color.accent : Color.surface, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

/// "Move to…": pick a day and a meal. Swaps with what's there, and warns about use-by dates (LARD-80).
struct MoveMealSheet: View {
    let entry: PlanEntry
    let days: [Date]
    let plan: [PlanEntry]
    let pantry: [PantryItem]
    var onMove: ([PlanMove]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var slot: MealSlot

    init(entry: PlanEntry, days: [Date], plan: [PlanEntry], pantry: [PantryItem], onMove: @escaping ([PlanMove]) -> Void) {
        self.entry = entry
        self.days = days
        self.plan = plan
        self.pantry = pantry
        self.onMove = onMove
        let start = days.first { Calendar.current.isDate($0, inSameDayAs: entry.day) } ?? days.first ?? entry.day
        _day = State(initialValue: start)
        _slot = State(initialValue: entry.slot)
    }

    private var moves: [PlanMove]? { PlanMoves.moveTo(entry, day: day, slot: slot, entries: plan) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Meal") {
                    Picker("Meal", selection: $slot) {
                        ForEach(MealSlot.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Day") {
                    ForEach(days, id: \.self) { option in
                        Button { day = option } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.formatted(.dateTime.weekday(.wide).day()))
                                        .foregroundStyle(.ink)
                                    Text(PlanMoves.entry(plan, day: option, slot: slot)?.title ?? "Empty")
                                        .font(.dm(.caption))
                                        .foregroundStyle(.muted)
                                }
                                Spacer()
                                if Calendar.current.isDate(option, inSameDayAs: day) {
                                    Image(systemName: "checkmark").foregroundStyle(.accenttext)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityAddTraits(Calendar.current.isDate(option, inSameDayAs: day) ? .isSelected : [])
                    }
                }
                Section {
                    summary
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Move \(entry.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) {
                    Button("Move") { if let moves { onMove(moves) } }
                        .disabled(moves?.isEmpty ?? true)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var summary: some View {
        let other = PlanMoves.entry(plan, day: day, slot: slot)
        if let moves {
            if moves.isEmpty {
                Text("It's already planned here.").foregroundStyle(.muted)
            } else {
                if let other, other.id != entry.id {
                    Text(moves.count > 1 && moves[1].day == Calendar.current.startOfDay(for: entry.day) && moves[1].slot == entry.slot
                         ? "Swaps with \(other.title)."
                         : "\(other.title) moves to \(moves[1].day.formatted(.dateTime.weekday(.wide))).")
                        .foregroundStyle(.ink)
                }
                ForEach(UseByWarning.summary(PlanMoves.useByWarnings(moves, entries: plan, pantry: pantry)), id: \.self) { line in
                    Label("Goes off first: \(line)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.warntext)
                }
                Text("The shopping list updates to match.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
        } else {
            Text("The rest of the week's \(slot.title.lowercased()) are full, so there's nowhere for \(other?.title ?? "that meal") to go. Pick an empty day.")
                .foregroundStyle(.warntext)
        }
    }
}
