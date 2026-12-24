//
//  IOAVServiceBridge.swift
//  LumaDialDDC
//
//  Apple Silicon IOAVService runtime loader and IORegistry multi-attribute extractor.
//
//  Open-source references (MIT License):
//  - MonitorControl (https://github.com/MonitorControl/MonitorControl) — `Arm64DDC.swift`:
//    IORegistry traversal of `DCPAVServiceProxy` and `DisplayAttributes.ProductAttributes`
//    for multi-monitor weighted matching on Apple Silicon.
//  - m1ddc (https://github.com/waydabber/m1ddc):
//    Private `IOAVServiceCreateWithService` / `IOAVServiceReadI2C` / `IOAVServiceWriteI2C`
//    transport conventions on Apple Silicon Macs.
//

import Foundation
import CoreGraphics
import IOKit
import Darwin

// MARK: - Dynamic Runtime Loader for Apple Silicon Private IOAVService & CoreDisplay APIs

private final class PrivateDisplaySymbols: @unchecked Sendable {
    static let shared = PrivateDisplaySymbols()

    typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias ReadI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias WriteI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias DisplayCreateInfoDictFn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    let createWithService: CreateWithServiceFn?
    let readI2C: ReadI2CFn?
    let writeI2C: WriteI2CFn?
    let displayCreateInfoDictionary: DisplayCreateInfoDictFn?

    private init() {
        let ioKitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        self.createWithService = Self.loadSymbol(ioKitHandle, "IOAVServiceCreateWithService")
        self.readI2C = Self.loadSymbol(ioKitHandle, "IOAVServiceReadI2C")
        self.writeI2C = Self.loadSymbol(ioKitHandle, "IOAVServiceWriteI2C")

        let coreDisplayHandle = dlopen(
            "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay",
            RTLD_LAZY
        ) ?? dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
        self.displayCreateInfoDictionary = Self.loadSymbol(
            coreDisplayHandle,
            "CoreDisplay_DisplayCreateInfoDictionary"
        )
    }

    private static func loadSymbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }
}

func _IOAVServiceCreateWithService(
    _ allocator: CFAllocator?,
    _ service: io_service_t
) -> Unmanaged<CFTypeRef>? {
    PrivateDisplaySymbols.shared.createWithService?(allocator, service)
}

func _IOAVServiceReadI2C(
    _ service: CFTypeRef,
    _ chipAddress: UInt32,
    _ offset: UInt32,
    _ outputBuffer: UnsafeMutableRawPointer,
    _ outputBufferSize: UInt32
) -> IOReturn {
    PrivateDisplaySymbols.shared.readI2C?(service, chipAddress, offset, outputBuffer, outputBufferSize) ?? KERN_FAILURE
}

func _IOAVServiceWriteI2C(
    _ service: CFTypeRef,
    _ chipAddress: UInt32,
    _ dataAddress: UInt32,
    _ inputBuffer: UnsafeMutableRawPointer,
    _ inputBufferSize: UInt32
) -> IOReturn {
    PrivateDisplaySymbols.shared.writeI2C?(service, chipAddress, dataAddress, inputBuffer, inputBufferSize) ?? KERN_FAILURE
}

func _CoreDisplay_DisplayCreateInfoDictionary(
    _ display: CGDirectDisplayID
) -> Unmanaged<CFDictionary>? {
    PrivateDisplaySymbols.shared.displayCreateInfoDictionary?(display)
}

/// Hardware identity attributes extracted from Apple Silicon `DisplayAttributes` in IORegistry.
public struct IOAVServiceDisplayAttributes: Sendable, Equatable {
    public let productName: String?
    public let manufacturerID: String?
    public let productID: UInt32?
    public let serialNumber: UInt32?
    public let alphanumericSerial: String?
    public let edidUUID: String?
    public let transportDownstream: String?

    public init(
        productName: String? = nil,
        manufacturerID: String? = nil,
        productID: UInt32? = nil,
        serialNumber: UInt32? = nil,
        alphanumericSerial: String? = nil,
        edidUUID: String? = nil,
        transportDownstream: String? = nil
    ) {
        self.productName = productName
        self.manufacturerID = manufacturerID
        self.productID = productID
        self.serialNumber = serialNumber
        self.alphanumericSerial = alphanumericSerial
        self.edidUUID = edidUUID
        self.transportDownstream = transportDownstream
    }
}

