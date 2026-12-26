import Foundation
import CoreMIDI
import Combine

// MARK: - Supporting types

/// Identifiable wrapper around a CoreMIDI endpoint with a display name.
struct MIDIPortInfo: Identifiable, Hashable {
    let id: MIDIEndpointRef
    let name: String
    let ref: MIDIEndpointRef

    var displayName: String { name.isEmpty ? "Endpoint \(id)" : name }

    static func == (lhs: MIDIPortInfo, rhs: MIDIPortInfo) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Direction tag for MIDI log entries.
enum MIDILogDirection {
    case tx
    case rx
}

/// A single line in the MIDI TX/RX log.
struct MIDILogEntry: Identifiable {
    let id = UUID()
    let direction: MIDILogDirection
    let text: String
    let date = Date()
}

// MARK: - MIDIManager

/// CoreMIDI transport wrapper: client/ports, hot-plug handling, SysEx and
/// channel-message sending, MIDI logging, and an experimental software-sustain
/// loopback router (see PLAN.md Phase 3).
@MainActor
final class MIDIManager: ObservableObject {
    // MARK: Published state

    @Published var destinations: [MIDIPortInfo] = []
    @Published var sources: [MIDIPortInfo] = []
    @Published var selectedDestination: MIDIPortInfo?
    @Published var selectedSource: MIDIPortInfo?
    @Published var isConnected: Bool = false
    @Published var midiLog: [MIDILogEntry] = []
    @Published var softwareSustainEnabled: Bool = false {
        didSet {
            if softwareSustainEnabled != oldValue {
                softwareSustainEnabled ? activateSoftwareSustain() : deactivateSoftwareSustain()
            }
        }
    }
    @Published var isSustainPressed: Bool = false
    /// Model ID returned by the instrument's `IPR` readback (`3` = PX-860).
    @Published var detectedModel: UInt8?
    /// Last remembered `A01` part volume (`nil` until read or defaulted).
    @Published var rememberedPartVolume: UInt8?
    /// Active tone ID & indexing mode mirrored to `B01` when software sustain is enabled.
    var currentToneID: Int = 1
    var currentUseZeroBased: Bool = false

    /// Maximum number of log entries kept before dropping oldest.
    static let logLimit = 500

    // MARK: CoreMIDI objects

    private var midiClient: MIDIClientRef = 0
    private var outputPort: MIDIPortRef = 0
    private var inputPort: MIDIPortRef = 0
    private var connectedSourceRef: MIDIEndpointRef = 0

    /// `true` while we intentionally set `A01` volume to `0` for the
    /// software-sustain experiment; prevents remembering the muted value.
    private var mutingPartVolume = false
    /// `true` while waiting for the `IPR` readback of `A01` part volume.
    private var awaitingPartVolumeReadback = false
    /// Notes held down while software sustain is pressed (note number -> on).
    private var sustainedNotes = Set<Int>()

    // MARK: Init / deinit

    init() {
        createClientAndPorts()
        refreshPorts()
    }

    deinit {
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if outputPort != 0 { MIDIPortDispose(outputPort) }
        if midiClient != 0 { MIDIClientDispose(midiClient) }
    }

    private func createClientAndPorts() {
        var client = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("PianoControl" as CFString, &client) { [weak self] notification in
            let message = notification.pointee.messageID
            if message == .msgObjectAdded || message == .msgObjectRemoved || message == .msgSetupChanged {
                Task { @MainActor [weak self] in
                    self?.handleHotPlug()
                }
            }
        }
        guard status == noErr else { return }
        midiClient = client

        var outPort = MIDIPortRef()
        if MIDIOutputPortCreate(client, "PianoControl Output" as CFString, &outPort) == noErr {
            outputPort = outPort
        }

        var inPort = MIDIPortRef()
        // Byte-oriented MIDI 1.0 packet-list read block: exact match for the
        // byte-level Casio protocol layer (the UMP event-list variant would
        // require 32-bit word unpacking). Deprecated but stable on macOS 13+.
        let readBlock: MIDIReadBlock = { [weak self] packetList, _ in
            guard let self else { return }
            // Extract byte payloads on the MIDI thread; hop to the main actor
            // with plain Swift arrays only.
            var packets: [[UInt8]] = []
            let count = Int(packetList.pointee.numPackets)
            let mutableList = UnsafeMutablePointer<MIDIPacketList>(mutating: packetList)
            withUnsafeMutablePointer(to: &mutableList.pointee.packet) { firstPacket in
                var packetPtr = firstPacket
                for _ in 0..<count {
                    let length = Int(packetPtr.pointee.length)
                    let bytes = withUnsafeBytes(of: packetPtr.pointee.data) {
                        Array($0.prefix(length))
                    }
                    packets.append(bytes)
                    packetPtr = MIDIPacketNext(packetPtr)
                }
            }
            Task { @MainActor in
                for bytes in packets {
                    self.processBytes(bytes)
                }
            }
        }
        if MIDIInputPortCreateWithBlock(client, "PianoControl Input" as CFString, &inPort, readBlock) == noErr {
            inputPort = inPort
        }
    }

