import SwiftUI

// Stockfit Plus screens (LARD-142, canvas page "Subscribe and share"), behind `Plus.isPreviewOn`.
// Stub data only: no purchase, no server. StoreKit 2 replaces the buttons' actions later.

/// The navy band with a left action, a serif title and an optional right action.
private struct PlusBand: View {
    let title: String
    var leading: (String, () -> Void)?
    var trailing: (String, () -> Void)?

    var body: some View {
        HStack {
            button(leading).frame(maxWidth: .infinity, alignment: .leading)
            Text(title)
                .font(.serif(.title3))
                .foregroundStyle(Color.onband)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            button(trailing).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.band.ignoresSafeArea(edges: [.top, .horizontal]))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    @ViewBuilder
    private func button(_ item: (String, () -> Void)?) -> some View {
        if let item {
            Button(item.0, action: item.1)
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(Color.onband)
                .frame(minHeight: 44)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

/// Stockfit's icon (option A) drawn in tokens, until Design's art lands (LARD-134).
struct StockfitMark: View {
    var size: CGFloat = 56

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: size * 0.225).fill(Color.band)
            Text("S")
                .font(.custom("DM Serif Display", fixedSize: size * 0.74))
                .foregroundStyle(Color.onband)
                .padding(.bottom, size * 0.12)
                .frame(maxHeight: .infinity)
            Rectangle().fill(Color.accent).frame(width: size * 0.56, height: size * 0.05).padding(.bottom, size * 0.15)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct Tick: View {
    let text: String
    var body: some View {
        Label {
            Text(text).font(.dm(.subheadline)).foregroundStyle(.ink)
        } icon: {
            Image(systemName: "checkmark").font(.dm(.subheadline).weight(.bold)).foregroundStyle(.accenttext)
        }
    }
}

private struct PlusRow: View {
    let title: String
    var detail: String?
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                if let detail { Text(detail).font(.dm(.caption)).foregroundStyle(.muted) }
            }
            Spacer()
            Text(value).font(.dm(.subheadline).weight(.semibold)).foregroundStyle(.muted)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }
}

private struct Progress: View {
    let label: String
    let valueText: String
    let fraction: Double
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).foregroundStyle(.ink)
                Spacer()
                Text(valueText).foregroundStyle(.muted)
            }
            .font(.dm(.footnote))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.accenttint)
                    Capsule().fill(Color.accent).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 7)
        }
        .accessibilityElement(children: .combine)
    }
}

private func sectionLabel(_ text: String) -> some View {
    Text(text).font(.dm(.caption).weight(.bold)).foregroundStyle(.muted).accessibilityAddTraits(.isHeader)
}

private struct PlusScreen<Content: View, Footer: View>: View {
    let band: PlusBand
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .background(Color.bg)
        .safeAreaInset(edge: .top, spacing: 0) { band }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .background(Color.bg.ignoresSafeArea(edges: [.bottom, .horizontal]))
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: Paywall

struct PaywallView: View {
    enum Choice { case yearly, monthly }
    @Environment(\.dismiss) private var dismiss
    @State private var choice = Choice.yearly
    @State private var started = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            PlusScreen(band: PlusBand(title: "Stockfit Plus", leading: ("Not now", { dismiss() }),
                                      trailing: ("Restore", { message = "Nothing to restore yet: subscriptions arrive with the App Store version." }))) {
                HStack(spacing: 12) {
                    StockfitMark()
                    Text("Plan, cook and train, with Claude helping")
                        .font(.serif(.title2))
                        .foregroundStyle(.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Tick(text: "Plan my week, meal ideas and full recipes")
                    Tick(text: "Scan the fridge, log meals from a photo")
                    Tick(text: "Batch recipes for prep and bake")
                    Tick(text: "Your calories follow your Watch")
                    Tick(text: "One subscription covers the household")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .styleCCard()
                plan(.yearly, title: "Yearly", detail: Plus.yearlyDeal, price: Plus.price(Plus.yearlyPence), badge: "BEST VALUE")
                plan(.monthly, title: "Monthly", detail: "Cancel any time", price: Plus.price(Plus.monthlyPence), badge: nil)
                Text("2 weeks free, then \(choice == .yearly ? Plus.price(Plus.yearlyPence) + " a year" : Plus.price(Plus.monthlyPence) + " a month"). Cancel any time in Settings before the trial ends and you pay nothing.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } footer: {
                Button { started = true } label: { Text("Start 2 weeks free").frame(maxWidth: .infinity) }
                    .buttonStyle(.styleCFilled)
            }
            .navigationDestination(isPresented: $started) { TrialStartedView(done: { dismiss() }) }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            }
        }
    }

