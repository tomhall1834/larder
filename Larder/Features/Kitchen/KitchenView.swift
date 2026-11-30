import SwiftUI

/// Kitchen home. For now: header, Settings, and the way into Pantry and Scan.
/// The full "Tonight", "Use soon" and "This week" home arrives later in Milestone 1.
struct KitchenView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @SceneStorage("kitchen.showingSettings") private var showingSettings = false
    @SceneStorage("kitchen.showingPantry") private var showingPantry = false
    @SceneStorage("kitchen.showingScan") private var showingScan = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if sizeClass == .regular {
                        // Unfolded iPhone Duo: two columns.
                        HStack(alignment: .top, spacing: 14) {
                            pantryCard
                            scanCard
                        }
                    } else {
                        pantryCard
                        scanCard
                    }
                    placeholder("Tonight", systemImage: "fork.knife")
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .navigationDestination(isPresented: $showingPantry) {
                PantryView()
            }
            .fullScreenCover(isPresented: $showingScan) {
                ScanView(location: .fridge)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide))
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                Text("Larder")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
            }
            Spacer()
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .foregroundStyle(.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: .circle)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var pantryCard: some View {
        let soon = store.pantry.filter {
            let status = UseByStatus(useBy: $0.useBy)
            return status == .urgent || status == .pastDate || status == .soon
        }.count
        return Button { showingPantry = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("Pantry", systemImage: "refrigerator")
                    .font(.headline)
                    .foregroundStyle(.ink)
                Text(store.pantry.isEmpty ? "Nothing in yet" : "\(store.pantry.count) items")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                if soon > 0 {
                    Text("\(soon) to use soon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.warntext)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.warntint, in: .rect(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .padding(16)
            .background(Color.surface, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var scanCard: some View {
        Button { showingScan = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("Scan fridge", systemImage: "camera.viewfinder")
                    .font(.headline)
                    .foregroundStyle(Color.onaccent)
                Text("Photo, then check the list")
                    .font(.subheadline)
                    .foregroundStyle(Color.onaccent.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .padding(16)
            .background(Color.accent, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func placeholder(_ title: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(.ink)
            Text("Coming soon")
                .font(.subheadline)
                .foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(16)
        .background(Color.surface, in: .rect(cornerRadius: 16))
    }
}

#Preview("Kitchen · light") {
    KitchenView()
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Kitchen · dark") {
    KitchenView()
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}
