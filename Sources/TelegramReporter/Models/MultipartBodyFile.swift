import Foundation

/// A `multipart/form-data` body written to disk, so a large file is copied in chunks.
struct MultipartBodyFile {
    let boundary: String
    let fields: [(name: String, value: String)]
    let fileField: String
    let fileName: String
    let mimeType: String

    private static let chunkSize = 1 << 20
    private static let lineBreak = "\r\n"

    func write(contentsOf source: URL, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let lineBreak = Self.lineBreak
        var head = ""
        for field in fields {
            head += "--\(boundary)\(lineBreak)"
            head += "Content-Disposition: form-data; name=\"\(field.name)\"\(lineBreak)\(lineBreak)"
            head += "\(field.value)\(lineBreak)"
        }
        head += "--\(boundary)\(lineBreak)"
        head += "Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(Self.headerSafe(fileName))\"\(lineBreak)"
        head += "Content-Type: \(mimeType)\(lineBreak)\(lineBreak)"
        try output.write(contentsOf: Data(head.utf8))

        while let chunk = try input.read(upToCount: Self.chunkSize), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        try output.write(contentsOf: Data("\(lineBreak)--\(boundary)--\(lineBreak)".utf8))
    }

    private static func headerSafe(_ name: String) -> String {
        let cleaned = name.filter { $0 != "\"" && !$0.isNewline }
        return cleaned.isEmpty ? "document" : cleaned
    }
}