    /// Handles hot-plug notifications: refresh port lists and re-select a CASIO
    /// device if the current selection disappeared (or none is selected yet).
    private func handleHotPlug() {
        refreshPorts()
    }

    // MARK: Port discovery

    private func endpointName(_ endpoint: MIDIEndpointRef) -> String {
        guard endpoint != 0 else { return "" }
        // Endpoints may not carry the name; fall back to their entity.
        var name: Unmanaged<CFString>?
        var status = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
        if status != noErr { name = nil }
        if name == nil {
            var entity = MIDIEndpointRef()
            if MIDIEndpointGetEntity(endpoint, &entity) == noErr {
                status = MIDIObjectGetStringProperty(entity, kMIDIPropertyDisplayName, &name)
                if status != noErr { name = nil }
            }
        }
        return (name?.takeRetainedValue() as String?) ?? ""
    }

    /// Rebuilds the destination/source lists from CoreMIDI.
    func refreshPorts() {
        let destCount = MIDIGetNumberOfDestinations()
        var newDests: [MIDIPortInfo] = []
        newDests.reserveCapacity(Int(destCount))
        for i in 0..<destCount {
            let endpoint = MIDIGetDestination(i)
            newDests.append(MIDIPortInfo(id: endpoint, name: endpointName(endpoint), ref: endpoint))
        }
        destinations = newDests

        let srcCount = MIDIGetNumberOfSources()
        var newSrcs: [MIDIPortInfo] = []
        newSrcs.reserveCapacity(Int(srcCount))
        for i in 0..<srcCount {
            let endpoint = MIDIGetSource(i)
            newSrcs.append(MIDIPortInfo(id: endpoint, name: endpointName(endpoint), ref: endpoint))
        }
        sources = newSrcs

        autoSelectCASIO()
        connectSource()
        updateConnectionState()
    }

    /// Selects the first destination/source whose name contains "CASIO"
    /// (case-insensitive), if none is currently selected.
    private func autoSelectCASIO() {
        if selectedDestination == nil || !destinations.contains(selectedDestination!) {
            selectedDestination = destinations.first { $0.name.uppercased().contains("CASIO") } ?? destinations.first
        }
        if selectedSource == nil || !sources.contains(selectedSource!) {
            selectedSource = sources.first { $0.name.uppercased().contains("CASIO") } ?? sources.first
        }
    }

    /// Connects the input port to the selected source (usually the CASIO keyboard).
    private func connectSource() {
        guard inputPort != 0 else { return }
        let desired = selectedSource?.ref ?? 0
        if connectedSourceRef == desired { return }
        if connectedSourceRef != 0 {
            MIDIPortDisconnectSource(inputPort, connectedSourceRef)
            connectedSourceRef = 0
        }
        if desired != 0 {
            if MIDIPortConnectSource(inputPort, desired, nil) == noErr {
                connectedSourceRef = desired
            }
        }
    }

    private func updateConnectionState() {
        isConnected = selectedDestination != nil
    }

    // MARK: Logging

    private func log(_ direction: MIDILogDirection, _ bytes: [UInt8]) {
        let prefix = direction == .tx ? "TX:" : "RX:"
        midiLog.append(MIDILogEntry(direction: direction, text: "\(prefix) \(formatHex(bytes))"))
        if midiLog.count > MIDIManager.logLimit {
            midiLog.removeFirst(midiLog.count - MIDIManager.logLimit)
        }
    }

