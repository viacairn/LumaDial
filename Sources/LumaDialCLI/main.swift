import Foundation
import LumaDialDDC
import LumaDialDisplay

@main
struct LumaDialCLI {
    enum Command: Equatable {
        case help, list, caps, scanVendor
        case get(UInt8)
        case set(UInt8, UInt16)

        init?(_ args: [String]) {
            switch (args.first, args.count) {
            case (nil, 0), ("list", 1): self = .list
            case ("--help", 1), ("-h", 1), ("help", 1): self = .help
            case ("caps", 1): self = .caps
            case ("scan-vendor", 1): self = .scanVendor
            case ("get", 2):
                guard let code = parseHexByte(args[1]) else { return nil }
                self = .get(code)
            case ("set", 3):
                guard let code = parseHexByte(args[1]), let value = parseUInt16(args[2]) else { return nil }
                self = .set(code, value)
            default: return nil
            }
        }
    }

    struct Invocation: Equatable {
        let displayIndex: Int
        let command: Command
    }

    static func parseInvocation(_ rawArgs: [String]) -> Invocation? {
        var args = rawArgs
        var displayIndex = 0
        var specifiedDisplay = false

        if args.first == "--display" || args.first == "-d" {
            guard args.count >= 2, let parsed = Int(args[1]), parsed >= 0 else {
                return nil
            }
            displayIndex = parsed
            specifiedDisplay = true
            args.removeFirst(2)
        }

        guard let cmd = Command(args) else { return nil }
        if specifiedDisplay && (cmd == .list || cmd == .help) {
            return nil
        }
        return Invocation(displayIndex: displayIndex, command: cmd)
    }

    static func main() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        guard let invocation = parseInvocation(rawArgs) else {
            printUsage()
            exit(2)
        }
        let displayIndex = invocation.displayIndex
        let cmd = invocation.command
        if cmd == .help {
            printUsage()
            return
        }

        let services = IOAVServiceHandle.discoverExternalServices()
        guard !services.isEmpty else {
            fputs(
                L10n.tr(
                    "未检测到外部 Apple Silicon IOAVService 显示器通道。\n",
                    en: "No external Apple Silicon IOAVService display channel detected.\n"
                ),
                stderr
            )
            exit(1)
        }

        if cmd == .list {
            for (idx, svc) in services.enumerated() {
                print("[\(idx)] pipeline=\(svc.pipelineName ?? "unknown") product=\(svc.productName ?? "-") path=\(svc.registryPath)")
                let ch = DDCChannel(handle: svc)
                if let caps = try? ch.readCapabilities() {
                    print("  Capabilities model=\(caps.modelName ?? "-") mccs=\(caps.mccsVersion ?? "-") vcpCount=\(caps.supportedVCPs.count)")
                }
                if let b = try? ch.readVCP(VCPCode.brightness),
                   let c = try? ch.readVCP(VCPCode.contrast),
                   let src = try? ch.readVCP(VCPCode.inputSource) {
                    print(String(format: "  Brightness=%d/%d  Contrast=%d/%d  Input=0x%02X", b.current, b.max, c.current, c.max, src.current))
                }
            }
            return
        }

        guard displayIndex < services.count else {
            fputs(
                L10n.tr(
                    "显示器编号 \(displayIndex) 超出范围（当前检测到 \(services.count) 台外接显示器，编号 0...\(services.count - 1)）。\n",
                    en: "Display index \(displayIndex) out of range (detected \(services.count) external display(s): 0...\(services.count - 1)).\n"
                ),
                stderr
            )
            exit(2)
        }
        let channel = DDCChannel(handle: services[displayIndex])

