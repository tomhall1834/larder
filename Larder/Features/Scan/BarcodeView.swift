import SwiftUI
import VisionKit

/// Barcode fallback: VisionKit scanner on a real phone, or type the number
/// (which is how it works in the simulator). Looks the product up on Open Food Facts,
/// then shows the item editor so it can be checked before it's added.
struct BarcodeView: View {
    let location: StorageLocation
    /// Called with the confirmed item. When nil, the item goes straight into the pantry.
    var onFound: ((PantryItem) -> Void)?

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var typed = ""
    @State private var lookingUp = false
    @State private var message: String?
    @State private var found: PantryItem?
    @FocusState private var fieldFocused: Bool

    var lookup = OpenFoodFacts()

    private var scannerAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Form {
                if scannerAvailable {
                    Section {
                        BarcodeScanner { code in
                            guard !lookingUp, found == nil else { return }
                            typed = code
                            lookUp()
                        }
                        .frame(height: 220)
                        .clipShape(.rect(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("Point the camera at the barcode.")
                            .foregroundStyle(.muted)
                    }
                }

                Section {
                    HStack {
                        TextField("Type the barcode number", text: $typed)
                            .keyboardType(.numberPad)
                            .focused($fieldFocused)
                            .frame(minHeight: 44)
                        if lookingUp {
                            ProgressView()
                        } else {
                            Button("Look up", action: lookUp)
                                .disabled(OpenFoodFacts.normalisedBarcode(typed) == nil)
                        }
                    }
                } header: {
                    Text(scannerAvailable ? "Or type it" : "Barcode")
                } footer: {
                    if let message {
                        Text(message).foregroundStyle(.dangertext)
                    } else {
                        Text("The number under the stripes, 8 to 14 digits. Product data from Open Food Facts.")
                            .foregroundStyle(.muted)
                    }
                }
                .listRowBackground(Color.surface)

                if message == OpenFoodFacts.LookupError.notFound.message {
                    Section {
                        Button("Add it by hand") {
                            found = PantryItem(name: "", location: location, source: .barcode,
                                               barcode: OpenFoodFacts.normalisedBarcode(typed))
                        }
                        .frame(minHeight: 44)
                    }
                    .listRowBackground(Color.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Scan a barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear { if !scannerAvailable { fieldFocused = true } }
            .sheet(item: $found) { item in
                PantryItemEditor(item: item, mode: .add) { confirmed in
                    if let onFound {
                        onFound(confirmed)
                    } else {
                        do { try store.add(confirmed) } catch { message = "Couldn't add it to the larder. Please try again." ; return }
                    }
                    dismiss()
                }
            }
        }
        .tint(.accent)
    }

    private func lookUp() {
        message = nil
        lookingUp = true
        let code = typed
        Task {
            defer { lookingUp = false }
            do throws(OpenFoodFacts.LookupError) {
                found = try await lookup.lookUp(code, location: location)
            } catch {
                message = error.message
            }
        }
    }
}

/// VisionKit live barcode scanner. Only shown where DataScannerViewController is supported.
struct BarcodeScanner: UIViewControllerRepresentable {
    var onScan: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .code128, .itf14])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    onScan(value)
                    return
                }
            }
        }
    }
}

#Preview("Barcode · light") {
    BarcodeView(location: .cupboard)
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.light)
}

#Preview("Barcode · dark") {
    BarcodeView(location: .cupboard)
        .environment(HouseholdStore.preview([]))
        .preferredColorScheme(.dark)
}
