import SwiftUI

enum Palette {
    static let windowBg = Color.white
    static let subtleBg = Color(red: 0.980, green: 0.984, blue: 0.992)        // #FAFBFD
    static let codeBg = Color(red: 0.965, green: 0.969, blue: 0.976)          // #F6F7F9
    static let pillTrack = Color(red: 0.918, green: 0.929, blue: 0.949)       // 浅灰胶囊槽
    static let hairline = Color.black.opacity(0.07)
    static let cardBorder = Color.black.opacity(0.085)

    static let textPrimary = Color(red: 0.067, green: 0.094, blue: 0.153)     // #111827
    static let textSecondary = Color(red: 0.420, green: 0.447, blue: 0.502)   // #6B7280
    static let textMuted = Color(red: 0.612, green: 0.639, blue: 0.686)       // #9CA3AF

    static let accentBlue = Color(red: 0.145, green: 0.388, blue: 0.922)      // #2563EB
    static let accentBlueBg = Color(red: 0.937, green: 0.965, blue: 1.0)
    static let successGreen = Color(red: 0.063, green: 0.725, blue: 0.506)    // #10B981
    static let successBg = Color(red: 0.925, green: 0.992, blue: 0.961)
    static let amberText = Color(red: 0.851, green: 0.467, blue: 0.024)       // #D97706
    static let amberBg = Color(red: 1.0, green: 0.984, blue: 0.922)
    static let dangerRed = Color(red: 0.957, green: 0.247, blue: 0.369)
}

/// 精致纯图标按钮（悬停才出现浅背景，无冗长文字）
struct IconButton: View {
    let systemName: String
    var active: Bool = false
    var activeColor: Color = Palette.accentBlue
    var activeBg: Color = Palette.accentBlueBg
    var destructive: Bool = false
    var size: CGFloat = 26
    var iconSize: CGFloat = 12.5
    var tooltip: String = ""
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundColor(foreground)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(background)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
    }

    private var foreground: Color {
        if destructive && isHovered { return Palette.dangerRed }
        if active { return activeColor }
        return isHovered ? Palette.textPrimary : Palette.textSecondary
    }

    private var background: Color {
        if destructive && isHovered { return Palette.dangerRed.opacity(0.10) }
        if active { return activeBg }
        return isHovered ? Color.black.opacity(0.05) : .clear
    }
}