    private func plan(_ value: Choice, title: String, detail: String, price: String, badge: String?) -> some View {
        let selected = choice == value
        return Button { choice = value } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.dm(.title3))
                    .foregroundStyle(selected ? Color.accenttext : Color.ink)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(.dm(.body).weight(.bold)).foregroundStyle(.ink)
                        if let badge {
                            Text(badge)
                                .font(.dm(.caption2).weight(.heavy))
                                .foregroundStyle(Color.onaccent)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.accent, in: .rect(cornerRadius: 6))
                        }
                    }
                    Text(detail).font(.dm(.caption)).foregroundStyle(.muted)
                }
                Spacer()
                Text(price).font(.serif(.title3)).foregroundStyle(.ink)
            }
            .padding(12)
            .background(Color.surface, in: .rect(cornerRadius: StyleC.radius))
            .overlay(RoundedRectangle(cornerRadius: StyleC.radius)
                .strokeBorder(selected ? Color.accentline : Color.linestrong, lineWidth: selected ? 2 : StyleC.border))
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: Trial started

struct TrialStartedView: View {
    var stub = PlusStub.sample(now: .now)
    var done: () -> Void

    var body: some View {
        let end = Plus.trialEnd(start: .now, bonusWeeks: 0)
        PlusScreen(band: PlusBand(title: "You're in")) {
            Text("Your 2-week trial has started").font(.serif(.title)).foregroundStyle(.ink)
            VStack(spacing: 2) {
                PlusRow(title: "Trial ends", value: end.formatted(.dateTime.day().month(.abbreviated)))
                PlusRow(title: "Then", value: "\(Plus.price(Plus.yearlyPence)) a year")
                PlusRow(title: "We'll remind you", value: "2 days before")
            }
            .styleCCard()
            Text("The free tier stays free whatever you choose. After the trial, plans, recipes and scans are paused until you subscribe.")
                .font(.dm(.footnote)).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("WANT LONGER?")
                PlusRow(title: "Invite a friend: +1 week each", value: "Up to +\(Plus.maxBonusWeeks) weeks")
                NavigationLink { InviteFriendsView(stub: stub) } label: {
                    Label("Invite a friend", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.styleCOutline)
            }
            .styleCCard()
        } footer: {
            Button(action: done) { Text("Start planning").frame(maxWidth: .infinity) }.buttonStyle(.styleCFilled)
        }
    }
}

// MARK: Settings: Subscription

struct SubscriptionView: View {
    var stub = PlusStub.sample(now: .now)
    @Environment(\.dismiss) private var dismiss
    @State private var paywall = false

    var body: some View {
        let bonus = Plus.bonusWeeks(stub.friends)
        let end = Plus.trialEnd(start: stub.trialStart, bonusWeeks: bonus)
        let left = Plus.daysLeft(until: end)
        let length = Plus.trialDays + bonus * 7
        NavigationStack {
            PlusScreen(band: PlusBand(title: "Subscription", leading: ("Settings", { dismiss() }))) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(left) day\(left == 1 ? "" : "s") left").font(.serif(.largeTitle)).foregroundStyle(.ink)
                    Text("Free trial ends \(end.formatted(.dateTime.day().month(.abbreviated)))").font(.dm(.footnote)).foregroundStyle(.muted)
                    Progress(label: "Trial", valueText: "day \(length - left) of \(length)",
                             fraction: Double(length - left) / Double(max(1, length)))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .styleCCard()
                VStack(alignment: .leading, spacing: 2) {
                    sectionLabel("HOUSEHOLD")
                    PlusRow(title: "You", value: "Plus")
                    PlusRow(title: "Partner", detail: "Shares your plan", value: "Joined")
                }
                .styleCCard()
                VStack(spacing: 2) {
                    PlusRow(title: "Free weeks from friends", value: "+\(bonus) week\(bonus == 1 ? "" : "s")")
                    PlusRow(title: "Friends who count", value: "\(stub.friends.filter(\.counts).count) of \(Plus.maxBonusWeeks)")
                }
                .styleCCard()
                NavigationLink { AllowanceView(stub: stub) } label: {
                    Label("Plus allowance", systemImage: "gauge.with.dots.needle.50percent").frame(maxWidth: .infinity)
                }
                .buttonStyle(.styleCOutline)
                Button { paywall = true } label: {
                    Label("Subscribe now", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.styleCOutline)
                Text("Manage or cancel in your Apple ID settings.").font(.dm(.footnote)).foregroundStyle(.muted)
            } footer: {
                NavigationLink { InviteFriendsView(stub: stub) } label: {
                    Label("Invite friends, add days", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.styleCFilled)
            }
            .sheet(isPresented: $paywall) { PaywallView() }
        }
    }
}

// MARK: Invite friends

struct InviteFriendsView: View {
    var stub: PlusStub
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        let earned = Plus.bonusWeeks(stub.friends)
        PlusScreen(band: PlusBand(title: "Invite friends", leading: ("Back", { dismiss() }))) {
            Text("Give a friend \(Plus.friendWeeks) weeks, get a week for each who joins")
                .font(.serif(.title)).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
            Text("A friend counts once they have logged something for \(Plus.daysToCount) days. You can earn up to \(Plus.maxBonusWeeks) extra weeks.")
                .font(.dm(.footnote)).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    sectionLabel("YOUR LINK")
                    Text(stub.link).font(.dm(.subheadline).weight(.bold)).foregroundStyle(.ink).textSelection(.enabled)
                }
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = "https://" + stub.link
                    copied = true
                }
                .buttonStyle(.styleCOutline)
            }
            .styleCCard()
            VStack(alignment: .leading, spacing: 2) {
                sectionLabel("YOUR FRIENDS")
                ForEach(stub.friends) { friend in
                    PlusRow(title: friend.name, detail: friend.counts ? "+\(Plus.weeksPerFriend) week" : "Waiting", value: friend.stateText)
                }
            }
            .styleCCard()
            Progress(label: "Weeks earned", valueText: "\(earned) of \(Plus.maxBonusWeeks)",
                     fraction: Double(earned) / Double(Plus.maxBonusWeeks))
        } footer: {
            ShareLink(item: URL(string: "https://" + stub.link)!,
                      message: Text("\(Plus.friendWeeks) weeks of Stockfit Plus, free")) {
                Label("Share my link", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.styleCFilled)
        }
    }
}

