import SwiftUI
import UIKit

// Ana ekranın üst ve alt çubukları, ortadaki yapay zeka (+) düğmesi ve hızlı işlem paneli
// (Android `MainChrome.kt`, `NavIcons.kt`, `AiBarIcon.kt`).

// MARK: - Üst çubuk

/// Logo + uygulama adı solda; Genel Bakış'ta kart düzenleme simgesi ve ayarları açan profil resmi sağda.
struct GFTopBar: View {
    let profileName: String
    var profilePhoto: UIImage? = nil
    let showCardEditIcon: Bool
    let onEditCards: () -> Void
    let onProfile: () -> Void

    private var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "Flows"
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                AppLogo(size: 36)
                Text(appName)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
            }
            Spacer()
            HStack(spacing: 6) {
                if showCardEditIcon {
                    Button(action: onEditCards) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 20))
                            .foregroundStyle(GFColor.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(L("kartlari_duzenle"))
                }
                Button(action: onProfile) {
                    ProfileAvatar(name: profileName, photo: profilePhoto, size: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("ayarlar"))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .background(
            GFColor.surface
                .shadow(color: .black.opacity(GFColor.isLight ? 0.08 : 0.35), radius: 3, y: 2)
                .ignoresSafeArea(edges: .top)
        )
    }
}

/// Yuvarlak profil resmi (Android `ProfileAvatarImage`): fotoğraf varsa o, yoksa ad baş harfleri.
struct ProfileAvatar: View {
    let name: String
    var photo: UIImage? = nil
    var size: CGFloat = 38
    var background: Color = GFColor.cardActive

    static func initials(of name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    var body: some View {
        if let photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityLabel(L("profil_resmi"))
        } else {
            Text(Self.initials(of: name))
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
                .frame(width: size, height: size)
                .background(background, in: Circle())
        }
    }
}

// MARK: - Alt çubuk

enum NavGlyph { case home, receipt, wallet, chart }

