import AppKit
import SwiftUI

/// Floating header controls share one inset. Their centers sit on the window's corner circle.
enum FloatingHeaderLayout {
    static let radius: CGFloat = 36
    static let headerControlSize: CGFloat = 36
    static let headerControlInset: CGFloat = radius - headerControlSize / 2
}

/// Shared geometry and typography for in-window glass action menus in Settings, notes and the launcher.
enum GlassMenuLayout {
    static let width: CGFloat = 220
    static let cornerRadius = SettingsChoiceLayout.menuCornerRadius
    static let padding = SettingsChoiceLayout.menuPadding
    static let rowHeight: CGFloat = 36
    static let rowSpacing = SettingsChoiceLayout.rowSpacing
    static let rowCornerRadius = SettingsChoiceLayout.rowCornerRadius
    static let rowHorizontalPadding = SettingsChoiceLayout.rowHorizontalPadding
    static let iconSize = SettingsChoiceLayout.iconSize
    static let iconSlotWidth = SettingsChoiceLayout.iconSize
    static let iconSpacing = SettingsChoiceLayout.iconSpacing
    static let rows = MenuRowMetrics(
        minimumWidth: width, height: rowHeight, fontSize: 14,
        iconSlotWidth: iconSlotWidth, iconSpacing: iconSpacing
    )
    static let rowFont = rows.font
}
