# Open-Source Acknowledgments and References

LumaDial is an independent native macOS application for Apple Silicon Macs. Its multi-brand DDC/CI compatibility layer references documented open-source patterns and public VESA display specifications listed below.

## MIT-Licensed Open-Source References

### MonitorControl
- Repository: https://github.com/MonitorControl/MonitorControl
- License: MIT License
- Referenced components & concepts:
  - `Arm64DDC.swift` IORegistry traversal (`DCPAVServiceProxy` and `DisplayAttributes.ProductAttributes`)
  - Weighted multi-attribute matching heuristic (`CGDirectDisplayID` <-> `IOAVService`) for multi-monitor setups
  - Virtual / AirPlay / Sidecar display guardrails and automatic software dimming fallback for non-DDC hubs/adapters
  - Apple Silicon double-write I2C framing (`writeCycles = 2`) and progressive retry backoff
- Referenced in:
  - `Sources/LumaDialDDC/IOAVServiceBridge.swift`
  - `Sources/LumaDialDDC/DDCChannel.swift`
  - `Sources/LumaDialDisplay/DisplayManager.swift`
  - `Sources/LumaDialDisplay/ExternalDisplayController.swift`
  - `Sources/LumaDialDisplay/VCPCatalog.swift`
  - `Sources/LumaDialDisplay/MediaKeyInterceptor.swift`
  - `Sources/LumaDialDisplay/AudioRoutingMonitor.swift`

### m1ddc
- Repository: https://github.com/waydabber/m1ddc
- License: MIT License
- Referenced components & concepts:
  - Apple Silicon `IOAVServiceCreateWithService` / `IOAVServiceReadI2C` / `IOAVServiceWriteI2C` conventions
  - Manufacturer-specific USB-C input source (`0x60`) mappings across Dell, LG, BenQ, Samsung, ASUS, AOC, and Philips
  - LG alternate input source switching via VCP `0xF4` over I2C data address `0x50` (`input-alt`)
  - Dell KVM VCP (`0xE7`) reference
- Referenced in:
  - `Sources/LumaDialDDC/IOAVServiceBridge.swift`
  - `Sources/LumaDialDDC/DDCChannel.swift`
  - `Sources/LumaDialDisplay/DisplayManager.swift`
  - `Sources/LumaDialDisplay/ExternalDisplayController.swift`
  - `Sources/LumaDialDisplay/VCPCatalog.swift`
  - `Sources/LumaDialDisplay/MediaKeyInterceptor.swift`
  - `Sources/LumaDialDisplay/AudioRoutingMonitor.swift`

## Public Industry Specifications

### VESA MCCS v2.2A and E-EDID 1.4
- Standard VCP feature codes (`0x04`–`0xDF`), DDC/CI packet framing & XOR checksum rules, and 5-bit compressed ASCII 3-letter PnP Vendor ID decoding.
