import Contracts
import DirectActions
import ScreenshotCore
import SwiftUI
import Theme
import ToolService

/// Exercises the real catalog and SwiftUI view without opening a panel or registering hot keys.
@main
@MainActor
enum LauncherCommandArtworkRegression {
    typealias Kind = LauncherFunctionIcon.Kind

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard let mark = NSImage(named: "AskyLauncherMark") else { fatalError("Missing Asky launcher mark") }
        let size = LauncherLayout.searchIconSize
        precondition(mark.isTemplate && mark.size == NSSize(width: size, height: size))
        verifySettingsSidebar()
        var kinds = AppModel.searchCommands.map { Kind.searchCommand($0.0) }
        kinds += [.quit, .timeZone]

        var names = Set<String>()
        for kind in kinds {
            guard let name = kind.assetName, let image = NSImage(named: name) else {
                fatalError("Missing launcher artwork for \(kind.assetName ?? kind.symbol)")
            }
            precondition(!image.isTemplate && image.size == NSSize(width: 20, height: 20), name)
            precondition(MingCute.hasSymbol(kind.symbol), "Missing fallback for \(name)")
            names.insert(name)
        }
        precondition(names.count == kinds.count)
        precondition(Kind.searchCommand("clipboard").assetName == "Launcher-clipboard")
        for id in ScreenshotCommand.allCommandIDs {
            precondition(Kind.searchCommand(id).assetName == "Launcher-" + id)
        }
        precondition(Kind.searchCommand("link").assetName == "Launcher-link")
        precondition(Kind.searchCommand("quickLinks").assetName == "Launcher-quickLinks")
        precondition(Kind.searchCommand("quicklink-create").assetName == "Launcher-quicklink-create")
        precondition(MingCute.hasSymbol(Kind.searchCommand("quicklink-create").symbol))
        precondition(QuicklinkIconCatalog.resolve(nil) == "link" && QuicklinkIconCatalog.resolve("unavailable") == "link")
        precondition(QuicklinkIconCatalog.symbols.allSatisfy(MingCute.hasSymbol))
        precondition(Kind.searchCommand("plugins").assetName == "Launcher-plugins")
        for panel in PanelCommand.calculations {
            precondition(Kind.searchCommand(panel.id).assetName == "Launcher-\(panel.id)")
        }
        try verifyPluginIcons()

