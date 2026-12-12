import Foundation
import os

/// Fixed-capacity, zero-allocation thread-safe circular buffer for real-time audio transfer
/// between the CoreAudio render/input callback and the dedicated DSP processing queue.
public final class LockFreeRingBuffer: @unchecked Sendable {
    private struct Indices {
        var readIndex: Int = 0
        var writeIndex: Int = 0
    }

    private let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let lock = OSAllocatedUnfairLock(initialState: Indices())

    /// Creates a ring buffer whose capacity is rounded up to the next power of two.
    public init(minimumCapacity: Int = 65_536) {
        var pow2 = 1
        while pow2 < max(minimumCapacity, 1024) {
            pow2 <<= 1
        }
        self.capacity = pow2
        self.mask = pow2 - 1
        self.storage = UnsafeMutablePointer<Float>.allocate(capacity: pow2)
        self.storage.initialize(repeating: 0.0, count: pow2)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    /// Writes up to `count` float samples from `source` with zero heap allocations.
    /// If the buffer is full, oldest unread samples are dropped to keep latency minimal.
    @discardableResult
    public func write(from source: UnsafePointer<Float>, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let samplesToWrite = min(count, capacity)
        let sourceOffset = count - samplesToWrite

        return lock.withLock { state in
            let availableSpace = capacity - (state.writeIndex - state.readIndex)
            if samplesToWrite > availableSpace {
                // Advance readIndex to drop oldest samples and prevent stale latency buildup.
                state.readIndex += (samplesToWrite - availableSpace)
            }

            let startPos = state.writeIndex & mask
            let firstChunk = min(samplesToWrite, capacity - startPos)
            storage.advanced(by: startPos).update(
                from: source.advanced(by: sourceOffset),
                count: firstChunk
            )

            let remaining = samplesToWrite - firstChunk
            if remaining > 0 {
                storage.update(
                    from: source.advanced(by: sourceOffset + firstChunk),
                    count: remaining
                )
            }

            state.writeIndex += samplesToWrite
            return samplesToWrite
        }
    }

    /// Reads up to `maxCount` float samples into `destination` with zero heap allocations.
    public func read(into destination: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
        guard maxCount > 0 else { return 0 }

        return lock.withLock { state in
            let available = state.writeIndex - state.readIndex
            guard available > 0 else { return 0 }

            let toRead = min(available, maxCount)
            let startPos = state.readIndex & mask
            let firstChunk = min(toRead, capacity - startPos)

            destination.update(from: storage.advanced(by: startPos), count: firstChunk)

            let remaining = toRead - firstChunk
            if remaining > 0 {
                destination.advanced(by: firstChunk).update(from: storage, count: remaining)
            }

            state.readIndex += toRead
            return toRead
        }
    }

    /// Clears any buffered samples.
    public func reset() {
        lock.withLock { state in
            state.readIndex = 0
            state.writeIndex = 0
        }
    }
}
