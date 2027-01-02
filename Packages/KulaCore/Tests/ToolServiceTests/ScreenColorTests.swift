import AppKit
import Testing
@testable import ToolService

@MainActor
struct ScreenColorTests {
    @Test func cssFormatsAndAlpha() throws {
        let red = try #require(ScreenColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)))
        #expect(red.formatted(.rgb) == "rgb(255, 0, 0)")
        #expect(red.formatted(.rgba) == "rgba(255, 0, 0, 1)")
        #expect(red.formatted(.hsl) == "hsl(0, 100%, 50%)")
        #expect(ScreenColor(.black)?.formatted(.hsl) == "hsl(0, 0%, 0%)")
        #expect(ScreenColor(.white)?.formatted(.hsl) == "hsl(0, 0%, 100%)")
        #expect(ScreenColor(red: 130, green: 87, blue: 243).formatted(.hex) == "#8257F3")
        let sample = try #require(ScreenColor(NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 0.2)))
        #expect(sample.formatted(.hsla) == "hsla(300, 100%, 50%, 0.2)")
        #expect(sample.formatted(.rgba) == "rgba(255, 0, 255, 0.2)")
    }
}
