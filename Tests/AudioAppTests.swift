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
