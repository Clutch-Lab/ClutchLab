import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Card look

struct CardTheme {
    let band, bandInk, bandMuted, card, card2, text, muted, accent, accentInk, glass, glassLine, quiet: Color
    static func named(_ n: String) -> CardTheme {
        switch n {
        case "cobalt": return CardTheme(band: Color(hex: "#4f63f0")!, bandInk: .white, bandMuted: .white.opacity(0.72), card: Color(hex: "#0b0c1a")!, card2: Color(hex: "#12142a")!,
                                        text: Color(hex: "#eef0ff")!, muted: Color(hex: "#8d93b8")!, accent: Color(hex: "#c9d1ff")!, accentInk: Color(hex: "#151a4a")!,
                                        glass: .white.opacity(0.05), glassLine: .white.opacity(0.10), quiet: Color(hex: "#262a48")!)
        case "ivory": return CardTheme(band: Color(hex: "#111111")!, bandInk: Color(hex: "#f4f2ee")!, bandMuted: Color(hex: "#f4f2ee")!.opacity(0.6), card: Color(hex: "#f8f5ef")!, card2: Color(hex: "#efe9df")!,
                                       text: Color(hex: "#111111")!, muted: Color(hex: "#7a7468")!, accent: Color(hex: "#b8860b")!, accentInk: .white,
                                       glass: Color(hex: "#111111")!.opacity(0.035), glassLine: Color(hex: "#111111")!.opacity(0.10), quiet: Color(hex: "#e2dbcf")!)
        default: return CardTheme(band: .gold, bandInk: Color(hex: "#111111")!, bandMuted: Color(hex: "#111111")!.opacity(0.62), card: Color(hex: "#0d0d10")!, card2: Color(hex: "#15151a")!,
                                  text: Color(hex: "#f5f5f4")!, muted: Color(hex: "#8e8e93")!, accent: .gold, accentInk: Color(hex: "#111111")!,
                                  glass: .white.opacity(0.045), glassLine: .white.opacity(0.09), quiet: Color(hex: "#2a2a30")!)
        }
    }
}

struct CardOptions {
    var kind = "activity"            // "activity" or "focus"
    var chart = "bars", tf = "30d", headline = "messages", theme = "midnight", name = "", avatar = "", marker = ""
    var photo: NSImage?
    // project cards
    var project: String?
    var by = "", projectEmoji = "", projectColor = Color.gold, projectInk = Color.white
    var logo: NSImage?
    // supporter badge (only set when you have one)
    var badge: License.Badge?, showBadge = true
}

/// Fine film grain: what makes flat color feel printed.
enum Grain {
    static let image: NSImage = {
        let n: Int = 160
        let count: Int = n * n
        var px = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            // the bitmap is premultiplied: color can't exceed alpha, or exports render it as harsh static
            let alpha: Int = 20
            let v: UInt8 = UInt8(Int.random(in: 0...255) * alpha / 255)
            let j: Int = i * 4
            px[j] = v; px[j + 1] = v; px[j + 2] = v; px[j + 3] = UInt8(alpha)
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32)!
        memcpy(rep.bitmapData!, px, px.count)
        let img = NSImage(size: NSSize(width: n, height: n)); img.addRepresentation(rep)
        return img
    }()
}

/// Smooth line that never overshoots (monotone cubic), same as the page.
func monoPath(_ xs: [CGFloat], _ ys: [CGFloat]) -> Path {
    var path = Path()
    let n = xs.count
    guard n > 0 else { return path }
    path.move(to: CGPoint(x: xs[0], y: ys[0]))
    if n == 1 { return path }
    var dx: [CGFloat] = [], sl: [CGFloat] = []
    for i in 0..<(n - 1) {
        let d: CGFloat = xs[i + 1] - xs[i]
        dx.append(d)
        let rise: CGFloat = ys[i + 1] - ys[i]
        sl.append(rise / (d == 0 ? 1 : d))
    }
    var m: [CGFloat] = []
    for i in 0..<n {
        if i == 0 { m.append(sl[0]) }
        else if i == n - 1 { m.append(sl[n - 2]) }
        else {
            let a: CGFloat = sl[i - 1], b: CGFloat = sl[i]
            m.append(a * b <= 0 ? 0 : (a + b) / 2)
        }
    }
    for i in 0..<n - 1 {
        if sl[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
        let a = m[i] / sl[i], b = m[i + 1] / sl[i], s = a * a + b * b
        if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * sl[i]; m[i + 1] = t * b * sl[i] }
    }
    for i in 0..<n - 1 {
        let h = dx[i] / 3
        path.addCurve(to: CGPoint(x: xs[i + 1], y: ys[i + 1]), control1: CGPoint(x: xs[i] + h, y: ys[i] + m[i] * h), control2: CGPoint(x: xs[i + 1] - h, y: ys[i + 1] - m[i + 1] * h))
    }
    return path
}

// MARK: - The card itself (1080 × 1350, sized for Instagram's feed)

