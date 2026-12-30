import SwiftUI
import Theme

/// Shared geometry for Markdown blocks, forms and share images.
enum ChatCardTokens {
    static let outerCornerRadius: CGFloat = 24
    static let edgeInset: CGFloat = 16
    static let bodyVerticalPadding: CGFloat = 12
    static let previewCornerRadius: CGFloat = 12
    static let actionSpacing: CGFloat = 8
    static let formControlHeight: CGFloat = 34
    static let formControlRadius: CGFloat = 10
    static let coverHeight: CGFloat = 168
    static let entrySpacing: CGFloat = 6
    static let citationNameWidth: CGFloat = 155
    static let sourceWidth: CGFloat = 300
    static let sourceRadius: CGFloat = 18
    static let sourceInset: CGFloat = 6
    static let sourceRowInset = edgeInset - sourceInset
    static let galleryTile: CGFloat = 220
    static let gallerySnapshotRadius: CGFloat = 10
    static let richBlockInset: CGFloat = 14
    static let richActionSize: CGFloat = 24
    static let shareCanvasRadius: CGFloat = 28
}

enum ChatCardBodyStyle {
    case mediaStage, tintedDataBlock

    static let dataInset: CGFloat = 8
}

private struct ChatCardBody: ViewModifier {
    let style: ChatCardBodyStyle
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        switch style {
        case .mediaStage:
            content
                .background(SolidWindowPalette.generatedFilePreviewFill(scheme))
                .clipShape(.rect(cornerRadius: ChatCardTokens.previewCornerRadius))
        case .tintedDataBlock:
            content
                .padding(ChatCardBodyStyle.dataInset)
                .background(SolidWindowPalette.chatCodeBlock(scheme))
                .clipShape(.rect(cornerRadius: ChatCardTokens.previewCornerRadius))
        }
    }
}

extension View {
    func chatCardBody(_ style: ChatCardBodyStyle) -> some View {
        modifier(ChatCardBody(style: style))
    }
}

/// The source panel owns its glass backing. Only the rows draw separators.
struct ChatCardSourceList<Row: View>: View {
    let sources: [URL]
    @ViewBuilder let row: (URL) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sources.enumerated()), id: \.element) { index, url in
                if index > 0 {
                    Rectangle().fill(ThemeColor.kBorder).frame(height: 1)
                        .padding(.horizontal, ChatCardTokens.sourceRowInset).padding(.vertical, 4)
                }
                row(url)
            }
        }
        .padding(ChatCardTokens.sourceInset)
        .frame(width: ChatCardTokens.sourceWidth, alignment: .leading)
    }
}
