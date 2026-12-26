@testable import PianoControl

func runCasioPX860ProtocolTests() {
    testPack7Bit()
    testBuildIPSRoundTrip()
    testLenFieldEncoding()
    testEffectCategories()
    testBrillianceMapping()
    testToneSelectPayloads()
    testPartBlockAddressing()
    testEnumCatalogCounts()
    testHexRoundTrip()
    testSysExFramingValidation()
}

// MARK: - len field (Sec. 15.3.12: array length - 1; single-item 14-bit scalar -> 0x00)

func testLenFieldEncoding() {
    // 2-byte (14-bit single-item) payload -> len = 0x00 (Sec. 15.3.12/15.3.13).
    let tone = try? CasioSysExBuilder.toneSelect(number: 10, zeroBased: true)
    Check.expectEqual(tone?[16], 0x00, "toneSelect len = 0x00 for single-item 14-bit scalar")
    Check.expectEqual(tone?.count ?? 0, 20, "toneSelect carries 2 data bytes (17-byte header + 2 data + F7)")
    // 1-byte payloads -> len = 0.
    let reverb = try? CasioSysExBuilder.reverbType(.frenchCathedral)
    Check.expectEqual(reverb?[16], 0x00, "reverbType len = 0 for single byte")
    let volume = try? CasioSysExBuilder.partVolume(0x64)
    Check.expectEqual(volume?[16], 0x00, "partVolume len = 0 for single byte")
    // Explicit length override still respected.
    let explicit = try? CasioSysExBuilder.buildIPS(paramID: 0x0000, data: [0x01, 0x02], length: 0x05)
    Check.expectEqual(explicit?[16], 0x05, "explicit length override")
}

// MARK: - Effect parameters live in Sec. 19 (Patch category = 0x02)

func testEffectCategories() {
    Check.expectEqual((try? CasioSysExBuilder.reverbType(.standardHall))?[6], CasioCategory.patch, "reverbType category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.reverbCancel(0))?[6], CasioCategory.patch, "reverbCancel category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.chorusType(.chorus3))?[6], CasioCategory.patch, "chorusType category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.chorusCancel(0))?[6], CasioCategory.patch, "chorusCancel category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.brilliance(0))?[6], CasioCategory.patch, "brilliance category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.brillianceType(1))?[6], CasioCategory.patch, "brillianceType category = Patch")
    Check.expectEqual((try? CasioSysExBuilder.toneSelect(number: 1))?[6], CasioCategory.patch, "toneSelect category = Patch")
    // System model readback stays in the System category (Sec. 17).
    Check.expectEqual((try? CasioSysExBuilder.requestSystemModel())?[6], CasioCategory.system, "requestSystemModel category = System")
}

// MARK: - pack7Bit

func testPack7Bit() {
    let a = pack7Bit(0)
    Check.expectEqual(a.lsb, 0x00, "pack7Bit(0).lsb")
    Check.expectEqual(a.msb, 0x00, "pack7Bit(0).msb")
    let b = pack7Bit(127)
    Check.expectEqual(b.lsb, 0x7F, "pack7Bit(127).lsb")
    Check.expectEqual(b.msb, 0x00, "pack7Bit(127).msb")
    let c = pack7Bit(128)
    Check.expectEqual(c.lsb, 0x00, "pack7Bit(128).lsb")
    Check.expectEqual(c.msb, 0x01, "pack7Bit(128).msb")
    let d = pack7Bit(16383) // 0x3FFF, max 14-bit
    Check.expectEqual(d.lsb, 0x7F, "pack7Bit(16383).lsb")
    Check.expectEqual(d.msb, 0x7F, "pack7Bit(16383).msb")
}

// MARK: - buildIPS / buildIPR / parseIPS

