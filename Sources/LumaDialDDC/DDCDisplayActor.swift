import Foundation

/// Per-display serialized DDC/CI command executor with write coalescing for smooth slider scrubbing.
/// Blocking POSIX `usleep` / `IOAVService` I²C operations run on a dedicated per-display serial `DispatchQueue`
/// so the Swift Concurrency cooperative thread pool is never blocked.
public actor DDCDisplayActor {
    private var channel: DDCChannel
    private let ioQueue: DispatchQueue
    private var pendingWrites: [UInt8: UInt16] = [:]
    private var pendingOrder: [UInt8] = []
    private var isFlushingWrites = false

    public init(channel: DDCChannel) {
        self.channel = channel
        let label = "com.lumadial.ddc.\(channel.handle.pipelineName ?? UUID().uuidString)"
        self.ioQueue = DispatchQueue(label: label, qos: .userInitiated)
    }

    public func updateTiming(_ timing: DDCTimingProfile) {
        channel.timing = timing
    }

    public func readCapabilities() async throws -> DDCCapabilities {
        let currentChannel = channel
        return try await runBlockingIO { try currentChannel.readCapabilities() }
    }

    public func readVCP(_ code: UInt8) async throws -> VCPValue {
        let currentChannel = channel
        return try await runBlockingIO { try currentChannel.readVCP(code) }
    }

    public func writeVCP(
        _ code: UInt8,
        value: UInt16,
        dataAddress: UInt32 = DDCChannel.ddcWriteDataAddress
    ) async throws {
        // Cancel any queued coalesced write for the same code since an explicit write supersedes it.
        pendingWrites.removeValue(forKey: code)
        pendingOrder.removeAll { $0 == code }

        let currentChannel = channel
        try await runBlockingIO { try currentChannel.writeVCP(code, value: value, dataAddress: dataAddress) }
    }

    /// Coalesced write suitable for continuous sliders: if multiple updates arrive for the same
    /// VCP code while I²C is busy, intermediate values are collapsed and only the newest value is sent.
    public func scheduleCoalescedWrite(_ code: UInt8, value: UInt16) {
        if pendingWrites[code] == nil {
            pendingOrder.append(code)
        }
        pendingWrites[code] = value

        guard !isFlushingWrites else { return }
        isFlushingWrites = true
        Task {
            await self.drainPendingWrites()
        }
    }

    private func drainPendingWrites() async {
        while !pendingOrder.isEmpty {
            let code = pendingOrder.removeFirst()
            guard let value = pendingWrites.removeValue(forKey: code) else { continue }
            let currentChannel = channel
            _ = try? await runBlockingIO { try currentChannel.writeVCP(code, value: value) }
            await Task.yield()
        }
        isFlushingWrites = false
    }

    private func runBlockingIO<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    continuation.resume(returning: try operation())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
