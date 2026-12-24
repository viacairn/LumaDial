//
//  DDCChannel.swift
//  LumaDialDDC
//
//  Low-level DDC/CI I2C packet framing, checksum verification, and brand-adaptive timing.
//
//  Open-source references (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — `Arm64DDC.swift`:
//    Double-write I2C framing (`writeCycles = 2`), retry backoff, and sleep intervals on Apple Silicon.
//  - m1ddc (https://github.com/waydabber/m1ddc):
//    Alternate LG input switching via VCP `0xF4` using I2C data address `0x50` (`input-alt`).
//

import Foundation
import IOKit

/// Represents a read VCP feature value from a monitor.
public struct VCPValue: Sendable, Equatable {
    public let code: UInt8
    public let current: UInt16
    public let max: UInt16
    public let vcpType: UInt8

    public init(code: UInt8, current: UInt16, max: UInt16, vcpType: UInt8 = 0) {
        self.code = code
        self.current = current
        self.max = max
        self.vcpType = vcpType
    }

    public var isContinuous: Bool { vcpType == 0 }
}

/// Brand- and hub-adaptive I2C timing parameters for Apple Silicon `IOAVService`.
public struct DDCTimingProfile: Sendable, Equatable {
    public let writeCycles: Int
    public let writeCycleDelayUs: UInt32
    public let readDelayUs: UInt32
    public let postWriteDelayUs: UInt32
    public let maxRetries: Int

    public init(
        writeCycles: Int = 2,
        writeCycleDelayUs: UInt32 = 10_000,
        readDelayUs: UInt32 = 40_000,
        postWriteDelayUs: UInt32 = 35_000,
        maxRetries: Int = 4
    ) {
        self.writeCycles = writeCycles
        self.writeCycleDelayUs = writeCycleDelayUs
        self.readDelayUs = readDelayUs
        self.postWriteDelayUs = postWriteDelayUs
        self.maxRetries = maxRetries
    }

    /// Works reliably across AOC, Dell, LG, BenQ, ASUS, Philips, Lenovo, HP, MSI, Xiaomi.
    public static let standard = DDCTimingProfile(
        writeCycles: 2,
        writeCycleDelayUs: 10_000,
        readDelayUs: 40_000,
        postWriteDelayUs: 35_000,
        maxRetries: 4
    )

    /// Extra settling time for slower scalers (e.g. Samsung, EIZO) or Thunderbolt docks / KVM chains.
    public static let conservative = DDCTimingProfile(
        writeCycles: 2,
        writeCycleDelayUs: 15_000,
        readDelayUs: 55_000,
        postWriteDelayUs: 50_000,
        maxRetries: 5
    )
}

public enum DDCError: Error, LocalizedError, Sendable, Equatable {
    case i2cWriteFailed(Int32)
    case i2cReadFailed(Int32)
    case invalidReply
    case checksumMismatch
    case unsupportedVCP(UInt8)
    case capabilitiesUnavailable

    public var errorDescription: String? {
        switch self {
        case .i2cWriteFailed(let code):
            let hex = String(code, radix: 16)
            return L10n.tr("DDC I²C 写入失败 (0x\(hex))", en: "DDC I²C write failed (0x\(hex))")
        case .i2cReadFailed(let code):
            let hex = String(code, radix: 16)
            return L10n.tr("DDC I²C 读取失败 (0x\(hex))", en: "DDC I²C read failed (0x\(hex))")
        case .invalidReply:
            return L10n.tr("显示器返回了无效或空的 DDC/CI 数据包", en: "Monitor returned an invalid or empty DDC/CI packet")
        case .checksumMismatch:
            return L10n.tr("DDC/CI 响应校验和错误", en: "DDC/CI response checksum mismatch")
        case .unsupportedVCP(let code):
            return L10n.tr(
                String(format: "显示器不支持 VCP 0x%02X", code),
                en: String(format: "Monitor does not support VCP 0x%02X", code)
            )
        case .capabilitiesUnavailable:
            return L10n.tr("无法读取显示器 Capabilities 描述串", en: "Unable to read monitor Capabilities string")
        }
    }
}

