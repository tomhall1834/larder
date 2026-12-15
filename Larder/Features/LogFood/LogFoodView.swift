import PhotosUI
import SwiftData
import SwiftUI
import VisionKit

/// Log food, as in the design: pick how (photo, barcode, plan, search), check the
/// estimate and portion, edit anything that's wrong, then log it.
/// Saved privately, and written to Apple Health as dietary energy and macros.
/// Unfolded, the method sits beside the result.
struct LogFoodView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(HealthModel.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var model: LogFoodModel
    @State private var method: LogMethod
    @State private var meal: Meal
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var saveError: String?
    @State private var saveAsUsual = false
    /// Something was logged while open, so Done also closes the plan sheet behind (`onLogged`).
    @State private var loggedAny = false
    /// What this takes out of the larder, if it's in there (Tommy, 08/12).
    @State private var larderChanges: [PantryChange] = []
    /// The usual tapped, while asking how many.
    @State private var askingCount: Usual?
    /// Usual groups folded away on this sheet; all open to start.
    @State private var collapsedShelves: Set<UsualGroup> = []
    @Query private var usuals: [Usual]
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, kcal, grams, search, barcode }

    /// On Done after logging, e.g. to close the plan sheet it was opened from too.
    private var onLogged: (() -> Void)?

    /// The day it's logged on: today, or a past day from Today's ‹ (Tommy, 09/12).
    private let day: Date?

    init(model: LogFoodModel = LogFoodModel(), method: LogMethod = .photo, meal: Meal? = nil,
         day: Date? = nil, onLogged: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        self.day = day.flatMap { Calendar.current.isDateInToday($0) ? nil : $0 }
        _method = State(initialValue: method)
        _meal = State(initialValue: meal ?? Meal.likely())
        self.onLogged = onLogged
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    // Search and the photo, barcode and plan options come first (Tommy, 09/12); what's
                    // logged already and the usuals follow.
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 24) {
                            VStack(alignment: .leading, spacing: 16) { methods; panel }
                            VStack(alignment: .leading, spacing: 16) {
                                basketList
                                result
                                larderSection
                                if model.draft != nil || !model.basket.isEmpty { saveToggle }
                                if showsAccuracyNote { accuracyNote }
                                LoggedMealSection(meal: meal, day: day ?? .now)
                                usualChips
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            methods
                            if model.draft == nil { panel }
                            basketList
                            result
                            larderSection
                            if model.draft != nil || !model.basket.isEmpty { saveToggle }
                            if showsAccuracyNote { accuracyNote }
                            if model.draft == nil {
                                LoggedMealSection(meal: meal, day: day ?? .now)
                                usualChips
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.bg)
            .navigationTitle(day.map { "Log \(meal.rawValue), \($0.formatted(.dateTime.weekday(.abbreviated).day().locale(Locale(identifier: "en_GB"))))" }
                             ?? "Log \(meal.rawValue)")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Meal", selection: $meal) {
                            ForEach(Meal.allCases) { Text($0.title).tag($0) }
                        }
                    } label: {
                        Label("Meal", systemImage: "fork.knife")
                    }
                    .accessibilityLabel("Change meal, now \(meal.title)")
                }
            }
            .safeAreaInset(edge: .bottom) { logBar }
        }
        .tint(.accent)
        .onChange(of: model.draft?.candidate) { _, candidate in
            // The design suggests saving photo and barcode entries; cooked recipes save themselves.
            switch candidate?.source {
            // Searched foods are remembered too, so they come up first next time (LARD-104).
            case .photo, .claude, .barcode, .search: saveAsUsual = true
            case .plan: saveAsUsual = false
            case nil: break
            }
        }
        .onChange(of: model.items, initial: true) { refreshLarder() }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    model.estimate(image)
                } else {
                    model.message = "Couldn't open that photo. Try another one."
                }
                pickedPhoto = nil
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker { image in model.estimate(image) }
                .ignoresSafeArea()
        }
        .sheet(item: $askingCount) { usual in
            UsualQuantitySheet(usual: usual, meal: meal) { count in log(usual, count: count) }
        }
        .alert("Couldn't log that", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: Usuals

    @ViewBuilder
    private var usualChips: some View {
        // Every usual, in groups (Tommy, 14/12: the list got long), each most used first.
        let shelves = UsualBook.shelves(usuals, for: meal)
        if !shelves.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("YOUR USUALS")
                        .font(.dm(.caption).weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.muted)
                    Spacer(minLength: 8)
                    NavigationLink("Edit") { UsualsView(meal: meal) }
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(minHeight: 44)
                }
                ForEach(shelves, id: \.group) { shelf in
                    DisclosureGroup(isExpanded: Binding(
                        get: { !collapsedShelves.contains(shelf.group) },
                        set: { open in
                            if open { collapsedShelves.remove(shelf.group) } else { collapsedShelves.insert(shelf.group) }
                        })) {
                        // One per line at accessibility sizes, where chips become full-width cards.
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(FlowLayout(spacing: 8))
                        layout {
                            ForEach(shelf.usuals) { usual in
                                UsualChip(usual: usual) { askingCount = usual }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("\(shelf.group.title) · \(shelf.usuals.count)")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.ink)
                            .frame(minHeight: 36)
                    }
                    .tint(.muted)
                }
            }
        }
    }

    // MARK: Larder

    /// Keeps what the person picked for an item while the amount it uses stays the same.
    private func refreshLarder() {
        let fresh = LoggedFoodLarder.changes(for: model.items.compactMap(LoggedFoodLarder.item(_:)), pantry: store.pantry)
        larderChanges = fresh.map { change in
            guard let old = larderChanges.first(where: { $0.id == change.id }), old.suggested == change.suggested else { return change }
            var kept = change
            kept.action = old.action
            return kept
        }
    }

    @ViewBuilder
    private var larderSection: some View {
        if !larderChanges.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("FROM YOUR LARDER")
                    .font(.dm(.caption).weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(.muted)
                VStack(spacing: 0) {
                    ForEach($larderChanges) { $change in
                        ChangeRow(change: $change)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 4)
                        if change.id != larderChanges.last?.id {
                            Rectangle().fill(Color.linesoft).frame(height: 1)
                        }
                    }
                }
                .styleCCard(padding: 0)
                Text("Logging takes it out of the larder. Tap an item to change what's left.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var saveToggle: some View {
        Toggle(isOn: $saveAsUsual) {
            Text(model.items.count > 1 ? "Remember these, and save them together as a usual for one tap next time"
                                       : "Save as a usual, so you can log it in one tap next time")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .styleCCard(padding: 0)
    }

    // MARK: Methods

    private var methods: some View {
        // Two by two at accessibility sizes, so each label still fits.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                 count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
            ForEach(LogMethod.allCases) { item in
                let selected = method == item
                Button {
                    method = item
                    model.message = nil
                    if item == .search { focus = .search }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol)
                            .font(.dm(.title3))
                        Text(item.title)
                            .font(.dm(.caption).weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 4)
                    .foregroundStyle(selected ? Color.accenttext : Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .styleCCard(padding: 0)
                    .overlay(RoundedRectangle(cornerRadius: StyleC.radius)
                        .strokeBorder(selected ? Color.accent : Color.line, lineWidth: selected ? 2 : 1))
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    @ViewBuilder
    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch method {
            case .photo: photoPanel
            case .barcode: barcodePanel
            case .plan: planPanel
            case .search: searchPanel
            }
            if let message = model.message, model.draft == nil {
                Text(message)
                    .font(.dm(.footnote))
                    .foregroundStyle(.warntext)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var photoPanel: some View {
        VStack(spacing: 8) {
            if model.isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Estimating from your photo…")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .styleCCard(padding: 0)
            } else {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showingCamera = true } label: {
                        Self.panelButton("Take a photo of your food", symbol: "camera")
                    }
                    .buttonStyle(.pressable)
                }
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    Self.panelButton("Choose a photo", symbol: "photo.on.rectangle")
                }
                .buttonStyle(.pressable)
            }
        }
    }

    nonisolated private static func panelButton(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.dm(.subheadline).weight(.semibold))
            .foregroundStyle(.accenttext)
            .frame(maxWidth: .infinity, minHeight: 52)
            .styleCCard(padding: 0)
            .contentShape(.rect)
    }

    private var barcodePanel: some View {
        VStack(spacing: 8) {
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                BarcodeScanner { code in
                    model.barcode = code
                    model.lookUpBarcode(code)
                }
                .frame(height: 200)
                .clipShape(.rect(cornerRadius: 14))
            }
            HStack {
                TextField("Type the barcode number", text: $model.barcode)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .barcode)
                    .frame(minHeight: 44)
                if model.isWorking {
                    ProgressView()
                } else {
                    Button("Look up") { focus = nil; model.lookUpBarcode() }
                        .fontWeight(.semibold)
                        .disabled(OpenFoodFacts.normalisedBarcode(model.barcode) == nil)
                }
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)
        }
    }

    private var planPanel: some View {
        let candidates = LogFoodModel.planCandidates(store.plan, on: day ?? .now)
        return VStack(spacing: 0) {
            if candidates.isEmpty {
                Text("Nothing planned for today with calories worked out. Try a photo or search.")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            }
            ForEach(Array(candidates.enumerated()), id: \.offset) { index, candidate in
                if index > 0 { Divider().overlay(Color.linesoft) }
                choiceRow(candidate.name, detail: candidate.detail ?? "", kcal: candidate.nutrition.roundedKcal) {
                    model.choose(candidate)
                }
            }
        }
        .padding(.horizontal, 14)
        .styleCCard(padding: 0)
    }

    private var searchPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.muted)
                TextField("Search foods, e.g. porridge", text: $model.query)
                    .focused($focus, equals: .search)
                    .submitLabel(.search)
                    .onSubmit { model.searchNow(hasOwnMatches: !UsualBook.search(model.query, in: usuals).isEmpty) }
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)
            .onChange(of: model.query) { model.search() }

            let yours = UsualBook.search(model.query, in: usuals)
            if !yours.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(yours.enumerated()), id: \.element.id) { index, usual in
                        if index > 0 { Divider().overlay(Color.linesoft) }
                        choiceRow(usual.name, detail: ["Yours", usual.amount].compactMap { $0 }.joined(separator: " · "),
                                  kcal: usual.kcal) {
                            focus = nil
                            model.choose(UsualBook.candidate(usual))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .styleCCard(padding: 0)
            }
            if !model.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(model.results.prefix(12).enumerated()), id: \.element.id) { index, food in
                        if index > 0 { Divider().overlay(Color.linesoft) }
                        choiceRow(food.name, detail: "per 100 \(food.unit)", kcal: food.kcal) {
                            focus = nil
                            model.choose(food.candidate)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .styleCCard(padding: 0)
            } else if model.query.count >= 2, yours.isEmpty {
                Text("No matches in the food list. Try fewer words, search brands, or ask Claude.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
            brandResults
            claudeResults
            Text("Generic foods from UK CoFID (McCance and Widdowson's), Open Government Licence. Brands from Open Food Facts (ODbL).")
                .font(.dm(.caption2))
                .foregroundStyle(.muted)
        }
    }

    /// Branded foods by name (LARD-104), on request so Open Food Facts isn't asked on every key.
    @ViewBuilder
    private var brandResults: some View {
        if !model.brands.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(model.brands.enumerated()), id: \.offset) { index, food in
                    if index > 0 { Divider().overlay(Color.linesoft) }
                    choiceRow(food.name, detail: food.detail ?? "", kcal: food.nutrition.roundedKcal) {
                        focus = nil
                        model.choose(food)
                    }
                }
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)
        } else if model.query.trimmingCharacters(in: .whitespaces).count >= 2 {
            Button {
                focus = nil
                model.searchBrands()
            } label: {
                Label {
                    Text("Search brands for “\(model.query.trimmingCharacters(in: .whitespaces))”")
                } icon: {
                    if model.isSearchingBrands { ProgressView() } else { Image(systemName: "tag") }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
            // A clear button, not a line of text (Tommy, 09/12).
            .buttonStyle(.styleCOutline)
            .disabled(model.isSearchingBrands)
        }
    }

    /// When the lists haven't got it (sourdough, say): ask Claude for typical values. Estimates show
    /// their confidence and the amount can be changed, like photo estimates.
    @ViewBuilder
    private var claudeResults: some View {
        if !model.aiFoods.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(model.aiFoods.enumerated()), id: \.offset) { index, food in
                    if index > 0 { Divider().overlay(Color.linesoft) }
                    let confidence = model.aiConfidence(food)
                    choiceRow(food.name, detail: [food.detail ?? "", confidence].filter { !$0.isEmpty }.joined(separator: " · "),
                              kcal: food.nutrition(quantity: food.defaultQuantity).roundedKcal) {
                        focus = nil
                        model.choose(food)
                    }
                }
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)
        } else if model.query.trimmingCharacters(in: .whitespaces).count >= 2 {
            Button {
                focus = nil
                model.askClaude()
            } label: {
                Label {
                    Text(model.isAsking ? "Asking Claude…" : "Can't find it? Ask Claude about “\(model.query.trimmingCharacters(in: .whitespaces))”")
                } icon: {
                    if model.isAsking { ProgressView() } else { Image(systemName: "sparkles") }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }
            .buttonStyle(.styleCOutline)
            .disabled(model.isAsking)
        }
    }

    // MARK: Basket

    /// What's been added so far (LARD-104), logged together.
    @ViewBuilder
    private var basketList: some View {
        if !model.basket.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("ADDED SO FAR")
                    .font(.dm(.caption).weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(.muted)
                VStack(spacing: 0) {
                    ForEach(Array(model.basket.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider().overlay(Color.linesoft) }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                                Text(item.amountText).font(.dm(.caption)).foregroundStyle(.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(item.nutrition.roundedKcal) kcal")
                                .font(.dm(.subheadline).monospacedDigit())
                                .foregroundStyle(.muted)
                            Button { model.remove(at: index) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.muted)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.pressable)
                            .accessibilityLabel("Remove \(item.name)")
                        }
                        .frame(minHeight: 52)
                    }
                }
                .padding(.horizontal, 14)
                .styleCCard(padding: 0)
            }
        }
    }

    private func choiceRow(_ title: String, detail: String, kcal: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AdaptiveStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(.ink)
                        .multilineTextAlignment(.leading)
                    if !detail.isEmpty {
                        Text(detail).font(.dm(.caption)).foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(kcal) kcal")
                    .font(.dm(.subheadline).monospacedDigit())
                    .foregroundStyle(.muted)
            }
            .frame(minHeight: 52)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    // MARK: Result

    @ViewBuilder
    private var result: some View {
        if let draft = model.draft {
            VStack(alignment: .leading, spacing: 12) {
                if draft.confidence != nil, let photo = model.photoImage {
                    // As in the design: the meal photo across the top of the card.
                    Color.seg
                        .frame(height: 120)
                        .overlay { Image(uiImage: photo).resizable().scaledToFill() }
                        .clipShape(.rect(cornerRadius: 12))
                        .accessibilityElement()
                        .accessibilityLabel("Your meal photo")
                        .accessibilityAddTraits(.isImage)
                }
                AdaptiveStack(alignment: .firstTextBaseline, spacing: 10) {
                    TextField("Name", text: draftBinding(\.name, from: draft), axis: .vertical)
                        .font(.dm(.headline))
                        .foregroundStyle(.ink)
                        .focused($focus, equals: .name)
                        .accessibilityLabel("Name")
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        if draft.confidence != nil { Text("~").foregroundStyle(.muted) }
                        TextField("kcal", value: kcalBinding, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focus, equals: .kcal)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? 220 : 80)
                            .accessibilityLabel("Calories")
                        Text("kcal").font(.dm(.subheadline)).foregroundStyle(.muted)
                    }
                    .font(.serif(.title2).monospacedDigit())
                    .foregroundStyle(.ink)
                }

                estimateText(draft)

                amountControl(draft)

                Text("Protein \(grams(draft.nutrition.protein)) · Carbs \(grams(draft.nutrition.carbs)) · Fat \(grams(draft.nutrition.fat))")
                    .font(.dm(.caption).monospacedDigit())
                    .foregroundStyle(.muted)

                AdaptiveStack(spacing: 12) {
                    Button("Add another thing", systemImage: "plus") { model.addAnother() }
                        .disabled(!draft.isLoggable)
                    Spacer(minLength: 0)
                    Button("Choose something else") {
                        model.draft = nil
                        model.message = nil
                    }
                }
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(.accenttext)
                .frame(minHeight: 44)
            }
            .padding(16)
            .styleCCard(padding: 0)
        } else if sizeClass == .regular {
            Text("Choose how to log on the left. Photo estimates show how sure they are, and you can change anything before you log it.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .styleCCard(padding: 0)
        }
    }

    @ViewBuilder
    private func estimateText(_ draft: LogDraft) -> some View {
        if let confidence = draft.confidence {
            (Text("Estimate from photo\(draft.candidate.detail.map { ": \($0)" } ?? ""). ")
             + Text("\(confidence.title) confidence").bold().foregroundStyle(confidence == .high ? Color.accenttext : Color.warntext)
             + Text(". Edit anything that's wrong."))
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let note = model.message {
                Text(note).font(.dm(.footnote)).foregroundStyle(.muted)
            }
        } else if let detail = draft.candidate.detail {
            Text(detail).font(.dm(.subheadline)).foregroundStyle(.muted)
        }
    }

    @ViewBuilder
    private func amountControl(_ draft: LogDraft) -> some View {
        switch draft.candidate.amount {
        case .portion:
            // A row of four normally; two by two at accessibility sizes.
            let large = typeSize.isAccessibilitySize
            LazyVGrid(columns: large ? Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
                                     : PortionChoice.multipliers.map { GridItem($0 == 1 ? .flexible() : .fixed(64), spacing: 8) },
                      spacing: 8) {
                ForEach(PortionChoice.multipliers, id: \.self) { value in
                    let selected = draft.quantity == value
                    Button { model.draft?.setQuantity(value) } label: {
                        Text(PortionChoice.label(value))
                            .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? Color.accenttint : Color.clear, in: .rect(cornerRadius: StyleC.radius))
                            .overlay {
                                RoundedRectangle(cornerRadius: StyleC.radius)
                                    .strokeBorder(selected ? Color.accent : Color.line, lineWidth: selected ? 2 : 1)
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(value == 1 ? "1 portion" : "\(value.formatted()) portions")
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
            }
        case .per100(let unit):
            // The quick amounts, then the typed amount; stacked at accessibility sizes.
            let large = typeSize.isAccessibilitySize
            AdaptiveStack(spacing: 8) {
                HStack(spacing: 8) {
                    // A tablespoon is about 15 g or ml: sugar on cereal, oil in a pan.
                    ForEach([15.0, 50, 100, 200], id: \.self) { value in
                        Button(value == 15 ? "1 tbsp" : "\(Int(value))") { model.draft?.setQuantity(value) }
                            .font(.dm(.subheadline).weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(Color.seg, in: .rect(cornerRadius: StyleC.radius))
                            .buttonStyle(.pressable)
                            .accessibilityLabel(value == 15 ? "1 tablespoon, 15 \(unit)" : "\(Int(value)) \(unit)")
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    TextField(unit, value: Binding(get: { Int(draft.quantity.rounded()) },
                                                   set: { model.draft?.setQuantity(Double($0)) }), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(large ? .leading : .trailing)
                        .font(.dm(.body).monospacedDigit().weight(.semibold))
                        .focused($focus, equals: .grams)
                        .frame(width: large ? 160 : 64)
                        .accessibilityLabel("Amount in \(unit)")
                    Text(unit).foregroundStyle(.muted)
                }
            }
        }
    }

    private var showsAccuracyNote: Bool {
        if let draft = model.draft { return draft.confidence != nil }
        return method == .photo
    }

    private var accuracyNote: some View {
        Text("Photo estimates can be out by 20% or more. Barcode or the meal plan are more accurate.")
            .font(.dm(.footnote))
            .foregroundStyle(.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "Log 320 kcal" while something's ready; otherwise Done, which closes the sheet. Logging never
    /// closes it, so a breakfast can be added a thing at a time (Tommy, 10/12).
    private var logBar: some View {
        let items = model.items
        let finished = items.isEmpty
        let enabled = finished || model.draft.map(\.isLoggable) != false
        // While typing it hides the keyboard instead: the keyboard's own toolbar Done was cut off
        // by the sheet's edge on the folded Duo (Tommy, 15/12).
        return Button {
            if finished && focus != nil { focus = nil } else if finished { done() } else { log() }
        } label: {
            Text(finished ? "Done"
                 : !enabled ? "Log"
                 : items.count > 1 ? "Log \(items.count) things · \(model.totalKcal.formatted()) kcal"
                 : "Log \(model.totalKcal.formatted()) kcal")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(enabled ? Color.accent : Color.linestrong, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
        // A bar pinned over the form: capped so it can't cover it at the largest sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: Actions

    /// The draft can go (logged, or another food picked) while a field is still on screen, so the
    /// field keeps the value it had rather than reading a draft that isn't there (crash, Tommy 12/12).
    private func draftBinding<T>(_ keyPath: WritableKeyPath<LogDraft, T>, from shown: LogDraft) -> Binding<T> {
        Binding(get: { model.draft?[keyPath: keyPath] ?? shown[keyPath: keyPath] },
                set: { model.draft?[keyPath: keyPath] = $0 })
    }

    private var kcalBinding: Binding<Int> {
        Binding(get: { model.draft?.nutrition.roundedKcal ?? 0 },
                set: { model.draft?.kcalOverride = $0 })
    }

    private func grams(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0)))) g"
    }

    private func log() {
        let items = model.items
        guard !items.isEmpty, model.draft.map(\.isLoggable) != false else { return }
        let now = Date.now
        let at = loggedAt
        let entries = items.map { item in
            // Only the draft can carry the photo; basket items had theirs cleared.
            item.entry(meal: meal, at: at, photo: item == model.draft ? model.photo : nil)
        }
        entries.forEach(context.insert)
        if saveAsUsual {
            var known = usuals
            for item in items {
                if let usual = UsualBook.save(item, meal: meal, into: known, now: now) {
                    context.insert(usual)
                    known.append(usual)
                }
            }
            if let combo = UsualBook.saveCombo(items, into: known, now: now) { context.insert(combo) }
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            saveError = "It wasn't saved. Please try again."
            return
        }
        Task { for entry in entries { _ = await health.save(entry) } }
        if larderChanges.contains(where: { $0.action != .keep }) {
            do { try store.cooked(changes: larderChanges, planEntry: nil, now: now) } catch { Feedback.play(.error) }
        }
        model.clearAfterLogging()
        saveAsUsual = false
        loggedAny = true
        focus = nil
        Feedback.play(.tick)
    }

    private func done() {
        dismiss()
        if loggedAny { onLogged?() }
    }

    /// Now, or the meal's usual time on a past day.
    private var loggedAt: Date { day.map { FoodLogDay.logTime(on: $0, meal: meal) } ?? .now }

    /// Stays open, so the new line shows under Logged today.
    private func log(_ usual: Usual, count: Int) {
        do throws(UsualLogging.Failure) {
            try UsualLogging.log(usual, meal: meal, context: context, health: health, at: loggedAt, count: count)
            UsualLogging.takeFromLarder(usual, store: store, count: count)
            Feedback.play(.tick)
        } catch {
            saveError = "It wasn't saved. Please try again."
        }
    }
}

#Preview("Log food · photo · light") {
    LogFoodView(model: .preview(with: PhotoEstimate(
        name: "Chicken & spinach wrap", components: ["tortilla", "chicken", "spinach", "cheese", "mayo"],
        nutrition: Nutrition(kcal: 540, protein: 38, carbs: 48, fat: 20), confidence: .medium, note: nil).candidate,
        photo: LogFoodModel.samplePhoto()))
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Log food · search · dark") {
    LogFoodView(model: .preview(with: CoFIDFood(code: "11-788", name: "Porridge oats, unfortified", kcal: 381,
                                                protein: 10.9, fat: 8.1, carbs: 70.7).candidate), method: .search)
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
