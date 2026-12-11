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
            executablePath: "/Users/me/bin/ding",
            ownerBundlePath: nil,
            processBundleID: nil
        )
        #expect(result == .standalone(key: "exe:/Users/me/bin/ding", name: "ding"))
    }

    @Test("a Homebrew program keeps its key across upgrades")
    func homebrewKeyIsVersionless() {
        // The kernel reports the keg path, not the /opt/homebrew/bin link.
        let result = ProcessIdentity.resolve(
            pid: 300, ownerPID: 100,
            executablePath: "/opt/homebrew/Cellar/ffmpeg/9.1_2/bin/ffplay",
            ownerBundlePath: "/Applications/Utilities/Terminal.app",
            processBundleID: nil
        )
        #expect(result == .standalone(key: "exe:/opt/homebrew/opt/ffmpeg/bin/ffplay", name: "ffplay"))
        #expect(ProcessIdentity.standaloneKey(forExecutablePath: "/usr/local/Cellar/mpv/0.40.0/bin/mpv")
            == "exe:/usr/local/opt/mpv/bin/mpv")
    }

    @Test("paths outside a Homebrew keg are kept as they are")
    func nonKegPathsUnchanged() {
        for path in [
            "/Users/me/games/out/build/splitsecond",
            "/Users/me/Cellar/ffmpeg/9.1/bin/ffplay", // not a Homebrew prefix
            "/opt/homebrew/Cellar/ffmpeg/9.1", // the keg itself, not a file in it
        ] {
            #expect(ProcessIdentity.standaloneKey(forExecutablePath: path) == "exe:" + path)
        }
    }

    @Test("saved keys with a keg path migrate; other keys stay")
    func migratedKey() {
        #expect(ProcessIdentity.migratedKey("exe:/opt/homebrew/Cellar/ffmpeg/9.1/bin/ffplay")
            == "exe:/opt/homebrew/opt/ffmpeg/bin/ffplay")
        #expect(ProcessIdentity.migratedKey("exe:/opt/homebrew/opt/ffmpeg/bin/ffplay")
            == "exe:/opt/homebrew/opt/ffmpeg/bin/ffplay")
        #expect(ProcessIdentity.migratedKey("com.example.Cellar") == "com.example.Cellar")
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
