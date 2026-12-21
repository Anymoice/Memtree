import Foundation
import libzstd

/// Thin streaming wrapper over the official zstd C library.
///
/// Anki ≥ 2.1.50 compresses `collection.anki21b`, the `media` manifest and every media
/// file with zstd, usually via the streaming API (frame content size absent), so
/// decompression must not rely on `ZSTD_getFrameContentSize`.
public enum Zstd {
    public struct Failure: Error, CustomStringConvertible, Sendable, Equatable {
        public let message: String
        public var description: String { "zstd: \(message)" }
    }

    /// The 4-byte zstd frame magic number (little endian `0xFD2FB528`).
    public static let magic: [UInt8] = [0x28, 0xB5, 0x2F, 0xFD]

    public static func isCompressed(_ data: Data) -> Bool {
        data.count >= 4 && Array(data.prefix(4)) == magic
    }

    /// Decompresses one or more concatenated zstd frames.
    /// - Parameter maxOutputSize: guard against decompression bombs (default 4 GiB).
    public static func decompress(_ input: Data, maxOutputSize: Int = 4 << 30) throws -> Data {
        guard let stream = ZSTD_createDStream() else { throw Failure(message: "cannot allocate decoder") }
        defer { ZSTD_freeDStream(stream) }
        try check(ZSTD_initDStream(stream))

        let chunkSize = ZSTD_DStreamOutSize()
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        var output = Data()
        var lastHint = 0

        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws in
            var inBuffer = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
            while true {
                let produced: Int = try chunk.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) throws -> Int in
                    var outBuffer = ZSTD_outBuffer(dst: dst.baseAddress, size: dst.count, pos: 0)
                    lastHint = try check(ZSTD_decompressStream(stream, &outBuffer, &inBuffer))
                    return outBuffer.pos
                }
                output.append(contentsOf: chunk[0..<produced])
                if output.count > maxOutputSize { throw Failure(message: "output exceeds \(maxOutputSize) bytes") }
                // A full output chunk means the decoder may still hold buffered data: keep draining.
                if inBuffer.pos == inBuffer.size && produced < chunkSize { break }
            }
        }
        if lastHint != 0 { throw Failure(message: "truncated input") }
        return output
    }

    /// Compresses `input` into a single frame (used by tests and future modern-format export).
    public static func compress(_ input: Data, level: Int32 = 3) throws -> Data {
        let bound = ZSTD_compressBound(input.count)
        var output = Data(count: bound)
        let written: Int = try output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) throws -> Int in
            try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) throws -> Int in
                try check(ZSTD_compress(dst.baseAddress, dst.count, src.baseAddress, src.count, level))
            }
        }
        output.count = written
        return output
    }

    @discardableResult
    private static func check(_ code: Int) throws -> Int {
        if ZSTD_isError(code) != 0 {
            throw Failure(message: String(cString: ZSTD_getErrorName(code)))
        }
        return code
    }
}