struct ShareCardView: View {
    let p: Period, o: CardOptions, streakDays: Int
    var f: FocusStats? = nil
    var T0: CardTheme { CardTheme.named(o.theme) }
    var body: some View {
        let T = T0
        ZStack(alignment: .topLeading) {
            T.band
            Image(nsImage: Grain.image).resizable(resizingMode: .tile).opacity(0.6)
            // the card
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 46, style: .continuous).fill(LinearGradient(colors: [T.card2, T.card], startPoint: .top, endPoint: .bottom))
                Image(nsImage: Grain.image).resizable(resizingMode: .tile).opacity(0.5).clipShape(RoundedRectangle(cornerRadius: 46, style: .continuous))
                header(T).offset(x: 56, y: 56)
                if o.kind == "focus", let f {
                    focusTitle(T, f).frame(width: 908, alignment: .leading).offset(x: 56, y: 214)
                    FocusClock(f: f, T: T).frame(width: 450, height: 450).offset(x: 285, y: 434)
                    focusGlass(T, f).frame(width: 940, height: 170).offset(x: 40, y: 890)
                } else {
                    chart(T).frame(width: 940, height: 350).offset(x: 40, y: 250)
                    chartLabels(T).frame(width: 940).offset(x: 40, y: 615)
                    glass(T).frame(width: 940, height: 360).offset(x: 40, y: 690)
                }
            }
            .frame(width: 1020, height: 1088)
            .offset(x: 30, y: 30)
            // footer band
            HStack(alignment: .lastTextBaseline) {
                (Text("CLUTCH ").font(.system(size: 76, weight: .black)) + Text("lab").font(.system(size: 80, design: .serif).italic())).foregroundColor(T.bandInk)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Every Claude Code session,").font(.system(size: 28, weight: .medium)).foregroundColor(T.bandMuted)
                    Text("found in seconds").font(.system(size: 44, design: .serif).italic()).foregroundColor(T.bandInk)
                }
            }
            .frame(width: 968).offset(x: 56, y: 1170)
        }
        .frame(width: 1080, height: 1350)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    var displayName: String { let n = o.name.trimmingCharacters(in: .whitespaces); return n.isEmpty ? (o.project != nil ? "My project" : "Builder") : n }

    @ViewBuilder func avatar(_ T: CardTheme) -> some View {
        if o.project != nil {
            ZStack {
                if let logo = o.logo { Color.white; Image(nsImage: logo).resizable().scaledToFit() }
                else {
                    o.projectColor
                    if !o.projectEmoji.isEmpty { Text(o.projectEmoji).font(.system(size: 62)) }
                    else { Text(String(displayName.prefix(1)).uppercased()).font(.system(size: 54, weight: .heavy)).foregroundColor(o.projectInk) }
                }
            }
            .frame(width: 108, height: 108).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        } else {
            ZStack {
                if let ph = o.photo { Image(nsImage: ph).resizable().scaledToFill() }
                else {
                    T.accent
                    if !o.avatar.isEmpty { Text(o.avatar).font(.system(size: 60)) }
                    else { Text(String(displayName.prefix(1)).uppercased()).font(.system(size: 52, weight: .heavy)).foregroundColor(T.accentInk) }
                }
            }
            .frame(width: 108, height: 108).clipShape(Circle())
        }
    }

    func header(_ T: CardTheme) -> some View {
        HStack(alignment: .top, spacing: 24) {
            avatar(T)
            VStack(alignment: .leading, spacing: 12) {
                Text(String(displayName.prefix(22))).font(.system(size: 46, weight: .bold)).foregroundColor(T.text).lineLimit(1)
                HStack(spacing: 16) {
                    Text(o.kind == "focus" ? "Focus hours" : p.pill).font(.system(size: 26, weight: .semibold)).foregroundColor(T.accent)
                        .padding(.horizontal, 17).frame(height: 44).background(RoundedRectangle(cornerRadius: 10).fill(T.accent.opacity(0.15)))
                    if o.project != nil, !o.by.trimmingCharacters(in: .whitespaces).isEmpty {
                        HStack(spacing: 10) {
                            ZStack {
                                if let ph = o.photo { Image(nsImage: ph).resizable().scaledToFill() }
                                else { T.accent; Text(o.avatar.isEmpty ? String(o.by.prefix(1)).uppercased() : o.avatar).font(.system(size: 17, weight: .heavy)).foregroundColor(T.accentInk) }
                            }
                            .frame(width: 34, height: 34).clipShape(Circle()).overlay(Circle().stroke(T.card, lineWidth: 3))
                            Text("by \(String(o.by.trimmingCharacters(in: .whitespaces).prefix(20)))").font(.system(size: 26, weight: .medium)).foregroundColor(T.muted)
                        }
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 18) {
                Text(o.kind == "focus" ? (f.map { $0.since.isEmpty ? "" : "Since \($0.since)" } ?? "") : p.date).font(.system(size: 30, weight: .medium)).foregroundColor(T.muted)
                // Your supporter badge takes the app mark's spot (the footer already says Clutch Lab).
                if o.showBadge, let b = o.badge { SupporterBadge(badge: b, scale: 1.57) } else { AppMark(size: 48) }
            }
        }
        .frame(width: 908)
    }

    func chart(_ T: CardTheme) -> some View {
        Canvas { ctx, size in
            let B = p.buckets, n = max(1, B.count), maxN = CGFloat(max(1, B.map(\.n).max() ?? 1))
            let step = size.width / CGFloat(n), bw = step * (n > 60 ? 0.62 : 0.56), base = size.height
            let yOf: (Int) -> CGFloat = { base - (size.height - 100) * (CGFloat($0) / maxN).squareRoot() }
            if o.chart == "line" {
                let past = B.filter { !$0.future }
                let xs = past.map { CGFloat($0.id) * step + step / 2 }, ys = past.map { yOf($0.n) }
                if !xs.isEmpty {
                    var area = monoPath(xs, ys)
                    area.addLine(to: CGPoint(x: xs.last!, y: base)); area.addLine(to: CGPoint(x: xs[0], y: base)); area.closeSubpath()
                    ctx.fill(area, with: .linearGradient(Gradient(colors: [T.accent.opacity(0.33), T.accent.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: base)))
                    var glow = ctx; glow.addFilter(.shadow(color: T.accent, radius: 8))
                    glow.stroke(monoPath(xs, ys), with: .color(T.accent), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    let dot = Path(ellipseIn: CGRect(x: xs.last! - 11, y: ys.last! - 11, width: 22, height: 22))
                    ctx.fill(dot, with: .color(T.card)); ctx.stroke(dot, with: .color(T.accent), lineWidth: 5)
                }
            } else {
                for b in B where !b.future {
                    let x = CGFloat(b.id) * step + (step - bw) / 2
                    if b.n == 0 { ctx.fill(Path(roundedRect: CGRect(x: x, y: base - 6, width: bw, height: 6), cornerRadius: 3), with: .color(T.quiet)); continue }
                    let top = yOf(b.n)
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: top, width: bw, height: base - top), cornerRadius: min(8, bw / 2)),
                             with: .linearGradient(Gradient(colors: [T.accent, T.accent.opacity(0.25)]), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: base)))
                }
            }
            for b in B where b.future {
                ctx.fill(Path(roundedRect: CGRect(x: CGFloat(b.id) * step + (step - bw) / 2, y: base - 3, width: bw, height: 3), cornerRadius: 2), with: .color(T.quiet))
            }
            for b in B where b.ship > 0 && !b.future {
                let cx = CGFloat(b.id) * step + step / 2, top = (b.n > 0 ? yOf(b.n) : base) - 20
                if !o.marker.isEmpty { ctx.draw(Text(o.marker).font(.system(size: min(30, step * 0.9))), at: CGPoint(x: cx, y: top - 4)) }
                else { let r = min(7, step * 0.22); ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: top + 4 - r, width: 2 * r, height: 2 * r)), with: .color(T.text)) }
            }
            // data labels: with a week, every day's count sits on its bar; always, the busiest gets a tip
            let peak = B.filter { !$0.future && $0.n > 0 }.max { $0.n < $1.n }
            let aboveBar: (Bucket) -> CGFloat = { b in yOf(b.n) - (b.ship > 0 ? 44 : 14) }
            if n <= 7 {
                for b in B where !b.future && b.n > 0 && b.id != peak?.id {
                    ctx.draw(Text("\(b.n)").font(.system(size: 28, weight: .bold)).foregroundColor(T.text.opacity(0.85)),
                             at: CGPoint(x: CGFloat(b.id) * step + step / 2, y: aboveBar(b)), anchor: .bottom)
                }
            }
            if let b = peak {
                let when = p.unit == "hour" ? b.label : n <= 7 ? "prompts" : (b.label.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? b.label)
                let t = ctx.resolve(Text("\(b.n)").font(.system(size: 30, weight: .heavy)).foregroundColor(T.card)
                                    + Text(when.isEmpty ? "" : "  " + when).font(.system(size: 24, weight: .semibold)).foregroundColor(T.card.opacity(0.7)))
                let ts = t.measure(in: CGSize(width: 600, height: 100))
                let w = ts.width + 32, h = ts.height + 16
                let cx = CGFloat(b.id) * step + step / 2, bottom = aboveBar(b) - 10
                let x = min(max(0, cx - w / 2), size.width - w)
                let box = CGRect(x: x, y: bottom - h, width: w, height: h)
                var tip = Path(roundedRect: box, cornerRadius: h / 2)
                tip.move(to: CGPoint(x: cx - 9, y: box.maxY - 1)); tip.addLine(to: CGPoint(x: cx, y: box.maxY + 10)); tip.addLine(to: CGPoint(x: cx + 9, y: box.maxY - 1)); tip.closeSubpath()
                ctx.fill(tip, with: .color(T.text))
                ctx.draw(t, at: CGPoint(x: box.midX, y: box.midY))
            }
        }
    }

    @ViewBuilder func chartLabels(_ T: CardTheme) -> some View {
        if p.unit == "day" && p.buckets.count <= 7 {
            // a week: name each day under its bar
            HStack(spacing: 0) {
                ForEach(p.buckets) { b in
                    Text(b.id == p.buckets.count - 1 ? "Today" : String(b.label.split(separator: ",").first ?? ""))
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 24, weight: .medium)).foregroundColor(T.muted)
        } else {
        HStack {
            Text(p.startLabel)
            Spacer()
            if p.ships > 0 {
                HStack(spacing: 10) {
                    if !o.marker.isEmpty { Text(o.marker).font(.system(size: 22)) } else { Circle().fill(T.text).frame(width: 12, height: 12) }
                    Text("shipped")
                }
                Spacer()
            }
            Text(p.endLabel)
        }
        .font(.system(size: 24, weight: .medium)).foregroundColor(T.muted)
        }
    }

    func glass(_ T: CardTheme) -> some View {
        let when = ["30d": "in 30 days", "7d": "in 7 days", "yesterday": "yesterday", "today": "today"][o.tf] ?? ""
        let oneDay = o.tf == "yesterday" || o.tf == "today"
        let hl = oneDay && (o.headline == "days" || o.headline == "streak") ? "messages" : o.headline
        let heroes: [String: (String, String, String)] = [
            "messages": ("Prompts \(when)", p.prompts.formatted(), p.prompts == 1 ? "prompt" : "prompts"),
            "days": ("Days building \(when)", "\(p.activeDays)", p.activeDays == 1 ? "day" : "days"),
            "ships": ("Shipped \(when)", "\(p.ships)", p.ships == 1 ? "time" : "times"),
            "streak": ("Longest streak \(when)", "\(p.longest)", p.longest == 1 ? "day" : "days"),
        ]
        let (label, num, unit) = heroes[hl] ?? heroes["messages"]!
        typealias Stat = (String, String, String)
        let prompts: Stat = ("Prompts", p.prompts.formatted(), "messages")
        let shipped: [Stat] = p.ships > 0 ? [("Shipped", "\(p.ships)", "ships")] : []
        let projects: Stat = ("Projects", "\(p.projects)", "projects")
        let sessions: Stat = ("Sessions", "\(p.sessions)", "sessions")
        var pool: [Stat]
        if oneDay {
            let hour: [Stat] = p.bestHour.isEmpty ? [] : [("Busiest hour", p.bestHour, "hour")]
            pool = [prompts, sessions] + shipped + [projects] + hour
        } else {
            let days: Stat = ("Active days", "\(p.activeDays)", "days")
            let streak: Stat = ("Best streak", "\(p.longest)d", "streak")
            pool = [days, prompts] + shipped + [projects, sessions, streak]
        }
        pool = pool.filter { $0.2 != hl && !(o.project != nil && $0.2 == "projects") }
        let stats = Array(pool.prefix(3))
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text(label).font(.system(size: 32, weight: .semibold)).foregroundColor(T.text)
                    .overlay(alignment: .bottom) { Line().stroke(T.muted.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [2, 5])).frame(height: 2).offset(y: 10) }
                HStack(alignment: .lastTextBaseline, spacing: 22) {
                    Text(num).font(.system(size: 128, weight: .heavy)).foregroundColor(T.accent).kerning(-3)
                    Text(unit).font(.system(size: 84, design: .serif).italic()).foregroundColor(T.text)
                }
            }
            .frame(height: 250)
            Rectangle().fill(T.glassLine).frame(height: 2)
            HStack(spacing: 0) {
                ForEach(stats.indices, id: \.self) { i in
                    VStack(spacing: 14) {
                        Text(stats[i].0).font(.system(size: 26, weight: .medium)).foregroundColor(T.muted)
                        Text(stats[i].1).font(.system(size: 36, weight: .bold)).foregroundColor(T.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(T.glassLine).frame(width: 2) } }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(T.glass))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(T.glassLine, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }
}

