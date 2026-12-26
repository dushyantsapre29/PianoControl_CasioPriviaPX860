import Foundation

// MARK: - Categories & Parameter IDs (PX-860 MIDI Implementation, Sec. 15.3, 22, 25)

/// Casio IPS/IPR message category byte.
enum CasioCategory {
    static let system: UInt8 = 0x00
    static let setup: UInt8 = 0x01
    static let patch: UInt8 = 0x02
    static let tone: UInt8 = 0x03
}

/// Casio parameter IDs used by the PX-860 (subset relevant to live control).
enum CasioParamID {
    // System (cat = 0x00)
    /// `1`=PX-760, `2`=AP-260, `3`=PX-860, `5`=AP-460, `14`=PX-160.
    static let systemModel: UInt16 = 0x0000

    // Patch (cat = 0x02)
    static let masterVolume: UInt16 = 0x0012          // default 0x7F
    static let chorusCancel: UInt16 = 0x0050
    static let chorusType: UInt16 = 0x0051           // default 0x02
    static let reverbCancel: UInt16 = 0x0080
    static let reverbType: UInt16 = 0x0081           // default 0x13
    static let brillianceType: UInt16 = 0x00A0       // 0 = Speaker, 1 = Phones
    static let masterBrilliance: UInt16 = 0x00AE     // default 0x0C
    static let partEnable: UInt16 = 0x00E0           // default 1
    static let partToneNum: UInt16 = 0x00E1          // 14-bit value
    static let partVolume: UInt16 = 0x00E5           // default 0x64 (100)
    static let partChorusSend: UInt16 = 0x00E8       // default 0x00
    static let partReverbSend: UInt16 = 0x00E9       // default 0x28
    static let partAcousticResoSend: UInt16 = 0x00EA // default 0x00
}

/// Sec. 15.3.13: single SysEx message is limited to 48 bytes.
enum CasioProtocolLimits {
    static let maxSysExMessageLength = 48
}

// MARK: - SysEx builder

enum CasioSysExBuilder {
    static let manufacturerID: UInt8 = 0x44 // Casio
    static let modelMSB: UInt8 = 0x17 // Casio model MSB (Sec. 15.3.3)
    static let modelLSB: UInt8 = 0x01 // Casio model LSB
    static let actIPS: UInt8 = 0x01 // value transfer
    static let actIPR: UInt8 = 0x00 // value request (readback)
    static let devBroadcast: UInt8 = 0x7F

    /// Builds a Casio `IPS` (transfer) message. Throws `.messageTooLong` if the
    /// packet would exceed the 48-byte single-message limit (Sec. 15.3.13).
    ///
    /// Header layout (Sec. 15.3.3): `F0 44 17 01 <dev> <act> ...` — the model
    /// bytes (`17 01`) come **before** the Device ID and Action bytes, so an
    /// `IPS` reads `F0 44 17 01 7F 01` and an `IPR` reads `F0 44 17 01 7F 00`.
    ///
    /// The `len` field specifies the size of the data array **minus 1**
    /// (Sec. 15.3.12/15.3.13); for single-item scalars — including the 14-bit
    /// `partToneNum` — `len = 0x00` regardless of whether the payload is one
    /// byte (7-bit) or two bytes (14-bit, LSB + MSB).
    static func buildIPS(
        paramID: UInt16,
        data: [UInt8],
        category: UInt8 = CasioCategory.patch,
        memoryArea: UInt8 = 0x00,
        paramSet: UInt16 = 0x0000,
        blockAddress: (UInt8, UInt8, UInt8) = (0x00, 0x00, 0x00),
        index: UInt8 = 0x00,
        length: UInt8 = 0x00
    ) throws -> [UInt8] {
        let pset = pack7Bit(paramSet)
        let prm = pack7Bit(paramID)
        var packet: [UInt8] = [
            0xF0, manufacturerID, modelMSB, modelLSB, devBroadcast, actIPS,
            category, memoryArea,
            pset.lsb, pset.msb,
            blockAddress.0, blockAddress.1, blockAddress.2,
            prm.lsb, prm.msb,
            index, length
        ]
        packet.append(contentsOf: data)
        packet.append(0xF7)
        guard packet.count <= CasioProtocolLimits.maxSysExMessageLength else {
            throw CasioProtocolError.messageTooLong(actual: packet.count, limit: CasioProtocolLimits.maxSysExMessageLength)
        }
        return packet
    }

