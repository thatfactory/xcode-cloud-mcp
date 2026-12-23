import CZlib
import Foundation

/// Extracts UTF-8 text in memory. ZIP member names are labels, never filesystem paths.
struct LogArchive {
    let data: Data
    var limit = 32 * 1024 * 1024

    /// Selects decoding by extension and skips non-text payloads.
    func extract(_ filename: String) throws -> String? {
        guard !data.isEmpty else { return nil }
        switch URL(filePath: filename).pathExtension.lowercased() {
        case "gz": return Self.text(try Self.expand(data, window: 31, limit: limit))
        case "zip": return try zip()
        default:
            guard data.count <= limit, Self.isText(data, filename) else { return nil }
            return Self.text(data)
        }
    }

    // MARK: - Private
    private static let invalid = Failure("Invalid or oversized log archive.")

    /// Accepts recognized log formats or predominantly printable samples.
    private static func isText(_ bytes: Data, _ name: String) -> Bool {
        let suffixes = ["log", "txt", "json", "xml", "xcresultsummary", "html", "md", "yml", "yaml"]
        if suffixes.contains(URL(filePath: name).pathExtension.lowercased()) { return true }
        let sample = bytes.prefix(2048)
        return sample.count { ![9, 10, 13].contains($0) && !(32...126).contains($0) } * 100 < sample.count * 15
    }

    /// Normalizes embedded NULs and surrounding whitespace in decoded logs.
    private static func text(_ bytes: Data) -> String? {
        let value = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\0", with: "").trimmingCharacters(
            in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Checks directory bounds, member sizes and checksums before returning text sections.
    private func zip() throws -> String? {
        let tail = data.suffix(65557)
        guard let end = tail.range(of: Data([80, 75, 5, 6]), options: .backwards)?.lowerBound,
            end + 22 <= data.endIndex, try number(end + 4, 4) == 0,
            try number(end + 20, 2) + end + 22 == data.endIndex
        else { throw Self.invalid }
        let count = try number(end + 10, 2)
        let central = try number(end + 16, 4)
        guard count <= 4096, try number(end + 8, 2) == count, try number(end + 12, 4) + central == end else {
            throw Self.invalid
        }
        var position = central
        var sections: [String] = []
        var remaining = limit
        for _ in 0..<count {
            try Task.checkCancellation()
            guard try number(position, 4) == 0x0201_4b50, try number(position + 8, 2) & 1 == 0 else {
                throw Self.invalid
            }
            let method = try number(position + 10, 2)
            let checksum = try number(position + 16, 4)
            let compressed = try number(position + 20, 4)
            let size = try number(position + 24, 4)
            let length = try number(position + 28, 2)
            let local = try number(position + 42, 4)
            let nameStart = position + 46
            position = try nameStart + length + number(position + 30, 2) + number(position + 32, 2)
            guard position <= end, size <= remaining, length <= 4096, try number(local, 4) == 0x0403_4b50,
                try number(local + 8, 2) == method
            else { throw Self.invalid }
            let name = String(decoding: data[nameStart..<(nameStart + length)], as: UTF8.self)
            let start = try local + 30 + number(local + 26, 2) + number(local + 28, 2)
            guard start + compressed <= central, method == 0 || method == 8 else { throw Self.invalid }
            let input = data.subdata(in: start..<(start + compressed))
            let bytes = try method == 0 ? input : Self.expand(input, window: -15, limit: size)
            let actual = bytes.withUnsafeBytes {
                crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
            }
            guard bytes.count == size, actual == checksum else { throw Self.invalid }
            remaining -= size
            if Self.isText(bytes, name), let decoded = Self.text(bytes) {
                sections.append("===== \(name) =====\n\(decoded)")
            }
        }
        guard position == end else { throw Self.invalid }
        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }

    /// Reads a checked little-endian archive field without requiring aligned storage.
    private func number(_ offset: Int, _ width: Int) throws -> Int {
        guard offset >= data.startIndex, offset + width <= data.endIndex else { throw Self.invalid }
        return data[offset..<(offset + width)].reversed().reduce(0) { ($0 << 8) | Int($1) }
    }

    /// Streams raw DEFLATE or gzip into fixed-size chunks with a cumulative output ceiling.
    private static func expand(_ bytes: Data, window: Int32, limit: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, window, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw invalid
        }
        defer { inflateEnd(&stream) }
        return try bytes.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                try Task.checkCancellation()
                let status = chunk.withUnsafeMutableBufferPointer { buffer in
                    stream.next_out = buffer.baseAddress
                    stream.avail_out = uInt(buffer.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let length = chunk.count - Int(stream.avail_out)
                guard length + output.count <= limit else { throw invalid }
                output.append(contentsOf: chunk.prefix(length))
                if status == Z_STREAM_END { return output }
                guard status == Z_OK, length > 0 else { throw invalid }
            }
        }
    }
}
