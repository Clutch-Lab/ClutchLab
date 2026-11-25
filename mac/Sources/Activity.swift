import SwiftUI
import Charts

// MARK: - A period of activity (shared by the page and the share card)

struct Bucket: Identifiable { let id: Int; let k: String?; let n: Int; let ship: Int; let future: Bool; let label: String }

struct Period {
    var pill = "", date = "", unit = "day"
    var buckets: [Bucket] = []
    var startLabel = "", endLabel = ""
    var prompts = 0, activeDays = 0, ships = 0, projects = 0, longest = 0, sessions = 0
    var bestHour = ""
}

func hourName(_ h: Int) -> String {
    var c = DateComponents(); c.hour = h
    return (Calendar.current.date(from: c) ?? Date()).formatted(.dateTime.hour())
}

/// When someone is most focused: their busiest 3-hour stretch of the day, from every prompt Claude Code still keeps.
struct FocusStats {
    let hours: [Int], weekdays: [Int]
    let start: Int, len = 3          // the focus window starts at this hour (wraps past midnight)
    let total: Int, inWindow: Int, peak: Int, bestDay: Int
    let since: String                // "Oct 27": the oldest day counted

    init?(_ a: ActivityData) {
        let h = a.hours.count == 24 ? a.hours : Array(repeating: 0, count: 24)
        let total = h.reduce(0, +)
        guard total > 0 else { return nil }
        hours = h; weekdays = a.weekdays.count == 7 ? a.weekdays : Array(repeating: 0, count: 7); self.total = total
        let sum: (Int) -> Int = { s in (0..<3).reduce(0) { $0 + h[(s + $1) % 24] } }
        let best = (0..<24).max { sum($0) < sum($1) || (sum($0) == sum($1) && $0 > $1) } ?? 0
        start = best; inWindow = sum(best)
        peak = h.firstIndex(of: h.max() ?? 0) ?? 0
        bestDay = weekdays.firstIndex(of: weekdays.max() ?? 0) ?? 0
        let oldest = a.days.filter { $0.value.n > 0 }.keys.min().flatMap { Activity.dayFmt.date(from: $0) }
        since = oldest.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
    }

    func inside(_ hour: Int) -> Bool { (hour - start + 24) % 24 < len }
    var share: Int { Int((Double(inWindow) / Double(max(1, total)) * 100).rounded()) }
    /// "10 PM – 1 AM"
    var range: String { "\(hourName(start)) – \(hourName((start + len) % 24))" }
    var dayName: String { ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][bestDay] }
    /// Named by the middle of the window.
    var persona: (emoji: String, name: String, short: String) {
        switch (start + 1) % 24 {
        case 5...8: return ("🐦", "Early bird", "early bird")
        case 9...11: return ("☕️", "Morning person", "morning person")
        case 12...16: return ("🌤️", "Afternoon flow", "afternoon builder")
        case 17...20: return ("🌆", "Evening builder", "evening builder")
        default: return ("🦉", "Night owl", "night owl")
        }
    }
}

