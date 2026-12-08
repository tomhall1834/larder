import SwiftData
import SwiftUI
import UserNotifications

/// Water on Today (LARD-109): +250 ml, +500 ml, your own amount, undo the last one, against a daily
/// target with a progress ring. When intake is behind pace for the time of day, a gentle card says
/// so, at most three times a day; an optional reminder (off by default) does the same in the background.
struct WaterCard: View {
    let day: Date

    @Environment(\.modelContext) private var context
    @Environment(HealthModel.self) private var health
    @Environment(\.scenePhase) private var scenePhase
    @Query private var entries: [WaterEntry]
    @AppStorage("water.targetMl") private var target = WaterPlan.defaultTargetMl
    @AppStorage("water.reminders") private var reminders = false
    @AppStorage(NudgeLog.defaultsKey) private var nudgeData = Data()
    @State private var custom = false
    @State private var customText = ""
    @State private var changingTarget = false
    @State private var targetText = ""
    @State private var now = Date.now

    init(day: Date) {
        self.day = day
        let range = FoodLogDay.range(for: day)
        let start = range.lowerBound, end = range.upperBound
        _entries = Query(filter: #Predicate<WaterEntry> { $0.loggedAt >= start && $0.loggedAt < end }, sort: \.loggedAt)
    }

    private var total: Int { entries.reduce(0) { $0 + $1.ml } }
    private var nudgeLog: NudgeLog { NudgeLog.decode(nudgeData) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WATER")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ring
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(total.formatted()) ml")
                            .font(.dm(.headline).monospacedDigit())
                            .foregroundStyle(.ink)
                            .contentTransition(.numericText())
                        Text("of \(target.formatted()) ml today")
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Menu {
                        Button("Change daily target…", systemImage: "target") {
                            targetText = "\(target)"
                            changingTarget = true
                        }
                        Toggle("Reminders when behind", systemImage: "bell", isOn: $reminders)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.muted)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Water options")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons }
                    VStack(alignment: .leading, spacing: 8) { buttons }
                }
                if isToday, WaterPlan.showsNudge(total: total, target: target, now: now, log: nudgeLog) {
                    nudge
                }
            }
            .padding(14)
            .styleCCard(padding: 0)
        }
        .alert("Add water", isPresented: $custom) {
            TextField("ml", text: $customText).keyboardType(.numberPad)
            Button("Add") { if let ml = Int(customText) { add(ml) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("How much, in millilitres?")
        }
        .alert("Daily water target", isPresented: $changingTarget) {
            TextField("ml", text: $targetText).keyboardType(.numberPad)
            Button("Save") { if let ml = Int(targetText) { target = WaterPlan.clampTarget(ml) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Between \(WaterPlan.targetRange.lowerBound.formatted()) and \(WaterPlan.targetRange.upperBound.formatted()) ml. The NHS suggests 6 to 8 glasses a day.")
        }
        // Water above the tab bar adds a glass (LARD-135).
        .onQuickAction([.water]) { _ in add(WaterPlan.quickAmounts[0]) }
        .task(id: day) {
            // Re-checks pace every 10 minutes while Today is open.
            while !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { scheduleReminder() }
            if phase == .active { now = .now }
        }
        .onChange(of: reminders) { _, on in
            if on {
                Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            } else {
                WaterReminder.cancel()
            }
        }
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Color.linesoft, lineWidth: 6)
            Circle()
                .trim(from: 0, to: WaterPlan.fraction(total: total, target: target))
                .stroke(Color.info, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy, value: total)
            Image(systemName: "drop.fill")
                .font(.dm(.caption))
                .foregroundStyle(.info)
        }
        .frame(width: 44, height: 44)
        .accessibilityElement()
        .accessibilityLabel("\(total) of \(target) millilitres")
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(WaterPlan.quickAmounts, id: \.self) { ml in
            Button("+\(ml) ml") { add(ml) }
                .buttonStyle(.styleCOutline)
                .accessibilityLabel("Add \(ml) millilitres")
        }
        Button("Other…") {
            customText = ""
            custom = true
        }
        .buttonStyle(.styleCOutline)
        if let last = entries.last {
            Button("Undo", systemImage: "arrow.uturn.backward") { undo(last) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Undo the last \(last.ml) millilitres")
        }
    }

    private var nudge: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(WaterPlan.nudgeText(total: total, target: target))
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { dismissNudge() } label: {
                Image(systemName: "xmark")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12)
        .background(Color.infotint, in: .rect(cornerRadius: StyleC.radius))
    }

    private func add(_ ml: Int) {
        guard ml > 0, ml <= WaterPlan.maxSingleMl, isToday else { return }
        let entry = WaterEntry(ml: ml)
        withLarderAnimation { context.insert(entry) }
        do { try context.save() } catch { context.rollback(); Feedback.play(.error); return }
        Feedback.play(.tick)
        WaterReminder.cancel()
        Task { _ = await health.save(entry) }
    }

    private func undo(_ entry: WaterEntry) {
        let id = entry.healthID
        withLarderAnimation { context.delete(entry) }
        do { try context.save() } catch { context.rollback(); return }
        Feedback.play(.move)
        Task { await health.removeWater(healthID: id) }
    }

    private func dismissNudge() {
        withLarderAnimation { nudgeData = nudgeLog.adding(.now).data }
        Feedback.play(.tap)
    }

    /// Going to the background behind pace, with reminders on: one reminder in two hours, if that's
    /// still in the waking day and today's limit isn't used up. Logging water cancels it.
    private func scheduleReminder() {
        guard reminders, isToday else { return }
        let fire = Date.now.addingTimeInterval(WaterPlan.nudgeGap)
        guard WaterReminder.shouldSchedule(total: total, target: target, at: fire, log: nudgeLog) else { return }
        nudgeData = nudgeLog.adding(fire).data
        WaterReminder.schedule(at: fire, text: WaterPlan.nudgeText(total: total, target: target))
    }
}

/// The optional background reminder. Its decision is pure, so it's tested.
enum WaterReminder {
    static let id = "water.nudge"

    static func shouldSchedule(total: Int, target: Int, at fire: Date, log: NudgeLog, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: fire)
        guard hour >= WaterPlan.dayStartHour, hour < WaterPlan.dayEndHour else { return false }
        return WaterPlan.showsNudge(total: total, target: target, now: fire, log: log, calendar: calendar)
    }

    static func schedule(at date: Date, text: String) {
        let content = UNMutableNotificationContent()
        content.title = "Water"
        content.body = text
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(60, date.timeIntervalSinceNow), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
