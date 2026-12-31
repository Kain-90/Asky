import SwiftUI
import Theme
import ToolService

struct AboutVersionRow: View {
    var body: some View {
        HStack {
            Text(L10n.text("版本", table: .launcher))
            Spacer(minLength: 0)
            Text(verbatim: "v\(ToolService.currentAppVersion)")
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundStyle(ThemeColor.kTextSubtle)
                .textSelection(.enabled)
                .accessibilityIdentifier("about-version")
        }
    }
}