/// Timeframes everyone can fill (Claude Code keeps 30 days by default): 30d, 7d, yesterday (and today).
func makePeriod(_ a: ActivityData, tf: String, cwdOf: (String) -> String?) -> Period {
    let cal = Calendar.current, today = a.today
    let md: (Date) -> String = { $0.formatted(.dateTime.month(.abbreviated).day()) }
    var p = Period()
    var start = today, end = today
    switch tf {
    case "7d": start = cal.date(byAdding: .day, value: -6, to: today)!; p.unit = "day"; p.pill = "Last 7 days"; p.date = "\(md(start)) – \(md(today))"
    case "yesterday": start = cal.date(byAdding: .day, value: -1, to: today)!; end = start; p.unit = "hour"; p.pill = "Yesterday"; p.date = start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    case "today": p.unit = "hour"; p.pill = "Today"; p.date = today.formatted(.dateTime.month(.abbreviated).day().year())
    default: start = cal.date(byAdding: .day, value: -29, to: today)!; p.unit = "day"; p.pill = "Last 30 days"; p.date = "\(md(start)) – \(md(today))"
    }
    var dayList: [(k: String, n: Int, sessions: Set<String>, ship: Int)] = []
    var d = start
    while d <= end && d <= today {
        let k = Activity.key(d)
        dayList.append((k, a.days[k]?.n ?? 0, a.days[k]?.sessions ?? [], a.ships[k] ?? 0))
        d = cal.date(byAdding: .day, value: 1, to: d)!
    }
    if p.unit == "hour" {
        let hours = tf == "yesterday" ? a.hoursYesterday : a.hoursToday
        let nowH = cal.component(.hour, from: Date())
        p.buckets = hours.enumerated().map { Bucket(id: $0.offset, k: nil, n: $0.element, ship: 0, future: tf != "yesterday" && $0.offset > nowH, label: hourName($0.offset)) }
        p.startLabel = "12 AM"; p.endLabel = "11 PM"
        if let m = hours.max(), m > 0, let i = hours.firstIndex(of: m) { p.bestHour = hourName(i) }
    } else {
        var i = 0; d = start
        while d <= end {
            let k = Activity.key(d)
            p.buckets.append(Bucket(id: i, k: k, n: a.days[k]?.n ?? 0, ship: a.ships[k] ?? 0, future: d > today, label: d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())))
            i += 1; d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        p.startLabel = md(start); p.endLabel = "Today"
    }
    let active = dayList.filter { $0.n > 0 }
    var run = 0
    for x in dayList { run = x.n > 0 ? run + 1 : 0; p.longest = max(p.longest, run) }
    p.prompts = dayList.reduce(0) { $0 + $1.n }
    p.activeDays = active.count
    p.ships = dayList.reduce(0) { $0 + $1.ship }
    let sids = active.reduce(into: Set<String>()) { $0.formUnion($1.sessions) }
    p.sessions = sids.count
    p.projects = Set(sids.compactMap(cwdOf)).count
    return p
}

// MARK: - The page

struct ActivityView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("activityTf") private var tf = "30d"
    @AppStorage("chartStyle") private var style = "bars"
    @State private var showRetention = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button { model.sheet = .settings } label: { Avatar(size: 30) }.buttonStyle(.plain).help("Your avatar. Change it in Settings.")
                    Text("Your activity").font(.display(19, .heavy)).kerning(-0.4)
                    Label("Only you can see this", systemImage: "lock.fill").font(.system(size: 12, weight: .semibold)).foregroundColor(T.muted)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(T.panel2)).overlay(Capsule().stroke(T.line, lineWidth: 1))
                        .help("Made on your Mac from your own history. Nothing here is shared unless you choose to.")
                    Spacer()
                    PrimaryButton(label: "Share", icon: "arrowshape.turn.up.right") { model.sheet = .share(nil) }
                }
                .padding(.top, 16)
                if let a = model.activity {
                    let cwdOf: (String) -> String? = { id in model.all.first { $0.id == id }?.cwd }
                    let p = makePeriod(a, tf: tf, cwdOf: cwdOf)
                    RhythmCards(a: a)
                    ActivityPanel(a: a, p: p, tf: $tf, style: $style)
                    ProjectActivity(a: a, p: p, tf: tf)
                    RetentionNote(a: a, open: $showRetention)
                    if let day = model.activityDay, let rec = a.days[day] {
                        let date = Activity.dayFmt.date(from: day) ?? Date()
                        Plate(label: "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())) · \(rec.n) prompt\(rec.n == 1 ? "" : "s")", count: model.daySessions.count)
                        ForEach(model.daySessions) { s in SessionCard(s: s) }
                    }
                } else {
                    VStack(spacing: 10) {
                        Text("Adding up your history…").font(.system(size: 15, weight: .semibold))
                        if let p = model.loadProgress {
                            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(T.text).frame(width: 260)
                            Text("\(p.done) of \(p.total) sessions").font(.mono(12)).foregroundColor(T.muted)
                        } else {
                            ProgressView().progressViewStyle(.linear).tint(T.text).frame(width: 260)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, 26).padding(.bottom, 60)
        }
        .onAppear { model.loadActivity() }
    }
}

