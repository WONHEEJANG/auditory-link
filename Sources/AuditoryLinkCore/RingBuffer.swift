import Foundation

/// Fixed-capacity stereo float ring buffer for the current playback pass.
/// Holds at most `capacity` frames (default 30 s at 48 kHz = 1,440,000 frames).
public final class RingBuffer {
    public let capacity: Int
    private var left: [Float]
    private var right: [Float]
    private var writeIndex: Int = 0
    public private(set) var framesInBuffer: Int = 0
    /// Absolute frame counter within the current pass (monotonic; never decreases unless truncated/reset).
    public private(set) var totalFramesAppended: Int = 0

    public init(capacity: Int = ALMaxBufferFrames) {
        self.capacity = max(1, capacity)
        self.left = [Float](repeating: 0, count: self.capacity)
        self.right = [Float](repeating: 0, count: self.capacity)
    }

    /// Absolute index of the oldest frame still available in the buffer.
    public var oldestAbsoluteFrame: Int { totalFramesAppended - framesInBuffer }

    public func reset() {
        writeIndex = 0
        framesInBuffer = 0
        totalFramesAppended = 0
    }

    /// Appends a block of stereo frames. If the block is larger than the capacity, only the newest
    /// `capacity` frames are kept.
    public func append(left inputLeft: [Float], right inputRight: [Float]) {
        let n = min(inputLeft.count, inputRight.count)
        guard n > 0 else { return }

        if n >= capacity {
            let start = n - capacity
            left.replaceSubrange(0..<capacity, with: inputLeft[start..<n])
            right.replaceSubrange(0..<capacity, with: inputRight[start..<n])
            writeIndex = 0
            framesInBuffer = capacity
            totalFramesAppended += n
            return
        }

        let first = min(n, capacity - writeIndex)
        left.replaceSubrange(writeIndex..<(writeIndex + first), with: inputLeft[0..<first])
        right.replaceSubrange(writeIndex..<(writeIndex + first), with: inputRight[0..<first])
        let remaining = n - first
        if remaining > 0 {
            left.replaceSubrange(0..<remaining, with: inputLeft[first..<n])
            right.replaceSubrange(0..<remaining, with: inputRight[first..<n])
        }
        writeIndex = (writeIndex + n) % capacity
        framesInBuffer = min(framesInBuffer + n, capacity)
        totalFramesAppended += n
    }

    /// Removes the newest `frames` frames (used to drop trailing silence when playback stops).
    public func truncateTail(_ frames: Int) {
        guard frames > 0, framesInBuffer > 0 else { return }
        let n = min(frames, framesInBuffer)
        writeIndex = (writeIndex - n + capacity) % capacity
        framesInBuffer -= n
        totalFramesAppended -= n
    }

    /// Reads `count` frames starting at absolute index `startAbsolute` within the current pass.
    /// Returns nil when the requested span is not fully present in the buffer.
    public func read(startAbsolute: Int, count: Int) -> (left: [Float], right: [Float])? {
        guard count >= 0 else { return nil }
        let oldest = oldestAbsoluteFrame
        guard startAbsolute >= oldest, startAbsolute + count <= totalFramesAppended else { return nil }
        if count == 0 { return ([], []) }

        let offset = startAbsolute - oldest
        var startIdx = (writeIndex - framesInBuffer + offset) % capacity
        if startIdx < 0 { startIdx += capacity }
        let first = min(count, capacity - startIdx)

        var l = [Float](repeating: 0, count: count)
        var r = [Float](repeating: 0, count: count)
        l.replaceSubrange(0..<first, with: left[startIdx..<(startIdx + first)])
        r.replaceSubrange(0..<first, with: right[startIdx..<(startIdx + first)])
        let remaining = count - first
        if remaining > 0 {
            l.replaceSubrange(first..<count, with: left[0..<remaining])
            r.replaceSubrange(first..<count, with: right[0..<remaining])
        }
        return (l, r)
    }

    /// Reads the newest `count` frames.
    public func readLast(_ count: Int) -> (left: [Float], right: [Float])? {
        guard count <= framesInBuffer else { return nil }
        return read(startAbsolute: totalFramesAppended - count, count: count)
    }
}