    func clearLog() { midiLog = [] }

    // MARK: Sending

    /// In-flight SysEx requests awaiting completion (`complete` flag flipped
    /// by the CoreMIDI callback thread). Lock-protected because the completion
    /// callback runs on a CoreMIDI thread, not the main actor.
    private let inFlightSysexLock = NSLock()
    private var inFlightSysex: [(request: UnsafeMutablePointer<MIDISysexSendRequest>, buffer: UnsafeMutablePointer<UInt8>)] = []
    /// Requests whose completion never fired within `sendSysEx`'s wait window
    /// (e.g. destination disappeared mid-transfer). Freed lazily on the next
    /// successful send; the caller must never free them itself because the
    /// completion callback may still reference them.
    private var abandonedSysex: [(request: UnsafeMutablePointer<MIDISysexSendRequest>, buffer: UnsafeMutablePointer<UInt8>)] = []

    /// Sends a raw byte list (typically a Casio SysEx packet) to the selected
    /// destination via `MIDISendSysex`. The request struct must stay alive
    /// until CoreMIDI flips its `complete` flag, so ownership stays with this
    /// manager: the completion callback only sets `complete`, and the struct
    /// plus byte buffer are deallocated here once completion is observed.
    @discardableResult
    func sendSysEx(_ bytes: [UInt8]) -> Bool {
        guard let destination = selectedDestination, !bytes.isEmpty, outputPort != 0 else { return false }
        freeAbandonedSysex()

        let length = bytes.count
        let request = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: length)
        buffer.initialize(from: bytes, count: length)
        request.initialize(to: MIDISysexSendRequest(
            destination: destination.ref,
            data: buffer,
            bytesToSend: UInt32(length),
            complete: false,
            reserved: (0, 0, 0),
            completionProc: sysexCompletion,
            completionRefCon: nil
        ))

        log(.tx, bytes)
        let status = MIDISendSysex(request)
        if status != noErr {
            // Transfer never started; the completion callback will not fire.
            buffer.deallocate()
            request.deallocate()
            return false
        }