/// Low-level synchronous DDC/CI I²C transport for Apple Silicon `IOAVService`.
/// Note: Always access from a serialized context such as `DDCDisplayActor`.
public struct DDCChannel: Sendable {
    public static let ddcChipAddress: UInt32 = 0x37
    public static let ddcWriteDataAddress: UInt32 = 0x51
    /// Alternate I2C data address used by certain LG monitors for `0xF4` input switching (`m1ddc` `input-alt`, MIT).
    public static let ddcAlternateLGDataAddress: UInt32 = 0x50
    public static let ddcReadDataAddress: UInt32 = 0x00

    public let handle: IOAVServiceHandle
    public var timing: DDCTimingProfile

    public init(
        handle: IOAVServiceHandle,
        timing: DDCTimingProfile = .standard
    ) {
        self.handle = handle
        self.timing = timing
    }

    // MARK: - VCP Read (Opcode 0x01)

    public func readVCP(_ code: UInt8) throws -> VCPValue {
        var packet: [UInt8] = [0x82, 0x01, code, 0x00]
        packet[3] = Self.computeChecksum(initial: 0x6E ^ 0x51, bytes: packet[0..<3])

        var lastError: DDCError = .invalidReply

        for attempt in 0..<timing.maxRetries {
            if attempt > 0 {
                // Progressive backoff helps slow scalers & hubs recover cleanly.
                usleep(UInt32(25_000 + attempt * 15_000))
            }

            let writeResult = performWrite(&packet, dataAddress: Self.ddcWriteDataAddress)
            guard writeResult == KERN_SUCCESS else {
                lastError = .i2cWriteFailed(writeResult)
                continue
            }

            usleep(timing.readDelayUs + UInt32(attempt * 8_000))

            var reply = [UInt8](repeating: 0, count: 11)
            let readResult = reply.withUnsafeMutableBytes { buf in
                _IOAVServiceReadI2C(
                    handle.serviceRef,
                    Self.ddcChipAddress,
                    Self.ddcReadDataAddress,
                    buf.baseAddress!,
                    UInt32(buf.count)
                )
            }

            guard readResult == KERN_SUCCESS else {
                lastError = .i2cReadFailed(readResult)
                continue
            }

            // Detect DDC/CI Null Message (6E 80 BE)
            if reply[0] == 0x6E && reply[1] == 0x80 {
                lastError = .invalidReply
                continue
            }

            guard reply[0] == 0x6E, reply[1] & 0x7F == 8, reply[2] == 0x02, reply[4] == code else {
                lastError = .invalidReply
                continue
            }

            let expectedChecksum = Self.computeChecksum(initial: 0x50, bytes: reply[0..<10])
            guard reply[10] == expectedChecksum else {
                lastError = .checksumMismatch
                continue
            }

            // Result code 0x00 = No error, 0x01 = Unsupported VCP code
            if reply[3] != 0x00 {
                throw DDCError.unsupportedVCP(code)
            }

            let vcpType = reply[5]
            let maxVal = (UInt16(reply[6]) << 8) | UInt16(reply[7])
            let curVal = (UInt16(reply[8]) << 8) | UInt16(reply[9])
            return VCPValue(code: code, current: curVal, max: maxVal, vcpType: vcpType)
        }

        throw lastError
    }

    // MARK: - VCP Write (Opcode 0x03)

    public func writeVCP(
        _ code: UInt8,
        value: UInt16,
        dataAddress: UInt32 = DDCChannel.ddcWriteDataAddress
    ) throws {
        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, code, hi, lo, 0x00]
        let addrByte = UInt8(dataAddress & 0xFF)
        packet[5] = Self.computeChecksum(initial: 0x6E ^ addrByte, bytes: packet[0..<5])