    /// Builds a Casio `IPR` (request / readback) message: same header as `IPS`
    /// with `act = 0x00` and **no data bytes** before `0xF7` (Sec. 15.3.5).
    static func buildIPR(
        paramID: UInt16,
        category: UInt8 = CasioCategory.patch,
        memoryArea: UInt8 = 0x00,
        paramSet: UInt16 = 0x0000,
        blockAddress: (UInt8, UInt8, UInt8) = (0x00, 0x00, 0x00),
        index: UInt8 = 0x00,
        length: UInt8 = 0x00
    ) throws -> [UInt8] {
        let pset = pack7Bit(paramSet)
        let prm = pack7Bit(paramID)
        return [
            0xF0, manufacturerID, modelMSB, modelLSB, devBroadcast, actIPR,
            category, memoryArea,
            pset.lsb, pset.msb,
            blockAddress.0, blockAddress.1, blockAddress.2,
            prm.lsb, prm.msb,
            index, length,
            0xF7
        ]
    }

    // MARK: Convenience builders (Part A01..A16 params, Sec. 19.6)

    private static func partBlock(_ partNumber: UInt8) -> (UInt8, UInt8, UInt8) {
        (partNumber & 0x3F, 0x00, 0x00)
    }

    /// Part enable/disable (`0` = Off, `1` = On), Sec. 19.6.
    /// `A01` = 0, `A02` (Layer) = 1, `A03` (Split) = 2, `B01` (MIDI Ch 1) = 16.
    static func partEnable(_ enabled: Bool, partNumber: UInt8 = 0) throws -> [UInt8] {
        try buildIPS(
            paramID: CasioParamID.partEnable,
            data: [enabled ? 0x01 : 0x00],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Part tone select. `partToneNum` is a 14-bit value. When `zeroBased` is
    /// true the given number is used as-is; otherwise 1 is subtracted.
    static func toneSelect(number: UInt8, partNumber: UInt8 = 0, zeroBased: Bool = true) throws -> [UInt8] {
        let value = zeroBased ? UInt16(number) : UInt16(number &- 1)
        let packed = pack7Bit(value)
        return try buildIPS(
            paramID: CasioParamID.partToneNum,
            data: [packed.lsb, packed.msb],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Master reverb type (Sec. 19.4 System Reverb Parameters → Patch category,
    /// see `CasioReverbType`).
    static func reverbType(_ type: CasioReverbType) throws -> [UInt8] {
        try buildIPS(paramID: CasioParamID.reverbType, data: [type.rawValue], category: CasioCategory.patch)
    }

    /// Master reverb cancel (`0` = on, non-zero = off). Patch category (Sec. 19.4).
    static func reverbCancel(_ cancel: UInt8) throws -> [UInt8] {
        try buildIPS(paramID: CasioParamID.reverbCancel, data: [cancel], category: CasioCategory.patch)
    }

    /// Part reverb send level, `0...127`.
    static func reverbSend(_ level: UInt8, partNumber: UInt8 = 0) throws -> [UInt8] {
        try buildIPS(
            paramID: CasioParamID.partReverbSend,
            data: [level],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Master chorus type (Sec. 19.3 System Chorus Parameters → Patch category,
    /// see `CasioChorusType`).
    static func chorusType(_ type: CasioChorusType) throws -> [UInt8] {
        try buildIPS(paramID: CasioParamID.chorusType, data: [type.rawValue], category: CasioCategory.patch)
    }

    /// Master chorus cancel (`0` = on, non-zero = off). Patch category (Sec. 19.3).
    static func chorusCancel(_ cancel: UInt8) throws -> [UInt8] {
        try buildIPS(paramID: CasioParamID.chorusCancel, data: [cancel], category: CasioCategory.patch)
    }

    /// Part chorus send level, `0...127`.
    static func chorusSend(_ level: UInt8, partNumber: UInt8 = 0) throws -> [UInt8] {
        try buildIPS(
            paramID: CasioParamID.partChorusSend,
            data: [level],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Master brilliance: `-12...12` mapped to `0x00...0x18` (`0` -> `0x0C`).
    /// Values outside the range are clamped. Patch category (Sec. 19.5).
    static func brilliance(_ value: Int) throws -> [UInt8] {
        let clamped = max(-12, min(12, value))
        return try buildIPS(
            paramID: CasioParamID.masterBrilliance,
            data: [UInt8(clamped + 12)],
            category: CasioCategory.patch
        )
    }

    /// Brilliance routing: `0` = Speaker, `1` = Phones. Patch category (Sec. 19.5).
    static func brillianceType(_ value: UInt8) throws -> [UInt8] {
        try buildIPS(paramID: CasioParamID.brillianceType, data: [value], category: CasioCategory.patch)
    }

    /// Part volume level, `0...127`.
    static func partVolume(_ level: UInt8, partNumber: UInt8 = 0) throws -> [UInt8] {
        try buildIPS(
            paramID: CasioParamID.partVolume,
            data: [level],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Part acoustic resonance send level, `0...127`.
    static func acousticResoSend(_ level: UInt8, partNumber: UInt8 = 0) throws -> [UInt8] {
        try buildIPS(
            paramID: CasioParamID.partAcousticResoSend,
            data: [level],
            blockAddress: partBlock(partNumber)
        )
    }

    /// Requests the connected instrument's model ID via `IPR` (`3` = PX-860).
    static func requestSystemModel() throws -> [UInt8] {
        try buildIPR(paramID: CasioParamID.systemModel, category: CasioCategory.system)
    }
}

/// Errors thrown when building oversized or malformed SysEx packets.
enum CasioProtocolError: Error, Equatable {
    case messageTooLong(actual: Int, limit: Int)
}

// MARK: - 7-bit packing

/// Splits a 14-bit value into two 7-bit data bytes (LSB first), Sec. 15.3.6.
func pack7Bit(_ value: UInt16) -> (lsb: UInt8, msb: UInt8) {
    (lsb: UInt8(value & 0x7F), msb: UInt8((value >> 7) & 0x7F))
}

// MARK: - SysEx parser

/// Decoded Casio `IPS` message.
struct CasioIPSMessage: Equatable {
    let category: UInt8
    let memoryArea: UInt8
    let paramSet: UInt16
    let blockLSB: UInt8
    let blockMID: UInt8
    let blockMSB: UInt8
    let paramID: UInt16
    let index: UInt8
    let length: UInt8
    let data: [UInt8]
}

enum CasioSysExParser {
    /// Parses an incoming `IPS` message. Returns `nil` when the byte sequence
    /// is not a well-formed Casio `IPS` packet.
    static func parseIPS(_ bytes: [UInt8]) -> CasioIPSMessage? {
        // Minimum: F0 44 17 01 dev act (6) + header (11) + F7 (1) = 18 bytes.
        guard bytes.count >= 18, bytes.first == 0xF0, bytes.last == 0xF7 else { return nil }
        guard bytes[1] == CasioSysExBuilder.manufacturerID,
              bytes[2] == CasioSysExBuilder.modelMSB,
              bytes[3] == CasioSysExBuilder.modelLSB else { return nil }
        // Any 7-bit Device ID is accepted (Sec. 15.3.4); the PX-860's default
        // is 0x10, and 0x7F is broadcast.
        guard (bytes[4] & 0x80) == 0 else { return nil }
        // The Action byte sits at index 5 (Sec. 15.3.3): 0x01 = IPS transfer.
        guard bytes[5] == CasioSysExBuilder.actIPS else { return nil }
        let paramSet = UInt16(bytes[8]) | (UInt16(bytes[9]) << 7)
        let paramID = UInt16(bytes[13]) | (UInt16(bytes[14]) << 7)
        let index = bytes[15]
        let length = bytes[16]
        let data = Array(bytes[17..<(bytes.count - 1)])
        // `length` (bytes[16]) is the array-size-minus-1 metadata field per
        // Sec. 15.3.12; the payload is everything between the header and F7.
        guard data.count >= Int(length) else { return nil }
        return CasioIPSMessage(
            category: bytes[6],
            memoryArea: bytes[7],
            paramSet: paramSet,
            blockLSB: bytes[10],
            blockMID: bytes[11],
            blockMSB: bytes[12],
            paramID: paramID,
            index: index,
            length: length,
            data: data
        )
    }
}

// MARK: - Hex helpers

enum CasioHex {
    /// Formats bytes as space-separated uppercase hex.
    static func formatHex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Parses hex text (ignores whitespace and commas; case-insensitive).
    /// Returns `nil` when the input has an odd number of hex digits or an invalid character.
    static func parseHex(_ input: String) -> [UInt8]? {
        let cleaned = input.filter { !$0.isWhitespace && $0 != "," }
        guard cleaned.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(cleaned.count / 2)
        var iterator = cleaned.makeIterator()
        while let hi = iterator.next(), let lo = iterator.next() {
            guard let byte = UInt8(String([hi, lo]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }

    /// Parses hex text and validates `0xF0 ... 0xF7` framing.
    static func parseSysExHex(_ input: String) -> [UInt8]? {
        guard let bytes = parseHex(input), bytes.count >= 2 else { return nil }
        guard bytes.first == 0xF0, bytes.last == 0xF7 else { return nil }
        return bytes
    }
}

/// Top-level aliases used across the app.
func formatHex(_ bytes: [UInt8]) -> String { CasioHex.formatHex(bytes) }
func parseHex(_ input: String) -> [UInt8]? { CasioHex.parseHex(input) }

// MARK: - Typed tone catalog (Sec. 22.1 DSP list)

enum ToneCategory: String, CaseIterable, Identifiable {
    case grandPianos
    case electricPianosAndKeys
    case organsAndEnsemble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grandPianos: return "Grand Pianos"
        case .electricPianosAndKeys: return "Electric Pianos & Keys"
        case .organsAndEnsemble: return "Organs & Ensemble"
        }
    }
}

/// A PX-860 tone (voice). `id` is the 1-based catalog number from the MIDI
/// Implementation Sec. 22.1 DSP list.
struct CasioTone: Identifiable, Equatable {
    let id: Int
    let name: String
    let category: ToneCategory
    /// `true` when confirmed against the MIDI Implementation PDF DSP list;
    /// `false` for User's Guide entries pending live index confirmation.
    let pdfConfirmed: Bool

    init(id: Int, name: String, category: ToneCategory, pdfConfirmed: Bool = true) {
        self.id = id
        self.name = name
        self.category = category
        self.pdfConfirmed = pdfConfirmed
    }
}

enum CasioToneCatalog {
    /// Complete official 18-tone PX-860 catalog (1-based).
    /// Matches the MIDI Implementation PDF Sec. 22.1 DSP entries (`1, 2, 4, 5, 6, 9, 10, 11, 15, 16, 17`).
    static let all: [CasioTone] = [
        // Grand Pianos (5)
        CasioTone(id: 1, name: "Concert Piano", category: .grandPianos),
        CasioTone(id: 2, name: "Modern Piano", category: .grandPianos),
        CasioTone(id: 3, name: "Classic Piano", category: .grandPianos),
        CasioTone(id: 4, name: "Mellow Piano", category: .grandPianos),
        CasioTone(id: 5, name: "Bright Piano", category: .grandPianos),
        // Electric Pianos & Keys (6)
        CasioTone(id: 6, name: "Elec. Piano 1", category: .electricPianosAndKeys),
        CasioTone(id: 7, name: "Elec. Piano 2", category: .electricPianosAndKeys),
        CasioTone(id: 8, name: "FM E.Piano", category: .electricPianosAndKeys),
        CasioTone(id: 9, name: "60's E.Piano", category: .electricPianosAndKeys),
        CasioTone(id: 10, name: "Harpsichord", category: .electricPianosAndKeys),
        CasioTone(id: 11, name: "Vibraphone", category: .electricPianosAndKeys),
        // Organs & Ensemble (7)
        CasioTone(id: 12, name: "Strings 1", category: .organsAndEnsemble),
        CasioTone(id: 13, name: "Strings 2", category: .organsAndEnsemble),
        CasioTone(id: 14, name: "Pipe Organ", category: .organsAndEnsemble),
        CasioTone(id: 15, name: "Jazz Organ", category: .organsAndEnsemble),
        CasioTone(id: 16, name: "Elec. Organ 1", category: .organsAndEnsemble),
        CasioTone(id: 17, name: "Elec. Organ 2", category: .organsAndEnsemble),
        CasioTone(id: 18, name: "Bass (Lower)", category: .organsAndEnsemble)
    ]

    static func tone(id: Int) -> CasioTone? {
        all.first { $0.id == id }
    }
}

// MARK: - Reverb types (Sec. 25.8 — all 20 PX-860 values)

enum CasioReverbType: UInt8, Codable, CaseIterable, Identifiable {
    case room1 = 0x00
    case room2 = 0x01
    case room3 = 0x02
    case hall1 = 0x03
    case hall2 = 0x04
    case plate1 = 0x05
    case delay = 0x06
    case panningDelay = 0x07
    case plate2 = 0x08
    case plate3 = 0x09
    case largeRoom1 = 0x0A
    case largeRoom2 = 0x0B
    case stadium1 = 0x0C
    case stadium2 = 0x0D
    case longDelay = 0x0E
    case longPanningDelay = 0x0F
    case dutchChurch = 0x12
    case standardHall = 0x13 // factory default
    case berlinHall = 0x17
    case frenchCathedral = 0x18

    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .room1: return "Room 1"
        case .room2: return "Room 2"
        case .room3: return "Room 3"
        case .hall1: return "Hall 1"
        case .hall2: return "Hall 2"
        case .plate1: return "Plate 1"
        case .delay: return "Delay"
        case .panningDelay: return "Panning Delay"
        case .plate2: return "Plate 2"
        case .plate3: return "Plate 3"
        case .largeRoom1: return "Large Room 1"
        case .largeRoom2: return "Large Room 2"
        case .stadium1: return "Stadium 1"
        case .stadium2: return "Stadium 2"
        case .longDelay: return "Long Delay"
        case .longPanningDelay: return "Long Panning Delay"
        case .dutchChurch: return "Dutch Church"
        case .standardHall: return "Standard Hall"
        case .berlinHall: return "Berlin Hall"
        case .frenchCathedral: return "French Cathedral"
        }
    }
}

// MARK: - Chorus types (Sec. 25.9 — all 16 PX-860 values)

enum CasioChorusType: UInt8, Codable, CaseIterable, Identifiable {
    case chorus1 = 0x00
    case chorus2 = 0x01
    case chorus3 = 0x02 // factory default
    case chorus4 = 0x03
    case feedbackChorus = 0x04
    case flanger1 = 0x05
    case shortDelay = 0x06
    case shortDelayFB = 0x07
    case softChorus = 0x08
    case brightChorus = 0x09
    case deepChorus = 0x0A
    case flanger2 = 0x0B
    case flanger3 = 0x0C
    case flanger4 = 0x0D
    case shortDelayModulation = 0x0E
    case shortDelayModulationFB = 0x0F

    var id: UInt8 { rawValue }

    var name: String {
        switch self {
        case .chorus1: return "Chorus 1"
        case .chorus2: return "Chorus 2"
        case .chorus3: return "Chorus 3"
        case .chorus4: return "Chorus 4"
        case .feedbackChorus: return "Feedback Chorus"
        case .flanger1: return "Flanger 1"
        case .shortDelay: return "Short Delay"
        case .shortDelayFB: return "Short Delay + FB"
        case .softChorus: return "Soft Chorus"
        case .brightChorus: return "Bright Chorus"
        case .deepChorus: return "Deep Chorus"
        case .flanger2: return "Flanger 2"
        case .flanger3: return "Flanger 3"
        case .flanger4: return "Flanger 4"
        case .shortDelayModulation: return "Short Delay Mod"
        case .shortDelayModulationFB: return "Short Delay Mod + FB"
        }
    }
}

// MARK: - Live state model

/// Current control state of the PX-860 (Part A01 focus).
struct PX860State: Codable, Equatable {
    /// Catalog tone ID from `CasioToneCatalog`.
    var toneID: Int
    var reverbType: CasioReverbType = .standardHall
    /// Reverb send, `0...127`, default `0x28` (40).
    var reverbSend: UInt8 = 0x28
    var chorusType: CasioChorusType = .chorus3
    /// Chorus send, `0...127`, default `0x00`.
    var chorusSend: UInt8 = 0x00
    /// Brilliance, `-12...12`, default `0`.
    var brilliance: Int = 0
    /// `false` = "1-based" mode (default): subtracts 1 from the 1-based catalog
    /// ID so `Concert Piano (1)` sends wire value `0`, matching PX-860 firmware.
    var useZeroBasedToneIndex: Bool = false

    init(
        toneID: Int = 1,
        reverbType: CasioReverbType = .standardHall,
        reverbSend: UInt8 = 0x28,
        chorusType: CasioChorusType = .chorus3,
        chorusSend: UInt8 = 0x00,
        brilliance: Int = 0,
        useZeroBasedToneIndex: Bool = false
    ) {
        self.toneID = toneID
        self.reverbType = reverbType
        self.reverbSend = reverbSend
        self.chorusType = chorusType
        self.chorusSend = chorusSend
        self.brilliance = brilliance
        self.useZeroBasedToneIndex = useZeroBasedToneIndex
    }
}