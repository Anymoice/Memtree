import Foundation

/// Minimal protocol-buffers wire-format reader — just enough to decode the handful of
/// Anki messages we need (`PackageMetadata`, `MediaEntries`, notetype/template configs)
/// without pulling in SwiftProtobuf and generated code.
public struct ProtobufReader {
    public enum WireType: UInt8, Sendable {
        case varint = 0, fixed64 = 1, lengthDelimited = 2, startGroup = 3, endGroup = 4, fixed32 = 5
    }

    public enum Value: Sendable, Equatable {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes(Data)
        case fixed32(UInt32)

        public var uint64: UInt64? {
            switch self {
            case let .varint(v), let .fixed64(v): v
            case let .fixed32(v): UInt64(v)
            case .bytes: nil
            }
        }

        public var data: Data? {
            if case let .bytes(d) = self { return d }
            return nil
        }

        public var string: String? { data.flatMap { String(data: $0, encoding: .utf8) } }
    }

    public struct Field: Sendable, Equatable {
        public var number: Int
        public var value: Value
    }

    public struct MalformedMessage: Error, Sendable, Equatable {
        public let offset: Int
        public let reason: String
    }

    private let bytes: [UInt8]
    private var offset = 0

    public init(_ data: Data) { bytes = Array(data) }

    public var isAtEnd: Bool { offset >= bytes.count }

    public mutating func nextField() throws(MalformedMessage) -> Field? {
        guard !isAtEnd else { return nil }
        let key = try readVarint()
        let number = Int(key >> 3)
        guard number > 0, let wire = WireType(rawValue: UInt8(key & 7)) else {
            throw MalformedMessage(offset: offset, reason: "invalid key \(key)")
        }
        switch wire {
        case .varint:
            return Field(number: number, value: .varint(try readVarint()))
        case .fixed64:
            return Field(number: number, value: .fixed64(try readLittleEndian(8)))
        case .fixed32:
            return Field(number: number, value: .fixed32(UInt32(try readLittleEndian(4))))
        case .lengthDelimited:
            let length = Int(try readVarint())
            guard length >= 0, offset + length <= bytes.count else {
                throw MalformedMessage(offset: offset, reason: "length \(length) overruns buffer")
            }
            let slice = Data(bytes[offset..<offset + length])
            offset += length
            return Field(number: number, value: .bytes(slice))
        case .startGroup, .endGroup:
            throw MalformedMessage(offset: offset, reason: "groups are not supported")
        }
    }

    /// All fields of the message (repeated fields appear multiple times, in order).
    public static func fields(of data: Data) throws(MalformedMessage) -> [Field] {
        var reader = ProtobufReader(data)
        var result: [Field] = []
        while let field = try reader.nextField() { result.append(field) }
        return result
    }

    private mutating func readVarint() throws(MalformedMessage) -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
            if shift >= 64 { break }
        }
        throw MalformedMessage(offset: offset, reason: "truncated varint")
    }

    private mutating func readLittleEndian(_ count: Int) throws(MalformedMessage) -> UInt64 {
        guard offset + count <= bytes.count else {
            throw MalformedMessage(offset: offset, reason: "truncated fixed\(count * 8)")
        }
        var value: UInt64 = 0
        for i in 0..<count { value |= UInt64(bytes[offset + i]) << (8 * UInt64(i)) }
        offset += count
        return value
    }
}

extension Array where Element == ProtobufReader.Field {
    /// Last occurrence wins, matching protobuf semantics for singular fields.
    public func first(_ number: Int) -> ProtobufReader.Value? {
        last { $0.number == number }?.value
    }

    public func all(_ number: Int) -> [ProtobufReader.Value] {
        filter { $0.number == number }.map(\.value)
    }
}
