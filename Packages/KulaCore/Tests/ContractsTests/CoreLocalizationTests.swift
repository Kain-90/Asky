import Foundation
import Testing
import Contracts

@Suite struct CoreLocalizationTests {
    @Test func sharedBundleContainsAllBundledLanguagesWithoutAnAppBundle() {
        #expect(CoreLocalization.text("辅助功能", language: "en") == "Accessibility")
        #expect(CoreLocalization.text("辅助功能", language: "zh-Hans") == "辅助功能")
        #expect(CoreLocalization.text("辅助功能", language: "zh-Hant") == "輔助使用")
        #expect(CoreLocalization.text("辅助功能", language: "ja") == "アクセシビリティ")
        #expect(CoreLocalization.text("辅助功能", language: "ko") == "손쉬운 사용")
        #expect(CoreLocalization.text("辅助功能", language: "es") == "Accesibilidad")
        #expect(CoreLocalization.text("辅助功能", language: "fr") == "Accessibilité")
        #expect(CoreLocalization.text("辅助功能", language: "pt") == "Acessibilidade")
        #expect(CoreLocalization.text("插件未安装", language: "en") == "The plugin is not installed")
        #expect(CoreLocalization.text("插件未安装", language: "zh-TW") == "外掛未安裝")
        #expect(CoreLocalization.text("插件未安装", language: "ja-JP") == "プラグインがインストールされていません")
        #expect(CoreLocalization.text("插件未安装", language: "ko-KR") == "플러그인이 설치되지 않았습니다")
        #expect(CoreLocalization.text("插件未安装", language: "es-419") == "El plugin no está instalado")
        #expect(CoreLocalization.text("插件未安装", language: "fr-CA") == "L’extension n’est pas installée")
        #expect(CoreLocalization.text("插件未安装", language: "pt-BR") == "O plugin não está instalado")
        #expect(CoreLocalization.normalizedLanguage("zh-Hant-TW") == "zh-Hant")
        #expect(CoreLocalization.normalizedLanguage("zh-HK") == "zh-Hant")
        #expect(CoreLocalization.normalizedLanguage("fr-CA") == "fr")
        #expect(CoreLocalization.normalizedLanguage("pt-BR") == "pt")
    }

    @Test func messageFormattingPreservesNamesPathsAndErrorCodes() {
        let name = "项目：A → B"
        let template = CoreLocalization.text("安装失败：%@", language: "en")
        #expect(String(format: template, name) == "Installation failed: 项目：A → B")
        let path = "/Users/demo/文档/计划.md"
        let file = CoreLocalization.text("插件文件不存在或路径无效：%@", language: "en")
        #expect(String(format: file, path).hasSuffix(path))
        #expect(ToolError(.permissionDenied, String(format: template, name)).code.rawValue == "permissionDenied")
    }

    @Test func chineseStringsNeverEndWithChineseFullStop() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ContractsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // KulaCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
        let resourceDirs = [
            repoRoot.appendingPathComponent("Packages/KulaCore/Sources/Contracts/Resources"),
            repoRoot.appendingPathComponent("App/Resources"),
        ]
        var checkedFiles = 0
        var violations: [String] = []
        for dir in resourceDirs {
            for locale in ["zh-Hans.lproj", "zh-Hant.lproj"] {
                let localeDir = dir.appendingPathComponent(locale)
                guard FileManager.default.fileExists(atPath: localeDir.path) else { continue }
                let files = try FileManager.default.contentsOfDirectory(at: localeDir, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "strings" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                for file in files {
                    checkedFiles += 1
                    guard let dict = NSDictionary(contentsOf: file) as? [String: String] else {
                        Issue.record("Failed to parse \(file.path)")
                        continue
                    }
                    for (key, value) in dict {
                        if value.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("。") {
                            violations.append("\(locale)/\(file.lastPathComponent): \(key) = \(value)")
                        }
                    }
                }
            }
        }
        #expect(checkedFiles >= 12)
        #expect(violations.isEmpty, "Chinese system copy must not end with '。':\n\(violations.joined(separator: "\n"))")
    }
}