struct RhythmCards: View {
    let a: ActivityData
    var body: some View {
        let busy = a.weekdays.firstIndex(of: a.weekdays.max() ?? 0) ?? 0
        let h = a.hours.firstIndex(of: a.hours.max() ?? 0) ?? 0
        let part = h < 5 ? "late night" : h < 12 ? "morning" : h < 17 ? "afternoon" : h < 21 ? "evening" : "late night"
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        HStack(spacing: 12) {
            card("Busiest day", Text(names[busy]), values: a.weekdays, on: busy, labels: ["M", "T", "W", "T", "F", "S", "S"], gap: 4)
            card("Peak hours", Text(hourName(h)) + Text(" " + part).font(.system(size: 20, design: .serif).italic()).foregroundColor(T.muted),
                 values: a.hours, on: h, labels: ["12a", "6a", "12p", "6p", "11p"], gap: 2)
        }
    }
    func card(_ k: String, _ v: Text, values: [Int], on: Int, labels: [String], gap: CGFloat) -> some View {
        let m = max(1, values.max() ?? 1)
        return VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.system(size: 12, weight: .semibold)).foregroundColor(T.muted)
            v.font(.system(size: 24, weight: .heavy)).kerning(-0.5)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(values.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: gap == 4 ? 4 : 2).fill(i == on ? Color.gold : T.line)
                        .frame(height: max(46 * (gap == 4 ? 0.08 : 0.06), 46 * CGFloat(values[i]) / CGFloat(m)))
                }
            }
            .frame(height: 46).padding(.top, 8)
            HStack { ForEach(labels.indices, id: \.self) { i in Text(labels[i]); if i < labels.count - 1 { Spacer() } } }
                .font(.system(size: 10.5, weight: .medium)).foregroundColor(T.muted).padding(.top, 4)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(T.panel))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(T.line, lineWidth: 1))
    }
}

