import Foundation
import Testing
@testable import DeskmatesCore

@Suite struct PathsTests {
    @Test func socketLivesUnderApplicationSupport() {
        let paths = DeskmatesPaths(home: URL(fileURLWithPath: "/Users/test"))
        #expect(paths.socketURL.path == "/Users/test/Library/Application Support/Deskmates/run/bridge.sock")
        #expect(paths.installedHookURL.path == "/Users/test/Library/Application Support/Deskmates/bin/deskmates-hook")
    }

    @Test func socketPathFitsSunPath() {
        // sockaddr_un.sun_path is 104 bytes on macOS, including the NUL.
        let paths = DeskmatesPaths()
        #expect(paths.socketURL.path.utf8.count < 104)
    }
}
