import SwiftUI
import UserNotifications

/// Settings, Notifications (LARD-139): each kind can be switched off. Nothing between 21:00 and
/// 07:00, and at most five a day.
struct NotificationSettingsView: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var enabled = NotificationKind.enabled()
    @State private var testsSent: Int?
    @State private var times = DayTimes.load()
    @State private var activitiesOn = Dictionary(uniqueKeysWithValues: Self.activityKinds.map {
        ($0, LiveActivityCenter.isOn($0))
    })

    /// The Live Activities with a switch; a shopping trip starts only when you tap I'm shopping.
    static let activityKinds: [StockfitActivity.Kind] = [.meal, .workout, .water, .timer]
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
            // When this person eats and trains (Tommy, 09/12): reminders and Live Activities follow it.
            Section {
                ForEach(MealSlot.allCases, id: \.self) { slot in
                    timeRow(slot.singular.capitalized, minutes: Binding(
                        get: { times.minutes(for: slot) }, set: { times.set($0, for: slot) }))
                }
                timeRow("Training", minutes: $times.training)
            } header: {
                Text("Your day")
            } footer: {
                Text("A meal's Live Activity starts at its time, and a reminder comes an hour later if it isn't logged. Training's reminder comes an hour before.")
            }
            .listRowBackground(Color.surface)
            .onChange(of: times) { _, new in
                new.save()
                LiveActivityCenter.shared.timesChanged()
                Task { await LarderNotifications.shared.reschedule() }
            }

            Section {
                ForEach(Self.activityKinds, id: \.self) { kind in
                    Toggle(isOn: Binding(get: { activitiesOn[kind] ?? true }, set: { on in
                        activitiesOn[kind] = on
                        LiveActivityCenter.shared.setOn(on, for: kind)
                        Task { await LarderNotifications.shared.reschedule() }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.activityTitle(kind)).font(.dm(.body)).foregroundStyle(.ink)
                            Text(Self.activityDetail(kind)).font(.dm(.caption)).foregroundStyle(.muted)
                        }
                    }
                    .frame(minHeight: 44)
                }
            } header: {
                Text("Live Activities")
            } footer: {
                Text("On the Lock Screen and in the Dynamic Island. A shopping trip shows when you tap I'm shopping.")
            }
            .listRowBackground(Color.surface)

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
            } header: {
                Text("Notifications")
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

    private func timeRow(_ title: String, minutes: Binding<Int>) -> some View {
        DatePicker(selection: Binding(
            get: { DayTimes.date(minutes.wrappedValue, on: .now) ?? .now },
            set: { minutes.wrappedValue = DayTimes.minutes(of: $0) }
        ), displayedComponents: .hourAndMinute) {
            Text(title).font(.dm(.body)).foregroundStyle(.ink)
        }
        .frame(minHeight: 44)
    }

    static func activityTitle(_ kind: StockfitActivity.Kind) -> String {
        switch kind {
        case .meal: "Planned meals"
        case .workout: "Training"
        case .water: "Water"
        case .timer: "Cook timers"
        case .shopping: "Shopping trip"
        }
    }

    static func activityDetail(_ kind: StockfitActivity.Kind) -> String {
        switch kind {
        case .meal: "From the meal's time for an hour, with Log it."
        case .workout: "From your training time, with Start and Done."
        case .water: "7 am to 9 pm, with quick add buttons."
        case .timer: "The timer finishing soonest, while you cook."
        case .shopping: "Your list while you shop."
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