/// The dark chart panel: timeframe tabs, the big number, the chart, and the stats row.
struct ActivityPanel: View {
    @EnvironmentObject var model: AppModel
    let a: ActivityData, p: Period
    @Binding var tf: String
    @Binding var style: String
    var body: some View {
        let when = ["30d": "in the last 30 days", "7d": "in the last 7 days", "yesterday": "yesterday", "today": "today"][tf] ?? ""
        let oneDay = tf == "yesterday" || tf == "today"
        let stats: [(String, String)] = oneDay
            ? [("Sessions", "\(p.sessions)"), ("Projects", "\(p.projects)"), ("Shipped", "\(p.ships)"), ("Busiest hour", p.bestHour.isEmpty ? "—" : p.bestHour), ("Streak", "\(a.streak)d")]
            : [("Active days", "\(p.activeDays)"), ("Shipped", "\(p.ships)"), ("Projects", "\(p.projects)"), ("Sessions", "\(p.sessions)"), ("Best streak", "\(p.longest)d")]
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DarkTabs(options: [("30d", "Last 30 days"), ("7d", "Last 7 days"), ("yesterday", "Yesterday")], value: tf) { tf = $0; model.activityDay = nil }
                Spacer()
                DarkTabs(options: [("bars", "Bars"), ("line", "Line")], value: style) { style = $0 }
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Prompts \(when)").font(.system(size: 13, weight: .semibold)).foregroundColor(Color(hex: "#a1a1a6"))
                    (Text(p.prompts.formatted()).font(.system(size: 46, weight: .heavy)).kerning(-1.2).foregroundColor(.gold)
                     + Text(" prompt\(p.prompts == 1 ? "" : "s")").font(.system(size: 32, design: .serif).italic()).foregroundColor(Color(hex: "#f5f5f4")))
                }
                Spacer()
                Text(p.date).font(.system(size: 13, weight: .medium)).foregroundColor(Color(hex: "#8e8e93")).padding(.bottom, 8)
            }
            .padding(.horizontal, 4).padding(.top, 18)
            PeriodChart(p: p, style: style, selected: model.activityDay, marker: (model.settings["shipEmoji"] as? String)) { k in
                model.activityDay = model.activityDay == k ? nil : k
            }
            .frame(height: 230).padding(.top, 8)
            HStack(spacing: 0) {
                ForEach(stats.indices, id: \.self) { i in
                    VStack(spacing: 3) {
                        Text(stats[i].0).font(.system(size: 12, weight: .medium)).foregroundColor(Color(hex: "#8e8e93")).lineLimit(1)
                        Text(stats[i].1).font(.system(size: 19, weight: .bold)).foregroundColor(Color(hex: "#f5f5f4"))
                    }
                    .frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 6)
                    .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(Color.white.opacity(0.09)).frame(width: 1) } }
                }
            }
            .overlay(Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1), alignment: .top)
            .padding(.top, 10)
            HStack(spacing: 6) {
                if p.ships > 0 { Circle().fill(Color(hex: "#f5f5f4")!).frame(width: 8, height: 8); Text("a day you shipped to GitHub ·") }
                Text(p.unit == "day" ? "Click a day to see what you worked on" : "Hover for details")
            }
            .font(.system(size: 12, weight: .medium)).foregroundColor(Color(hex: "#8e8e93")).padding(.top, 8)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
        .background(
            RoundedRectangle(cornerRadius: 24).fill(LinearGradient(colors: [Color(hex: "#18181c")!, Color(hex: "#0d0d10")!], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
        .environment(\.colorScheme, .dark)
    }
}

struct DarkTabs: View {
    let options: [(String, String)], value: String, pick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { o in
                Button { pick(o.0) } label: {
                    Text(o.1).font(.system(size: 12.5, weight: .semibold)).foregroundColor(value == o.0 ? .white : Color(hex: "#a1a1a6")).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(value == o.0 ? Color.white.opacity(0.12) : .clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// Bars or a smooth line (Swift Charts), square-root scale so quiet days still show; ship days get a dot or your emoji.
struct PeriodChart: View {
    let p: Period, style: String, selected: String?
    var marker: String? = nil
    let pick: (String) -> Void
    @State private var hover: Int?
    var body: some View {
        GeometryReader { g in chart(barWidth: max(2, g.size.width / CGFloat(max(1, p.buckets.count)) * (p.buckets.count > 60 ? 0.62 : 0.55))) }
    }
    @ViewBuilder func chart(barWidth bw: CGFloat) -> some View {
        let maxN = max(1, p.buckets.map(\.n).max() ?? 1)
        let past = p.buckets.filter { !$0.future }
        Chart {
            if style == "line" {
                ForEach(past) { b in
                    AreaMark(x: .value("i", b.id), y: .value("n", b.n))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [Color.gold.opacity(0.32), Color.gold.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("i", b.id), y: .value("n", b.n))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.gold)
                        .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }
                if let last = past.last {
                    PointMark(x: .value("i", last.id), y: .value("n", last.n)).symbolSize(110).foregroundStyle(Color(hex: "#0d0d10")!)
                    PointMark(x: .value("i", last.id), y: .value("n", last.n)).symbolSize(40).foregroundStyle(Color.gold)
                }
            } else {
                ForEach(p.buckets) { b in
                    if b.future {
                        BarMark(x: .value("i", b.id), yStart: .value("n", 0), yEnd: .value("n", Double(maxN) * 0.004), width: .fixed(bw))
                            .foregroundStyle(Color(hex: "#232327")!).clipShape(Capsule())
                    } else if b.n == 0 {
                        BarMark(x: .value("i", b.id), yStart: .value("n", 0), yEnd: .value("n", Double(maxN) * 0.006), width: .fixed(bw))
                            .foregroundStyle(Color(hex: "#2a2a30")!).clipShape(Capsule())
                    } else {
                        BarMark(x: .value("i", b.id), y: .value("n", b.n), width: .fixed(bw))
                            .foregroundStyle(b.k != nil && b.k == selected ? AnyShapeStyle(Color(hex: "#f5f5f4")!)
                                             : AnyShapeStyle(LinearGradient(colors: [Color.gold, Color.gold.opacity(0.22)], startPoint: .top, endPoint: .bottom)))
                            .cornerRadius(5)
                            .opacity(hover == b.id ? 0.8 : 1)
                    }
                }
            }
            ForEach(past.filter { $0.ship > 0 }) { b in
                PointMark(x: .value("i", b.id), y: .value("n", b.n))
                    .symbolSize(0)
                    .annotation(position: .top, spacing: 8) {
                        if let m = marker, !m.isEmpty { Text(m).font(.system(size: 14)) }
                        else { Circle().fill(Color(hex: "#f5f5f4")!).frame(width: 9, height: 9) }
                    }
            }
            if let h = hover, let b = p.buckets.first(where: { $0.id == h }) {
                RuleMark(x: .value("i", b.id))
                    .foregroundStyle(Color.white.opacity(0.3)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .annotation(position: .top, alignment: .center, spacing: 0) {
                        VStack(spacing: 2) {
                            Text(b.label).font(.system(size: 11, weight: .semibold))
                            Text("\(b.n) prompt\(b.n == 1 ? "" : "s")" + (b.ship > 0 ? " · shipped \(b.ship)×" : "")).font(.system(size: 11))
                        }
                        .foregroundColor(Color(hex: "#111")).padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.gold))
                    }
            }
        }
        .chartYScale(domain: 0...Double(maxN) * 1.12, type: .squareRoot)
        .chartXScale(domain: -0.6...Double(max(1, p.buckets.count)) - 0.4)
        .chartXAxis {
            AxisMarks(values: [0, max(0, p.buckets.count - 1)]) { v in
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : .topTrailing) {
                    Text(v.index == 0 ? p.startLabel : p.endLabel).font(.system(size: 12, weight: .medium)).foregroundColor(Color(hex: "#8e8e93"))
                }
            }
        }
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.background(Color.clear) }
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            if let x: Double = proxy.value(atX: pt.x - g[proxy.plotAreaFrame].origin.x) {
                                let i = Int(x.rounded())
                                hover = p.buckets.indices.contains(i) ? i : nil
                            }
                        case .ended: hover = nil
                        }
                    }
                    .onTapGesture { pt in
                        if let x: Double = proxy.value(atX: pt.x - g[proxy.plotAreaFrame].origin.x) {
                            let i = Int(x.rounded())
                            if p.buckets.indices.contains(i), let k = p.buckets[i].k, !p.buckets[i].future { pick(k) }
                        }
                    }
            }
        }
    }
}