extension ShareCardView {
    func focusTitle(_ T: CardTheme, _ f: FocusStats) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 26) {
                Text(f.persona.emoji).font(.system(size: 104))
                Text(f.persona.name).font(.system(size: 104, weight: .heavy)).kerning(-3).foregroundColor(T.text).lineLimit(1).minimumScaleFactor(0.6)
            }
            (Text("Most focused ").foregroundColor(T.muted) + Text(f.range).foregroundColor(T.accent).fontWeight(.bold))
                .font(.system(size: 44, design: .serif).italic())
        }
    }

    func focusGlass(_ T: CardTheme, _ f: FocusStats) -> some View {
        let stats: [(String, String)] = [("Peak hour", hourName(f.peak)), ("Best day", f.dayName), ("Share of prompts", "\(f.share)%")]
        return HStack(spacing: 0) {
            ForEach(stats.indices, id: \.self) { i in
                VStack(spacing: 14) {
                    Text(stats[i].0).font(.system(size: 26, weight: .medium)).foregroundColor(T.muted)
                    Text(stats[i].1).font(.system(size: 40, weight: .bold)).foregroundColor(T.text)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(T.glassLine).frame(width: 2) } }
            }
        }
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(T.glass))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(T.glassLine, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }
}

/// A 24-hour clock: one bar per hour on a full-length track (fuller = more prompts); the focus hours are bright.
struct FocusClock: View {
    let f: FocusStats, T: CardTheme
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rIn: CGFloat = size.width * 0.23, rMax: CGFloat = size.width * 0.47
            let r0 = rIn + 14
            let m = CGFloat(max(1, f.hours.max() ?? 1))
            let rad: (Double) -> Double = { ($0 * 15 - 90) * .pi / 180 }
            // the dial
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rIn, y: c.y - rIn, width: 2 * rIn, height: 2 * rIn)), with: .color(T.quiet), lineWidth: 2)
            // every hour gets a full-length track, so the clock keeps a clean round edge; the fill shows how busy it was
            let line = StrokeStyle(lineWidth: 13, lineCap: .round)
            for h in 0..<24 {
                let ang = rad(Double(h)), dir = CGPoint(x: cos(ang), y: sin(ang))
                let at: (CGFloat) -> CGPoint = { CGPoint(x: c.x + dir.x * $0, y: c.y + dir.y * $0) }
                let v = CGFloat(f.hours[h]) / m
                let on = f.inside(h)
                var track = Path(); track.move(to: at(r0)); track.addLine(to: at(rMax))
                ctx.stroke(track, with: .color(on ? T.accent.opacity(0.22) : T.quiet.opacity(0.7)), style: line)
                guard v > 0 else { continue }
                var bar = Path(); bar.move(to: at(r0)); bar.addLine(to: at(r0 + max(4, (rMax - r0) * v)))
                ctx.stroke(bar, with: .color(on ? T.accent : T.accent.opacity(0.42)), style: line)
            }
            // hour marks inside the dial
            for (h, label) in [(0, "12 AM"), (6, "6 AM"), (12, "12 PM"), (18, "6 PM")] {
                let ang = rad(Double(h)), r = rIn - 34
                ctx.draw(Text(label).font(.system(size: 19, weight: .semibold)).foregroundColor(f.inside(h) ? T.accent : T.muted),
                         at: CGPoint(x: c.x + cos(ang) * r, y: c.y + sin(ang) * r))
            }
            ctx.draw(Text(f.persona.emoji).font(.system(size: 50)), at: c)
        }
    }
}

