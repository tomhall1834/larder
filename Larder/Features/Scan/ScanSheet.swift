import SwiftUI

/// One Scan sheet (LARD-137, from the UX audit): a shelf photo that fills the larder, a barcode,
/// or a photo of a meal to log. The mode survives fold and unfold.
enum ScanMode: String, CaseIterable {
    case shelf, barcode, meal

    var title: String {
        switch self {
        case .shelf: "Shelf"
        case .barcode: "Barcode"
        case .meal: "Meal"
        }
    }
}

struct ScanSheet: View {
    /// Where a shelf scan or a barcode goes, from the Larder filter; the fridge and cupboard otherwise.
    var location: StorageLocation?
    @SceneStorage("scan.mode") private var modeRaw = ScanMode.shelf.rawValue

    init(location: StorageLocation? = nil, mode: ScanMode? = nil) {
        self.location = location
        if let mode { _modeRaw = SceneStorage(wrappedValue: mode.rawValue, "scan.mode") }
    }

    private var mode: ScanMode { ScanMode(rawValue: modeRaw) ?? .shelf }

    var body: some View {
        VStack(spacing: 0) {
            StyleCSwitch(options: ScanMode.allCases.map { ($0, $0.title) },
                         selection: Binding(get: { mode }, set: { modeRaw = $0.rawValue }))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityLabel("What to scan")
            switch mode {
            case .shelf: ScanView(location: location ?? .fridge)
            case .barcode: BarcodeView(location: location ?? .cupboard)
            case .meal: LogFoodView(method: .photo)
            }
        }
        .background(Color.bg)
    }
}

#Preview("Scan · light") {
    ScanSheet()
        .environment(HouseholdStore.preview())
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Scan · dark") {
    ScanSheet(mode: .barcode)
        .environment(HouseholdStore.preview())
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
