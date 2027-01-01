import Contracts
import ToolService

/// Native calendar and contacts access, wired once by the App.
public struct NativeTools: Sendable {
    public let eventKit = EventKitBridge()
    public let contacts = ContactsBridge()

    public init() {}

    public func adapters() -> [any ToolAdapter] {
        [CalendarListTool(eventKit), CalendarSearchTool(eventKit), CalendarCreateTool(eventKit),
         CalendarUpdateTool(eventKit), CalendarDeleteTool(eventKit)]
    }

    public func register(into service: ToolService) async {
        for a in adapters() {
            await service.register(a)
        }
    }
}