struct Line: Shape { func path(in r: CGRect) -> Path { var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); return p } }

// MARK: - Where the card's photo and logos live (only on this Mac, readable by you only)

enum CardFiles {
    static let photo = Paths.data.appendingPathComponent("card-photo.jpg")
    static func logo(_ cwd: String) -> URL {
        var h: UInt64 = 1469598103934665603
        for b in cwd.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Paths.data.appendingPathComponent("logos/\(String(h, radix: 16)).png")
    }
    static func write(_ data: Data, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic); chmod(url.path, 0o600)
    }
    /// Pick an image (PNG, JPG, HEIC… macOS reads them all) and shrink it on this Mac.
    static func pickImage(size: CGFloat, square: Bool) -> (NSImage, Data)? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false; panel.message = "Choose an image. It stays on this Mac."
        guard panel.runModal() == .OK, let url = panel.url, let src = NSImage(contentsOf: url) else { return nil }
        return shrink(src, size: size, square: square)
    }
    /// Shrink any image to a small square: filled (photos) or fitted on white (logos).
    static func shrink(_ src: NSImage, size: CGFloat, square: Bool) -> (NSImage, Data)? {
        guard src.size.width > 0, src.size.height > 0 else { return nil }
        let out = NSImage(size: NSSize(width: size, height: size))
        out.lockFocus()
        if !square { NSColor.white.setFill(); NSRect(x: 0, y: 0, width: size, height: size).fill() }
        let s = square ? max(size / src.size.width, size / src.size.height) : min(size / src.size.width, size / src.size.height)
        let w = src.size.width * s, h = src.size.height * s
        src.draw(in: NSRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: square ? .jpeg : .png, properties: square ? [.compressionFactor: 0.86] : [:]) else { return nil }
        return (out, data)
    }
}

