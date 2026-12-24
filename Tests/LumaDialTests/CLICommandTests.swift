import Testing
@testable import LumaDialCLI

@Test("CLI rejects ambiguous writes, malformed VCP codes and unknown commands before discovery")
func commandValidation() {
    for args in [["set", "10", "75", "--display", "1"], ["set", "10x0", "75"],
                 ["set", "10", "65536"], ["set", "10", "-1"], ["set", "0x0x04", "1"],
                 ["get", "100"], ["get"], ["scan-vendor", "1"], ["unknown"]] {
        #expect(LumaDialCLI.Command(args) == nil)
    }
    #expect(LumaDialCLI.Command([]) == .list)
    #expect(LumaDialCLI.Command(["get", "0Xae"]) == .get(0xAE))
    #expect(LumaDialCLI.Command(["set", "10", "75"]) == .set(0x10, 75))
    #expect(LumaDialCLI.Command(["set", "60", "0x11"]) == .set(0x60, 17))

    // --display / -d cannot be paired with list, help, or omitted subcommand
    for invalid in [["--display", "1", "list"], ["-d", "0"], ["--display", "0", "help"], ["--display", "-1", "get", "10"]] {
        #expect(LumaDialCLI.parseInvocation(invalid) == nil)
    }
    #expect(LumaDialCLI.parseInvocation(["--display", "1", "get", "10"]) == .init(displayIndex: 1, command: .get(0x10)))
    #expect(LumaDialCLI.parseInvocation(["list"]) == .init(displayIndex: 0, command: .list))
}
