import AppKit
import Contracts
import ToolService

/// Native confirmation for every write that needs it.
/// Requests are shown one at a time using the system alert layout.
@MainActor @Observable
final class ConfirmationCenter {
    struct Pending: Identifiable {
        let request: ConfirmationRequest
        let continuation: CheckedContinuation<ConfirmationDecision, Never>
        var id: String { request.id }
    }

    private(set) var queue: [Pending] = []
    private var alert: NSAlert?
    private var activeAlertRequestID: String?

    nonisolated init() {}

    static func title(for request: ConfirmationRequest) -> String {
        return Self.normalizedTitle(request.title ?? NSLocalizedString("执行这项操作", comment: ""))
    }

    private static func normalizedTitle(_ value: String) -> String {
        let clean = value.filter { !"?？!！¿¡".contains($0) }
            .replacingOccurrences(of: #"\s*·\s*"#, with: " ", options: .regularExpression)
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[.。\s]+$"#, with: "", options: .regularExpression)
    }

    func present(_ request: ConfirmationRequest) async -> ConfirmationDecision {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: .rejected); return }
                queue.append(Pending(request: request, continuation: continuation))
                showNextAlert()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(request.id) }
        }
    }

    private func cancel(_ id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).continuation.resume(returning: .rejected)
        if activeAlertRequestID == id, let alert { AppDialog.dismiss(alert) }
    }

    /// Returns a pending system dialog to the front.
    func showPendingAlert() {
        guard let alert else { showNextAlert(); return }
        NSApp.activate()
        alert.window.makeKeyAndOrderFront(nil)
    }

    func rejectAll() {
        let pending = queue
        queue.removeAll()
        pending.forEach { $0.continuation.resume(returning: .rejected) }
        if let alert { AppDialog.dismiss(alert) }
    }

    /// Present the resolved target and changes as one paragraph, rather than exposing
    /// the adapter's field list or raw tool arguments in the alert.
    static func message(for request: ConfirmationRequest, remaining: Int) -> String {
        let preferred = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        let lowerPreferred = preferred.lowercased()
        let isTraditionalChinese = lowerPreferred.hasPrefix("zh-hant") || lowerPreferred.hasPrefix("zh_hant")
            || lowerPreferred.hasPrefix("zh-tw") || lowerPreferred.hasPrefix("zh-hk") || lowerPreferred.hasPrefix("zh-mo")
        let isChinese = lowerPreferred.hasPrefix("zh")
        let isJapanese = lowerPreferred.hasPrefix("ja")
        let usesCJKPunctuation = isChinese || isJapanese
        func format(_ key: String, _ values: CVarArg...) -> String {
            String(format: NSLocalizedString(key, comment: "Confirmation description"), arguments: values)
        }
        func text(_ value: String) -> String {
            value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        func clause(_ value: String) -> String {
            var result = text(value)
            while let last = result.last, "。！？.!?；;".contains(last) { result.removeLast() }
            return result
        }
        func change(_ value: String) -> String {
            let value = text(value)
            guard let separator = value.firstIndex(of: "：") else {
                return clause(value)
            }
            let field = String(value[..<separator])
            let content = String(value[value.index(after: separator)...])
            let names = ["开始": "开始时间", "结束": "结束时间"]
            let name = NSLocalizedString(names[field] ?? field, comment: "")
            let fields = ["标题", "内容", "链接", "名称", "开始", "结束", "地点"]
            guard fields.contains(field) else { return clause(value) }
            return format("%@为「%@」", name, content)
        }
        let target = clause(request.target)
        let operation = target + (request.changes.isEmpty ? "" : usesCJKPunctuation ? (isJapanese ? "、" : "，") : ", ")
        let changes = request.changes.map(change).joined(separator: usesCJKPunctuation ? (isJapanese ? "、" : "，") : "; ")
        var body = clause(operation + changes) + (usesCJKPunctuation ? "。" : ". ")
        if let note = request.note, !note.isEmpty {
            let localizedNote = NSLocalizedString(clause(note), comment: "")
            body += localizedNote + (usesCJKPunctuation ? "。" : ". ")
        }
        if remaining > 0 {
            if usesCJKPunctuation, !body.isEmpty, !body.hasSuffix("。") { body += "。" }
            body += format("另外还有%d项操作需要你确认。", remaining)
        }
        if body.hasSuffix("。") { body.removeLast() }
        if !usesCJKPunctuation { body = body.trimmingCharacters(in: .whitespaces) }
        return body
    }

    private func showNextAlert() {
        guard alert == nil,
              let pending = queue.first else { return }
        let request = pending.request
        let remaining = max(0, queue.count - 1)
        let alert = AppDialog.make()
        alert.messageText = Self.title(for: request)
        alert.informativeText = Self.message(for: request, remaining: remaining)
        let confirm = alert.addButton(withTitle: NSLocalizedString("确认执行", comment: ""))
        confirm.keyEquivalent = "\r"
        alert.addButton(withTitle: NSLocalizedString("不执行", comment: "")).keyEquivalent = "\u{1b}"
        self.alert = alert
        self.activeAlertRequestID = pending.id

        // Schedule presentation after the continuation has been registered. AppKit owns
        // focus, layout, appearance, and keyboard handling, just like a system permission alert.
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.queue.contains(where: { $0.id == pending.id }) else {
                self.alert = nil
                self.activeAlertRequestID = nil
                self.showNextAlert()
                return
            }
            NSApp.activate()
            let response = await AppDialog.present(alert)
            alert.window.orderOut(nil)
            self.alert = nil
            self.activeAlertRequestID = nil
            if let index = self.queue.firstIndex(where: { $0.id == pending.id }) {
                self.queue.remove(at: index).continuation.resume(
                    returning: response == .alertFirstButtonReturn ? .approved : .rejected)
            }
            self.showNextAlert()
        }
    }
}
