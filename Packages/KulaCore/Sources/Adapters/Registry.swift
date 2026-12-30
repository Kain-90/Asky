import Foundation
import MapKit
import Contracts
import ToolService

/// All native tool adapters, wired once by the App.
public struct NativeTools: Sendable {
    public let eventKit = EventKitBridge()
    public let contacts = ContactsBridge()
    public let chrome = ChromeBridge()
    public let notes: NotesBridge
    private let messagesEnabled: @Sendable () -> Bool
    private let contactsEnabled: @Sendable () -> Bool
    private let messagesDays: @Sendable () -> Int
    private let bookmarksLoader: @Sendable () throws -> [ChromeBookmark]
    private let builtin: AskyBuiltinToolsConfig?

    public init(notesFolders: @escaping @Sendable () -> [NotesFolder],
                messagesEnabled: @escaping @Sendable () -> Bool = { false },
                messagesDays: @escaping @Sendable () -> Int = { 3 },
                contactsEnabled: @escaping @Sendable () -> Bool = { false },
                bookmarksLoader: @escaping @Sendable () throws -> [ChromeBookmark] = { try ChromeBookmarkService.read() },
                builtin: AskyBuiltinToolsConfig? = nil) {
        self.messagesEnabled = messagesEnabled
        self.messagesDays = messagesDays
        self.contactsEnabled = contactsEnabled
        self.bookmarksLoader = bookmarksLoader
        self.builtin = builtin
        notes = NotesBridge(allowed: notesFolders)
    }

    public func adapters() -> [any ToolAdapter] {
        var all: [any ToolAdapter] = [
            CalendarListTool(eventKit), CalendarSearchTool(eventKit), CalendarCreateTool(eventKit), CalendarUpdateTool(eventKit), CalendarDeleteTool(eventKit),
            RemindersListTool(eventKit), RemindersCreateTool(eventKit),
            NotesListFoldersTool(notes), NotesSearchTool(notes), NotesReadTool(notes), NotesCreateTool(notes), NotesAppendTool(notes),
            ContactsSearchTool(contacts), MessagesDraftTool(contacts),
            MessagesSearchTool(enabled: messagesEnabled, days: messagesDays, names: { [contacts, contactsEnabled] in
                contactsEnabled() ? contacts.nameIndex() : [:]
            }),
            ChromeListTabsTool(chrome), ChromeActivateTabTool(chrome),
            ChromeSearchBookmarksTool(loadBookmarks: bookmarksLoader), ChromeOpenURLTool(),
            ShortcutsListTool(), ShortcutsRunTool(), WebSearchTool(), WebReadPageTool(), MapsSearchPlacesTool(), MapsRoutesTool(),
            ApplicationMenuSearchTool(), ApplicationMenuClickTool(),
        ]
        if let builtin {
            all += builtin.adapters()
        }
        return all
    }

    public func register(into service: ToolService) async {
        for a in adapters() {
            await service.register(a)
        }
    }
}
