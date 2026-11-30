import SwiftUI

/// Kitchen home. Milestone 0: header and the way into Settings.
/// The "Tonight", "Use soon" and "This week" content arrives in Milestone 1.
struct KitchenView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @SceneStorage("kitchen.showingSettings") private var showingSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if sizeClass == .regular {
                        // Unfolded iPhone Duo: two columns.
                        HStack(alignment: .top, spacing: 14) {
                            placeholder("Tonight", systemImage: "fork.knife")
                            placeholder("Use soon", systemImage: "clock.badge.exclamationmark")
                        }
                    } else {
                        placeholder("Tonight", systemImage: "fork.knife")
                        placeholder("Use soon", systemImage: "clock.badge.exclamationmark")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                SettingsView()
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

    private func placeholder(_ title: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(.ink)
            Text("Coming in Milestone 1")
                .font(.subheadline)
                .foregroundStyle(.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(16)
        .background(Color.surface, in: .rect(cornerRadius: 16))
    }
}

#Preview("Kitchen · light") {
    KitchenView().preferredColorScheme(.light)
}

#Preview("Kitchen · dark") {
    KitchenView().preferredColorScheme(.dark)
}
