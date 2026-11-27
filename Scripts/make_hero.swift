// Renders the README banner (docs/hero.jpg). Artwork only: the charts are decorative shapes,
// not real or sample data.
//
// Usage: swiftc -parse-as-library Scripts/make_hero.swift -o /tmp/make_hero && /tmp/make_hero /tmp/hero.png
//        sips -Z 2400 /tmp/hero.png --out /tmp/hero.png && sips -s format jpeg -s formatOptions 88 /tmp/hero.png --out docs/hero.jpg

import AppKit
import SwiftUI

private let width: CGFloat = 1600
private let height: CGFloat = 760

// MARK: - Palette

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
    static let ink = Color(hex: 0x0b1020)
    static let cyanGlow = Color(hex: 0x22d3ee)
    static let blueA = Color(hex: 0x3b82f6)
    static let violet = Color(hex: 0x8b5cf6)
    static let mint = Color(hex: 0x34d399)
    static let amber = Color(hex: 0xf59e0b)
    static let rose = Color(hex: 0xf43f5e)
}

// MARK: - Banner

struct Hero: View {
    let icon: NSImage?

    var body: some View {
        ZStack {
            background
            HStack(alignment: .center, spacing: 0) {
                copy.frame(width: 640, alignment: .leading).padding(.leading, 96)
                Spacer(minLength: 0)
                devices.frame(width: 820, height: height).padding(.trailing, 24)
            }
        }
        .frame(width: width, height: height)
        .environment(\.colorScheme, .dark)
    }

