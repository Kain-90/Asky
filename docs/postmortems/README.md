# Asky Postmortem Knowledge Base (`H3`–`H13`)

Structured root-cause cards distilled from Asky's recurring regression families and mapped 1:1 to `scripts/review-diff.py` hotspot rules (`H3`–`H13`) and `scripts/check-repo-rules.py` static invariants (`E1`–`E30`).

Before modifying any hotspot file, read its postmortem card and run the targeted verification commands after editing.

| Hotspot ID | Domain | Postmortem Card | Primary Guardrails |
| :--- | :--- | :--- | :--- |
| `H3-shortcuts` | Global/plugin/local shortcut conflict checks & presets | [H3-shortcuts.md](H3-shortcuts.md) | E17 |
| `H4-window-focus-zorder` | Window focus restoration, z-order suppression & Settings opacity | [H4-window-focus-zorder.md](H4-window-focus-zorder.md) | E18 |
| `H5-glass-morphing-compat` | Liquid Glass morphing, & legacy fallback | [H5-glass-morphing-compat.md](H5-glass-morphing-compat.md) | E4, E14, E26 |
| `H6-dialogs-and-cursor` | Dialog response order, cursor leakage & menu icon layout | [H6-dialogs-and-cursor.md](H6-dialogs-and-cursor.md) | E13, E16, E18 |
| `H7-clipboard-and-drag` | Clipboard image/file classification & cross-app drag/paste | [H7-clipboard-and-drag.md](H7-clipboard-and-drag.md) | E1, E24, E27 |
| `H8-link-preview-cards` | Link metadata fetching & SSRF proxy boundaries | [H8-link-preview-cards.md](H8-link-preview-cards.md) | E9, `PublicFetchPolicy` |
| `H10-localization-and-icons` | 8-language localization parity & MingCute/command icon rules | [H10-localization-and-icons.md](H10-localization-and-icons.md) | E2, E5, E8, E12, `RATCHET-L10N` |
| `H11-notepad` | Built-in Notepad Markdown editor, multi-note store & hotkeys | [H11-notepad.md](H11-notepad.md) | E4, E13, E26 |
| `H12-screenshot` | Screenshot capture, Pin, Scroll Capture & annotations | [H12-screenshot.md](H12-screenshot.md) | E24, E27, E28, E30 |
| `H13-external-mcp` | MCPGateway IPC & the MCP bridge | [H13-external-mcp.md](H13-external-mcp.md) | E1, E27, E29, `check-code-health.py` |
