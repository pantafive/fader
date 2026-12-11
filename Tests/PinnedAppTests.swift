import CoreAudio
import Foundation
import Testing

@Suite("PinnedAppStore")
struct PinnedAppStoreTests {
    private func makeStore() -> PinnedAppStore {
        let suite = "PinnedAppStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return PinnedAppStore(defaults: defaults)
    }

    @Test("round-trips pinned apps in order")
    func roundTrip() {
        let store = makeStore()
        let apps = [
            PinnedApp(key: "com.example.zeta", name: "Zeta"),
            PinnedApp(key: "com.example.alpha", name: "Alpha"),
        ]
        store.save(apps)
        #expect(store.load() == apps)
    }

    @Test("pins saved under the old field name still load")
    func legacyFieldName() throws {
        let data = Data(#"[{"bundleID":"com.example.ding","name":"Ding"}]"#.utf8)
        let apps = try JSONDecoder().decode([PinnedApp].self, from: data)
        #expect(apps == [PinnedApp(key: "com.example.ding", name: "Ding")])
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(apps)) as? [[String: String]]
        #expect(encoded == [["bundleID": "com.example.ding", "name": "Ding"]])
    }

    @Test("empty defaults loads an empty list")
    func emptyLoad() {
        #expect(makeStore().load().isEmpty)
    }
}

@Suite("PinnedApp from a bundle")
struct PinnedAppBundleTests {
    private func makeBundle(_ info: [String: String], fileName: String = "Ding.app") throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinnedAppTests-\(UUID().uuidString)")
        let contents = root.appendingPathComponent(fileName).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        return root.appendingPathComponent(fileName)
    }

    @Test("reads identifier and display name")
    func readsInfo() throws {
        let url = try makeBundle([
            "CFBundleIdentifier": "com.example.ding",
            "CFBundleName": "ding",
            "CFBundleDisplayName": "Ding Pro",
        ])
        #expect(PinnedApp(bundleURL: url) == PinnedApp(key: "com.example.ding", name: "Ding Pro"))
    }

    @Test("falls back to the file name when the bundle names nothing")
    func fileNameFallback() throws {
        let url = try makeBundle(["CFBundleIdentifier": "com.example.ding"])
        #expect(PinnedApp(bundleURL: url)?.name == "Ding")
    }

    @Test("a bundle without an identifier can't be pinned")
    func requiresIdentifier() throws {
        let url = try makeBundle(["CFBundleName": "Ding"])
        #expect(PinnedApp(bundleURL: url) == nil)
    }
}

@Suite("PinnedApp from an executable")
struct PinnedAppExecutableTests {
    @Test("a picked link pins the real program, under the key its running process gets")
    func resolvesLink() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinnedAppTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        let real = root.appendingPathComponent("Cellar/ding/1.0/bin/ding")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: real)
        let link = root.appendingPathComponent("bin/ding-link")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let app = try #require(PinnedApp(executableURL: link))
        #expect(app == PinnedApp(key: "exe:" + real.path, name: "ding"))
        let running = ProcessIdentity.resolve(pid: 300, ownerPID: 100, executablePath: real.path,
                                              ownerBundlePath: nil, processBundleID: nil)
        #expect(running == .standalone(key: app.key, name: "ding"))
    }

    @Test("an OS program can't be pinned: it never gets a row of its own")
    func rejectsSystemProgram() {
        #expect(PinnedApp(executableURL: URL(fileURLWithPath: "/usr/bin/afplay")) == nil)
    }

    @Test("a standalone key names its executable; a bundle identifier names none")
    func executablePathForKey() {
        #expect(ProcessIdentity.executablePath(forKey: "exe:/Users/me/bin/ding") == "/Users/me/bin/ding")
        #expect(ProcessIdentity.executablePath(forKey: "com.example.ding") == nil)
    }
}

@Suite("Mixer rows")
struct MixerRowsTests {
    private func running(_ id: pid_t, _ key: String, _ name: String, playing: Bool) -> AudioApp {
        AudioApp(id: id, key: key, name: name, objectIDs: [AudioObjectID(id)],
                 isPlaying: playing, isRecording: false)
    }

    @Test("a pinned app that isn't running gets an idle row")
    func idlePinnedRow() throws {
        let rows = AudioApp.mixerRows(running: [], pinned: [PinnedApp(key: "com.example.ding", name: "Ding")],
                                      volumes: [:])
        let row = try #require(rows.first)
        #expect(rows.count == 1)
        #expect(row.key == "com.example.ding")
        #expect(row.name == "Ding")
        #expect(row.objectIDs.isEmpty)
        #expect(!row.isPlaying)
        #expect(row.id < 0)
    }

    @Test("a running pinned app replaces its idle row")
    func runningMerges() {
        let rows = AudioApp.mixerRows(
            running: [running(42, "com.example.ding", "Ding Live", playing: true)],
            pinned: [PinnedApp(key: "com.example.ding", name: "Ding")],
            volumes: [:]
        )
        #expect(rows.map(\.id) == [42])
        #expect(rows.map(\.name) == ["Ding Live"])
    }

    @Test("a silent running app shows only when pinned or adjusted")
    func silentVisibility() {
        let rows = AudioApp.mixerRows(
            running: [
                running(1, "com.example.plain", "Plain", playing: false),
                running(2, "com.example.pinned", "Pinned", playing: false),
                running(3, "com.example.adjusted", "Adjusted", playing: false),
                running(4, "com.example.neutral", "Neutral", playing: false),
            ],
            pinned: [PinnedApp(key: "com.example.pinned", name: "Pinned")],
            volumes: [
                "com.example.adjusted": AppVolume(volume: 0.4),
                "com.example.neutral": AppVolume(),
            ]
        )
        #expect(rows.map(\.key) == ["com.example.adjusted", "com.example.pinned"])
    }

    @Test("playing rows lead, idle pinned rows sort by name with the rest")
    func ordering() {
        let rows = AudioApp.mixerRows(
            running: [
                running(5, "com.example.music", "Music", playing: true),
                running(6, "com.example.chat", "Chat", playing: false),
            ],
            pinned: [
                PinnedApp(key: "com.example.zap", name: "Zap"),
                PinnedApp(key: "com.example.bell", name: "Bell"),
                PinnedApp(key: "com.example.chat", name: "Chat"),
            ],
            volumes: [:]
        )
        #expect(rows.map(\.name) == ["Music", "Bell", "Chat", "Zap"])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }
}
