import CoreAudio
import Testing

@Suite("AudioApp coalescing")
struct AudioAppTests {
    @Test("duplicate bundle IDs merge every HAL process without trapping")
    func duplicateBundlesMerge() throws {
        let first = AudioApp(
            id: 40,
            key: "com.example.player",
            name: "Player copy B",
            objectIDs: [9, 7],
            isPlaying: false,
            isRecording: true
        )
        let second = AudioApp(
            id: 20,
            key: "com.example.player",
            name: "Player copy A",
            objectIDs: [7, 3],
            isPlaying: true,
            isRecording: false
        )

        let merged = try #require(AudioApp.coalescedByKey([first, second]).first)

        #expect(merged.id == 20)
        #expect(merged.name == "Player copy A")
        #expect(merged.objectIDs == [3, 7, 9])
        #expect(merged.isPlaying)
        #expect(merged.isRecording)
    }

    @Test("different bundles retain their first-seen order")
    func distinctBundlesKeepOrder() {
        let first = AudioApp(
            id: 1, key: "com.example.first", name: "First",
            objectIDs: [1], isPlaying: false, isRecording: false
        )
        let second = AudioApp(
            id: 2, key: "com.example.second", name: "Second",
            objectIDs: [2], isPlaying: false, isRecording: false
        )

        #expect(AudioApp.coalescedByKey([first, second]).map(\.key) == [
            "com.example.first", "com.example.second",
        ])
    }
}

@Suite("Silent app retention")
struct SilentAppRetentionTests {
    @Test("pinned and adjusted apps are retained, neutral ones are not")
    func retainedKeys() {
        let keys = AudioApp.retainedKeys(
            pinned: [PinnedApp(key: "com.example.pinned", name: "Pinned")],
            volumes: [
                "exe:/Users/me/bin/ding": AppVolume(isMuted: true),
                "com.example.quiet": AppVolume(volume: 0.3),
                "com.example.routed": AppVolume(outputDeviceUIDs: ["BuiltInSpeakerDevice"]),
                "com.example.neutral": AppVolume(),
            ]
        )
        #expect(keys == [
            "com.example.pinned", "exe:/Users/me/bin/ding", "com.example.quiet", "com.example.routed",
        ])
    }

    @Test("a muted program without a bundle stays listed while silent, so its tap is ready for its next sound")
    func mutedProgramStaysListed() {
        let retained = AudioApp.retainedKeys(pinned: [], volumes: ["exe:/Users/me/bin/ding": AppVolume(isMuted: true)])
        #expect(AudioApp.isListed(key: "exe:/Users/me/bin/ding", isRegular: false,
                                  isPlaying: false, isRecording: false, retained: retained))
    }

    @Test("a silent background process without a saved volume is not listed")
    func silentHelperHidden() {
        #expect(!AudioApp.isListed(key: "com.apple.controlcenter", isRegular: false,
                                   isPlaying: false, isRecording: false, retained: []))
        #expect(AudioApp.isListed(key: "com.apple.controlcenter", isRegular: false,
                                  isPlaying: false, isRecording: true, retained: []))
        #expect(AudioApp.isListed(key: "com.apple.Music", isRegular: true,
                                  isPlaying: false, isRecording: false, retained: []))
    }
}

@Suite("AudioApp key")
struct AudioAppKeyTests {
    @Test("a program row has a key but no bundle identifier")
    func programHasNoBundleID() {
        let program = AudioApp(id: 1, key: "exe:/Users/me/bin/ding", name: "ding", objectIDs: [],
                               isPlaying: false, isRecording: false)
        let app = AudioApp(id: 2, key: "com.example.ding", name: "Ding", objectIDs: [],
                           isPlaying: false, isRecording: false)
        #expect(program.bundleID == nil)
        #expect(app.bundleID == "com.example.ding")
    }
}
