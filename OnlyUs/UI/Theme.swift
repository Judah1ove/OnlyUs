import SwiftUI

/// Only Us design tokens and the shared glass components.
/// Whole-interface size (Settings → Appearance → Interface size). Five steps: three smaller
/// than the original look, the original, and one larger. Fonts, icons and controls follow it;
/// media cards keep their own Card size setting.
enum UIScale {
    static var level = -1
    static let levels = [-3, -2, -1, 0, 1]
    static let factors: [Int: CGFloat] = [-3: 0.80, -2: 0.87, -1: 0.93, 0: 1.0, 1: 1.08]
    static let labels: [Int: String] = [-3: "XS", -2: "S", -1: "M", 0: "L", 1: "XL"]
    static var factor: CGFloat { factors[level] ?? 1 }
    static func s(_ v: CGFloat) -> CGFloat { v * factor }

    static func typeSize(_ level: Int) -> DynamicTypeSize {
        switch level {
        case ...(-3): return .xSmall
        case -2: return .small
        case -1: return .medium
        case 0: return .large
        default: return .xLarge
        }
    }
}

enum Theme {
    static let pink = Color(red: 1, green: 0.18, blue: 0.533)
    static let plum = Color(red: 0.35, green: 0.086, blue: 0.22)
    static let silver = Color(red: 0.73, green: 0.73, blue: 0.77)
    static let dim = Color(red: 0.49, green: 0.49, blue: 0.53)
    static let danger = Color(red: 1, green: 0.3, blue: 0.37)
    static let cardRadius: CGFloat = 22
    static let panelRadius: CGFloat = 20

    static func accent(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static let accents: [(String, UInt32)] = [
        ("Hot pink", 0xFF2E88), ("Rose", 0xFF5C8A), ("Magenta", 0xE0218A),
        ("Crimson", 0xE11D48), ("Violet", 0xA855F7), ("Silver", 0xC9CBD3)
    ]
}

extension EnvironmentValues {
    private struct AccentKey: EnvironmentKey { static let defaultValue = Theme.pink }
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

// MARK: - Glass

/// Frosted glass: a real blur of whatever is behind (iOS material), optionally tinted by an
/// image's colours, with a soft top-lit edge.
struct GlassBackground: View {
    var ambientKey: String?
    var cornerRadius: CGFloat = Theme.panelRadius
    var ambientOpacity: Double = 0.55

