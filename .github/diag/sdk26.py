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
p = pathlib.Path('App/Sources/Launcher/PluginUISession.swift'); s = p.read_text()
p.write_text(s.replace('Task { @MainActor in if self?', 'Task { @MainActor [weak self] in if self?'))
# Xcode 26's asset compiler crashes on the newer icon file; both builds go without it.
p = pathlib.Path('project.yml'); s = p.read_text()
s = s.replace('      - path: App/Branding/AskyNative.icon\n        type: file\n        buildPhase: resources\n', '')
p.write_text(re.sub(r'.*ASSETCATALOG_COMPILER_APPICON_NAME.*\n', '', s))
# A method passed straight to Binding crashes Xcode 26's compiler; a closure does the same thing.
for p in pathlib.Path('App/Sources').rglob('*.swift'):
    s = p.read_text(); t = re.sub(r'(Binding\(get: \{[^}\n]*\}, set: )([a-z][\w.]*)\)', r'\1{ \2($0) })', s)
    if t != s: p.write_text(t); print('closure', p)