// MARK: - Drop zone: a clearly marked box you can drag a picture onto, or click to choose a file

struct DropZone<Preview: View>: View {
    let title: String                  // e.g. "Drag a photo here"
    let hasPicture: Bool
    let size: CGFloat, square: Bool    // how the picture is shrunk (square = filled photo, else logo fitted on white)
    var circle = false
    var onRemove: (() -> Void)? = nil
    @ViewBuilder var preview: () -> Preview
    let onImage: ((NSImage, Data)) -> Void
    @State private var over = false
    @State private var hover = false
    var body: some View {
        HStack(spacing: 12) {
            preview().frame(width: 48, height: 48)
                .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
            VStack(alignment: .leading, spacing: 2) {
                Text(over ? "Drop it to use it" : hasPicture ? "Drag a new picture here to replace it" : title)
                    .font(.system(size: 13, weight: .semibold))
                Text("or click to choose a file · PNG, JPG, HEIC").font(.system(size: 11.5)).foregroundColor(T.muted)
            }
            Spacer(minLength: 6)
            if hasPicture, let onRemove, !over {
                Button("Remove", action: onRemove).buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundColor(T.muted)
            } else {
                Image(systemName: over ? "arrow.down.circle.fill" : "square.and.arrow.down").font(.system(size: 17)).foregroundColor(over ? .gold : T.muted)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(over ? Color.gold.opacity(0.14) : hover ? T.panel2 : T.panel2.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(over ? Color.gold : T.lineStrong, style: StrokeStyle(lineWidth: over ? 2 : 1.3, dash: [6, 4])))
        .contentShape(Rectangle())
        .onTapGesture { if let pic = CardFiles.pickImage(size: size, square: square) { onImage(pic) } }
        .onHover { hover = $0; if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .onDrop(of: [.fileURL, .image], isTargeted: $over) { providers in
            guard let p = providers.first else { return false }
            let done: (NSImage?) -> Void = { img in
                DispatchQueue.main.async { if let img, let pic = CardFiles.shrink(img, size: size, square: square) { onImage(pic) } }
            }
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in done(url.flatMap { NSImage(contentsOf: $0) }) }
            } else {
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in done(d.flatMap { NSImage(data: $0) }) }
            }
            return true
        }
        .animation(.easeOut(duration: 0.12), value: over)
    }
}

