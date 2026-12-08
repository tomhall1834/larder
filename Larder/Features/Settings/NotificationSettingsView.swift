import SwiftUI
import UserNotifications

/// Settings, Notifications (LARD-139): each kind can be switched off. Nothing between 21:00 and
/// 07:00, and at most five a day.
struct NotificationSettingsView: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var enabled = NotificationKind.enabled()
    @State private var testsSent: Int?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if status != .authorized && status != .provisional {
                Section {
                    Button(status == .denied ? "Open iPhone Settings" : "Turn on notifications") {
                        if status == .denied {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        } else {
                            Task { await LarderNotifications.shared.requestPermission(); await load() }
                        }
                    }
                    .buttonStyle(.styleCFilled)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                } footer: {
                    Text(status == .denied
                         ? "Notifications are off for Stockfit in iPhone Settings."
                         : "Stockfit asks once. You can change your mind in iPhone Settings.")
                }
            }
            Section {
                ForEach(NotificationKind.allCases) { kind in
                    Toggle(isOn: binding(kind)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title).font(.dm(.body)).foregroundStyle(.ink)
                            Text(kind.detail).font(.dm(.caption)).foregroundStyle(.muted)
                        }
                    }
                    .frame(minHeight: 44)
                }
            } footer: {
                Text("Quiet from 9 pm to 7 am, and never more than \(NotificationPlanner.dailyLimit) a day. +250 ml works without opening Stockfit; Log it opens the meal so the larder is updated too.")
            }
            .listRowBackground(Color.surface)
            #if DEBUG
            Section {
                Button(testsSent.map { "\($0) on the way. Lock your phone now." } ?? "Send one of each now") {
                    Task {
                        if status != .authorized { await LarderNotifications.shared.requestPermission(); await load() }
                        testsSent = await LarderNotifications.shared.sendTests()
                    }
                }
                .frame(minHeight: 44)
            } header: {
                Text("Try them")
            } footer: {
                Text("The first arrives in 10 seconds, then one every 10 seconds. Lock the phone and press and hold each one to try its buttons.")
            }
            .listRowBackground(Color.surface)
            #endif
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .tint(.accent)
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await load() } } }
    }

    private func binding(_ kind: NotificationKind) -> Binding<Bool> {
        Binding {
            enabled.contains(kind)
        } set: { on in
            if on { enabled.insert(kind) } else { enabled.remove(kind) }
            UserDefaults.standard.set(on, forKey: kind.defaultsKey)
            Task {
                if on, status == .notDetermined { await LarderNotifications.shared.requestPermission(); await load() }
                await LarderNotifications.shared.reschedule()
            }
        }
    }

    private func load() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

#Preview("Light") {
    NavigationStack { NotificationSettingsView() }.preferredColorScheme(.light)
}

#Preview("Dark") {
    NavigationStack { NotificationSettingsView() }.preferredColorScheme(.dark)
}
