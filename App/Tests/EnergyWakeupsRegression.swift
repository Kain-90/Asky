import Foundation
import ToolService
@testable import Asky

@main @MainActor
enum EnergyWakeupsRegression {
    static func main() async throws {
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
