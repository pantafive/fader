import Foundation
import Testing

@Suite("Process identity")
struct ProcessIdentityTests {
    @Test("a browser helper inside the browser bundle stays with the browser")
    func helperInsideOwnerBundle() {
        let result = ProcessIdentity.resolve(
            pid: 200, ownerPID: 100,
            executablePath: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
            ownerBundlePath: "/Applications/Browser.app",
            processBundleID: "com.example.browser.helper"
        )
        #expect(result == .responsibleApp)
    }

    @Test("OS services such as WebKit's GPU process stay with the responsible app")
    func systemServiceStaysWithOwner() {
        let result = ProcessIdentity.resolve(
            pid: 200, ownerPID: 100,
            executablePath: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
                + "com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU",
            ownerBundlePath: "/Applications/Safari.app",
            processBundleID: "com.apple.WebKit.GPU"
        )
        #expect(result == .responsibleApp)
        #expect(ProcessIdentity.isSystemPath("/usr/bin/afplay"))
    }

    @Test("a program started from a terminal or agent gets its own row")
    func standaloneProgramFromTerminal() {
        let result = ProcessIdentity.resolve(
            pid: 300, ownerPID: 100,
            executablePath: "/Users/me/games/out/build/splitsecond",
            ownerBundlePath: "/Applications/Utilities/Terminal.app",
            processBundleID: nil
        )
        #expect(result == .standalone(key: "exe:/Users/me/games/out/build/splitsecond", name: "splitsecond"))
    }

    @Test("an app binary run directly from a terminal keeps its bundle identifier")
    func bundledAppRunFromTerminal() {
        let result = ProcessIdentity.resolve(
            pid: 300, ownerPID: 100,
            executablePath: "/Applications/Player.app/Contents/MacOS/Player",
            ownerBundlePath: "/Applications/Utilities/Terminal.app",
            processBundleID: "com.example.player"
        )
        #expect(result == .ownBundle("com.example.player"))
    }

    @Test("a process responsible for itself without a bundle is not dropped")
    func unbundledSelfResponsible() {
        let result = ProcessIdentity.resolve(
            pid: 300, ownerPID: 300,
            executablePath: "/opt/homebrew/bin/mpv",
            ownerBundlePath: nil,
            processBundleID: nil
        )
        #expect(result == .standalone(key: "exe:/opt/homebrew/bin/mpv", name: "mpv"))
    }

    @Test("a regular app keeps its bundle row")
    func regularApp() {
        let result = ProcessIdentity.resolve(
            pid: 100, ownerPID: 100,
            executablePath: "/Applications/Music.app/Contents/MacOS/Music",
            ownerBundlePath: "/Applications/Music.app",
            processBundleID: "com.apple.Music"
        )
        #expect(result == .ownBundle("com.apple.Music"))
    }

    @Test("an unreadable path falls back to the responsible app")
    func unknownPath() {
        let result = ProcessIdentity.resolve(
            pid: 300, ownerPID: 100, executablePath: nil,
            ownerBundlePath: nil, processBundleID: nil
        )
        #expect(result == .responsibleApp)
    }
}