    private var background: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.55, 0], [1, 0],
                [0, 0.5], [0.62, 0.42], [1, 0.55],
                [0, 1], [0.45, 1], [1, 1],
            ], colors: [
                Color(hex: 0x070b18), Color(hex: 0x0d1430), Color(hex: 0x111a44),
                Color(hex: 0x0a1026), Color(hex: 0x1b2a6b), Color(hex: 0x2b1b5e),
                Color(hex: 0x060914), Color(hex: 0x0b2a3a), Color(hex: 0x14123a),
            ])
            // Fine grid.
            Canvas { ctx, size in
                var p = Path()
                stride(from: 0, through: size.width, by: 40).forEach { x in p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
                stride(from: 0, through: size.height, by: 40).forEach { y in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
                ctx.stroke(p, with: .color(.white.opacity(0.035)), lineWidth: 1)
            }
            // Glows.
            Circle().fill(Color.cyanGlow.opacity(0.28)).frame(width: 520).blur(radius: 140).offset(x: 360, y: -140)
            Circle().fill(Color.violet.opacity(0.30)).frame(width: 560).blur(radius: 160).offset(x: 520, y: 260)
            Circle().fill(Color.blueA.opacity(0.18)).frame(width: 420).blur(radius: 140).offset(x: -560, y: 300)
        }
    }

    // MARK: Copy

    private var copy: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 18) {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: 92, height: 92)
                        .shadow(color: .cyanGlow.opacity(0.45), radius: 24)
                }
                Text("PowerKits")
                    .font(.system(size: 76, weight: .bold, design: .default))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xbfe9ff)], startPoint: .top, endPoint: .bottom))
                    .kerning(-1.5)
            }
            Text("Where your iPhone's battery really goes —\nper app, per hour, on your Mac.")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
                .lineSpacing(6)
            VStack(alignment: .leading, spacing: 12) {
                feature("waveform.path.ecg", "iOS's own per-app energy log, read from a sysdiagnose")
                feature("square.grid.3x3.fill", "Heatmaps, trends, movers and battery-life models")
                feature("exclamationmark.triangle.fill", "Background-drain anomaly detection")
                feature("lock.fill", "Everything stays on your Mac")
            }
            .padding(.top, 6)
        }
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.cyanGlow)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.cyanGlow.opacity(0.12)))
            Text(text).font(.system(size: 20, weight: .regular)).foregroundStyle(.white.opacity(0.78))
        }
    }

    // MARK: Devices

    private var devices: some View {
        ZStack {
            macWindow
                .frame(width: 640, height: 390)
                .rotation3DEffect(.degrees(-14), axis: (x: 0.15, y: 1, z: 0), anchor: .center, perspective: 0.6)
                .shadow(color: .black.opacity(0.55), radius: 50, y: 30)
                .offset(x: 70, y: -30)

            phone
                .frame(width: 170, height: 350)
                .rotation3DEffect(.degrees(12), axis: (x: 0.1, y: 1, z: 0), perspective: 0.6)
                .shadow(color: .black.opacity(0.6), radius: 36, y: 24)
                .offset(x: -300, y: 150)
        }
    }

    private var macWindow: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 22)
                .fill(LinearGradient(colors: [Color(hex: 0x1a2140), Color(hex: 0x10152b)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14), lineWidth: 1)
            HStack(spacing: 0) {
                // Sidebar
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 7) {
                        Circle().fill(Color(hex: 0xff5f57)); Circle().fill(Color(hex: 0xfebc2e)); Circle().fill(Color(hex: 0x28c840))
                    }
                    .frame(width: 58, height: 12)
                    .padding(.bottom, 10)
                    ForEach(0..<5) { i in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(i == 0 ? Color.cyanGlow : .white.opacity(0.35)).frame(width: 12, height: 12)
                            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(i == 0 ? 0.85 : 0.3)).frame(width: [62, 44, 56, 48, 52][i], height: 8)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7).fill(i == 0 ? Color.cyanGlow.opacity(0.16) : .clear))
                    }
                    Spacer()
                }
                .padding(18)
                .frame(width: 150)
                .background(Color.white.opacity(0.035))

                // Content
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        ForEach(0..<3) { i in tile(value: ["68.4", "411", "7.5"][i], unit: ["Wh", "mW", "days"][i], tint: [Color.cyanGlow, .violet, .mint][i]) }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        bars.frame(height: 130)
                        donut.frame(width: 120, height: 120)
                    }
                    heatmap.frame(height: 92)
                }
                .padding(18)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func tile(value: String, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.3)).frame(width: 46, height: 6)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                Text(unit).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.07)))
    }

    private var bars: some View {
        let heights: [[CGFloat]] = [[30, 22, 14, 10], [40, 18, 16, 12], [34, 26, 12, 9], [46, 20, 18, 14],
                                    [38, 24, 15, 11], [52, 28, 14, 12], [44, 22, 19, 10], [58, 30, 16, 13]]
        let colors: [Color] = [.blueA, .cyanGlow, .violet, .mint]
        return HStack(alignment: .bottom, spacing: 9) {
            ForEach(0..<heights.count, id: \.self) { i in
                VStack(spacing: 2) {
                    ForEach((0..<4).reversed(), id: \.self) { j in
                        RoundedRectangle(cornerRadius: 3).fill(colors[j]).frame(height: heights[i][j])
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.05)))
    }

    private var donut: some View {
        let parts: [(Double, Color)] = [(0.34, .blueA), (0.22, .cyanGlow), (0.16, .violet), (0.12, .mint), (0.16, .white.opacity(0.25))]
        return ZStack {
            ForEach(0..<parts.count, id: \.self) { i in
                let start = parts.prefix(i).reduce(0) { $0 + $1.0 }
                Circle()
                    .trim(from: start + 0.006, to: start + parts[i].0 - 0.006)
                    .stroke(parts[i].1, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            .padding(10)
            Text("68 Wh").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
        }
        .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.05)))
    }

    private var heatmap: some View {
        let ramp: [UInt32] = [0x13234f, 0x16306a, 0x1c418c, 0x2457b3, 0x2f72d6, 0x4b8fe8, 0x7db0f2, 0xbcd7fa]
        return GeometryReader { g in
            let cols = 24, rows = 5
            let cw = g.size.width / CGFloat(cols), ch = g.size.height / CGFloat(rows)
            ForEach(0..<(cols * rows), id: \.self) { k in
                let c = k % cols, r = k / cols
                // Quiet nights, busy evenings.
                let base = c < 7 ? 0.08 : (c >= 19 && c <= 22 ? 0.85 : 0.35 + 0.3 * sin(Double(c + r * 3)))
                let v = min(1, max(0, base + 0.12 * sin(Double(c * 7 + r * 11))))
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(Color(hex: ramp[Int(v * Double(ramp.count - 1))]))
                    .frame(width: cw - 3, height: ch - 3)
                    .position(x: CGFloat(c) * cw + cw / 2, y: CGFloat(r) * ch + ch / 2)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.05)))
    }

    private var phone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 34).fill(Color(hex: 0x05070e))
            RoundedRectangle(cornerRadius: 34).strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2.5)
            RoundedRectangle(cornerRadius: 27)
                .fill(LinearGradient(colors: [Color(hex: 0x0f1a3a), Color(hex: 0x0b2b3c)], startPoint: .top, endPoint: .bottom))
                .padding(8)
            VStack(spacing: 18) {
                Capsule().fill(.black).frame(width: 52, height: 15).padding(.top, 16)
                Spacer()
                Image(systemName: "battery.75percent")
                    .font(.system(size: 54, weight: .regular))
                    .foregroundStyle(Color.mint, Color.white.opacity(0.8))
                    .symbolRenderingMode(.palette)
                Text("sysdiagnose").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                VStack(spacing: 6) {
                    ForEach(0..<3) { i in
                        RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.18)).frame(width: [92, 70, 82][i], height: 7)
                    }
                }
                .padding(.bottom, 34)
            }
        }
    }
}

@main
struct MakeHero {
    @MainActor
    static func main() throws {
        let out = CommandLine.arguments.dropFirst().first ?? "hero.png"
        let iconURL = URL(fileURLWithPath: "PowerKits/Assets.xcassets/AppIcon.appiconset/icon_512@2x.png")
        let renderer = ImageRenderer(content: Hero(icon: NSImage(contentsOf: iconURL)))
        renderer.scale = 2
        guard let cg = renderer.cgImage else { throw NSError(domain: "hero", code: 1) }
        let rep = NSBitmapImageRep(cgImage: cg)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        print("wrote \(out) \(cg.width)x\(cg.height)")
    }
}
