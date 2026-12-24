import Foundation
import os

/// Per-display serialized DDC/CI command executor.
/// Blocking POSIX `usleep` / `IOAVService` I²C operations run on a dedicated per-display serial `DispatchQueue`
/// so the Swift Concurrency cooperative thread pool is never blocked.
public actor DDCDisplayActor {
    private var channel: DDCChannel
    private let ioQueue: DispatchQueue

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
        let currentChannel = channel
        // Cancellation on the Swift task is not visible on the blocking I/O queue.
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await runBlockingIO {
                guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
                try currentChannel.writeVCP(code, value: value, dataAddress: dataAddress)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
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