// MARK: A friend opens the link

struct FriendWelcomeView: View {
    var stub = PlusStub.sample(now: .now)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlusScreen(band: PlusBand(title: "Welcome", leading: ("Close", { dismiss() }))) {
            HStack(spacing: 12) {
                StockfitMark()
                Text("\(stub.inviter) invited you").font(.serif(.title2)).foregroundStyle(.ink)
            }
            Text("\(Plus.friendWeeks) weeks of Stockfit Plus, free").font(.serif(.title)).foregroundStyle(.ink)
            VStack(alignment: .leading, spacing: 8) {
                Tick(text: "Plan, cook and train in one place")
                Tick(text: "Calories that follow your Watch")
                Tick(text: "Cancel any time")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard()
            Text("Your trial starts when you open the app. After it, \(Plus.price(Plus.yearlyPence)) a year unless you cancel. Your invite is only counted once you have logged for \(Plus.daysToCount) days.")
                .font(.dm(.footnote)).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button { dismiss() } label: { Text("Accept \(Plus.friendWeeks) free weeks").frame(maxWidth: .infinity) }
                .buttonStyle(.styleCFilled)
        }
    }
}

// MARK: Fair use

struct AllowanceView: View {
    var stub: PlusStub
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let fraction = Double(stub.usedTotal) / Double(Plus.monthlyAllowance)
        PlusScreen(band: PlusBand(title: "Plus allowance", leading: ("Back", { dismiss() }))) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(stub.usedTotal) of \(Plus.monthlyAllowance)").font(.serif(.largeTitle)).foregroundStyle(.ink)
                Text("AI actions used this month, resets on the 1st").font(.dm(.footnote)).foregroundStyle(.muted)
                Progress(label: "Used", valueText: "\(Int((fraction * 100).rounded()))%", fraction: fraction)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard()
            Text("\(Plus.monthlyAllowance) a month is about three times what most households use. No extra charge, ever. Searching, logging and your larder keep working after the limit.")
                .font(.dm(.footnote)).foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                ForEach(stub.used, id: \.0) { item in PlusRow(title: item.0, value: item.1.formatted()) }
            }
            .styleCCard()
        } footer: {
            EmptyView()
        }
    }
}

#Preview("Paywall, light") { PaywallView().preferredColorScheme(.light) }
#Preview("Paywall, dark") { PaywallView().preferredColorScheme(.dark) }
#Preview("Subscription, light") { SubscriptionView().preferredColorScheme(.light) }
#Preview("Subscription, dark") { SubscriptionView().preferredColorScheme(.dark) }
#Preview("Invite") { NavigationStack { InviteFriendsView(stub: .sample()) } }
#Preview("Friend") { NavigationStack { FriendWelcomeView() } }
#Preview("Allowance") { NavigationStack { AllowanceView(stub: .sample()) } }
#Preview("Trial started") { NavigationStack { TrialStartedView(done: {}) } }
