import SwiftUI

enum ManaTheme: String, CaseIterable, Identifiable {
    case iosDefault = "iOS 原生"
    case manaSanctuary = "🌿 瑪娜聖域 (SFC)"
    case ringCommand = "💍 星界環形 (琉璃)"
    case manaBeast = "⚔️ 光闇神獸 (祭壇)"

    var id: String { rawValue }

    var isDark: Bool {
        self != .iosDefault
    }

    var backgroundGradient: LinearGradient {
        switch self {
        case .iosDefault:
            return LinearGradient(colors: [Color(.systemGroupedBackground)], startPoint: .top, endPoint: .bottom)
        case .manaSanctuary:
            return LinearGradient(colors: [Color(red: 0.08, green: 0.16, blue: 0.11), Color(red: 0.04, green: 0.09, blue: 0.06)], startPoint: .top, endPoint: .bottom)
        case .ringCommand:
            return LinearGradient(colors: [Color(red: 0.06, green: 0.08, blue: 0.24), Color(red: 0.14, green: 0.09, blue: 0.31)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .manaBeast:
            return LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.08), Color(red: 0.16, green: 0.05, blue: 0.07)], startPoint: .top, endPoint: .bottom)
        }
    }

    var cardBackground: Color {
        switch self {
        case .iosDefault: return Color(.secondarySystemGroupedBackground)
        case .manaSanctuary: return Color(red: 0.11, green: 0.21, blue: 0.15).opacity(0.92)
        case .ringCommand: return Color(red: 0.12, green: 0.15, blue: 0.38).opacity(0.75)
        case .manaBeast: return Color(red: 0.12, green: 0.10, blue: 0.14).opacity(0.92)
        }
    }

    var borderColor: Color {
        switch self {
        case .iosDefault: return .clear
        case .manaSanctuary: return Color(red: 0.85, green: 0.72, blue: 0.35)
        case .ringCommand: return Color(red: 0.38, green: 0.82, blue: 1.0)
        case .manaBeast: return Color(red: 0.92, green: 0.35, blue: 0.22)
        }
    }

    var accentColor: Color {
        switch self {
        case .iosDefault: return .blue
        case .manaSanctuary: return Color(red: 0.92, green: 0.78, blue: 0.36)
        case .ringCommand: return Color(red: 0.42, green: 0.86, blue: 1.0)
        case .manaBeast: return Color(red: 0.96, green: 0.45, blue: 0.25)
        }
    }

    var primaryButtonGradient: LinearGradient {
        switch self {
        case .iosDefault:
            return LinearGradient(colors: [.blue, Color(red: 0.0, green: 0.32, blue: 0.84)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .manaSanctuary:
            return LinearGradient(colors: [Color(red: 0.18, green: 0.48, blue: 0.28), Color(red: 0.10, green: 0.30, blue: 0.18)], startPoint: .top, endPoint: .bottom)
        case .ringCommand:
            return LinearGradient(colors: [Color(red: 0.20, green: 0.56, blue: 0.95), Color(red: 0.45, green: 0.25, blue: 0.88)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .manaBeast:
            return LinearGradient(colors: [Color(red: 0.75, green: 0.18, blue: 0.15), Color(red: 0.32, green: 0.10, blue: 0.38)], startPoint: .leading, endPoint: .trailing)
        }
    }
}

final class ThemeManager: ObservableObject {
    @Published var current: ManaTheme = .iosDefault

    func cycleNext() {
        let all = ManaTheme.allCases
        if let idx = all.firstIndex(of: current) {
            current = all[(idx + 1) % all.count]
        }
    }
}
