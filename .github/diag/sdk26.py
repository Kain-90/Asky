"""Make a checkout build with Xcode 26: used only on this throwaway branch."""
import pathlib, re
p = pathlib.Path('App/Sources/AskyApp.swift'); s = p.read_text()
p.write_text(re.sub(r'.*#available\(macOS 27\.0.*\n', '', s))
p = pathlib.Path('Packages/KulaCore/Sources/ToolService/SystemPermissions.swift'); s = p.read_text()
s = s.replace('    @TaskLocal nonisolated static var allowPrompts = true\n', '    nonisolated static var allowPrompts: Bool { PromptScope.allowPrompts }\n')
s = s.replace('@MainActor\npublic enum SystemPermissions', 'enum PromptScope {\n    @TaskLocal static var allowPrompts = true\n}\n\n@MainActor\npublic enum SystemPermissions')
p.write_text(s)
p = pathlib.Path('Packages/KulaCore/Sources/ToolService/ToolService.swift'); s = p.read_text()
p.write_text(s.replace('SystemPermissions.$allowPrompts', 'PromptScope.$allowPrompts'))
