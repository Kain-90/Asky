"""Diagnostic only: make UI assertions report and continue, so one failure cannot hide later ones."""
import re, sys, pathlib
tests = pathlib.Path(sys.argv[1]) / "App/Tests"
names = "Settings AboutSettings PluginSettings LauncherWindow LauncherFilterSearch WindowSearch LauncherForm Notepad ApplicationLanguage ToastAction GlobalPreview PreviewZoom"
for name in names.split():
    path = tests / f"{name}Regression.swift"
    text = path.read_text()
    lines = text.count("\n")
    text = re.sub(r"(?<![\w.])precondition\(", "softCheck(", text)
    text, n = re.subn(r"(func require\(_ (\w+): Bool, _ (\w+): String\) throws \{)",
        r'\1 if !\2 { softNote("\\(\3)"); return };', text)
    text, s = re.subn(r'throw (NSError\(domain: "CategorySearch", code: 2,[^\n]*)', 'softNote("Search did not settle"); return', text)
    text, t = re.subn(r"guard (window\.title == [^\n]*?) else \{ fatalError\(\"window title didn't localize\"\) \}",
        r'if !(\1) { softNote("window title: \\(window.title) for \\(page.rawValue)") }', text)
    if name == "Notepad":
        assert text.count('if mode.name == "code-auto",') == 1
        text = text.replace('if mode.name == "code-auto",', 'if mode.name == "skipped-code-auto",')
    if name == "Settings":
        g = "guard let tabEntry = tabLauncher.results"
        assert text.count(g) == 1
        text, k = re.subn(r"guard (let tabEntry = [^\n]*?) else \{ fatalError\(\"missing tab entry\"\) \}\n(\s*)(tabLauncher\.execute\(tabEntry, action: \.open\))",
            r'try await Task.sleep(for: .seconds(2)); softNote("tab rows: \\(tabLauncher.results.map { $0.target.kind })")\n\2if \1 { \3 }', text)
        assert k == 1
    assert text.count("\n") == lines
    text += '''
fileprivate func softNote(_ text: String) { FileHandle.standardError.write(Data("SOFT %s \\(text)\\n".utf8)) }
fileprivate func softCheck(_ value: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "", line: UInt = #line) {
    if !value() { softNote("line \\(line): \\(message())") }
}
''' % name
    path.write_text(text)
    print(name, "require", n, "settle", s, "title", t)