/// Thread-safe wrapper around a retained Apple Silicon IOAVService object and its IORegistry metadata.
public final class IOAVServiceHandle: @unchecked Sendable {
    public let serviceRef: CFTypeRef
    public let registryPath: String
    public let location: String
    /// Extracted display pipeline name such as "dispext0" or "dispext1" for reliable matching on Apple Silicon.
    public let pipelineName: String?
    /// Rich hardware metadata extracted from IORegistry ancestor nodes (`DisplayAttributes`).
    public let attributes: IOAVServiceDisplayAttributes

    public var productName: String? { attributes.productName }

    public init(
        serviceRef: CFTypeRef,
        registryPath: String,
        location: String,
        pipelineName: String?,
        attributes: IOAVServiceDisplayAttributes
    ) {
        self.serviceRef = serviceRef
        self.registryPath = registryPath
        self.location = location
        self.pipelineName = pipelineName
        self.attributes = attributes
    }

    /// Enumerates all external `DCPAVServiceProxy` services currently active on Apple Silicon.
    public static func discoverExternalServices() -> [IOAVServiceHandle] {
        var handles: [IOAVServiceHandle] = []
        let matching = IOServiceMatching("DCPAVServiceProxy")
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return handles
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }

            let loc = IORegistryEntryCreateCFProperty(
                service,
                "Location" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? String ?? ""

            guard loc == "External" else { continue }

            guard let avRef = _IOAVServiceCreateWithService(kCFAllocatorDefault, service)?.takeRetainedValue() else {
                continue
            }

            var pathBuffer = [CChar](repeating: 0, count: 1024)
            IORegistryEntryGetPath(service, kIOServicePlane, &pathBuffer)
            let nullIndex = pathBuffer.firstIndex(of: 0) ?? pathBuffer.count
            let path = String(decoding: pathBuffer[..<nullIndex].map { UInt8(bitPattern: $0) }, as: UTF8.self)

            let pipeline = extractPipelineName(from: path)
            let attrs = extractDisplayAttributesFromAncestors(of: service)

            handles.append(IOAVServiceHandle(
                serviceRef: avRef,
                registryPath: path,
                location: loc,
                pipelineName: pipeline,
                attributes: attrs
            ))
        }
        return handles
    }

    public static func coreDisplayInfo(for displayID: CGDirectDisplayID) -> [String: Any]? {
        _CoreDisplay_DisplayCreateInfoDictionary(displayID)?.takeRetainedValue() as? [String: Any]
    }

    /// Extracts e.g. `dispext0` from paths like `.../dispext0:dcpav-service-epic:0/DCPAVServiceProxy`
    /// or `.../dispext0@84000000/IOMobileFramebufferShim`.
    public static func extractPipelineName(from path: String) -> String? {
        let pattern = #"dispext\d+"#
        guard let range = path.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(path[range])
    }

    /// Decodes a 16-bit EDID PnP Vendor ID (e.g. `0x10AC` -> `"DEL"`, `0x1E6D` -> `"GSM"`, `0x05E3` -> `"AOC"`).
    /// Standard VESA E-EDID 1.4 5-bit compressed ASCII encoding (`'A' = 1 ... 'Z' = 26`).
    public static func decodePnPVendorCode(_ vendorID: UInt32) -> String? {
        let v = UInt16(vendorID & 0xFFFF)
        let c1 = Int((v >> 10) & 0x1F)
        let c2 = Int((v >> 5) & 0x1F)
        let c3 = Int(v & 0x1F)
        guard (1...26).contains(c1), (1...26).contains(c2), (1...26).contains(c3) else {
            return nil
        }
        let base = UnicodeScalar("A").value - 1
        guard let u1 = UnicodeScalar(base + UInt32(c1)),
              let u2 = UnicodeScalar(base + UInt32(c2)),
              let u3 = UnicodeScalar(base + UInt32(c3)) else {
            return nil
        }
        return String([Character(u1), Character(u2), Character(u3)])
    }

    /// Weighted match score between a `CGDirectDisplayID`'s properties and an `IOAVServiceHandle`.
    /// Inspired by MonitorControl's `Arm64DDC` multi-attribute matching heuristic (MIT License).
    public static func computeMatchScore(
        pipeline: String?,
        vendorCode: String?,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        edidUUID: String?,
        service: IOAVServiceHandle
    ) -> Int {
        computeMatchScore(
            pipeline: pipeline,
            vendorCode: vendorCode,
            productID: productID,
            serialNumber: serialNumber,
            edidName: edidName,
            edidUUID: edidUUID,
            servicePipeline: service.pipelineName,
            serviceAttributes: service.attributes
        )
    }

    /// Pure deterministic scoring function testable without live IOKit service handles.
    public static func computeMatchScore(
        pipeline: String?,
        vendorCode: String?,
        productID: UInt32,
        serialNumber: UInt32,
        edidName: String,
        edidUUID: String?,
        servicePipeline: String?,
        serviceAttributes: IOAVServiceDisplayAttributes
    ) -> Int {
        var score = 0

        if let pipeline, !pipeline.isEmpty, let sPipe = servicePipeline,
           pipeline.caseInsensitiveCompare(sPipe) == .orderedSame {
            score += 8
        }
        if let edidUUID, !edidUUID.isEmpty,
           let sUUID = serviceAttributes.edidUUID,
           edidUUID.caseInsensitiveCompare(sUUID) == .orderedSame {
            score += 10
        }
        if serialNumber != 0, let sSerial = serviceAttributes.serialNumber, sSerial == serialNumber {
            score += 6
        }
        if productID != 0, let sProd = serviceAttributes.productID, sProd == productID {
            score += 4
        }
        if let vendorCode, !vendorCode.isEmpty, let sVendor = serviceAttributes.manufacturerID,
           vendorCode.caseInsensitiveCompare(sVendor) == .orderedSame {
            score += 3
        }
        if let sName = serviceAttributes.productName, !sName.isEmpty, !edidName.isEmpty {
            if sName.caseInsensitiveCompare(edidName) == .orderedSame {
                score += 4
            } else if sName.localizedCaseInsensitiveContains(edidName) || edidName.localizedCaseInsensitiveContains(sName) {
                score += 2
            }
        }
        return score
    }

    private static func extractDisplayAttributesFromAncestors(of service: io_service_t) -> IOAVServiceDisplayAttributes {
        var productName: String?
        var manufacturerID: String?
        var productID: UInt32?
        var serialNumber: UInt32?
        var alphaSerial: String?
        var edidUUID: String?
        var transportDownstream: String?

        var current = service
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        for _ in 0..<7 {
            if edidUUID == nil,
               let uuid = IORegistryEntryCreateCFProperty(
                   current,
                   "EDID UUID" as CFString,
                   kCFAllocatorDefault,
                   0
               )?.takeRetainedValue() as? String {
                edidUUID = uuid
            }

            if transportDownstream == nil,
               let transport = IORegistryEntryCreateCFProperty(
                   current,
                   "Transport" as CFString,
                   kCFAllocatorDefault,
                   0
               )?.takeRetainedValue() as? [String: Any],
               let downstream = transport["Downstream"] as? String {
                transportDownstream = downstream
            }

            if let attrs = IORegistryEntryCreateCFProperty(
                current,
                "DisplayAttributes" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
               let productAttrs = attrs["ProductAttributes"] as? [String: Any] {
                if productName == nil { productName = productAttrs["ProductName"] as? String }
                if manufacturerID == nil { manufacturerID = productAttrs["ManufacturerID"] as? String }
                if productID == nil, let num = productAttrs["ProductID"] as? NSNumber {
                    productID = num.uint32Value
                }
                if serialNumber == nil, let num = productAttrs["SerialNumber"] as? NSNumber {
                    serialNumber = num.uint32Value
                }
                if alphaSerial == nil { alphaSerial = productAttrs["AlphanumericSerialNumber"] as? String }
            }

            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else {
                break
            }
            IOObjectRelease(current)
            current = parent
        }

        return IOAVServiceDisplayAttributes(
            productName: productName,
            manufacturerID: manufacturerID,
            productID: productID,
            serialNumber: serialNumber,
            alphanumericSerial: alphaSerial,
            edidUUID: edidUUID,
            transportDownstream: transportDownstream
        )
    }
}