        switch cmd {
        case .caps:
            do {
                let caps = try channel.readCapabilities()
                print("Raw: \(caps.rawString)")
                print("Model: \(caps.modelName ?? "-"), MCCS: \(caps.mccsVersion ?? "-")")
                for code in caps.supportedVCPs.keys.sorted() {
                    let vals = caps.values(for: code).map { String(format: "0x%02X", $0) }.joined(separator: ", ")
                    let suffix = vals.isEmpty ? "" : " [\(vals)]"
                    print(String(format: "  0x%02X  %@%@", code, MonitorProfile.standardName(for: code), suffix))
                }
            } catch {
                fputs(
                    L10n.tr(
                        "读取 Capabilities 失败: \(error.localizedDescription)\n",
                        en: "Failed to read Capabilities: \(error.localizedDescription)\n"
                    ),
                    stderr
                )
                exit(1)
            }

        case .get(let code):
            do {
                let v = try channel.readVCP(code)
                print(String(format: "0x%02X (%@): current=%d (0x%04X), max=%d (0x%04X)", code, MonitorProfile.standardName(for: code), v.current, v.current, v.max, v.max))
            } catch {
                fputs(
                    L10n.tr(
                        "读取失败: \(error.localizedDescription)\n",
                        en: "Read failed: \(error.localizedDescription)\n"
                    ),
                    stderr
                )
                exit(1)
            }

        case .set(let code, let val):
            do {
                try channel.writeVCP(code, value: val)
                print(L10n.tr(
                    String(format: "已写入 0x%02X = %d (0x%04X)", code, val, val),
                    en: String(format: "Wrote 0x%02X = %d (0x%04X)", code, val, val)
                ))
            } catch {
                fputs(
                    L10n.tr(
                        "写入失败: \(error.localizedDescription)\n",
                        en: "Write failed: \(error.localizedDescription)\n"
                    ),
                    stderr
                )
                exit(1)
            }

        case .scanVendor:
            print(L10n.tr(
                "正在只读扫描显示器 [\(displayIndex)] 的 0xE0–0xFF 厂商私有 VCP 码…",
                en: "Scanning display [\(displayIndex)] read-only vendor VCP codes 0xE0–0xFF..."
            ))
            for code: UInt8 in 0xE0...0xFF {
                if let v = try? channel.readVCP(code) {
                    print(String(format: "  [FOUND] 0x%02X: cur=%d (0x%04X), max=%d (0x%04X)", code, v.current, v.current, v.max, v.max))
                }
            }

        case .help, .list:
            preconditionFailure("Command handled before channel selection")
        }
    }

    private static func printUsage() {
        print(L10n.tr("""
        LumaDial CLI (Apple Silicon DDC/CI)
        用法:
          lumadial-cli list                                列出所有已连接的外接显示器与当前基础参数
          lumadial-cli [--display N] caps                  读取并解析 0xF3 Capabilities 能力串
          lumadial-cli [--display N] get <hex>             读取指定 VCP 码（如 10、60、E6）
          lumadial-cli [--display N] set <hex> <value>     写入指定 VCP 码（支持十进制或 0x 十六进制）
          lumadial-cli [--display N] scan-vendor           只读扫描 0xE0–0xFF 厂商私有 VCP 码
        """, en: """
        LumaDial CLI (Apple Silicon DDC/CI)
        Usage:
          lumadial-cli list                                List all connected external displays and basic VCP values
          lumadial-cli [--display N] caps                  Read and parse 0xF3 Capabilities string
          lumadial-cli [--display N] get <hex>             Read a VCP code (e.g. 10, 60, E6)
          lumadial-cli [--display N] set <hex> <value>     Write a VCP code (decimal or 0x hex)
          lumadial-cli [--display N] scan-vendor           Read-only scan of vendor VCP codes 0xE0–0xFF
        """))
    }

    private static func parseHexByte(_ str: String) -> UInt8? {
        let cleaned = str.lowercased().hasPrefix("0x") ? str.dropFirst(2) : str[...]
        guard cleaned.allSatisfy(\.isHexDigit) else { return nil }
        return UInt8(cleaned, radix: 16)
    }

    private static func parseUInt16(_ str: String) -> UInt16? {
        if str.lowercased().hasPrefix("0x") {
            guard str.dropFirst(2).allSatisfy(\.isHexDigit) else { return nil }
            return UInt16(str.dropFirst(2), radix: 16)
        }
        guard str.allSatisfy(\.isNumber) else { return nil }
        return UInt16(str, radix: 10)
    }
}
