import Foundation

/// Parsed representation of a monitor's VESA DDC/CI Capabilities String (command 0xF3).
public struct DDCCapabilities: Sendable, Equatable {
    public let rawString: String
    public let protocolName: String?
    public let displayType: String?
    public let modelName: String?
    public let mccsVersion: String?
    public let supportedCommands: [UInt8]
    /// Map of VCP code -> discrete supported values (empty array means continuous or unspecified values).
    public let supportedVCPs: [UInt8: [UInt8]]

    public init(
        rawString: String,
        protocolName: String?,
        displayType: String?,
        modelName: String?,
        mccsVersion: String?,
        supportedCommands: [UInt8],
        supportedVCPs: [UInt8: [UInt8]]
    ) {
        self.rawString = rawString
        self.protocolName = protocolName
        self.displayType = displayType
        self.modelName = modelName
        self.mccsVersion = mccsVersion
        self.supportedCommands = supportedCommands
        self.supportedVCPs = supportedVCPs
    }

    public func supports(vcp code: UInt8) -> Bool {
        supportedVCPs[code] != nil
    }

    public func values(for code: UInt8) -> [UInt8] {
        supportedVCPs[code] ?? []
    }
}

/// Recursive parser for MCCS capabilities strings such as:
/// `(prot(monitor)type(lcd)model(U27U2DP)cmds(01 02 03)vcp(10 12 14(01 05) 60(11 0F 15))mccs_ver(2.2))`
public enum CapabilitiesParser {
    public static func parse(_ raw: String) -> DDCCapabilities {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let trimmed = raw
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: trimSet)
        var inner = trimmed
        if inner.hasPrefix("(") {
            inner = String(inner.dropFirst())
            if inner.hasSuffix(")") {
                inner = String(inner.dropLast())
            }
        }

        let sections = extractKeyValues(inner)
        let nonEmpty: (String) -> String? = { key in
            guard let val = sections[key]?.trimmingCharacters(in: trimSet), !val.isEmpty else { return nil }
            return val
        }
        let protocolName = nonEmpty("prot")
        let displayType = nonEmpty("type")
        let modelName = nonEmpty("model")
        let mccsVersion = nonEmpty("mccs_ver")

        let cmds: [UInt8] = (sections["cmds"] ?? "")
            .split(whereSeparator: { $0.isWhitespace })
            .compactMap { UInt8($0, radix: 16) }

        let vcpMap = parseVCPBlock(sections["vcp"] ?? "")

        return DDCCapabilities(
            rawString: trimmed,
            protocolName: protocolName,
            displayType: displayType,
            modelName: modelName,
            mccsVersion: mccsVersion,
            supportedCommands: cmds,
            supportedVCPs: vcpMap
        )
    }

    private static func extractKeyValues(_ input: String) -> [String: String] {
        var result: [String: String] = [:]
        let chars = Array(input)
        var i = 0

        while i < chars.count {
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            let keyStart = i
            while i < chars.count && chars[i] != "(" && !chars[i].isWhitespace { i += 1 }
            let key = String(chars[keyStart..<i]).lowercased()

            while i < chars.count && chars[i].isWhitespace { i += 1 }
            guard i < chars.count && chars[i] == "(" else {
                i += 1
                continue
            }

            i += 1 // consume '('
            let valStart = i
            var depth = 1
            while i < chars.count && depth > 0 {
                if chars[i] == "(" { depth += 1 }
                else if chars[i] == ")" { depth -= 1 }
                if depth > 0 { i += 1 }
            }
            let value = String(chars[valStart..<i])
            if i < chars.count && chars[i] == ")" { i += 1 }

            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }

    private static func parseVCPBlock(_ input: String) -> [UInt8: [UInt8]] {
        var result: [UInt8: [UInt8]] = [:]
        let chars = Array(input)
        var i = 0

        while i < chars.count {
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            guard i < chars.count else { break }

            let tokenStart = i
            while i < chars.count && !chars[i].isWhitespace && chars[i] != "(" && chars[i] != ")" {
                i += 1
            }
            let token = String(chars[tokenStart..<i])
            guard let code = UInt8(token, radix: 16) else {
                if i < chars.count { i += 1 }
                continue
            }

            while i < chars.count && chars[i].isWhitespace { i += 1 }
            var values: [UInt8] = []
            if i < chars.count && chars[i] == "(" {
                i += 1
                let valStart = i
                var depth = 1
                while i < chars.count && depth > 0 {
                    if chars[i] == "(" { depth += 1 }
                    else if chars[i] == ")" { depth -= 1 }
                    if depth > 0 { i += 1 }
                }
                let rawVals = String(chars[valStart..<i])
                if i < chars.count && chars[i] == ")" { i += 1 }
                values = rawVals
                    .split(whereSeparator: { $0.isWhitespace })
                    .compactMap { UInt8($0, radix: 16) }
            }
            result[code] = values
        }
        return result
    }
}