struct RetentionNote: View {
    @EnvironmentObject var model: AppModel
    let a: ActivityData
    @Binding var open: Bool
    @State private var days = 365
    /// A command people paste into Terminal themselves (Clutch Lab never changes this setting). It backs up the
    /// file first, creates it if missing, and changes only cleanupPeriodDays.
    var command: String {
        "(mkdir -p ~/.claude && cd ~/.claude && touch settings.json && cp settings.json settings.backup.json && if [ -z \"$(tr -d '{} \\n\\t\\r' < settings.json)\" ]; then echo '{\"cleanupPeriodDays\": \(days)}' > settings.json; else plutil -replace cleanupPeriodDays -integer \(days) settings.json; fi && echo 'Done. Claude Code will keep \(days) days of history.')"
    }
    var body: some View {
        let who = a.retentionBy == "organization" ? "your organization’s Claude Code setting" : a.retentionBy == "you" ? "your Claude Code setting" : "Claude Code’s default"
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock").font(.system(size: 11, weight: .semibold))
                (Text("On this Mac only · history kept ") + Text(a.retentionDays > 0 ? "\(a.retentionDays) days" : "forever").bold().foregroundColor(T.text) + Text(" by \(who)"))
                Button { open.toggle() } label: {
                    Text("i").font(.system(size: 11, weight: .bold, design: .serif)).frame(width: 18, height: 18)
                        .background(Circle().fill(open ? T.text : T.panel2)).foregroundColor(open ? T.panel : T.muted)
                        .overlay(Circle().stroke(T.line, lineWidth: 1))
                }.buttonStyle(.plain).help("How to change this")
            }
            .font(.system(size: 12, weight: .medium)).foregroundColor(T.muted)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your conversations never leave this Mac.").font(.system(size: 12.5, weight: .bold))
                    Text("Clutch Lab shows you the history Claude Code already saves here, and never changes how long that is.").font(.system(size: 12.5))
                    if a.retentionBy == "organization" {
                        Text("Your organization sets this in Claude Code, so it can’t be changed here.").font(.system(size: 12)).foregroundColor(T.muted)
                    } else {
                        Text("Want Claude Code to keep more? Pick how long, then paste the command into Terminal and press Return.")
                            .font(.system(size: 12)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Segmented(options: [(90, "90 days"), (180, "6 months"), (365, "1 year")].map { ("\($0.0)", $0.1) }, value: "\(days)") { days = Int($0) ?? 365 }
                            PrimaryButton(label: "Copy command", icon: "doc.on.doc") {
                                model.copy(command, "Copied. Paste it in Terminal and press Return")
                            }
                        }
                        Text("Clutch Lab updates this as soon as you run it. It saves a backup of your settings first. Claude Code’s default is 30 days, and sessions it already cleaned up can’t come back.")
                            .font(.system(size: 11.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14).frame(maxWidth: 460, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(T.panel))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.line, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}


// MARK: - Your projects in this period, each shareable

struct ProjectActivity: View {
    @EnvironmentObject var model: AppModel
    let a: ActivityData, p: Period, tf: String
    var body: some View {
        // the days in the chosen period (Yesterday = one day)
        let keys: [String] = p.unit == "hour"
            ? [Activity.key(Calendar.current.date(byAdding: .day, value: tf == "yesterday" ? -1 : 0, to: a.today)!)]
            : p.buckets.filter { !$0.future }.compactMap(\.k)
        let cwds = Set(model.all.map(\.cwd))
        let rows: [Row] = a.projectDays.compactMap { cwd, days in
            let series = keys.map { days[$0] ?? 0 }
            let prompts = series.reduce(0, +)
            guard prompts > 0 else { return nil }
            let parent = cwds.filter { cwd.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            return Row(cwd: cwd, label: (parent.map { Names.project($0) + " › " } ?? "") + Names.project(cwd),
                       series: series, prompts: prompts, days: series.filter { $0 > 0 }.count,
                       ships: keys.reduce(0) { $0 + a.ships(day: $1, cwd: cwd, projects: cwds) })
        }.sorted { $0.prompts > $1.prompts }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Your projects").font(.display(16, .heavy)).kerning(-0.3)
                    Text(p.pill.lowercased()).font(.system(size: 12.5)).foregroundColor(T.muted)
                    Spacer()
                    Text("Share any project as its own card").font(.system(size: 12)).foregroundColor(T.muted)
                }
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.cwd) { i, r in
                        ProjectActivityRow(r: r, maxDay: rows.flatMap(\.series).max() ?? 1)
                        if i < rows.count - 1 { Rectangle().fill(T.line).frame(height: 1).padding(.leading, 52) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 18).fill(T.panel))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(T.line, lineWidth: 1))
            }
            .padding(.top, 6)
        }
    }
    struct Row { let cwd: String, label: String, series: [Int], prompts: Int, days: Int, ships: Int }
}