    var body: some View {
        Color.clear
            .overlay {
                if let ambientKey {
                    VaultImage(key: ambientKey, background: .black)
                        .blur(radius: 40, opaque: true)
                        .scaleEffect(1.3)
                        .opacity(ambientOpacity)
                    LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay { Rectangle().fill(.ultraThinMaterial).opacity(ambientKey == nil ? 1 : 0.35) }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
        )
        // Decoration only: the enlarged blurred image must never catch touches.
        .allowsHitTesting(false)
    }
}

extension View {
    func glass(_ ambientKey: String? = nil, radius: CGFloat = Theme.panelRadius, ambientOpacity: Double = 0.55) -> some View {
        background(GlassBackground(ambientKey: ambientKey, cornerRadius: radius, ambientOpacity: ambientOpacity))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Brand

/// The OU monogram: a silver O holding a pink heart, joined by a white U.
struct OUMonogram: View {
    var height: CGFloat = 26
    @Environment(\.accent) private var accent

    var body: some View {
        Canvas { ctx, size in
            let u = size.height / 30
            let stroke = 6 * u
            ctx.stroke(Path(ellipseIn: CGRect(x: 3 * u, y: 3 * u, width: 24 * u, height: 24 * u)),
                       with: .color(Color(white: 0.9)), lineWidth: stroke)
            let cx = 15 * u, cy = 15.6 * u, s = 0.95 * u
            var heart = Path()
            heart.move(to: CGPoint(x: cx, y: cy + 4.6 * s))
            heart.addCurve(to: CGPoint(x: cx - 5.4 * s, y: cy - 2.1 * s), control1: CGPoint(x: cx, y: cy + 4.6 * s), control2: CGPoint(x: cx - 5.4 * s, y: cy + 1.2 * s))
            heart.addCurve(to: CGPoint(x: cx - 2.4 * s, y: cy - 5.2 * s), control1: CGPoint(x: cx - 5.4 * s, y: cy - 3.9 * s), control2: CGPoint(x: cx - 4 * s, y: cy - 5.2 * s))
            heart.addCurve(to: CGPoint(x: cx, y: cy - 3.7 * s), control1: CGPoint(x: cx - 1.3 * s, y: cy - 5.2 * s), control2: CGPoint(x: cx - 0.5 * s, y: cy - 4.6 * s))
            heart.addCurve(to: CGPoint(x: cx + 2.4 * s, y: cy - 5.2 * s), control1: CGPoint(x: cx + 0.5 * s, y: cy - 4.6 * s), control2: CGPoint(x: cx + 1.3 * s, y: cy - 5.2 * s))
            heart.addCurve(to: CGPoint(x: cx + 5.4 * s, y: cy - 2.1 * s), control1: CGPoint(x: cx + 4 * s, y: cy - 5.2 * s), control2: CGPoint(x: cx + 5.4 * s, y: cy - 3.9 * s))
            heart.addCurve(to: CGPoint(x: cx, y: cy + 4.6 * s), control1: CGPoint(x: cx + 5.4 * s, y: cy + 1.2 * s), control2: CGPoint(x: cx, y: cy + 4.6 * s))
            heart.closeSubpath()
            ctx.fill(heart, with: .color(accent))
            var uPath = Path()
            uPath.move(to: CGPoint(x: 34 * u, y: 4 * u))
            uPath.addLine(to: CGPoint(x: 34 * u, y: 19 * u))
            uPath.addArc(center: CGPoint(x: 42 * u, y: 19 * u), radius: 8 * u, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            uPath.addLine(to: CGPoint(x: 50 * u, y: 4 * u))
            ctx.stroke(uPath, with: .color(.white), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
        }
        .frame(width: UIScale.s(height) * 1.9, height: UIScale.s(height))
    }
}

struct Wordmark: View {
    var body: some View {
        // Logo only; the name is in the app icon.
        OUMonogram(height: 24)
            .accessibilityLabel("Only Us")
    }
}

// MARK: - Controls

/// Home / Discover / Videos / Photos style selector with a glass pill on the current option.
struct CategorySelector: View {
    let options: [String]
    @Binding var selection: Int
    @Namespace private var ns
    @Environment(\.accent) private var accent

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selection = i }
                    } label: {
                        Text(label)
                            .font(.system(size: UIScale.s(17), weight: selection == i ? .bold : .medium))
                            .foregroundStyle(selection == i ? .white : .white.opacity(0.8))
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background {
                                if selection == i {
                                    Capsule()
                                        .fill(LinearGradient(colors: [accent.opacity(0.42), Theme.plum.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
                                        .matchedGeometryEffect(id: "pill", in: ns)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("category.\(label)")
                    .accessibilityAddTraits(selection == i ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

/// Smaller chip used for filters and choices.
struct Chip: View {
    let text: String
    var selected = false
    let action: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .white : .white.opacity(0.8))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(
                    Capsule().fill(selected
                        ? AnyShapeStyle(LinearGradient(colors: [accent.opacity(0.42), Theme.plum.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.white.opacity(0.08)))
                )
                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}

/// Minimal outline engagement button with an optional label/count.
struct EngagementButton: View {
    let systemImage: String
    var label: String?
    var tint: Color = .white
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: UIScale.s(21), weight: .regular))
                    .foregroundStyle(tint)
                    .scaleEffect(active ? 1.08 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.45), value: active)
                if let label, !label.isEmpty {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct GlassIconButton: View {
    let systemImage: String
    var size: CGFloat = 42
    var clear = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: UIScale.s(size * 0.44), weight: .medium))
                .foregroundStyle(.white)
                .frame(width: UIScale.s(size), height: UIScale.s(size))
                .background {
                    if clear { Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.75) }
                    else { Circle().fill(.ultraThinMaterial).overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75)) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Small dark-glass label on media, e.g. "▶ 18:27".
struct MediaPill: View {
    let text: String
    var systemImage: String?
    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: UIScale.s(11), weight: .bold)) }
            Text(text).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}

/// Your profile picture (or the monogram) with a soft accent ring.
struct ProfileAvatar: View {
    var size: CGFloat = 44
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accent) private var accent

    var body: some View {
        let v = store.settings.avatarVersion
        ZStack {
            Circle().fill(Color(white: 0.1))
            if v > 0 {
                VaultImage(key: "avatar:\(v)").clipShape(Circle())
            } else {
                OUMonogram(height: size * 0.3)
            }
        }
        .frame(width: UIScale.s(size) - 6, height: UIScale.s(size) - 6)
        .padding(3)
        .overlay(Circle().strokeBorder(LinearGradient(colors: [accent, accent.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5))
    }
}

/// Vertical-mode icon: a portrait phone with a play mark.
struct VerticalModeIcon: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: UIScale.s(size) * 0.16, style: .continuous)
                .stroke(lineWidth: UIScale.s(size) * 0.075)
                .frame(width: UIScale.s(size) * 0.52, height: UIScale.s(size) * 0.86)
            Image(systemName: "play.fill").font(.system(size: UIScale.s(size * 0.24)))
        }
        .frame(width: UIScale.s(size), height: UIScale.s(size))
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.title3.weight(.heavy)).foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyStateView: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(spacing: 12) {
            OUMonogram(height: 34)
            Text(title).font(.title3.bold()).foregroundStyle(.white)
            Text(message).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.headline)
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(accent, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 48)
        .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Frosted sheet background on iOS 16.4+, the standard dark sheet before that.
    @ViewBuilder func glassSheetBackground() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.ultraThinMaterial)
        } else {
            self
        }
    }
}
