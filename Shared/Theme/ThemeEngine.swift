import SwiftUI

public enum BoltThemeID: String, CaseIterable, Identifiable, Codable {
    case amoledMidnight = "amoled_midnight"
    case frostedNord = "frosted_nord"
    case cyberNeon = "cyber_neon"
    case amberTerminal = "amber_terminal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .amoledMidnight: return "AMOLED Midnight"
        case .frostedNord: return "Frosted Nord"
        case .cyberNeon: return "Cyber Neon"
        case .amberTerminal: return "Amber Terminal"
        }
    }

    public var subtitle: String {
        switch self {
        case .amoledMidnight: return "True black OLED + Electric Cyan"
        case .frostedNord: return "Crisp Nordic daylight + Polar Blue"
        case .cyberNeon: return "Synthwave contrast + Magenta / Cyan"
        case .amberTerminal: return "Retro phosphor + Monospace HUD"
        }
    }

    public var tokens: BoltThemeTokens {
        switch self {
        case .amoledMidnight:
            return BoltThemeTokens(
                id: self,
                isLight: false,
                prefersMonospaceTelemetry: false,
                fontMultiplier: 1.0,
                background: Color(hex: 0x000000),
                surface: Color(hex: 0x0B0E14),
                surfaceElevated: Color(hex: 0x131924),
                border: Color.white.opacity(0.10),
                textPrimary: Color(hex: 0xF4F7FB),
                textSecondary: Color(hex: 0x8A96A8),
                accent: Color(hex: 0x00E5FF),
                wifiAccent: Color(hex: 0x00E5FF),
                cellularAccent: Color(hex: 0x10B981),
                success: Color(hex: 0x22C55E),
                warning: Color(hex: 0xF59E0B),
                danger: Color(hex: 0xEF4444),
                cardCornerRadius: 18
            )
        case .frostedNord:
            return BoltThemeTokens(
                id: self,
                isLight: true,
                prefersMonospaceTelemetry: false,
                fontMultiplier: 1.0,
                background: Color(hex: 0xECEFF4),
                surface: Color(hex: 0xFFFFFF),
                surfaceElevated: Color(hex: 0xE5E9F0),
                border: Color(hex: 0x2E3440).opacity(0.12),
                textPrimary: Color(hex: 0x1E2430),
                textSecondary: Color(hex: 0x5C677D),
                accent: Color(hex: 0x2563EB),
                wifiAccent: Color(hex: 0x2563EB),
                cellularAccent: Color(hex: 0x0D9488),
                success: Color(hex: 0x16A34A),
                warning: Color(hex: 0xD97706),
                danger: Color(hex: 0xDC2626),
                cardCornerRadius: 20
            )
        case .cyberNeon:
            return BoltThemeTokens(
                id: self,
                isLight: false,
                prefersMonospaceTelemetry: false,
                fontMultiplier: 1.0,
                background: Color(hex: 0x090514),
                surface: Color(hex: 0x130D26),
                surfaceElevated: Color(hex: 0x1D1438),
                border: Color(hex: 0xFF2A85).opacity(0.28),
                textPrimary: Color(hex: 0xF8F5FF),
                textSecondary: Color(hex: 0xA89AC7),
                accent: Color(hex: 0xFF2A85),
                wifiAccent: Color(hex: 0x00F0FF),
                cellularAccent: Color(hex: 0xFF2A85),
                success: Color(hex: 0x39FF14),
                warning: Color(hex: 0xFFBE0B),
                danger: Color(hex: 0xFF0055),
                cardCornerRadius: 16
            )
        case .amberTerminal:
            return BoltThemeTokens(
                id: self,
                isLight: false,
                prefersMonospaceTelemetry: true,
                fontMultiplier: 1.0,
                background: Color(hex: 0x090704),
                surface: Color(hex: 0x120E07),
                surfaceElevated: Color(hex: 0x1B150A),
                border: Color(hex: 0xFFB000).opacity(0.28),
                textPrimary: Color(hex: 0xFFD57A),
                textSecondary: Color(hex: 0xA68136),
                accent: Color(hex: 0xFFB000),
                wifiAccent: Color(hex: 0xFFB000),
                cellularAccent: Color(hex: 0x84CC16),
                success: Color(hex: 0x84CC16),
                warning: Color(hex: 0xF97316),
                danger: Color(hex: 0xEF4444),
                cardCornerRadius: 10
            )
        }
    }
}