// MARK: - The share dialog

struct ShareSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let project: String?
    @State private var o = CardOptions()
    @State private var data: ActivityData?
    @State private var loadedFor: String? = "-"
    @State private var currentProject: String?
    @State private var tip: String?                         // what to do next, shown in the sheet (toasts hide behind it)

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color(hex: "#ebe7df")!.opacity(0.6)
                if let p = period {
                    ShareCardView(p: p, o: o, streakDays: data?.streak ?? 0, f: focus)
                        .scaleEffect(440.0 / 1080.0)
                        .frame(width: 440, height: 550)
                        .shadow(color: .black.opacity(0.2), radius: 18, y: 10)
                } else { ProgressView() }
            }
            .frame(width: 500)
            Rectangle().fill(T.line).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView { controls.padding(20) }
                Rectangle().fill(T.line).frame(height: 1)
                footer.padding(16)
            }
            .frame(width: 440)
        }
        .frame(height: 680)
        .onAppear { currentProject = project; setup() }
    }

    /// Every project, even ones tucked inside a folded group in the sidebar. Nested ones read "Support Chops › Dispute App".
    var allProjects: [(path: String, label: String)] {
        var last: [String: Date] = [:]
        for s in model.all { last[s.cwd] = max(last[s.cwd] ?? .distantPast, s.updated ?? .distantPast) }
        let cwds = Array(last.keys)
        return cwds.sorted { last[$0]! > last[$1]! }.map { c in
            let parent = cwds.filter { c.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            return (c, (parent.map { Names.project($0) + " › " } ?? "") + Names.project(c))
        }
    }

    var focus: FocusStats? { data.flatMap(FocusStats.init) }

    var period: Period? { data.map { a in makePeriod(a, tf: o.tf, cwdOf: { id in model.all.first { $0.id == id }?.cwd }) } }

    func setup() {
        let d = UserDefaults.standard
        o.kind = d.string(forKey: "card.kind") ?? "activity"
        o.chart = d.string(forKey: "card.chart") ?? "bars"; o.tf = d.string(forKey: "activityTf") ?? "30d"
        o.headline = d.string(forKey: "card.headline") ?? "messages"; o.theme = d.string(forKey: "card.theme") ?? "midnight"
        o.avatar = d.string(forKey: "card.avatar") ?? ""; o.marker = d.string(forKey: "card.marker") ?? ""
        o.photo = model.photo
        o.badge = License.shared.isSupporter ? License.shared.badge : nil
        o.showBadge = d.object(forKey: "card.badge") as? Bool ?? true
        let me = d.string(forKey: "card.name") ?? ""
        if let p = currentProject {
            let i = model.icon(for: p, name: Names.project(p))
            o.project = p; o.by = me
            o.name = d.string(forKey: "card.p:" + p) ?? (model.all.contains { $0.cwd == p } ? Names.project(p) : Names.folder(p))
            o.projectEmoji = i.emoji ?? ""; o.projectColor = i.color; o.projectInk = i.ink
            o.logo = model.logo(for: p)
        } else { o.project = nil; o.name = me; o.logo = nil }
        let p = currentProject
        data = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let a: ActivityData
            if let p, let sc = try? Live.shared.scope(p) { a = Activity.summary(scope: (p, sc.inside)) } else { a = Activity.summary() }
            DispatchQueue.main.async { if p == currentProject { data = a } }
        }
    }

    func persist() {
        let d = UserDefaults.standard
        d.set(o.kind, forKey: "card.kind"); d.set(o.chart, forKey: "card.chart"); d.set(o.tf, forKey: "activityTf"); d.set(o.headline, forKey: "card.headline"); d.set(o.theme, forKey: "card.theme")
        d.set(o.avatar, forKey: "card.avatar"); d.set(o.marker, forKey: "card.marker"); d.set(o.showBadge, forKey: "card.badge")
        if let p = o.project { d.set(o.name, forKey: "card.p:" + p); d.set(o.by, forKey: "card.name") } else { d.set(o.name, forKey: "card.name") }
    }

    @ViewBuilder var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Segmented(options: [("me", "Your activity"), ("p", "A project")], value: currentProject == nil ? "me" : "p") { v in
                    if v == "me" { currentProject = nil; setup() }
                    else if currentProject == nil, let first = allProjects.first?.path { currentProject = first; setup() }
                }
                if currentProject != nil {
                    Picker("", selection: Binding(get: { currentProject ?? "" }, set: { currentProject = $0; setup() })) {
                        ForEach(allProjects, id: \.path) { p in Text(p.label).tag(p.path) }
                    }.labelsHidden()
                }
            }
            Text((currentProject != nil ? "Shows this project’s name and totals. Never anything you wrote." : "Your rhythm and totals. Never project names or anything you wrote.") + " 🔒 Made on your Mac; nothing is uploaded.")
                .font(.system(size: 12.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)

            ShareSection(title: currentProject != nil ? "Project" : "You") {
                if let p = currentProject {
                    DropZone(title: "Drag a logo here", hasPicture: o.logo != nil, size: 256, square: false,
                             onRemove: { o.logo = nil; model.setLogo(p, nil) }) {
                        if let l = o.logo { Image(nsImage: l).resizable().scaledToFit().background(Color.white) }
                        else { ProjectIcon(cwd: p, name: o.name, size: 40) }
                    } onImage: { pic in o.logo = pic.0; model.setLogo(p, pic) }
                    .help("Also becomes this project’s icon everywhere in Clutch Lab")
                } else {
                    DropZone(title: "Drag a photo here", hasPicture: o.photo != nil, size: 240, square: true, circle: true,
                             onRemove: { clearPhoto() }) {
                        if let ph = o.photo { Image(nsImage: ph).resizable().scaledToFill() }
                        else { ZStack { Color.gold; Text(o.avatar.isEmpty ? String((o.name.isEmpty ? "B" : o.name).prefix(1)).uppercased() : o.avatar).font(.system(size: 20, weight: .heavy)).foregroundColor(Color(hex: "#111")) } }
                    } onImage: { pic in o.photo = pic.0; model.setPhoto(pic) }
                }
                field(currentProject != nil ? "Name on the card" : "Name or handle", text: $o.name, placeholder: "e.g. Keisha", limit: 22)
                if currentProject != nil { field("Made by (optional)", text: $o.by, placeholder: "e.g. Keisha", limit: 20) }
                if let b = o.badge {
                    HStack(spacing: 10) {
                        Toggle("", isOn: $o.showBadge).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Text("Show my badge").font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.muted)
                        SupporterBadge(badge: b, small: true).opacity(o.showBadge ? 1 : 0.4)
                        Spacer(minLength: 0)
                    }
                }
                if currentProject == nil && o.photo == nil {
                    Flow(spacing: 6, lineSpacing: 6) {
                        Text("No photo? Use").font(.system(size: 12)).foregroundColor(T.muted).frame(height: 28)
                        chip("Initial", on: o.avatar.isEmpty) { o.avatar = "" }
                        ForEach(["🎧", "✨", "🦋", "🌙", "🍒"], id: \.self) { e in chip(e, on: o.avatar == e) { o.avatar = e } }
                    }
                }
            }
            ShareSection(title: "What to show") {
                optRow("Card") { Segmented(options: [("activity", "Activity"), ("focus", "Focus hours")], value: o.kind) { o.kind = $0 } }
                if o.kind == "focus" {
                    Text(focus == nil ? "No prompts yet to find your focus hours." : "Your busiest 3 hours of the day, from every prompt Claude Code still keeps\(focus.map { $0.since.isEmpty ? "" : " (since \($0.since))" } ?? "").")
                        .font(.system(size: 12.5)).foregroundColor(T.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                optRow("Timeframe") { Segmented(options: [("30d", "30 days"), ("7d", "7 days"), ("yesterday", "Yesterday")], value: o.tf) { o.tf = $0; if $0 == "yesterday" && ["days", "streak"].contains(o.headline) { o.headline = "messages" } } }
                optRow("Big number") {
                    Segmented(options: [("messages", "Prompts")] + (o.tf == "yesterday" ? [] : [("days", "Days")]) + [("ships", "Ships")] + (o.tf == "yesterday" ? [] : [("streak", "Streak")]), value: o.headline) { o.headline = $0 }
                }
                }
            }
            ShareSection(title: "Look") {
                optRow("Style") {
                    HStack(spacing: 8) {
                        swatch("midnight", "Midnight", Color.gold, Color(hex: "#111")!)
                        swatch("cobalt", "Cobalt", Color.cobalt, Color(hex: "#0b0c1a")!)
                        swatch("ivory", "Ivory", Color(hex: "#111")!, Color(hex: "#f4f2ee")!)
                    }
                }
                if o.kind != "focus" {
                optRow("Chart") { Segmented(options: [("bars", "Bars"), ("line", "Line")], value: o.chart) { o.chart = $0 } }
                optRow("Ship days") {
                    HStack(spacing: 4) {
                        chip("•", on: o.marker.isEmpty) { o.marker = "" }
                        ForEach(["🚀", "✨", "⭐", "🔥", "💎"], id: \.self) { e in chip(e, on: o.marker == e) { o.marker = e } }
                    }
                }
                }
            }
        }
        .onChange(of: o.kind) { _ in persist() }.onChange(of: o.tf) { _ in persist() }.onChange(of: o.theme) { _ in persist() }.onChange(of: o.chart) { _ in persist() }
        .onChange(of: o.headline) { _ in persist() }.onChange(of: o.marker) { _ in persist() }.onChange(of: o.avatar) { _ in persist() }
        .onChange(of: o.name) { _ in persist() }.onChange(of: o.by) { _ in persist() }.onChange(of: o.showBadge) { _ in persist() }
    }

    var footer: some View {
        VStack(spacing: 10) {
            if let tip {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(T.live)
                    Text(tip).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.gold.opacity(0.16)))
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                socialButton("X", "Copies the image and opens a new post on X") { social("x") }
                socialButton("LinkedIn", "Copies the image and opens a new LinkedIn post") { social("linkedin") }
                socialButton("Instagram", "Saves the image to post from your phone") { social("instagram") }
            }
            HStack(spacing: 8) {
                Quick(label: "Copy image", icon: "doc.on.doc") { if copyImage() { tip = "Image copied. Paste it into a post or message with ⌘V." } }
                Quick(label: "Save", icon: "arrow.down.to.line") { save() }
                Quick(label: "More…", icon: "square.and.arrow.up") { shareMenu() }
                Spacer()
                PrimaryButton(label: "Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: pieces

    func field(_ label: String, text: Binding<String>, placeholder: String, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundColor(T.muted)
            TextField(placeholder, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.prefix(limit)) })).textFieldStyle(.roundedBorder)
        }
    }
    func optRow<V: View>(_ label: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack { Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundColor(T.muted).frame(width: 80, alignment: .leading); v(); Spacer(minLength: 0) }
    }
    func chip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? T.panel : T.panel2))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? T.text : T.line, lineWidth: on ? 1.5 : 1))
        }.buttonStyle(.plain)
    }
    func swatch(_ key: String, _ label: String, _ a: Color, _ b: Color) -> some View {
        Button { o.theme = key } label: {
            HStack(spacing: 6) {
                ZStack { RoundedRectangle(cornerRadius: 5).fill(a).frame(width: 22, height: 22); RoundedRectangle(cornerRadius: 3).fill(b).frame(width: 10, height: 10) }
                Text(label).font(.system(size: 12.5, weight: .semibold)).fixedSize()
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9).fill(o.theme == key ? T.panel : T.panel2))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(o.theme == key ? T.text : T.line, lineWidth: o.theme == key ? 1.5 : 1))
        }.buttonStyle(.plain)
    }
    func socialButton(_ label: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(label == "LinkedIn" ? Color(hex: "#0a66c2")! : label == "Instagram" ? Color(hex: "#d62976")! : Color(hex: "#111")!))
        }.buttonStyle(.plain).help(help)
    }

    func pickPicture() {
        if let p = currentProject {
            if let pic = CardFiles.pickImage(size: 256, square: false) { o.logo = pic.0; model.setLogo(p, pic) }
        } else if let pic = CardFiles.pickImage(size: 240, square: true) { o.photo = pic.0; model.setPhoto(pic) }
    }
    func clearPhoto() { o.photo = nil; model.setPhoto(nil) }

    // MARK: output

    @MainActor func png() -> Data? {
        guard let p = period else { return nil }
        if o.kind == "focus" && focus == nil { return nil }
        let r = ImageRenderer(content: ShareCardView(p: p, o: o, streakDays: data?.streak ?? 0, f: focus))
        r.scale = 1
        guard let cg = r.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
    var fileName: String {
        let base = o.project != nil ? (o.name.isEmpty ? "project" : o.name).lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression) + "-" : ""
        return "clutch-lab-\(base)\(o.kind == "focus" ? "focus-hours" : o.tf)-\(Activity.key(Date())).png"
    }
    @MainActor func copyImage() -> Bool {
        guard let d = png() else { model.show("Couldn’t make the image. Try again"); return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(d, forType: .png)
        return true
    }
    @MainActor @discardableResult func save() -> Bool {
        guard let d = png() else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = fileName
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do { try d.write(to: url); model.show("Saved \(url.lastPathComponent)"); return true } catch { model.show("Couldn’t save: \(error.localizedDescription)"); return false }
    }
    @MainActor func shareMenu() {
        guard let d = png() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? d.write(to: url)
        guard let view = NSApp.keyWindow?.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: NSRect(x: view.bounds.maxX - 300, y: 60, width: 1, height: 1), of: view, preferredEdge: .minY)
    }
    /// Websites can't attach images to X or LinkedIn posts, so (like most desktop apps) copy the image,
    /// open a ready post, and the person pastes with ⌘V.
    @MainActor func social(_ net: String) {
        if net == "instagram" { if save() { tip = "Saved. AirDrop it to your phone, then post it on Instagram. It’s already sized for the feed." }; return }
        let ok = copyImage()
        let lead = ["30d": "My last 30 days", "7d": "My last 7 days", "yesterday": "Yesterday,"][o.tf] ?? "Lately,"
        var caption = o.project != nil ? "What I’ve been building: \(o.name.isEmpty ? "my project" : o.name) ✨" : "\(lead) building with AI ✨"
        if o.kind == "focus", let f = focus {
            caption = o.project != nil ? "When I build \(o.name.isEmpty ? "my project" : o.name): \(f.range) \(f.persona.emoji)"
                                       : "Turns out I’m a \(f.persona.emoji) \(f.persona.short). Most focused \(f.range) building with AI ✨"
        }
        let q = caption.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        model.openLink(net == "x" ? "https://x.com/intent/post?text=\(q)" : "https://www.linkedin.com/feed/?shareActive=true&text=\(q)")
        // X and LinkedIn don't let apps attach images to a new post, so the image is on the clipboard to paste.
        tip = ok ? "Image copied. In the \(net == "x" ? "X" : "LinkedIn") post, click the text box and press ⌘V to add it."
                 : "Couldn’t copy the image. Use Save, then attach it to the post."
    }
}

struct ShareSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 11, weight: .bold)).kerning(1.4).foregroundColor(T.muted)
            content()
        }
    }
}