/// Dört sekme ve ortada yapay zeka düğmesi (90 pt). Android `GoFlowsBottomBar` gibi çubuğun zemini düğmeyi de
/// kapsar: sekmeler alttaki 68 pt'lik satırda, düğme aynı kutuda alta hizalı; böylece düğme çubuğun dışına taşmaz.
struct GFBottomBar: View {
    let selected: MainView.Tab
    let onSelect: (MainView.Tab) -> Void
    let onAiTap: () -> Void
    let onAiLongPress: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                item(L("genel_bakis"), .home, .overview)
                item(L("islemler"), .receipt, .transactions).offset(x: -6)
                Color.clear.frame(width: 72)
                item(L("butce"), .wallet, .budget)
                item(L("raporlar"), .chart, .reports)
            }
            .padding(.horizontal, 4)
            .frame(height: 68)
            .frame(maxWidth: .infinity)
            AiWavePlusButton(onTap: onAiTap, onLongPress: onAiLongPress)
                .offset(y: 2)
        }
        .frame(maxWidth: .infinity)
        .background(
            GFColor.surface
                .shadow(color: .black.opacity(GFColor.isLight ? 0.10 : 0.4), radius: 6, y: -2)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func item(_ label: String, _ glyph: NavGlyph, _ tab: MainView.Tab) -> some View {
        let isSelected = selected == tab
        let tint = isSelected ? GFColor.accent : GFColor.textSecondary
        return Button {
            onSelect(tab)
        } label: {
            VStack(spacing: 2) {
                NavGlyphIcon(glyph: glyph, tint: tint, selected: isSelected)
                Text(label)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// 24 birimlik tuvalde çizilen sekme simgeleri; seçili olunca dolgu ve hafif büyüme.
struct NavGlyphIcon: View {
    let glyph: NavGlyph
    let tint: Color
    let selected: Bool
    var size: CGFloat = 22

    var body: some View {
        Canvas { context, canvasSize in
            let k = canvasSize.width / 24
            context.scaleBy(x: k, y: k)
            let ctx = context
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            func line(_ a: CGPoint, _ b: CGPoint) {
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                ctx.stroke(p, with: .color(tint), style: stroke)
            }
            switch glyph {
            case .home:
                var p = Path()
                p.move(to: CGPoint(x: 3, y: 10.5)); p.addLine(to: CGPoint(x: 12, y: 3)); p.addLine(to: CGPoint(x: 21, y: 10.5))
                p.addLine(to: CGPoint(x: 21, y: 20)); p.addQuadCurve(to: CGPoint(x: 20, y: 21), control: CGPoint(x: 21, y: 21))
                p.addLine(to: CGPoint(x: 15, y: 21)); p.addLine(to: CGPoint(x: 15, y: 14)); p.addLine(to: CGPoint(x: 9, y: 14))
                p.addLine(to: CGPoint(x: 9, y: 21)); p.addLine(to: CGPoint(x: 4, y: 21))
                p.addQuadCurve(to: CGPoint(x: 3, y: 20), control: CGPoint(x: 3, y: 21)); p.closeSubpath()
                if selected { context.fill(p, with: .color(tint)) }
                context.stroke(p, with: .color(tint), style: stroke)
            case .receipt:
                var p = Path()
                p.move(to: CGPoint(x: 5, y: 3)); p.addLine(to: CGPoint(x: 19, y: 3)); p.addLine(to: CGPoint(x: 19, y: 21))
                p.addLine(to: CGPoint(x: 16.5, y: 19.5)); p.addLine(to: CGPoint(x: 14, y: 21)); p.addLine(to: CGPoint(x: 12, y: 19.5))
                p.addLine(to: CGPoint(x: 10, y: 21)); p.addLine(to: CGPoint(x: 7.5, y: 19.5)); p.addLine(to: CGPoint(x: 5, y: 21))
                p.closeSubpath()
                if selected { context.fill(p, with: .color(tint.opacity(0.25))) }
                context.stroke(p, with: .color(tint), style: stroke)
                line(CGPoint(x: 9, y: 8), CGPoint(x: 15, y: 8))
                line(CGPoint(x: 9, y: 12), CGPoint(x: 15, y: 12))
                line(CGPoint(x: 9, y: 16), CGPoint(x: 12.5, y: 16))
            case .wallet:
                let body = Path(roundedRect: CGRect(x: 3, y: 6, width: 18, height: 14), cornerRadius: 3)
                if selected { context.fill(body, with: .color(tint.opacity(0.25))) }
                context.stroke(body, with: .color(tint), style: stroke)
                line(CGPoint(x: 3, y: 10), CGPoint(x: 21, y: 10))
                let r: CGFloat = selected ? 1.8 : 1.4
                context.fill(Path(ellipseIn: CGRect(x: 17 - r, y: 15 - r, width: r * 2, height: r * 2)), with: .color(tint))
            case .chart:
                for (x, top, bottom) in [(4.0, 12.0, 8.0), (10.5, 7.0, 13.0), (17.0, 4.0, 16.0)] {
                    // Android'deki ölçüler korunur: yükseklik = bottom - top + 1
                    let rect = Path(roundedRect: CGRect(x: x, y: top, width: 3, height: bottom - top + 1), cornerRadius: 1)
                    if selected {
                        context.fill(rect, with: .color(tint))
                    } else {
                        context.stroke(rect, with: .color(tint), style: stroke)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(selected ? 1.12 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.5), value: selected)
        .accessibilityHidden(true)
    }
}

// MARK: - Yapay zeka (+) düğmesi

/// Animasyonlu merkez düğme: dokununca hızlı işlem paneli, basılı tutunca (halka dolunca) gelir ekleme.
/// Simge artı → fiş → mikrofon arasında döner; "Hareketi azalt" açıksa yalnızca artı görünür.
struct AiWavePlusButton: View {
    let onTap: () -> Void
    let onLongPress: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressStart: Date?
    @State private var tapAt: Date?

    /// Android'deki gibi uzun basma süresi normalin iki katı.
    private static let holdDuration: Double = 0.8
    /// Halka basıştan bu kadar sonra dolmaya başlar; kısa dokunuşta hiç görünmez.
    private static let fillDelay: Double = 0.3
    static let gradient: [Color] = ["#3B82F6", "#22C55E", "#FACC15", "#EF4444", "#8B5CF6", "#3B82F6"].map { Color(hex: $0) }
    static let accentColor = Color(hex: "#9CC3FF")
    private static let glyphColor = Color(hex: "#F4F7FF")
    private static let deepSphere = Color(hex: "#0F1B3D")

    var body: some View {
        TimelineView(.animation) { timeline in
            let now = timeline.date
            let t = now.timeIntervalSinceReferenceDate
            let isPressed = pressStart != nil
            // İlk 0,3 sn halka boş kalır, sonra tetik anına (0,8 sn) kadar dolar.
            let hold = pressStart.map {
                min(1, max(0, (now.timeIntervalSince($0) - Self.fillDelay) / (Self.holdDuration - Self.fillDelay)))
            } ?? 0
            let green = (isPressed && hold >= 0.999) ? 1.0 : 0.0
            let red = redAmount(now)
            let tintTarget = green >= red ? GFColor.green : GFColor.red
            let tintAmount = max(green, red)
            let palette = Self.gradient.map { $0.lerp(to: tintTarget, tintAmount) }
            let accent = Self.accentColor.lerp(to: tintTarget, tintAmount)
            let breath = 1.005 + 0.035 * sin(t * 2 * .pi / 3.5)
            let pulse = 1.01 + 0.05 * sin(t * 2 * .pi / 2.7)
            let wavePhase = (t / 2.1).truncatingRemainder(dividingBy: 1) * 2 * .pi
            let ringSpin = reduceMotion ? 0 : (t / 8).truncatingRemainder(dividingBy: 1) * 360
            let glyphPhase = (reduceMotion || isPressed) ? 0 : (t / 7.5).truncatingRemainder(dividingBy: 1) * 3
            let glyphScale = 1 + 0.15 * hold - 0.25 * red

            ZStack(alignment: .top) {
                Canvas { context, size in
                    drawButton(context: context, size: size, palette: palette, accent: accent, hold: hold, green: green,
                               wavePhase: wavePhase, ringSpin: ringSpin, glyphPhase: glyphPhase, pulse: pulse,
                               glyphScale: glyphScale, animated: !reduceMotion)
                }
                if green > 0 {
                    Text(L("gelir"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(GFColor.green, in: Capsule())
                }
            }
            .frame(width: 90, height: 90)
            .scaleEffect(isPressed ? 0.97 : breath)
        }
        .frame(width: 90, height: 90)
        .contentShape(Circle())
        .onTapGesture {
            haptic()
            tapAt = Date()
            // Önce kırmızıya yumuşak geçiş, sonra panel.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onTap() }
        }
        .onLongPressGesture(minimumDuration: Self.holdDuration, maximumDistance: 40, perform: {
            haptic()
            pressStart = nil
            onLongPress()
        }, onPressingChanged: { pressing in
            pressStart = pressing ? Date() : nil
        })
        .accessibilityElement()
        .accessibilityLabel(L("hizli_islem_ekle"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        .accessibilityAction(named: L("gelir_ekle")) { onLongPress() }
    }

    /// Dokunuşta kırmızı: 0,2 sn'de dolar, 0,65 sn'de 0,5 sn içinde söner.
    private func redAmount(_ now: Date) -> Double {
        guard let tapAt else { return 0 }
        let e = now.timeIntervalSince(tapAt)
        if e < 0.2 { return e / 0.2 }
        if e < 0.65 { return 1 }
        return max(0, 1 - (e - 0.65) / 0.5)
    }

    private func haptic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func drawButton(context: GraphicsContext, size: CGSize, palette: [Color], accent: Color, hold: Double,
                            green: Double, wavePhase: Double, ringSpin: Double, glyphPhase: Double, pulse: Double,
                            glyphScale: Double, animated: Bool) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = min(size.width, size.height) * 0.41
        let inner = min(size.width, size.height) * 0.255

        func circle(_ r: CGFloat, at c: CGPoint = center) -> Path {
            Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }

        // Dış parıltı
        let glowR = outer * 1.26
        context.fill(circle(glowR), with: .radialGradient(
            Gradient(colors: [palette[0].opacity(0.28), palette[2].opacity(0.08), .clear]),
            center: center, startRadius: 0, endRadius: glowR))
        context.stroke(circle(outer + 2.5), with: .color(accent.opacity(0.34)), lineWidth: 1.2)

        // Dönen renkli halka
        context.stroke(circle(outer), with: .conicGradient(Gradient(colors: palette), center: center, angle: .degrees(ringSpin)),
                       lineWidth: 2.6)

        // Basılı tutma halkası
        if hold > 0 {
            var arc = Path()
            arc.addArc(center: center, radius: outer + 5, startAngle: .degrees(-90),
                       endAngle: .degrees(-90 + 360 * hold), clockwise: false)
            context.stroke(arc, with: .color(Color.white.lerp(to: GFColor.green, green)),
                           style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
        }

        // İki yana yayılan ses dalgaları
        let reach: CGFloat = outer * 0.96
        let start: CGFloat = inner * 0.72
        let amp: CGFloat = 4.6
        let waveShading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: palette), startPoint: CGPoint(x: center.x - outer, y: center.y),
            endPoint: CGPoint(x: center.x + outer, y: center.y))
        for side in [-1.0, 1.0] {
            let steps = 30
            for i in 0..<steps {
                let t0 = Double(i) / Double(steps)
                let t1 = Double(i + 1) / Double(steps)
                let r0: CGFloat = start + (reach - start) * CGFloat(t0)
                let r1: CGFloat = start + (reach - start) * CGFloat(t1)
                let env0: Double = max(0.15, sin(t0 * .pi))
                let env1: Double = max(0.15, sin(t1 * .pi))
                let y0: CGFloat = center.y + CGFloat(sin(t0 * 11 + wavePhase * side) * env0) * amp
                let y1: CGFloat = center.y + CGFloat(sin(t1 * 11 + wavePhase * side) * env1) * amp
                let s = CGFloat(side)
                var seg = Path()
                seg.move(to: CGPoint(x: center.x + s * r0, y: y0))
                seg.addLine(to: CGPoint(x: center.x + s * r1, y: y1))
                var c = context
                c.opacity = min(1, max(0, 0.35 + 0.55 * env0))
                c.stroke(seg, with: waveShading, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }

        // İç küre
        context.fill(circle(inner), with: .radialGradient(
            Gradient(colors: [palette[0].opacity(0.55), Self.deepSphere.opacity(0.92), Color(hex: "#0A1128").opacity(0.96)]),
            center: CGPoint(x: center.x - inner * 0.25, y: center.y - inner * 0.25), startRadius: 0, endRadius: inner * 1.15))
        for ringIdx in 1...3 {
            let frac = Double(ringIdx) / 3.5
            context.stroke(circle(inner * CGFloat(frac)), with: .color(.white.opacity(0.12 * frac)), lineWidth: 0.9)
        }
        var innerRing = context
        innerRing.opacity = 0.8
        innerRing.stroke(circle(inner), with: .conicGradient(Gradient(colors: palette), center: center, angle: .degrees(-ringSpin)),
                         lineWidth: 1.6)

        drawGlyphs(context: context, center: center, unit: inner, phase: glyphPhase, pulse: pulse, accent: accent,
                   animated: animated, glyphScale: glyphScale)
    }

    /// Artı, fiş ve mikrofon simgeleri sırayla belirip kaybolur; küre kenarında iki parıltı yanıp söner.
    private func drawGlyphs(context: GraphicsContext, center: CGPoint, unit: CGFloat, phase: Double, pulse: Double,
                            accent: Color, animated: Bool, glyphScale: Double) {
        let count = 3.0
        for i in 0..<3 {
            var x = (phase - Double(i) + count * 1.5).truncatingRemainder(dividingBy: count) - count / 2
            if x < -1.5 { x += count }
            let alpha = min(1, max(0, (0.68 - abs(x)) / 0.18))
            if alpha <= 0 { continue }
            let progress = min(1, max(0, x + 0.5))
            let s = (0.7 + 0.3 * alpha) * glyphScale
            var c = context
            c.translateBy(x: center.x, y: center.y)
            c.scaleBy(x: s, y: s)
            c.opacity = alpha
            switch i {
            case 0: drawPlus(c, unit: unit, pulse: pulse)
            case 1: drawReceipt(c, unit: unit, progress: progress, accent: accent, animated: animated)
            default: drawMic(c, unit: unit, progress: progress, accent: accent, animated: animated)
            }
        }
        let twinkle = animated ? 0.65 + 0.35 * sin(phase * 2 * .pi) : 0.85
        drawSparkle(context, at: CGPoint(x: center.x + unit * 0.78, y: center.y - unit * 0.78),
                    r: unit * 0.3 * twinkle, color: accent, alpha: 0.55 + 0.45 * twinkle)
        let t2 = animated ? 0.65 + 0.35 * sin(phase * 2 * .pi + .pi) : 0.7
        drawSparkle(context, at: CGPoint(x: center.x - unit * 0.74, y: center.y + unit * 0.72),
                    r: unit * 0.16 * t2, color: accent, alpha: 0.4 + 0.4 * t2)
    }

    private func drawPlus(_ c: GraphicsContext, unit: CGFloat, pulse: Double) {
        let half: CGFloat = unit * 0.46 * CGFloat(pulse)
        let thick: CGFloat = max(unit * 0.26, 4)
        c.fill(Path(roundedRect: CGRect(x: -half, y: -thick / 2, width: half * 2, height: thick), cornerRadius: thick / 2),
               with: .color(Self.glyphColor))
        c.fill(Path(roundedRect: CGRect(x: -thick / 2, y: -half, width: thick, height: half * 2), cornerRadius: thick / 2),
               with: .color(Self.glyphColor))
    }

    private func drawReceipt(_ c: GraphicsContext, unit: CGFloat, progress: Double, accent: Color, animated: Bool) {
        let w = unit * 0.34
        let h = unit * 0.5
        let teeth = 4
        var path = Path()
        path.move(to: CGPoint(x: -w, y: -h))
        path.addLine(to: CGPoint(x: w, y: -h))
        path.addLine(to: CGPoint(x: w, y: h))
        let step = 2 * w / CGFloat(teeth)
        for k in 0..<teeth {
            let xr = w - step * CGFloat(k)
            path.addLine(to: CGPoint(x: xr - step / 2, y: h - unit * 0.1))
            path.addLine(to: CGPoint(x: xr - step, y: h))
        }
        path.closeSubpath()
        c.fill(path, with: .color(Self.glyphColor))
        // Metin satırları
        for k in 0...2 {
            let y = -h + unit * 0.2 + CGFloat(k) * unit * 0.17
            let len = k == 2 ? w * 0.9 : w * 1.35
            var line = Path()
            line.move(to: CGPoint(x: -w * 0.62, y: y))
            line.addLine(to: CGPoint(x: -w * 0.62 + len, y: y))
            c.stroke(line, with: .color(Self.deepSphere.opacity(0.8)), style: StrokeStyle(lineWidth: unit * 0.06, lineCap: .round))
        }
        // Tarama çizgisi fişin üstünden altına iner
        let scanY: CGFloat = animated ? -h + 2 * h * CGFloat(progress) : 0
        var scan = Path()
        scan.move(to: CGPoint(x: -w - unit * 0.14, y: scanY))
        scan.addLine(to: CGPoint(x: w + unit * 0.14, y: scanY))
        var clipped = c
        clipped.clip(to: Path(CGRect(x: -w - unit * 0.2, y: -h - unit * 0.1, width: 2 * w + unit * 0.4, height: 2 * h + unit * 0.2)))
        clipped.stroke(scan, with: .color(accent), style: StrokeStyle(lineWidth: unit * 0.075, lineCap: .round))
        clipped.stroke(scan, with: .color(accent.opacity(0.25)), style: StrokeStyle(lineWidth: unit * 0.2, lineCap: .round))
    }

    private func drawMic(_ c: GraphicsContext, unit: CGFloat, progress: Double, accent: Color, animated: Bool) {
        let capW = unit * 0.2
        let capTop = -unit * 0.5
        let capH = unit * 0.62
        c.fill(Path(roundedRect: CGRect(x: -capW, y: capTop, width: capW * 2, height: capH), cornerRadius: capW),
               with: .color(Self.glyphColor))
        let arcR = unit * 0.36
        let stroke = StrokeStyle(lineWidth: unit * 0.075, lineCap: .round)
        let arcCenter = CGPoint(x: 0, y: capTop + capH - unit * 0.02)
        var arc = Path()
        arc.addArc(center: arcCenter, radius: arcR, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        c.stroke(arc, with: .color(Self.glyphColor), style: stroke)
        let stemTop = capTop + capH + arcR - unit * 0.02
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: stemTop))
        stem.addLine(to: CGPoint(x: 0, y: stemTop + unit * 0.1))
        stem.move(to: CGPoint(x: -unit * 0.18, y: stemTop + unit * 0.1))
        stem.addLine(to: CGPoint(x: unit * 0.18, y: stemTop + unit * 0.1))
        c.stroke(stem, with: .color(Self.glyphColor), style: stroke)
        // Ses dalgaları iki yanda dışa doğru yayılıp söner
        guard animated else { return }
        let waveCenter = CGPoint(x: 0, y: capTop + capH / 2)
        for k in 0...1 {
            let t = (progress * 2.2 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
            let r: CGFloat = unit * CGFloat(0.5 + 0.3 * t)
            var waves = Path()
            waves.addArc(center: waveCenter, radius: r, startAngle: .degrees(-35), endAngle: .degrees(35), clockwise: false)
            let a145 = Angle.degrees(145).radians
            waves.move(to: CGPoint(x: waveCenter.x + r * CGFloat(cos(a145)), y: waveCenter.y + r * CGFloat(sin(a145))))
            waves.addArc(center: waveCenter, radius: r, startAngle: .degrees(145), endAngle: .degrees(215), clockwise: false)
            var wc = c
            wc.opacity = c.opacity * (1 - t) * 0.9
            wc.stroke(waves, with: .color(accent), style: StrokeStyle(lineWidth: unit * 0.06, lineCap: .round))
        }
    }

    private func drawSparkle(_ context: GraphicsContext, at point: CGPoint, r: CGFloat, color: Color, alpha: Double) {
        guard r > 0 else { return }
        let k = r * 0.14
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: k, y: -k))
        path.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: k, y: k))
        path.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -k, y: k))
        path.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: -k, y: -k))
        path.closeSubpath()
        var c = context
        c.translateBy(x: point.x, y: point.y)
        c.opacity = min(1, max(0, alpha))
        c.fill(path, with: .color(color))
    }
}

extension Color {
    /// İki renk arasında doğrusal geçiş (iOS 17'de `Color.mix` yok).
    func lerp(to other: Color, _ amount: Double) -> Color {
        let t = min(1, max(0, amount))
        if t == 0 { return self }
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return Color(.sRGB, red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t,
                     blue: b1 + (b2 - b1) * t, opacity: a1 + (a2 - a1) * t)
    }
}

// MARK: - Hızlı işlem paneli

/// Yapay zeka düğmesine dokununca alttan açılan panel: fiş tara, galeriden seç, sesle yaz; gider ve gelir ekle.
struct AiInputHubOverlay: View {
    let onDismiss: () -> Void
    let onReceiptScan: () -> Void
    let onGallery: () -> Void
    let onVoice: () -> Void
    let onExpense: () -> Void
    let onIncome: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(L("kapat"))

            VStack(spacing: 0) {
                Capsule()
                    .fill(GFColor.textSecondary.opacity(0.4))
                    .frame(width: 40, height: 4)
                Text(L("hizli_islem_ekle"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(GFColor.textPrimary)
                    .padding(.top, 16)
                    .padding(.bottom, 20)
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        option(L("fis_tara"), "doc.viewfinder", GFColor.accent, onReceiptScan)
                        option(L("galeriden_sec"), "photo.on.rectangle", GFColor.accent, onGallery)
                        option(L("sesle_yaz"), "mic.fill", GFColor.accent, onVoice)
                    }
                    HStack(spacing: 12) {
                        option(L("gider_ekle"), "chart.line.downtrend.xyaxis", GFColor.red, onExpense)
                        option(L("gelir_ekle"), "chart.line.uptrend.xyaxis", GFColor.green, onIncome)
                    }
                }
                .padding(.bottom, 12)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(GFColor.card)
                    .ignoresSafeArea(edges: .bottom)
            )
            .transition(.move(edge: .bottom))
        }
    }

    private func option(_ title: String, _ symbol: String, _ tint: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(height: 28)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .frame(height: 90)
            .background(GFColor.cardActive, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