public enum AppFontScale: String, CaseIterable, Codable, Identifiable {
    case compact = "Compact"
    case standard = "Standard"
    case large = "Large"
    case extraLarge = "XL"

    public var id: String { rawValue }

    public var multiplier: CGFloat {
        switch self {
        case .compact: return 0.88
        case .standard: return 1.0
        case .large: return 1.15
        case .extraLarge: return 1.30
        }
    }

    public var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .compact: return .small
        case .standard: return .large
        case .large: return .xLarge
        case .extraLarge: return .xxLarge
        }
    }
}

public struct BoltThemeTokens {
    public let id: BoltThemeID
    public let isLight: Bool
    public let prefersMonospaceTelemetry: Bool
    public let fontMultiplier: CGFloat
    public let background: Color
    public let surface: Color
    public let surfaceElevated: Color
    public let border: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let accent: Color
    public let wifiAccent: Color
    public let cellularAccent: Color
    public let success: Color
    public let warning: Color
    public let danger: Color
    public let cardCornerRadius: CGFloat

    public var colorScheme: ColorScheme { isLight ? .light : .dark }

    public func telemetryFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        let scaled = max(9, (size * fontMultiplier).rounded())
        if prefersMonospaceTelemetry {
            return .system(size: scaled, weight: weight, design: .monospaced)
        }
        return .system(size: scaled, weight: weight, design: .rounded)
    }

    public func withFontMultiplier(_ mult: CGFloat) -> BoltThemeTokens {
        BoltThemeTokens(
            id: id, isLight: isLight, prefersMonospaceTelemetry: prefersMonospaceTelemetry,
            fontMultiplier: mult,
            background: background, surface: surface, surfaceElevated: surfaceElevated,
            border: border, textPrimary: textPrimary, textSecondary: textSecondary,
            accent: accent, wifiAccent: wifiAccent, cellularAccent: cellularAccent,
            success: success, warning: warning, danger: danger, cardCornerRadius: cardCornerRadius
        )
    }
}

@MainActor
public final class ThemeManager: ObservableObject {
    public static let shared = ThemeManager()
    private static let storageKey = "bolt.selectedTheme"
    private static let fontScaleKey = "bolt.fontScale"

    @Published public var selectedTheme: BoltThemeID {
        didSet {
            UserDefaults(suiteName: BoltConstants.appGroupID)?.set(selectedTheme.rawValue, forKey: Self.storageKey)
            UserDefaults.standard.set(selectedTheme.rawValue, forKey: Self.storageKey)
        }
    }

    @Published public var fontScale: AppFontScale {
        didSet {
            UserDefaults(suiteName: BoltConstants.appGroupID)?.set(fontScale.rawValue, forKey: Self.fontScaleKey)
            UserDefaults.standard.set(fontScale.rawValue, forKey: Self.fontScaleKey)
        }
    }

    public var tokens: BoltThemeTokens {
        selectedTheme.tokens.withFontMultiplier(fontScale.multiplier)
    }

    private init() {
        let suite = UserDefaults(suiteName: BoltConstants.appGroupID)
        let suiteRaw = suite?.string(forKey: Self.storageKey)
        let stdRaw = UserDefaults.standard.string(forKey: Self.storageKey)
        if let raw = suiteRaw ?? stdRaw, let theme = BoltThemeID(rawValue: raw) {
            self.selectedTheme = theme
        } else {
            self.selectedTheme = .amoledMidnight
        }

        let scaleRaw = suite?.string(forKey: Self.fontScaleKey) ?? UserDefaults.standard.string(forKey: Self.fontScaleKey)
        if let scaleRaw, let scale = AppFontScale(rawValue: scaleRaw) {
            self.fontScale = scale
        } else {
            self.fontScale = .standard
        }
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public struct BoltCardModifier: ViewModifier {
    let tokens: BoltThemeTokens
    var elevated: Bool = false

    public func body(content: Content) -> some View {
        content
            .background(elevated ? tokens.surfaceElevated : tokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                    .strokeBorder(tokens.border, lineWidth: 1)
            )
    }
}

public extension View {
    func boltCard(_ tokens: BoltThemeTokens, elevated: Bool = false) -> some View {
        modifier(BoltCardModifier(tokens: tokens, elevated: elevated))
    }
}