struct ProjectActivityRow: View {
    @EnvironmentObject var model: AppModel
    let r: ProjectActivity.Row, maxDay: Int
    @State private var hover = false
    var body: some View {
        HStack(spacing: 14) {
            ProjectIcon(cwd: r.cwd, name: Names.project(r.cwd), size: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.label).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    Text("\(r.prompts.formatted()) prompt\(r.prompts == 1 ? "" : "s") · \(r.days) day\(r.days == 1 ? "" : "s")")
                    if r.ships > 0 { HStack(spacing: 4) { Circle().fill(Color.gold).frame(width: 6, height: 6); Text("shipped \(r.ships)×") } }
                }
                .font(.system(size: 12)).foregroundColor(T.muted).lineLimit(1)
            }
            Spacer(minLength: 10)
            if r.series.count > 1 {
                HStack(alignment: .bottom, spacing: r.series.count > 14 ? 1.5 : 3) {
                    ForEach(r.series.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.5).fill(r.series[i] > 0 ? Color.gold : T.line)
                            .frame(width: r.series.count > 14 ? 3 : 6, height: r.series[i] > 0 ? max(4, 26 * (Double(r.series[i]) / Double(max(1, maxDay))).squareRoot()) : 2)
                    }
                }
                .frame(height: 26, alignment: .bottom)
            }
            Button { model.sheet = .share(r.cwd) } label: {
                Image(systemName: "arrowshape.turn.up.right").font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color(hex: "#9a6b00")).frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.gold.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.gold.opacity(0.4), lineWidth: 1))
            }.buttonStyle(.plain).help("Share \(Names.project(r.cwd)) as a card")
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(hover ? T.panel2.opacity(0.6) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { model.sidebar = .project(r.cwd) }
        .onHover { hover = $0 }
    }
}
