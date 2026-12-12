import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Scan: photo → Claude vision → confirm or edit → add to pantry.
/// Folded it stacks the photo above the results; unfolded they sit side by side.
struct ScanView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var model: ScanModel
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showingCamera = false
    @State private var showingBarcode = false
    @State private var editing: ScannedItem?
    @State private var saveError: String?

    /// Where a finished scan goes, for the spice rack (Tommy, 12/12).
    var addToRack: (([String]) throws -> Void)?

    init(location: StorageLocation, service: (any FridgeScanService)? = nil) {
        _model = State(initialValue: ScanModel(location: location, service: service))
    }

    /// A spice rack scan: everything found goes in the rack as Have.
    init(rackService service: (any FridgeScanService)? = nil, add: @escaping ([String]) throws -> Void) {
        _model = State(initialValue: ScanModel(location: .cupboard, rack: true, service: service))
        addToRack = add
    }

    var body: some View {
        Group {
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    photoPanel.frame(maxWidth: .infinity, maxHeight: .infinity)
                    resultsPanel.frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    photoPanel.frame(height: model.phase == .choosing ? 240 : 220)
                    resultsPanel
                }
            }
        }
        .background(Color.bg)
        .navyStatusArea()
        .tint(.accent)
        .onChange(of: pickedPhotos) { _, picked in
            guard !picked.isEmpty else { return }
            Task {
                var images: [UIImage] = []
                var unopened = 0
                for item in picked {
                    // Videos (Tommy, 09/12) are read as a handful of frames, all sent together.
                    if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                        if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                            await addVideo(movie.url)
                        } else {
                            unopened += 1
                        }
                    } else if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        images.append(image)
                    } else {
                        unopened += 1
                    }
                }
                if unopened > 0 {
                    saveError = unopened == 1 ? "One photo or video couldn't be opened." : "\(unopened) photos or videos couldn't be opened."
                }
                model.add(images)
                pickedPhotos = []
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker(onCapture: { image in model.scan(image) },
                         onVideo: { url in Task { await addVideo(url) } })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showingBarcode) {
            BarcodeView(location: model.location) { item in
                model.items.append(ScannedItem(item, scanLocation: model.location))
            }
        }
        .sheet(item: $editing) { scanned in
            PantryItemEditor(item: scanned.pantryItem(location: model.location), mode: .reviewScan,
                             onSave: { edited in
                                 var updated = scanned
                                 updated.apply(edited, scanLocation: model.location)
                                 model.update(updated)
                             },
                             onDelete: { model.remove(scanned.id) })
        }
        .alert("Something went wrong", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: Photo panel (dark, as in the design)

    private var photoPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.dm(.body).weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.12), in: .circle)
                }
                .accessibilityLabel("Close")
                Spacer(minLength: 0)
                if model.rack {
                    Text("Spice rack")
                        .font(.dm(.headline))
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 44, height: 44)
                } else {
                    Picker("Location", selection: $model.location) {
                        ForEach(StorageLocation.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                    .environment(\.colorScheme, .dark)
                }
            }
            .foregroundStyle(Color.onaccent)

            ZStack {
                RoundedRectangle(cornerRadius: StyleC.radius).fill(Color.white.opacity(0.08))
                if let photo = model.photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 14))
                        .accessibilityLabel("Photo being scanned")
                    if model.reading > 0 {
                        RoundedRectangle(cornerRadius: StyleC.radius).fill(.black.opacity(0.4))
                        ProgressView(model.reading == 1 ? "Looking for food…" : "Reading \(model.reading) photos…")
                            .tint(.white)
                            .foregroundStyle(.white)
                    }
                    if model.photos.count > 1 || model.videos > 0 {
                        Text(Self.countText(photos: model.photos.count - model.videos, videos: model.videos))
                            .font(.dm(.caption).weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.55), in: .capsule)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(8)
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: model.rack ? "takeoutbag.and.cup.and.straw" : "refrigerator")
                            .font(.dm(.largeTitle))
                        Text(model.rack
                             ? "Take a photo of each shelf of the rack, close enough to read the jars. They're added up into one list."
                             : "Take a photo of each shelf of the \(model.location.title.lowercased()), or of your shopping. They're added up into one list.")
                            .font(.dm(.subheadline))
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white.opacity(0.75))
                    .padding()
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.hero)
    }

    // MARK: Results panel

    @ViewBuilder
    private var resultsPanel: some View {
        switch model.phase {
        case .choosing: chooser
        case .scanning: scanningNote
        case .review: review
        case .failed(let message): failure(message)
        }
    }

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// "3 photos", "1 video", "2 photos, 1 video".
    static func countText(photos: Int, videos: Int) -> String {
        [photos > 0 ? (photos == 1 ? "1 photo" : "\(photos) photos") : nil,
         videos > 0 ? (videos == 1 ? "1 video" : "\(videos) videos") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func addVideo(_ url: URL) async {
        let frames = await VideoFrames.extract(from: url, longEdge: model.rack ? ScanImage.maxLongEdge : ScanImage.frameLongEdge)
        try? FileManager.default.removeItem(at: url)
        model.addVideo(frames: frames)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add from a photo")
                .font(.larderSection)
                .foregroundStyle(.ink)
            Text(model.rack
                 ? "Take a photo of each shelf, or a slow video along the rack with the labels facing you. Claude reads each jar and lists what it sees; you check the list before anything is added."
                 : "Take as many photos as you need, or a slow video along each shelf. Claude reads the weights on the labels where it can, lists what it sees and adds it all up; you check the list before anything is added.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
            HStack(spacing: 10) {
                Button { showingCamera = true } label: {
                    Label("Camera", systemImage: "camera")
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.styleCFilled)
                .disabled(!cameraAvailable)

                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .any(of: [.images, .videos])) {
                    Label("Photos or video", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.styleCOutline)
            }
            if !cameraAvailable {
                Text("No camera here, so choose a photo instead.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
            Spacer()
            barcodeButton(prominent: false)
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var scanningNote: some View {
        VStack(spacing: 8) {
            Text("Reading your photo")
                .font(.larderSection)
                .foregroundStyle(.ink)
            Text("This usually takes a few seconds.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
            Button("Cancel") { model.retake() }
                .frame(minHeight: 44)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.items.count == 1 ? "Found 1 item" : "Found \(model.items.count) items")
                            .font(.larderSection)
                            .foregroundStyle(.ink)
                        Spacer()
                        Text("Tap to change")
                            .font(.dm(.footnote))
                            .foregroundStyle(.muted)
                    }
                    if model.rack {
                        chips(model.items)
                    } else {
                    ForEach(StorageLocation.allCases.filter(model.locations.contains)) { place in
                        if model.locations.count > 1 {
                            Text(place.title.uppercased())
                                .font(.dm(.caption).weight(.semibold))
                                .foregroundStyle(.muted)
                                .padding(.top, 4)
                        }
                        chips(model.items.filter { ($0.location ?? model.location) == place })
                    }
                    }
                    if model.reading > 0 {
                        Label { Text(model.reading == 1 ? "Reading 1 more photo…" : "Reading \(model.reading) more photos…") }
                            icon: { ProgressView().controlSize(.small) }
                            .font(.dm(.subheadline))
                            .foregroundStyle(.muted)
                            .frame(minHeight: 44)
                    }
                    if !model.failed.isEmpty, model.reading == 0 {
                        HStack {
                            Text(model.failed.count == 1 ? "1 photo couldn't be read." : "\(model.failed.count) photos couldn't be read.")
                                .font(.dm(.footnote))
                                .foregroundStyle(.dangertext)
                            Spacer()
                            Button("Try again") { model.retryFailed() }
                                .font(.dm(.subheadline).weight(.semibold))
                                .frame(minHeight: 44)
                        }
                    }
                    if !model.rack, model.locations.count == 1, let only = model.locations.first, only != model.location, model.reading == 0 {
                        Button("Move all to the \(model.location.title.lowercased())", systemImage: "arrow.right.circle") {
                            model.moveAll(to: model.location)
                        }
                        .font(.dm(.subheadline))
                        .frame(minHeight: 44)
                    }

                    if model.unsureCount > 0 {
                        notice(model.unsureCount == 1
                               ? "One item couldn't be identified for sure. Tap it to name it, or scan its barcode."
                               : "\(model.unsureCount) items couldn't be identified for sure. Tap them to name them, or scan their barcodes.",
                               foreground: .warntext, background: .warntint)
                    }
                    if model.skipped > 0 {
                        notice("\(model.skipped) more \(model.skipped == 1 ? "entry" : "entries") in Claude's reply couldn't be read and \(model.skipped == 1 ? "was" : "were") left out.",
                               foreground: .muted, background: .seg)
                    }
                    AdaptiveStack(spacing: 10) {
                        Button { showingCamera = true } label: {
                            Label("Add a photo or video", systemImage: "camera")
                                .frame(minHeight: 44)
                        }
                        .disabled(!cameraAvailable)
                        PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .any(of: [.images, .videos])) {
                            Label("From photos", systemImage: "photo.on.rectangle")
                                .frame(minHeight: 44)
                        }
                    }
                    .font(.dm(.subheadline).weight(.semibold))
                    Text("Each photo or video adds to this list, and the same thing in two photos is added up. Take each shelf once.")
                        .font(.dm(.footnote))
                        .foregroundStyle(.muted)
                    Button("Start again", systemImage: "arrow.counterclockwise") { model.retake() }
                        .font(.dm(.subheadline))
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
            }
            HStack(spacing: 10) {
                barcodeButton(prominent: false)
                Button {
                    do {
                        if let addToRack {
                            try addToRack(model.stapleNames)
                        } else {
                            try store.add(model.pantryItems())
                        }
                        dismiss()
                    } catch {
                        saveError = model.rack ? "Couldn't add these to the spice rack. Please try again." : "Couldn't add these to the larder. Please try again."
                    }
                } label: {
                    Text(model.items.isEmpty ? "Nothing to add" : model.rack ? "Add \(model.items.count) to spice rack" : "Add \(model.items.count) to larder")
                        .font(.dm(.body).weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.styleCFilled)
                .disabled(model.items.isEmpty || model.reading > 0)
                .layoutPriority(1)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            notice(message, foreground: .dangertext, background: .dangertint)
            HStack(spacing: 10) {
                if !model.failed.isEmpty {
                    Button("Try again") { model.retryFailed() }
                        .buttonStyle(.styleCFilled)
                        .frame(minHeight: 44)
                }
                Button("Start again") { model.retake() }
                    .buttonStyle(.styleCOutline)
                    .frame(minHeight: 44)
            }
            Spacer()
            barcodeButton(prominent: false)
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func chips(_ items: [ScannedItem]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(items) { item in
                Button { editing = item } label: {
                    Text(item.chipLabel)
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(item.isConfident ? Color.accenttint : Color.warntint, in: .capsule)
                        .overlay {
                            Capsule().strokeBorder(item.isConfident ? Color.accentline : Color.warntext,
                                                   style: StrokeStyle(lineWidth: 1, dash: item.isConfident ? [] : [4, 3]))
                        }
                }
                .buttonStyle(.pressable)
                .accessibilityHint(item.isConfident ? "Edit" : "Not sure what this is. Edit to name it.")
            }
        }
    }

    private func notice(_ text: String, foreground: Color, background: Color) -> some View {
        Text(text)
            .font(.dm(.footnote))
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: .rect(cornerRadius: StyleC.radius))
    }

    private func barcodeButton(prominent: Bool) -> some View {
        Button { showingBarcode = true } label: {
            Label("Barcode", systemImage: "barcode.viewfinder")
                .font(.dm(.body).weight(.semibold))
                .frame(maxWidth: prominent ? .infinity : nil, minHeight: 50)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.styleCOutline)
        .tint(.ink)
        .fixedSize()
    }
}

extension ScannedItem {
    /// Wraps an item found by barcode so it joins the scan list.
    init(_ item: PantryItem, scanLocation: StorageLocation) {
        self.init(id: item.id, name: item.name, quantity: item.quantity, unit: item.unit,
                  isConfident: !item.name.isEmpty, useByDays: nil, note: nil,
                  location: item.location)
    }
}

/// Wraps chips onto as many lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: .init(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.init(width: width, height: nil))
            let itemWidth = min(size.width, width)
            if !current.indices.isEmpty, current.width + spacing + itemWidth > width {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width += (current.indices.isEmpty ? 0 : spacing) + itemWidth
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// Camera capture via UIImagePickerController (not available in the simulator). Photos, or a
/// video when `onVideo` is set.
struct CameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    var onVideo: ((URL) -> Void)?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if onVideo != nil {
            picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
            picker.videoMaximumDuration = VideoFrames.maxSeconds
            picker.videoQuality = .typeMedium
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL, let onVideo = parent.onVideo {
                // The picker's copy goes when it closes, so keep our own.
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(url.pathExtension)
                if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { onVideo(copy) }
            } else if let image = info[.originalImage] as? UIImage {
                parent.onCapture(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

#Preview("Scan · light") {
    ScanView(location: .fridge, service: FixtureFridgeScanService())
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.light)
}

#Preview("Scan · dark") {
    ScanView(location: .fridge, service: FixtureFridgeScanService())
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.dark)
}

#Preview("Spice rack scan · light") {
    ScanView(rackService: FixtureFridgeScanService()) { _ in }
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.light)
}

#Preview("Spice rack scan · dark") {
    ScanView(rackService: FixtureFridgeScanService()) { _ in }
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.dark)
}