        var lastStatus: IOReturn = KERN_FAILURE
        for attempt in 0..<timing.maxRetries {
            if attempt > 0 {
                usleep(UInt32(25_000 + attempt * 12_000))
            }
            lastStatus = performWrite(&packet, dataAddress: dataAddress)
            if lastStatus == KERN_SUCCESS {
                usleep(timing.postWriteDelayUs)
                return
            }
        }
        throw DDCError.i2cWriteFailed(lastStatus)
    }

    // MARK: - Capabilities Read (Opcode 0xF3 -> Reply 0xE3)

    public func readCapabilities() throws -> DDCCapabilities {
        var offset: UInt16 = 0
        var assembled = Data()

        for _ in 0..<48 {
            let hi = UInt8((offset >> 8) & 0xFF)
            let lo = UInt8(offset & 0xFF)
            var packet: [UInt8] = [0x83, 0xF3, hi, lo, 0x00]
            packet[4] = Self.computeChecksum(initial: 0x6E ^ 0x51, bytes: packet[0..<4])

            var chunk: Data?

            for attempt in 0..<timing.maxRetries {
                if attempt > 0 {
                    usleep(UInt32(30_000 + attempt * 10_000))
                }
                guard performWrite(&packet, dataAddress: Self.ddcWriteDataAddress) == KERN_SUCCESS else { continue }
                usleep(max(timing.readDelayUs, 50_000))

                var reply = [UInt8](repeating: 0, count: 40)
                let readStatus = reply.withUnsafeMutableBytes { buf in
                    _IOAVServiceReadI2C(
                        handle.serviceRef,
                        Self.ddcChipAddress,
                        Self.ddcReadDataAddress,
                        buf.baseAddress!,
                        UInt32(buf.count)
                    )
                }

                guard readStatus == KERN_SUCCESS,
                      let data = Self.capabilitiesChunk(reply, offset: offset) else { continue }
                chunk = data
                break
            }

            guard let validChunk = chunk, !validChunk.isEmpty else { break }
            assembled.append(validChunk)
            offset &+= UInt16(validChunk.count)
        }

        // Fall back to ISO-Latin-1 if a monitor firmware embeds stray >0x7F bytes in model strings.
        guard !assembled.isEmpty,
              let raw = String(data: assembled, encoding: .ascii) ?? String(data: assembled, encoding: .isoLatin1),
              Self.isCompleteCapabilitiesString(raw) else {
            throw DDCError.capabilitiesUnavailable
        }

        return CapabilitiesParser.parse(raw)
    }

    // MARK: - Helpers

    // A missing final empty packet is common. Accept a complete string, never a truncated feature list.
    static func isCompleteCapabilitiesString(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard text.contains("("), text.last == ")" else { return false }
        var depth = 0
        for byte in text.utf8 {
            if byte == 0x28 { depth += 1 }
            if byte == 0x29 { depth -= 1 }
            if depth < 0 { return false }
        }
        return depth == 0
    }

    static func capabilitiesChunk(_ reply: [UInt8], offset: UInt16) -> Data? {
        guard reply.count >= 6, reply[0] == 0x6E, reply[2] == 0xE3,
              (UInt16(reply[3]) << 8 | UInt16(reply[4])) == offset else { return nil }
        let payloadLength = Int(reply[1] & 0x7F)
        let checksumIndex = 2 + payloadLength
        guard payloadLength >= 3, checksumIndex < reply.count,
              reply[checksumIndex] == computeChecksum(initial: 0x50, bytes: reply[..<checksumIndex]) else { return nil }
        return Data(reply[5..<checksumIndex])
    }

    private func performWrite(_ packet: inout [UInt8], dataAddress: UInt32) -> IOReturn {
        var result: IOReturn = KERN_FAILURE
        for _ in 0..<timing.writeCycles {
            usleep(timing.writeCycleDelayUs)
            result = packet.withUnsafeMutableBytes { buf in
                _IOAVServiceWriteI2C(
                    handle.serviceRef,
                    Self.ddcChipAddress,
                    dataAddress,
                    buf.baseAddress!,
                    UInt32(buf.count)
                )
            }
        }
        return result
    }

    public static func computeChecksum<S: Sequence>(initial: UInt8, bytes: S) -> UInt8 where S.Element == UInt8 {
        bytes.reduce(initial) { $0 ^ $1 }
    }
}