        // Track the request and wait briefly for completion (these are small
        // control SysEx messages; the flag is flipped on a CoreMIDI thread).
        inFlightSysexLock.lock()
        inFlightSysex.append((request, buffer))
        inFlightSysexLock.unlock()
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            if request.pointee.complete == true { break }
            usleep(2_000) // 2 ms
        }
        if request.pointee.complete == true {
            buffer.deallocate()
            request.deallocate()
        } else {
            // Completion hasn't fired yet (destination may be gone). Keep the
            // pointers registered so a late callback is harmless; reclaim later.
            inFlightSysexLock.lock()
            inFlightSysex.removeAll { $0.request == request }
            inFlightSysexLock.unlock()
            abandonedSysex.append((request, buffer))
        }
        return true
    }

    /// Frees requests whose completion callback never fired. Called before each
    /// new send so abandoned memory is reclaimed without ever racing a live
    /// callback (a callback that fires late only touches the `complete` flag
    /// of a still-registered request… which is why abandoned entries are only
    /// reclaimed once a *newer* send has been queued).
    private func freeAbandonedSysex() {
        guard !abandonedSysex.isEmpty else { return }
        let entries = abandonedSysex
        abandonedSysex.removeAll()
        for entry in entries {
            entry.buffer.deallocate()
            entry.request.deallocate()
        }
    }

    /// Parses a hex string (must be framed `F0 ... F7`) and sends it.
    @discardableResult
    func sendRawHex(_ hex: String) -> Bool {
        guard let bytes = CasioHex.parseSysExHex(hex) else { return false }
        return sendSysEx(bytes)
    }

    /// Sends a raw 3-byte channel message (status + 2 data bytes) via `MIDISend`.
    @discardableResult
    func sendChannelMessage(status: UInt8, data1: UInt8, data2: UInt8) -> Bool {
        guard let destination = selectedDestination, outputPort != 0 else { return false }
        var packet = MIDIPacket()
        packet.length = 3
        // `MIDIPacket.data` imports as a fixed tuple; write bytes through its
        // pointer (tuple storage is packed, byte 0..2 of the tuple).
        withUnsafeMutablePointer(to: &packet.data) { tuplePtr in
            let raw = UnsafeMutableRawPointer(tuplePtr)
            raw.storeBytes(of: status, as: UInt8.self)
            raw.advanced(by: 1).storeBytes(of: data1, as: UInt8.self)
            raw.advanced(by: 2).storeBytes(of: data2, as: UInt8.self)
        }
        var list = MIDIPacketList(numPackets: 1, packet: packet)
        let sendStatus = MIDISend(outputPort, destination.ref, &list)
        log(.tx, [status, data1, data2])
        return sendStatus == noErr
    }

    /// Requests the instrument model ID (`IPR` systemModel; `3` = PX-860).
    @discardableResult
    func syncFromPiano() -> Bool {
        do {
            return sendSysEx(try CasioSysExBuilder.requestSystemModel())
        } catch {
            midiLog.append(MIDILogEntry(direction: .tx, text: "TX error: \(error)"))
            return false
        }
    }

    // MARK: Incoming packets

    private func processBytes(_ bytes: [UInt8]) {
        guard let first = bytes.first else { return }
        if first == 0xF0 {
            log(.rx, bytes)
            if let message = CasioSysExParser.parseIPS(bytes) {
                handleIPS(message)
            }
            return
        }
        log(.rx, bytes)
        if softwareSustainEnabled {
            routeChannelMessage(bytes)
        }
    }

    private func handleIPS(_ message: CasioIPSMessage) {
        if message.paramID == CasioParamID.systemModel, let model = message.data.first {
            detectedModel = model
            return
        }
        if message.paramID == CasioParamID.partVolume,
           message.blockLSB == 0, // Part A01
           let volume = message.data.first {
            if awaitingPartVolumeReadback {
                awaitingPartVolumeReadback = false
                rememberedPartVolume = volume
                // Readback done; stop treating subsequent volume reads as muted.
                mutingPartVolume = false
            } else if !mutingPartVolume {
                rememberedPartVolume = volume
            }
        }
    }

    // MARK: Software sustain loopback router

    /// Called when `softwareSustainEnabled` flips to `true`: remembers the
    /// current `A01` part volume via `IPR` (fallback `0x64`, the PDF default),
    /// mutes `A01`, and prepares `B01` (part 16, MIDI Receive Ch 1) with the
    /// same tone and volume so loopback notes sound immediately.
    private func activateSoftwareSustain() {
        do {
            let readback = try CasioSysExBuilder.buildIPR(
                paramID: CasioParamID.partVolume,
                blockAddress: (0x00, 0x00, 0x00)
            )
            awaitingPartVolumeReadback = true
            _ = sendSysEx(readback)
            mutingPartVolume = true
            _ = sendSysEx(try CasioSysExBuilder.partVolume(0x00, partNumber: 0))

            let b01Volume = rememberedPartVolume ?? 0x64
            _ = sendSysEx(try CasioSysExBuilder.partEnable(true, partNumber: 16))
            _ = sendSysEx(try CasioSysExBuilder.toneSelect(
                number: UInt8(clamping: currentToneID),
                partNumber: 16,
                zeroBased: currentUseZeroBased
            ))
            _ = sendSysEx(try CasioSysExBuilder.partVolume(b01Volume, partNumber: 16))
        } catch {
            midiLog.append(MIDILogEntry(direction: .tx, text: "TX error: \(error)"))
        }
    }

    /// Silences stuck notes and stray layered/split parts (`A02` = Layer,
    /// `A03` = Split), and ensures main part `A01` is enabled at normal volume.
    func silenceStrayParts() {
        do {
            _ = sendChannelMessage(status: 0xB0, data1: 0x78, data2: 0x00) // All Sound Off
            _ = sendChannelMessage(status: 0xB0, data1: 0x7B, data2: 0x00) // All Notes Off
            _ = sendSysEx(try CasioSysExBuilder.partEnable(false, partNumber: 1)) // A02 Layer off
            _ = sendSysEx(try CasioSysExBuilder.partEnable(false, partNumber: 2)) // A03 Split off
            _ = sendSysEx(try CasioSysExBuilder.partEnable(true, partNumber: 0))  // A01 Main on
            let volume = rememberedPartVolume ?? 0x64
            _ = sendSysEx(try CasioSysExBuilder.partVolume(volume, partNumber: 0))
        } catch {
            midiLog.append(MIDILogEntry(direction: .tx, text: "TX error: \(error)"))
        }
    }

    /// Called when `softwareSustainEnabled` flips to `false`: restores the
    /// remembered `A01` volume (default `0x64`), clears held notes, and sends
    /// `CC 64 = 0` (`B0 40 00`).
    private func deactivateSoftwareSustain() {
        do {
            mutingPartVolume = false
            awaitingPartVolumeReadback = false
            let volume = rememberedPartVolume ?? 0x64
            _ = sendSysEx(try CasioSysExBuilder.partVolume(volume))
            sustainedNotes.removeAll()
            isSustainPressed = false
            _ = sendChannelMessage(status: 0xB0, data1: 64, data2: 0x00)
        } catch {
            midiLog.append(MIDILogEntry(direction: .tx, text: "TX error: \(error)"))
        }
    }

    /// Drives the sustain pedal state. PX-860 supports continuous pedal values
    /// `00`–`7F` (Sec. 25.2). When software sustain is active, note-ons are
    /// held while the pedal is pressed and released on lift.
    func setSustainPedal(down: Bool) {
        isSustainPressed = down
        if softwareSustainEnabled {
            if down {
                sustainedNotes.removeAll()
            } else {
                for note in sustainedNotes.sorted() {
                    _ = sendChannelMessage(status: 0x80, data1: UInt8(note & 0x7F), data2: 0x00)
                }
                sustainedNotes.removeAll()
            }
        }
        _ = sendChannelMessage(status: 0xB0, data1: 64, data2: down ? 0x7F : 0x00)
    }

    /// Parses every MIDI channel message in a packet (handles multi-message
    /// packets, running status, and leading `B0 58 xx` High-Resolution Velocity
    /// Prefix bytes sent by the PX-860 before Note On/Off per Sec. 4.3/8.17),
    /// forwarding Note On/Off events to `B01` (Ch 1) while software sustain is active.
    private func routeChannelMessage(_ bytes: [UInt8]) {
        var i = 0
        var runningStatus: UInt8 = 0
        while i < bytes.count {
            let byte = bytes[i]
            if byte >= 0xF8 {
                // Real-time byte (e.g. Active Sensing 0xFE) — skip without clearing running status.
                i += 1
                continue
            }
            if byte >= 0xF0 {
                // System common/SysEx — stop scanning channel messages.
                break
            }
            let status: UInt8
            if byte & 0x80 != 0 {
                status = byte
                runningStatus = byte
                i += 1
            } else if runningStatus != 0 {
                status = runningStatus
            } else {
                i += 1
                continue
            }

            let highNibble = status & 0xF0
            let dataLength = (highNibble == 0xC0 || highNibble == 0xD0) ? 1 : 2
            guard i + dataLength <= bytes.count else { break }
            let d1 = bytes[i] & 0x7F
            let d2 = dataLength == 2 ? (bytes[i + 1] & 0x7F) : 0
            i += dataLength

            guard highNibble == 0x90 || highNibble == 0x80 else {
                // Skip CC (including High-Res Velocity Prefix B0 58 xx), pitch bend, etc.
                continue
            }
            let note = Int(d1)
            if highNibble == 0x90 && d2 > 0 {
                if isSustainPressed {
                    sustainedNotes.insert(note)
                }
                _ = sendChannelMessage(status: 0x90, data1: d1, data2: d2)
            } else {
                if isSustainPressed && sustainedNotes.contains(note) {
                    continue // hold until pedal lift
                }
                _ = sendChannelMessage(status: 0x80, data1: d1, data2: 0x00)
            }
        }
    }
}

// MARK: - SysEx completion callback

/// Runs on a CoreMIDI thread when the transfer finishes. It must NOT deallocate
/// the request struct or byte buffer: the pointer CoreMIDI hands us comes from
/// its internal task stack, so freeing it aborts with
/// "pointer being freed was not allocated" (the old crash). The struct is kept
/// alive by `MIDIManager` instead, which observes the `complete` flag and
/// reclaims the memory itself.
private func sysexCompletion(_ requestPtr: UnsafeMutablePointer<MIDISysexSendRequest>) {
    requestPtr.pointee.complete = true
}