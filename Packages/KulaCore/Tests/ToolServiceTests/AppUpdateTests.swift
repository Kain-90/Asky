import Foundation
import Testing
@testable import ToolService

@Suite struct AppUpdateTests {
    @Test func onlyHigherVersionsAreUpdates() {
        #expect(AppUpdate.isNewer("v0.0.3", than: "0.0.2"))
        #expect(AppUpdate.isNewer("0.0.10", than: "0.0.9"))
        #expect(AppUpdate.isNewer("1.0", than: "0.9.9"))
        #expect(!AppUpdate.isNewer("v0.0.2", than: "0.0.2"))
        #expect(!AppUpdate.isNewer("1.0", than: "1.0.0"))
        #expect(!AppUpdate.isNewer("0.0.2", than: "0.1.0"))
    }

    @Test func checksumParsingAndHashing() throws {
        let line = "623573c5f1258067bf39043c4ed68a00836f7a5a72b053947bb6710b723fe0d3  Asky-0.0.2-macos-arm64.zip\n"
        #expect(AppUpdate.parseChecksum(line) == "623573c5f1258067bf39043c4ed68a00836f7a5a72b053947bb6710b723fe0d3")
        #expect(AppUpdate.parseChecksum("Not Found") == nil)
        let file = FileManager.default.temporaryDirectory.appending(path: "asky-update-\(UUID()).txt")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try AppUpdate.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func sessionConfigurationUsesBoundedTimeoutsAndNoConnectivityWait() {
        let lookup = AppUpdate.sessionConfiguration(requestTimeout: 20, resourceTimeout: 30)
        #expect(lookup.timeoutIntervalForRequest == 20)
        #expect(lookup.timeoutIntervalForResource == 30)
        #expect(!lookup.waitsForConnectivity)

        let download = AppUpdate.sessionConfiguration(requestTimeout: 30, resourceTimeout: 600)
        #expect(download.timeoutIntervalForRequest == 30)
        #expect(download.timeoutIntervalForResource == 600)
        #expect(!download.waitsForConnectivity)
    }

    @Test func cancellationDetectionRecognizesBothErrors() {
        #expect(AppUpdate.isCancellation(CancellationError()))
        #expect(AppUpdate.isCancellation(URLError(.cancelled)))
        #expect(!AppUpdate.isCancellation(URLError(.timedOut)))
    }
}
