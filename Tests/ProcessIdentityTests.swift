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

    @Test("/usr/local is where users install programs, not an OS location")
    func usrLocalIsNotSystem() {
        #expect(!ProcessIdentity.isSystemPath("/usr/local/Cellar/mpv/0.40.0/bin/mpv"))
        #expect(!ProcessIdentity.isSystemPath("/usr/local/bin/ding"))
        #expect(ProcessIdentity.isSystemPath("/usr/libexec/coreaudiod"))
    }

    @Test("XPC staging under /var/db counts as an OS location in either spelling")
    func varDbIsSystem() {
        #expect(ProcessIdentity.isSystemPath("/var/db/com.apple.xpc.roleaccountd.staging/WebKit.GPU"))
        #expect(ProcessIdentity.isSystemPath("/private/var/db/com.apple.xpc.roleaccountd.staging/WebKit.GPU"))
        // The kernel's /private spelling of an existing path normalizes to the /var one.
        #expect(ProcessIdentity.normalizedPath("/private/var/db") == "/var/db")
    }
}

@Suite("Process path normalization")
struct ProcessPathTests {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProcessPathTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @Test("a helper of a symlinked app bundle still belongs to the app")
    func symlinkedBundle() throws {
        let root = try makeDirectory()
        let real = root.appendingPathComponent("store/Browser.app")
        let helper = real.appendingPathComponent("Contents/Frameworks/Helper")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data().write(to: helper)
        let link = root.appendingPathComponent("Browser.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        #expect(ProcessIdentity.normalizedPath(link.path) == real.path)
        let identity = ProcessIdentity.identity(
            pid: 200,
            executablePath: ProcessIdentity.normalizedPath(helper.path),
            process: nil,
            owner: .init(pid: 100, bundleID: "com.example.browser", bundlePath: link.path,
                         name: "Browser", isRegular: true),
            ownBundleID: "dev.pantafive.fader"
        )
        #expect(identity == .init(id: 100, key: "com.example.browser", name: "Browser", isRegular: true))
    }

    @Test("dot segments are removed")
    func standardizes() {
        #expect(ProcessIdentity.normalizedPath("/Users/me/x/../bin/./ding") == "/Users/me/bin/ding")
    }

    @Test("the kernel reports this process's executable as an absolute normalized path")
    func ownExecutable() throws {
        let path = try #require(ProcessIdentity.executablePath(for: getpid()))
        #expect(path.hasPrefix("/"))
        #expect(path == ProcessIdentity.normalizedPath(path))
        #expect(FileManager.default.isExecutableFile(atPath: path))
    }

    @Test("an exited process has no executable path")
    func goneProcess() {
        #expect(ProcessIdentity.executablePath(for: -1) == nil)
    }
}

@Suite("Process row identity")
struct ProcessRowIdentityTests {
    private let terminal = ProcessIdentity.RunningProcess(
        pid: 100, bundleID: "com.apple.Terminal", bundlePath: "/System/Applications/Utilities/Terminal.app",
        name: "Terminal", isRegular: true
    )

    @Test("a program started from a terminal gets its own row named after the executable")
    func standalone() {
        let identity = ProcessIdentity.identity(
            pid: 300, executablePath: "/Users/me/bin/ding",
            process: nil, owner: terminal, ownBundleID: "dev.pantafive.fader"
        )
        #expect(identity == .init(id: 300, key: "exe:/Users/me/bin/ding", name: "ding", isRegular: false))
    }

    @Test("a system tool stays on the row of the app responsible for it")
    func systemToolGroupsUnderOwner() {
        let identity = ProcessIdentity.identity(
            pid: 300, executablePath: "/usr/bin/afplay",
            process: nil, owner: terminal, ownBundleID: "dev.pantafive.fader"
        )
        #expect(identity == .init(id: 100, key: "com.apple.Terminal", name: "Terminal", isRegular: true))
    }

    @Test("Fader's own processes have no row")
    func ownProcessesExcluded() {
        let fader = ProcessIdentity.RunningProcess(
            pid: 50, bundleID: "dev.pantafive.fader", bundlePath: "/Applications/Fader.app",
            name: "Fader", isRegular: false
        )
        #expect(ProcessIdentity.identity(
            pid: 50, executablePath: "/Applications/Fader.app/Contents/MacOS/Fader",
            process: fader, owner: fader, ownBundleID: "dev.pantafive.fader"
        ) == nil)
        // Its updater helper lives inside its bundle and groups under it.
        #expect(ProcessIdentity.identity(
            pid: 51,
            executablePath: "/Applications/Fader.app/Contents/Frameworks/Sparkle.framework/Updater",
            process: nil, owner: fader, ownBundleID: "dev.pantafive.fader"
        ) == nil)
    }

    @Test("without a responsible app, a process with no bundle and an unreadable path has no row")
    func unknownProcessDropped() {
        #expect(ProcessIdentity.identity(
            pid: 300, executablePath: nil,
            process: nil, owner: nil, ownBundleID: "dev.pantafive.fader"
        ) == nil)
    }
}