func testBuildIPSRoundTrip() {
    // Known-good header shape: tone select, zero-based number 1, part A01.
    do {
        let bytes = try CasioSysExBuilder.toneSelect(number: 1, partNumber: 0, zeroBased: true)
        Check.expectEqual(bytes.first, 0xF0, "IPS starts with F0")
        Check.expectEqual(bytes.last, 0xF7, "IPS ends with F7")
        Check.expectEqual(bytes[1], 0x44, "Casio manufacturer ID")
        Check.expectEqual(bytes[2], 0x17, "model MSB byte")
        Check.expectEqual(bytes[3], 0x01, "model LSB byte")
        Check.expectEqual(bytes[4], 0x7F, "broadcast dev byte")
        Check.expectEqual(bytes[5], 0x01, "IPS act byte")
        Check.expect(bytes.count <= 48, "IPS within 48-byte limit")
        let parsed = CasioSysExParser.parseIPS(bytes)
        Check.expect(parsed != nil, "parseIPS decodes own IPS")
        Check.expectEqual(parsed?.paramID, CasioParamID.partToneNum, "round-trip paramID")
        Check.expectEqual(parsed?.data, [0x01, 0x00], "round-trip 14-bit tone payload LSB-first")
    } catch {
        Check.expect(false, "toneSelect threw: \(error)")
    }

    // IPR header: F0 44 17 01 7F 00 (act = 0x00 at index 5) and no data bytes.
    do {
        let ipr = try CasioSysExBuilder.buildIPR(paramID: CasioParamID.partVolume)
        Check.expectEqual(ipr.count, 18, "IPR is exactly 18 bytes")
        Check.expectEqual(ipr[2], 0x17, "IPR model MSB byte")
        Check.expectEqual(ipr[3], 0x01, "IPR model LSB byte")
        Check.expectEqual(ipr[4], 0x7F, "IPR dev byte")
        Check.expectEqual(ipr[5], 0x00, "IPR act byte")
        Check.expectEqual(ipr[17], 0xF7, "IPR ends with F7")
        Check.expect(CasioSysExParser.parseIPS(ipr) == nil, "parseIPS rejects IPR packets")
    } catch {
        Check.expect(false, "buildIPR threw: \(error)")
    }

    // Oversized message must throw.
    do {
        _ = try CasioSysExBuilder.buildIPS(paramID: 0x0000, data: Array(repeating: 0x00, count: 40))
        Check.expect(false, "oversized IPS should throw")
    } catch let error as CasioProtocolError {
        Check.expectEqual(error, .messageTooLong(actual: 58, limit: 48), "oversized IPS error")
    } catch {
        Check.expect(false, "wrong error type: \(error)")
    }

    // Malformed input rejected.
    Check.expect(CasioSysExParser.parseIPS([0xF0, 0x43, 0x17, 0x01, 0x7F, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF7]) == nil, "parseIPS rejects foreign manufacturer")
    Check.expect(CasioSysExParser.parseIPS([0xF0, 0x44, 0x17, 0x01, 0x7F, 0x01]) == nil, "parseIPS rejects short packet")

    // Device ID at byte 4 may be any 7-bit value (Sec. 15.3.4); PX-860 default is 0x10.
    let devIDPacket: [UInt8] = [0xF0, 0x44, 0x17, 0x01, 0x10, 0x01,
                                0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                                0xE5, 0x00, 0x00, 0x00, 0x64, 0xF7]
    Check.expect(CasioSysExParser.parseIPS(devIDPacket) != nil, "parseIPS accepts device ID 0x10")
    // 8-bit (non-7-bit) Device IDs are rejected.
    var badDevID = devIDPacket
    badDevID[4] = 0x90
    Check.expect(CasioSysExParser.parseIPS(badDevID) == nil, "parseIPS rejects 8-bit device ID")
    // Action byte must be 0x01 (IPS) at index 5.
    var notIPS = devIDPacket
    notIPS[5] = 0x00
    Check.expect(CasioSysExParser.parseIPS(notIPS) == nil, "parseIPS rejects act != 0x01 at byte 5")
}

// MARK: - Brilliance

func testBrillianceMapping() {
    func dataByte(of value: Int) -> UInt8? {
        (try? CasioSysExBuilder.brilliance(value)).flatMap { CasioSysExParser.parseIPS($0)?.data.first }
    }
    Check.expectEqual(dataByte(of: -12), 0x00, "brilliance(-12) -> 0x00")
    Check.expectEqual(dataByte(of: 0), 0x0C, "brilliance(0) -> 0x0C")
    Check.expectEqual(dataByte(of: 12), 0x18, "brilliance(12) -> 0x18")
    Check.expectEqual(dataByte(of: -99), 0x00, "brilliance(-99) clamps to 0x00")
    Check.expectEqual(dataByte(of: 99), 0x18, "brilliance(99) clamps to 0x18")
}

// MARK: - Tone select payloads

