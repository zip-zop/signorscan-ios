import Compression
import Foundation
import zlib

/// Just enough ZIP support to adjust one part of a Word document before it is converted.
/// ZIP64 and encrypted archives are rejected.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let crc: UInt32
        let size: Int
        let payload: Data
    }

    private(set) var entries: [Entry] = []

    init(files: [(name: String, data: Data)]) {
        entries = files.map { Self.stored($0.name, $0.data) }
    }

    init?(data: Data) {
        let bytes = [UInt8](data)
        func word(_ offset: Int) -> Int? {
            guard offset >= 0, offset + 2 <= bytes.count else { return nil }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        func long(_ offset: Int) -> Int? {
            guard let low = word(offset), let high = word(offset + 2) else { return nil }
            return low | high << 16
        }

        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1)
                .first(where: { long($0) == 0x0605_4b50 }),
              let count = word(end + 10), var header = long(end + 16) else { return nil }

        for _ in 0..<count {
            guard long(header) == 0x0201_4b50,
                  let flags = word(header + 8), flags & 1 == 0,
                  let method = word(header + 10), let crc = long(header + 16),
                  let compressed = long(header + 20), let size = long(header + 24),
                  let nameLength = word(header + 28), let extraLength = word(header + 30),
                  let commentLength = word(header + 32), let local = long(header + 42),
                  compressed != 0xFFFF_FFFF, size != 0xFFFF_FFFF, local != 0xFFFF_FFFF,
                  header + 46 + nameLength <= bytes.count,
                  long(local) == 0x0403_4b50,
                  let localName = word(local + 26), let localExtra = word(local + 28) else { return nil }
            let start = local + 30 + localName + localExtra
            guard start + compressed <= bytes.count else { return nil }
            entries.append(Entry(name: String(decoding: bytes[header + 46..<header + 46 + nameLength], as: UTF8.self),
                                 method: UInt16(method), crc: UInt32(crc), size: size,
                                 payload: Data(bytes[start..<start + compressed])))
            header += 46 + nameLength + extraLength + commentLength
        }
    }

    func contents(of name: String, limit: Int) -> Data? {
        guard let entry = entries.first(where: { $0.name == name }),
              entry.size > 0, entry.size <= limit else { return nil }
        if entry.method == 0 { return entry.payload }
        guard entry.method == 8 else { return nil }
        // The fixed-size output buffer stops a misleading header from expanding without bound.
        var output = Data(count: entry.size)
        let written = output.withUnsafeMutableBytes { destination in
            entry.payload.withUnsafeBytes { source in
                guard let out = destination.bindMemory(to: UInt8.self).baseAddress,
                      let input = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(out, entry.size, input, entry.payload.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == entry.size ? output : nil
    }

    mutating func replace(_ name: String, with data: Data) {
        guard let index = entries.firstIndex(where: { $0.name == name }) else { return }
        entries[index] = Self.stored(name, data)
    }

    func serialized() -> Data {
        var output = Data()
        var directory = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            var shared = Data()
            shared.append(word: 20)
            shared.append(word: 0x0800)
            shared.append(word: Int(entry.method))
            shared.append(word: 0)
            shared.append(word: 0x21)
            shared.append(long: Int(entry.crc))
            shared.append(long: entry.payload.count)
            shared.append(long: entry.size)
            shared.append(word: name.count)
            shared.append(word: 0)

            directory.append(long: 0x0201_4b50)
            directory.append(word: 20)
            directory.append(shared)
            directory.append(word: 0)
            directory.append(word: 0)
            directory.append(word: 0)
            directory.append(long: 0)
            directory.append(long: output.count)
            directory.append(name)

            output.append(long: 0x0403_4b50)
            output.append(shared)
            output.append(name)
            output.append(entry.payload)
        }
        let offset = output.count
        output.append(directory)
        output.append(long: 0x0605_4b50)
        output.append(long: 0)
        output.append(word: entries.count)
        output.append(word: entries.count)
        output.append(long: directory.count)
        output.append(long: offset)
        output.append(word: 0)
        return output
    }

    private static func stored(_ name: String, _ data: Data) -> Entry {
        let crc = data.withUnsafeBytes {
            UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)))
        }
        return Entry(name: name, method: 0, crc: crc, size: data.count, payload: data)
    }
}

private extension Data {
    mutating func append(word value: Int) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)])
    }

    mutating func append(long value: Int) {
        append(word: value & 0xFFFF)
        append(word: value >> 16 & 0xFFFF)
    }
}
