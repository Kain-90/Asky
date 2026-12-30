import Foundation
import ToolService
@testable import Asky

@main @MainActor
enum EnergyWakeupsRegression {
    static func main() async throws {
        let idle = AppUpdater.wakeDelay(ready: false, remaining: 21_600)
        let ready = AppUpdater.wakeDelay(ready: true, remaining: 21_600)
        precondition(idle == (.seconds(21_600), .seconds(300)))
        precondition(ready == (.seconds(60), .seconds(15)))
        precondition(AppUpdater.wakeDelay(ready: false, remaining: 900).delay == .seconds(900))
        precondition(AppUpdater.wakeDelay(ready: false, remaining: 90_000).delay == idle.delay)
        precondition(AppUpdater.wakeDelay(ready: false, remaining: -1).delay == .zero)
        precondition(AppUpdater.wakeDelay(ready: true, remaining: 30).delay == .seconds(30))
        print("Updater passed (idle 21600s, ready 60s, bounded remaining delay)")

        var reads: [SystemPermission] = []
        let permissions = PermissionSettingsModel(readState: { reads.append($0); return .denied })
        await permissions.refresh()
        precondition(reads.contains(.fullDiskAccess))
        reads.removeAll()
        await permissions.poll()
        precondition(reads == PermissionSettingsModel.permissions.filter { $0 != .fullDiskAccess })
        print("Permissions passed (full disk access excluded from periodic reads)")
    }
}