        for scheme in [ColorScheme.light, .dark] {
            verifyLinkRows(scheme)
            verifyCommandTagsAndMetadata(scheme)
            for id in ScreenshotCommand.allCommandIDs {
                verifyResultIcon(id, scheme)
            }
            for id in ["link", "quickLinks", "quicklink-create", "files", "applications"] {
                verifyResultIcon(id, scheme)
            }
            for scale in [1, 2] {
                let tile = LauncherFunctionIcon(kind: .searchCommand("clipboard"))
                    .settingsListIcon().padding(2)
                let bitmap = NSBitmapImageRep(data: pixels(tile, scheme, scale))!
                precondition(bitmap.pixelsWide == 24 * scale && bitmap.pixelsHigh == 24 * scale)
                for x in 0..<bitmap.pixelsWide {
                    let visible = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)!.alphaComponent > 0.5
                    precondition(visible == (2 * scale..<22 * scale).contains(x), "Expected a 20 pt settings icon")
                }
                let link = Quicklink(name: "Docs", template: "~/Documents", iconSymbol: "book")
                let expectedIcon = LauncherFunctionIcon(kind: .quicklinkIcon("book"))
                let expectedPixels = pixels(expectedIcon, scheme, scale)
                precondition(pixels(QuicklinkArtwork(item: link), scheme, scale) == expectedPixels)
                let defaultPixels = pixels(LauncherFunctionIcon(kind: .quicklinkIcon(nil)), scheme, scale)
                precondition(expectedPixels != defaultPixels)
                precondition(pixels(QuicklinkArtwork(item: link).settingsListIcon(), scheme, scale)
                             == pixels(expectedIcon.settingsListIcon(), scheme, scale))
                let web = Quicklink(name: "Web", template: "https://example.org", applicationPath: "/Applications/Safari.app")
                precondition(pixels(QuicklinkArtwork(item: web), scheme, scale) == defaultPixels)
                let reference = pixels(LauncherFunctionIcon(kind: .quickLinks), scheme, scale)
                for artwork in [defaultPixels, expectedPixels] {
                    verifyQuicklinkTile(artwork, reference: reference, scale: scale)
                }
                for scope in ClipboardAccess.SearchScope.allCases {
                    let icon = scope.typeLabel.label.fixedSize()
                        .frame(width: 16, height: 16, alignment: .leading).clipped()
                    let renderer = ImageRenderer(content: icon
                        .environment(\.colorScheme, scheme)
                        .environment(\.displayScale, CGFloat(scale)))
                    renderer.scale = CGFloat(scale)
                    let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
                    var visible = false
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                            guard color.alphaComponent > 0.5 else { continue }
                            visible = true
                            precondition(color.saturationComponent < 0.05, "Colored clipboard filter: \(scope)")
                        }
                    }
                    precondition(visible, "Missing clipboard filter: \(scope)")
                }
                for kind in kinds {
                    let view = LauncherFunctionIcon(kind: kind)
                        .foregroundStyle(scheme == .light ? Color.black : Color.white)
                        .environment(\.colorScheme, scheme)
                        .environment(\.displayScale, CGFloat(scale))
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = CGFloat(scale)
                    guard let image = renderer.cgImage, image.width == 24 * scale, image.height == 24 * scale else {
                        fatalError("Incorrect launcher icon layout for \(kind.symbol)")
                    }
                    let pixels = NSBitmapImageRep(cgImage: image)
                    let mid = 12 * scale
                    precondition(pixels.colorAt(x: 0, y: mid)?.alphaComponent == 0, "Missing row inset")
                    precondition(pixels.colorAt(x: mid, y: mid)?.alphaComponent == 1, "Empty tile")
                    if let name = kind.assetName {
                        // Sample the tile corners inside the transparent 24 pt slot.
                        let inset = mid - Int(LauncherIconTile.size) * scale / 2
                        let edges = [inset, image.width - inset - 1]
                        for x in edges {
                            for y in edges {
                                // Allow slight antialiasing at 1×.
                                precondition(pixels.colorAt(x: x, y: y)!.alphaComponent < 0.05,
                                             "Opaque corner in \(name) @\(scale)x at (\(x), \(y))")
                            }
                        }
                    }
                }
            }
        }
        if let dumpFlag = CommandLine.arguments.firstIndex(of: "--dump-preview"),
           CommandLine.arguments.indices.contains(dumpFlag + 1) {
            try dumpRowPreview(to: URL(filePath: CommandLine.arguments[dumpFlag + 1]))
        }
        print("Verified \(names.count) command icons at 1x and 2x in both appearances")
    }

    private static func verifySettingsSidebar() {
        let titleX = SettingsMetrics.sidebarContentInset + SettingsMetrics.sidebarIconSize + SettingsMetrics.sidebarIconSpacing
        precondition(titleX == 52 && SettingsMetrics.rowTitleSize == 14)
        precondition(Set(SettingsTab.allCases.map(\.iconAsset)).count == SettingsTab.allCases.count)
        precondition(SettingsTab.screenshot.iconAsset == "SettingsSidebar-screenshot" && SettingsTab.screenshot.iconNeedsDarkSurfaceRim)
        let monochrome: Set<SettingsTab> = [.general, .shortcuts, .permissions]
        for tab in SettingsTab.allCases {
            let name = tab.sidebarIconAsset
            guard let asset = NSImage(named: name) else { fatalError("Missing sidebar icon: \(name)") }
            precondition(!asset.isTemplate && asset.size == NSSize(width: 16, height: 16), name)
            for scheme in [ColorScheme.light, .dark] {
                for scale in [1, 2] {
                    let image = NSBitmapImageRep(data: pixels(SettingsSidebarIcon(tab: tab), scheme, scale))!
                    let edge = 20 * scale
                    precondition(image.pixelsWide == edge && image.pixelsHigh == edge, name)
                    precondition(image.colorAt(x: edge / 2, y: edge / 2)!.alphaComponent > 0.9, name)
                    for x in [0, edge - 1] {
                        for y in [0, edge - 1] {
                            precondition(image.colorAt(x: x, y: y)!.alphaComponent < 0.05, "Opaque corner: \(name)")
                        }
                    }
                    var colored = false
                    for y in 0..<edge {
                        for x in 0..<edge {
                            let color = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                            if color.alphaComponent > 0.5 && color.saturationComponent > 0.1 { colored = true }
                        }
                    }
                    precondition(colored == !monochrome.contains(tab), "Unexpected sidebar palette: \(name)")
                    let search = SettingsSidebarIcon.searchResult(tab.iconAsset)
                    let result = NSBitmapImageRep(data: pixels(search, scheme, scale))!
                    let expected = NSBitmapImageRep(data: pixels(SettingsSidebarIcon(tab: tab, size: 15), scheme, scale))!
                    precondition(result.pixelsWide == 15 * scale && result.pixelsHigh == 15 * scale, name)
                    // Fractional dark-mode outlines can round differently in a conditional SwiftUI view.
                    let interior = (2 * scale)..<(13 * scale)
                    for y in interior {
                        for x in interior {
                            precondition(result.colorAt(x: x, y: y) == expected.colorAt(x: x, y: y), name)
                        }
                    }
                }
            }
        }
        print("Verified \(SettingsTab.allCases.count) settings sidebar icons and search results at 1x and 2x in both appearances")
    }

    private static func verifyPluginIcons() throws {
        let root = URL(filePath: FileManager.default.currentDirectoryPath)
        let example = root.appending(path: "examples/plugins/bookmarks")
        let data = try Data(contentsOf: example.appending(path: "asky-plugin.json"))
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        let logo = NSImage(contentsOf: example.appending(path: manifest.icon!))!
        var command = manifest.commands!.first!
        let tile = Kind.pluginCommand(command, logo: logo)
        precondition(tile.logo == nil && tile.assetName == nil && tile.symbol == "bookmark")
        precondition(tile.background == ToolIconPalette.orange)
        command.iconColor = nil
        precondition(Kind.pluginCommand(command, logo: logo).background == ToolIconPalette.blue)
        command.icon = nil
        let original = Kind.pluginCommand(command, logo: logo)
        let fallback = Kind.pluginCommand(command, logo: nil)
        precondition(original.logo === logo && fallback.assetName == Kind.plugin.assetName)
        for icon in PluginIcon.allCases {
            precondition(MingCute.hasSymbol(icon.symbol))
            _ = MingCute.image(icon.symbol)
        }
        for scheme in [ColorScheme.light, .dark] {
            let expected = Image(nsImage: logo).renderingMode(.original).resizable().scaledToFit()
                .frame(width: 20, height: 20).frame(width: 24, height: 24)
            for scale in [1, 2] {
                precondition(pixels(LauncherFunctionIcon(kind: original), scheme, scale) == pixels(expected, scheme, scale))
                precondition(pixels(LauncherFunctionIcon(kind: fallback), scheme, scale)
                             == pixels(LauncherFunctionIcon(kind: .plugin), scheme, scale))
            }
            let result = SearchResult(source: .keyword, target: .init(kind: "plugin-command", identifier: "bookmarks/main"),
                                      title: command.title, actions: [.open])
            let row = ResultRow(result: result, selected: false, keyword: nil, pluginIcon: tile)
                .frame(width: 300)
            let image = NSBitmapImageRep(data: pixels(row, scheme, 2))!
            for x in 0..<48 {
                let pixel = image.colorAt(x: Int(LauncherLayout.rowHorizontalPadding * 2) + x, y: image.pixelsHigh / 2)!
                precondition((pixel.alphaComponent > 0.5) == (3..<45).contains(x))
            }
            let strip = HStack(spacing: 12) {
                LauncherFunctionIcon(kind: original)
                LauncherFunctionIcon(kind: tile)
                LauncherFunctionIcon(kind: fallback)
            }
            .padding(12)
            .background(scheme == .light ? Color.white : Color.black)
            let file = scheme == .light ? "plugin-icons-light.png" : "plugin-icons-dark.png"
            try pixels(strip, scheme, 3).write(to: root.appending(path: "build/" + file))
        }
        print("Verified \(PluginIcon.allCases.count) bundled plugin glyphs, logo, command tile and fallback")
    }

    private static func verifyQuicklinkTile(_ artwork: Data, reference: Data, scale: Int) {
        let tile = NSBitmapImageRep(data: artwork)!
        let command = NSBitmapImageRep(data: reference)!
        // Compare both ends of the gradient outside the glyph and search badge.
        for y in [3, 20] {
            let pixel = tile.colorAt(x: 12 * scale, y: y * scale)!.usingColorSpace(.sRGB)!
            let expected = command.colorAt(x: 12 * scale, y: y * scale)!.usingColorSpace(.sRGB)!
            precondition(pixel.alphaComponent == 1 && abs(pixel.redComponent - expected.redComponent) < 0.05
                         && abs(pixel.greenComponent - expected.greenComponent) < 0.05
                         && abs(pixel.blueComponent - expected.blueComponent) < 0.05, "Quicklink gradient mismatch")
        }
        for y in (4 * scale)..<(20 * scale) {
            for x in (4 * scale)..<(20 * scale) {
                let pixel = tile.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.9 { return }
            }
        }
        preconditionFailure("Expected a white Quicklink glyph")
    }

    // At 2× the 1.5 pt inset on either side of the 21 pt tile is exactly three pixels.
    private static func verifyLinkRows(_ scheme: ColorScheme) {
        let long = "https://docs.github.com/articles/using-the-api?section=authentication"
        for template in [long, "obsidian://open?vault=Notes", "~/Projects"] {
            let link = Quicklink(name: "Project", template: template)
            func render(_ subtitle: String) -> Data {
                let result = SearchResult(source: .keyword, target: .init(kind: "quicklink", identifier: link.id.uuidString),
                                          title: link.name, subtitle: subtitle, actions: [.open])
                let row = ResultRow(result: result, selected: false, keyword: nil, quicklink: link)
                return pixels(row.frame(width: 600), scheme, 2)
            }
            precondition((render(template) != render("")) == (link.targetKind == .localPath),
                         "Only local paths should appear beside a Quicklink name")
        }
    }

    private static func verifyCommandTagsAndMetadata(_ scheme: ColorScheme) {
        precondition(LauncherLayout.rowHeight == 40 && LauncherLayout.sectionHeaderHeight == 32,
                     "Expected upgraded Launcher row and section header geometry")
        precondition(LauncherTypography.rowTitleSize > LauncherTypography.rowSubtitleSize
                     && LauncherTypography.rowSubtitleSize == 13 && LauncherTypography.rowTagSize == 13
                     && LauncherTypography.rowAccessorySize == 13 && LauncherTypography.sectionHeaderSize == 11,
                     "Expected consistent Launcher metadata and smaller section headings")

        // Filled command tags must paint their interior surface without a bordered keycap outline.
        for text in ["ql", "capture", "calc", "cb"] {
            let tag = NSBitmapImageRep(data: pixels(LauncherCommandTag(text: text), scheme, 2))!
            let label = Text(verbatim: text).font(LauncherTypography.rowTag).fixedSize()
            let labelWidth = NSBitmapImageRep(data: pixels(label, scheme, 2))!.pixelsWide
            precondition(tag.pixelsHigh == 36 && tag.pixelsWide == labelWidth + 24,
                         "Expected an 18 pt tag with 6 pt padding on each side")
        }
        let normalTagPixels = pixels(LauncherCommandTag(text: "go", emphasized: false), scheme, 2)
        let tagBitmap = NSBitmapImageRep(data: normalTagPixels)!
        let interiorAlpha = tagBitmap.colorAt(x: 4, y: tagBitmap.pixelsHigh / 2)?.alphaComponent ?? 0
        precondition(interiorAlpha > 0.05, "Expected filled background inside LauncherCommandTag")
        let selectedTagPixels = pixels(LauncherCommandTag(text: "go", emphasized: true), scheme, 2)
        precondition(selectedTagPixels != normalTagPixels, "Selected LauncherCommandTag should lift its fill")

        // Website search rows show clean host metadata and filled command tag.
        let google = SearchResult(source: .keyword, target: .init(kind: "url", identifier: "https://www.google.com/search?q=orca"),
                                  title: "Google 搜索", actions: [])
        let googleWithTag = ResultRow(result: google, selected: false, keyword: "go", commandTag: "go")
        let googleWithoutTag = ResultRow(result: google, selected: false, keyword: "go", commandTag: "")
        precondition(pixels(googleWithTag.frame(width: 600), scheme, 2) != pixels(googleWithoutTag.frame(width: 600), scheme, 2),
                     "Expected command tag to render on built-in web search row")

        // File rows show abbreviated parent path beside filename.
        let homeFile = SearchResult(source: .file, target: .init(kind: "file", identifier: NSHomeDirectory() + "/orca"),
                                    title: "orca", actions: [])
        let rootFile = SearchResult(source: .file, target: .init(kind: "file", identifier: "/orca"),
                                    title: "orca", actions: [])
        precondition(pixels(ResultRow(result: homeFile, selected: false, keyword: nil).frame(width: 600), scheme, 2)
                     != pixels(ResultRow(result: rootFile, selected: false, keyword: nil).frame(width: 600), scheme, 2),
                     "Expected file row to render parent directory metadata")
    }

    private static func dumpRowPreview(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sampleRows: [(section: String?, row: ResultRow)] = [
            ("APP 应用", ResultRow(
                result: SearchResult(source: .app, target: .init(kind: "app", identifier: "/Applications/Safari.app"),
                                     title: "Orca", actions: []),
                selected: false, keyword: nil)),
            ("文件文档", ResultRow(
                result: SearchResult(source: .file, target: .init(kind: "file", identifier: NSHomeDirectory() + "/orca"),
                                     title: "orca", actions: []),
                selected: false, keyword: nil)),
            ("搜索指令", ResultRow(
                result: SearchResult(source: .keyword, target: .init(kind: "search-command", identifier: "files"),
                                     title: "搜索文件", actions: []),
                selected: false, keyword: nil, commandTag: "file")),
            (nil, ResultRow(
                result: SearchResult(source: .keyword, target: .init(kind: "search-command", identifier: "quicklink-create"),
                                     title: "创建快速链接", actions: []),
                selected: false, keyword: nil, commandTag: "qlc")),
            ("默认搜索", ResultRow(
                result: SearchResult(source: .keyword, target: .init(kind: "url", identifier: "https://www.google.com/search?q=orca"),
                                     title: "Google 搜索", actions: []),
                selected: true, keyword: "go", commandTag: "go")),
            (nil, ResultRow(
                result: SearchResult(source: .keyword, target: .init(kind: "url", identifier: "https://www.youtube.com/results?search_query=orca"),
                                     title: "YouTube 搜索", actions: []),
                selected: false, keyword: "yt", commandTag: "yt")),
            (nil, ResultRow(
                result: SearchResult(source: .keyword, target: .init(kind: "url", identifier: "https://www.douyin.com/search/orca"),
                                     title: "抖音搜索", actions: []),
                selected: false, keyword: "dy", commandTag: "dy")),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let surface = scheme == .dark
                ? Color(.sRGB, red: 0.14, green: 0.14, blue: 0.15, opacity: 1)
                : Color(.sRGB, red: 0.96, green: 0.96, blue: 0.97, opacity: 1)
            let preview = VStack(spacing: 0) {
                ForEach(Array(sampleRows.enumerated()), id: \.offset) { _, item in
                    if let header = item.section {
                        Text(header)
                            .font(LauncherTypography.sectionHeader)
                            .foregroundStyle(ThemeColor.kTextSubtle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, LauncherLayout.rowHorizontalPadding)
                            .padding(.top, 6)
                            .padding(.bottom, 4)
                            .frame(height: LauncherLayout.sectionHeaderHeight, alignment: .bottom)
                    }
                    item.row
                }
            }
            .padding(.horizontal, LauncherLayout.listHorizontalPadding)
            .padding(.vertical, 12)
            .frame(width: LauncherLayout.toolbarWidth)
            .background(surface)
            let name = scheme == .dark ? "launcher-rows-dark.png" : "launcher-rows-light.png"
            try pixels(preview, scheme, 2).write(to: directory.appending(path: name))
        }
    }

    private static func verifyResultIcon(_ id: String, _ scheme: ColorScheme) {
        let result = SearchResult(source: .keyword, target: .init(kind: "search-command", identifier: id),
                                  title: id, actions: [])
        let row = ResultRow(result: result, selected: false, keyword: nil)
            .frame(width: 300)
        let image = NSBitmapImageRep(data: pixels(row, scheme, 2))!
        let start = Int(LauncherLayout.rowHorizontalPadding * 2)
        let mid = image.pixelsHigh / 2
        for i in 0..<48 {
            let visible = image.colorAt(x: start + i, y: mid)!.alphaComponent > 0.5
            precondition(visible == (3..<45).contains(i), "Incorrect result icon bounds for \\(id) at pixel \\(i)")
        }
    }

    private static func pixels(_ view: some View, _ scheme: ColorScheme, _ scale: Int) -> Data {
        let renderer = ImageRenderer(content: view
            .environment(\.colorScheme, scheme)
            .environment(\.displayScale, CGFloat(scale)))
        renderer.scale = CGFloat(scale)
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            fatalError("Unable to render command artwork")
        }
        return data
    }
}