func testToneSelectPayloads() {
    // 0-based: number 5 -> payload [0x05, 0x00].
    let zero = try? CasioSysExBuilder.toneSelect(number: 5, zeroBased: true)
    Check.expectEqual(CasioSysExParser.parseIPS(zero ?? [])?.data, [0x05, 0x00], "zero-based tone payload")
    // 1-based: number 5 -> wire value 4 -> payload [0x04, 0x00].
    let one = try? CasioSysExBuilder.toneSelect(number: 5, zeroBased: false)
    Check.expectEqual(CasioSysExParser.parseIPS(one ?? [])?.data, [0x04, 0x00], "one-based tone payload")
    // 14-bit boundary: zero-based 128 -> [0x00, 0x01].
    let high = try? CasioSysExBuilder.toneSelect(number: 128, zeroBased: true)
    Check.expectEqual(CasioSysExParser.parseIPS(high ?? [])?.data, [0x00, 0x01], "14-bit tone payload high byte")
}

// MARK: - Part block addressing (A01 = 0, A02 = 1, A03 = 2)

func testPartBlockAddressing() {
    func blockLSB(of part: UInt8) -> UInt8? {
        (try? CasioSysExBuilder.partVolume(0x64, partNumber: part)).flatMap { CasioSysExParser.parseIPS($0)?.blockLSB }
    }
    Check.expectEqual(blockLSB(of: 0), 0x00, "A01 block LSB")
    Check.expectEqual(blockLSB(of: 1), 0x01, "A02 block LSB")
    Check.expectEqual(blockLSB(of: 2), 0x02, "A03 block LSB")

    // partEnable addressing for Layer (A02 = 1) and MIDI Ch 1 (B01 = 16).
    let a02Off = (try? CasioSysExBuilder.partEnable(false, partNumber: 1)).flatMap { CasioSysExParser.parseIPS($0) }
    Check.expectEqual(a02Off?.paramID, CasioParamID.partEnable, "partEnable paramID")
    Check.expectEqual(a02Off?.blockLSB, 0x01, "partEnable A02 block LSB")
    Check.expectEqual(a02Off?.data, [0x00], "partEnable(false) payload")

    let b01On = (try? CasioSysExBuilder.partEnable(true, partNumber: 16)).flatMap { CasioSysExParser.parseIPS($0) }
    Check.expectEqual(b01On?.blockLSB, 16, "partEnable B01 block LSB")
    Check.expectEqual(b01On?.data, [0x01], "partEnable(true) payload")
}

// MARK: - Enum catalogs

func testEnumCatalogCounts() {
    Check.expectEqual(CasioReverbType.allCases.count, 20, "20 reverb types per Sec. 25.8")
    Check.expectEqual(CasioChorusType.allCases.count, 16, "16 chorus types per Sec. 25.9")
    Check.expectEqual(CasioToneCatalog.all.count, 18, "18 official PX-860 tones")
    Check.expectEqual(CasioToneCatalog.all.map(\.id), Array(1...18), "tone IDs are contiguous 1...18 (no 100..103 placeholders)")
    Check.expect(CasioToneCatalog.all.allSatisfy(\.pdfConfirmed), "all 18 tones confirmed")
    Check.expectEqual(PX860State().useZeroBasedToneIndex, false, "1-based mode is default (useZeroBasedToneIndex == false)")
}

// MARK: - Hex helpers

func testHexRoundTrip() {
    let bytes: [UInt8] = [0xF0, 0x44, 0x17, 0x01, 0x7F, 0x01, 0x00, 0xF7]
    let text = formatHex(bytes)
    Check.expectEqual(text, "F0 44 17 01 7F 01 00 F7", "formatHex output")
    Check.expectEqual(parseHex(text.lowercased()), bytes, "parseHex lower-case round-trip")
    Check.expectEqual(parseHex("f0,44 17\n01 7f\t01 00 f7"), bytes, "parseHex ignores commas/whitespace")
    Check.expect(parseHex("F0 4") == nil, "parseHex rejects odd digit count")
    Check.expect(parseHex("F0 ZZ") == nil, "parseHex rejects invalid hex chars")
}

// MARK: - Framing validation

func testSysExFramingValidation() {
    Check.expect(CasioHex.parseSysExHex("F0 44 17 F7") != nil, "parseSysExHex accepts F0...F7")
    Check.expect(CasioHex.parseSysExHex("44 17 F7") == nil, "parseSysExHex rejects missing F0")
    Check.expect(CasioHex.parseSysExHex("F0 44 17") == nil, "parseSysExHex rejects missing F7")
    Check.expect(CasioHex.parseSysExHex("nonsense") == nil, "parseSysExHex rejects non-hex")
}