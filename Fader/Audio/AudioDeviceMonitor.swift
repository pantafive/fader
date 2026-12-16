import CoreAudio
import Observation
import os

/// Watches the devices of one direction and the system default, and switches
/// the default. Usage stamps and drag-priority persist per direction.
@MainActor
@Observable
final class AudioDeviceMonitor {
    private static let logger = Logger(subsystem: "dev.pantafive.fader", category: "AudioDeviceMonitor")

    let direction: AudioDirection

    private(set) var devices: [AudioDevice] = []
    private(set) var defaultDeviceID = AudioDeviceID.unknown

    @ObservationIgnored private var listeners: [HALListener] = []
    /// Sample-rate and stream-config listeners per Classic Bluetooth output,
    /// so a stereo ↔ hands-free switch updates the badge while the device
    /// list stays the same.
    @ObservationIgnored private var streamListeners: [AudioDeviceID: [HALListener]] = [:]
    // Not observed: stamps change on every refresh, but the view only needs
    // them re-read when defaultDeviceID (observed) moves a device between
    // the main list and the rarely-used group.
    @ObservationIgnored private var lastUsed: [String: Date] = [:]
    @ObservationIgnored private let usageStore: DeviceUsageStore
    /// Not observed: every ranking change re-sorts `devices`, which is.
    @ObservationIgnored private var ranking = DeviceRanking()
    @ObservationIgnored private let priorityStore: DevicePriorityStore
    /// Auto-switch needs a populated baseline — at startup every device
    /// "appears" at once and none of that is a hotplug event.
    @ObservationIgnored private var hasBaseline = false
    @ObservationIgnored private var lastDefaultUID: String?
    @ObservationIgnored private var inputReconnect = InputReconnectPolicy()
    @ObservationIgnored private var deviceReturn = DeviceReturnPolicy()
    /// HAL emits device/default changes in bursts (one per aggregate member and
    /// property). Collapse one main-queue burst into one enumeration instead of
    /// queueing a full synchronous refresh for every callback.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(direction: AudioDirection = .output) {
        self.direction = direction
        let suffix = direction == .input ? "Input" : ""
        usageStore = DeviceUsageStore(key: "deviceLastUsed" + suffix)
        priorityStore = DevicePriorityStore(key: "devicePriority" + suffix)
    }

    #if RENDER_SHOTS
        /// Render harness only: publish a device list and default without any HAL
        /// contact, so the harness can shoot deterministic screenshots.
        /// `recentUIDs` get a fresh usage stamp so they stay out of the
        /// "Rarely used" group; everything else collapses into it.
        func seedForRender(devices: [AudioDevice], defaultDeviceID: AudioDeviceID, recentUIDs: Set<String> = []) {
            self.devices = devices
            self.defaultDeviceID = defaultDeviceID
            let now = Date()
            for uid in recentUIDs {
                lastUsed[uid] = now
            }
        }
    #endif

    func start() {
        lastUsed = usageStore.load()
        ranking = DeviceRanking(order: priorityStore.load(), armed: priorityStore.loadArmed())
        installListeners()
        refresh()
    }

    /// A service reset can preserve UIDs while replacing every AudioObjectID.
    /// Empty the stale snapshot and suppress hotplug policy until a clean
    /// baseline has been established from the restarted service.
    func recoverAfterServiceRestart() {
        refreshTask?.cancel()
        refreshTask = nil
        listeners.removeAll()
        streamListeners.removeAll()
        devices = []
        defaultDeviceID = .unknown
        hasBaseline = false
        inputReconnect = InputReconnectPolicy()
        deviceReturn = DeviceReturnPolicy()
        installListeners()
        refresh()
    }

    private func installListeners() {
        listeners = [
            AudioObjectID.system.listen(kAudioHardwarePropertyDevices) {
                Task { @MainActor [weak self] in self?.scheduleRefresh() }
            },
            AudioObjectID.system.listen(direction.defaultDeviceSelector) {
                Task { @MainActor [weak self] in self?.scheduleRefresh() }
            },
        ]
    }

    /// Registers listeners for newly connected devices and drops those of
    /// gone ones; devices that stay keep theirs across refreshes.
    private func syncStreamListeners() {
        let wanted = direction == .output ? Set(devices.filter(\.hasBluetoothProfile).map(\.id)) : []
        streamListeners = streamListeners.filter { wanted.contains($0.key) }
        for id in wanted where streamListeners[id] == nil {
            let onChange: @Sendable () -> Void = { [weak self] in
                Task { @MainActor in self?.updateStreamFormat(of: id) }
            }
            streamListeners[id] = [
                id.listen(kAudioDevicePropertyNominalSampleRate, onChange: onChange),
                id.listen(kAudioDevicePropertyStreamConfiguration, scope: kAudioDevicePropertyScopeOutput,
                          onChange: onChange),
            ]
        }
    }

    /// Re-reads one device's stream format. Deliberately not a refresh: a
    /// profile switch can briefly report 0 channels, and a refresh would
    /// drop the headset and let auto-switch move the default output.
    private func updateStreamFormat(of id: AudioDeviceID) {
        var sampleRate: Float64 = 0
        try? id.read(kAudioDevicePropertyNominalSampleRate, into: &sampleRate)
        let channels = id.channelCount(scope: kAudioDevicePropertyScopeOutput)
        if let updated = devices.updatingStreamFormat(of: id, sampleRateHz: sampleRate, outputChannels: channels) {
            devices = updated
        }
    }

    func setDefault(_ device: AudioDevice) {
        inputReconnect.cancel()
        deviceReturn.cancelRestore()
        switchDefault(device)
    }

    private func switchDefault(_ device: AudioDevice) {
        // Sampled before the switch — afterwards the two never match.
        let effectsFollow = direction == .output && Self.soundEffectsFollowDefault()
        do {
            try AudioObjectID.system.write(direction.defaultDeviceSelector, value: device.id)
            defaultDeviceID = device.id
            lastDefaultUID = device.uid
            inputReconnect.didSwitch(to: device.uid)
            deviceReturn.didSwitch(to: device.uid)
        } catch {
            Self.logger.error("Failed to set default device to \(device.name): \(error.localizedDescription)")
            return
        }
        if effectsFollow {
            moveSoundEffects(to: device)
        }
    }

    /// macOS stores no readable "Play sound effects through: Selected Sound
    /// Output Device" flag; Sound settings simply moves both devices at once.
    /// So equal devices are read as that choice — a user who pinned effects
    /// by hand to the device that happens to be the default gets them moved.
    private static func soundEffectsFollowDefault() -> Bool {
        var effects = AudioDeviceID.unknown
        do {
            try AudioObjectID.system.read(kAudioHardwarePropertyDefaultSystemOutputDevice, into: &effects)
            return try effects == AudioObjectID.readDefaultOutputDevice()
        } catch {
            return false
        }
    }

    /// AirPlay and aggregates can refuse the role; effects then stay put.
    private func moveSoundEffects(to device: AudioDevice) {
        var eligible: UInt32 = 0
        try? device.id.read(kAudioDevicePropertyDeviceCanBeDefaultSystemDevice,
                            scope: kAudioDevicePropertyScopeOutput, into: &eligible)
        guard eligible != 0 else { return }
        do {
            try AudioObjectID.system.write(kAudioHardwarePropertyDefaultSystemOutputDevice, value: device.id)
        } catch {
            Self.logger.error("Failed to move sound effects to \(device.name): \(error.localizedDescription)")
        }
    }

    /// True when the device hasn't been the default output within the
    /// retention window. The current default is always "in use" regardless of
    /// its stamp — a fresh switch stamps asynchronously, on the next refresh.
    /// Bluetooth is exempt: a connected headset is a deliberate act, and the
    /// disconnected list already lives in its own section.
    func isRarelyUsed(_ device: AudioDevice) -> Bool {
        !device.isBluetooth && device.id != defaultDeviceID && !DeviceUsageStore.isRecent(lastUsed[device.uid])
    }

    /// Persists the new order of the visible rows as the device priority and
    /// re-sorts the list. Hidden devices keep their rank (see merge). Only the
    /// dragged device arms for auto-switch — the rest are ranked for display.
    func applyOrder(_ visibleUIDs: [String], moved movedUID: String) {
        ranking.order = DevicePriorityStore.merge(stored: ranking.order, visible: visibleUIDs)
        priorityStore.save(ranking.order)
        ranking.armed.insert(movedUID)
        priorityStore.saveArmed(ranking.armed)
        devices = sorted(devices)
    }

    /// Manual demotion to the rarely-used group: forget the usage stamp.
    /// Using the device again (or auto-switching to it) promotes it back.
    func markRarelyUsed(_ device: AudioDevice) {
        guard device.id != defaultDeviceID, !device.isBluetooth else { return }
        lastUsed[device.uid] = nil
        usageStore.save(lastUsed)
    }

    func refresh() {
        // An explicit refresh (startup/wake/final Bluetooth fallback) supersedes
        // a queued burst refresh that has not started yet.
        refreshTask?.cancel()
        refreshTask = nil

        defaultDeviceID = (try? AudioObjectID.readDefaultDevice(direction)) ?? .unknown
        let defaultUID = try? defaultDeviceID.readDeviceUID()
        stampDefaultDevice(uid: defaultUID)

        guard let ids = try? AudioObjectID.system.readArray(kAudioHardwarePropertyDevices, of: AudioDeviceID.self)
        else {
            Self.logger.error("Failed to read device list")
            return
        }

        let previousDevices = devices
        let previousUIDs = Set(previousDevices.map(\.uid))
        devices = sorted(ids.compactMap { id in
            guard id.channelCount(scope: direction.scope) > 0,
                  let device = AudioDevice(id: id),
                  !device.isFaderPlumbing
            else { return nil }
            return device
        })
        syncStreamListeners()
        let returned = carryOverReturnedDevices(previous: previousDevices, defaultUID: defaultUID)

        let reconnectUID = direction == .input ? inputReconnect.refresh(
            devices: Set(devices.map(\.uid)),
            defaultUID: defaultUID, now: Date()
        ) : nil
        if let reconnectUID, let device = devices.first(where: { $0.uid == reconnectUID }) {
            Self.logger.info("Microphone reconnected; restoring default input")
            switchDefault(device)
        } else if let restoreUID = returned.restoreUID, hasBaseline,
                  defaultUID != MultiOutputController.aggregateUID,
                  let device = devices.first(where: { $0.uid == restoreUID }) {
            Self.logger.notice("Device returned under a new UID; restoring it as the default")
            switchDefault(device)
        } else {
            autoSwitch(previousUIDs: previousUIDs, defaultUID: defaultUID)
        }
        lastDefaultUID = devices.first(where: { $0.id == defaultDeviceID })?.uid
        hasBaseline = true
    }

    deinit {
        refreshTask?.cancel()
    }

    private func scheduleRefresh() {
        if direction == .input {
            refresh()
            return
        }
        guard refreshTask == nil else { return }
        refreshTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(50), tolerance: .milliseconds(25))
            } catch {
                return
            }
            guard let self else { return }
            refreshTask = nil
            refresh()
        }
    }

    // MARK: - Priority

    /// Feeds the refresh to DeviceReturnPolicy and moves the rank of a device
    /// that came back under a new UID onto that UID.
    private func carryOverReturnedDevices(previous: [AudioDevice], defaultUID: String?) -> DeviceReturnPolicy.Outcome {
        let outcome = deviceReturn.refresh(
            previous: .init(devices: previous, defaultUID: lastDefaultUID),
            current: .init(devices: devices, defaultUID: defaultUID),
            trackedUIDs: Set(ranking.order).union(ranking.armed), now: Date()
        )
        for _ in outcome.ambiguousUIDs {
            Self.logger.notice("A vanished device matches more than one device; leaving it alone")
        }
        var renamed = false
        for rename in outcome.renames where ranking.rename(rename.from, to: rename.to) {
            renamed = true
        }
        if renamed {
            Self.logger.notice("Device returned under a new UID; moved its priority over")
            priorityStore.save(ranking.order)
            priorityStore.saveArmed(ranking.armed)
            devices = sorted(devices)
        }
        return outcome
    }

    private func sorted(_ list: [AudioDevice]) -> [AudioDevice] {
        DevicePriorityPolicy.ordered(list, priority: ranking.order)
    }

    /// Applies the policy's auto-switch decision (see DevicePriorityPolicy).
    private func autoSwitch(previousUIDs: Set<String>, defaultUID: String?) {
        // While multi-output plays, the default is Fader's own aggregate —
        // priority switching would silently tear the pairing apart.
        guard hasBaseline, defaultUID != MultiOutputController.aggregateUID else { return }

        let decision = DevicePriorityPolicy.autoSwitch(
            presentUIDs: devices.map(\.uid),
            previousUIDs: previousUIDs,
            ranking: ranking,
            previousDefaultUID: lastDefaultUID,
            currentDefaultUID: defaultUID
        )
        switch decision {
        case .stay:
            return
        case let .fallback(toUID: uid):
            guard let device = devices.first(where: { $0.uid == uid }) else { return }
            Self.logger.info("Default device disappeared; switching to \(device.name)")
            switchDefault(device)
        case let .hotplug(toUID: uid):
            guard let device = devices.first(where: { $0.uid == uid }) else { return }
            Self.logger.info("Higher-priority device connected; switching to \(device.name)")
            switchDefault(device)
        }
    }

    /// Records that the current default output is in use. Writes are throttled
    /// to one per hour per device — ample granularity for a 30-day window.
    private func stampDefaultDevice(uid: String?, now: Date = Date()) {
        guard let uid, uid != MultiOutputController.aggregateUID else { return }
        if let stamp = lastUsed[uid], now.timeIntervalSince(stamp) < 3600 { return }
        lastUsed[uid] = now
        usageStore.save(lastUsed, now: now)
    }
}
