import Foundation

/// `sendDocument` with a delivery check.
enum DocumentTransport {
    static let maximumBytes = 50_000_000
    static let timeout: TimeInterval = 300

    static func send(
        token: String,
        chatID: String,
        fileURL: URL,
        fileName: String,
        caption: String,
        session: URLSession = .shared,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) async throws -> DocumentReceipt {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendDocument") else {
            throw DocumentSendError.invalidURL
        }
        let size = try fileSize(of: fileURL)
        guard size <= maximumBytes else { throw DocumentSendError.fileTooLarge(bytes: size) }

        let boundary = "Boundary-\(UUID().uuidString)"
        let bodyURL = temporaryDirectory.appending(path: "telegram-upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bodyURL) }
        do {
            try MultipartBodyFile(
                boundary: boundary,
                fields: [(name: "chat_id", value: chatID), (name: "caption", value: caption)],
                fileField: "document",
                fileName: fileName,
                mimeType: "application/octet-stream"
            ).write(contentsOf: fileURL, to: bodyURL)
        } catch {
            throw DocumentSendError.unreadableFile
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        ReporterLogger.log("DocumentTransport.send", "Uploading document, fileSize=\(size)")

        let (data, response) = try await upload(request, fromFile: bodyURL, session: session)
        return try receipt(data: data, response: response, token: token)
    }

    static func receipt(data: Data, response: URLResponse, token: String) throws -> DocumentReceipt {
        guard let http = response as? HTTPURLResponse else { throw DocumentSendError.invalidResponse }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        ReporterLogger.log("DocumentTransport.send", "Response received, status=\(http.statusCode)")

        if http.statusCode == 429 {
            throw DocumentSendError.rateLimited(retryAfter: answer?.parameters?.retryAfter)
        }
        guard (200..<300).contains(http.statusCode), answer?.ok == true else {
            var description = answer?.description ?? "No description"
            if !token.isEmpty {
                description = description.replacingOccurrences(of: token, with: "<token>")
            }
            throw DocumentSendError.rejected(statusCode: http.statusCode, description: description)
        }
        guard let messageID = answer?.result?.messageID else { throw DocumentSendError.notConfirmed }
        return DocumentReceipt(messageID: messageID)
    }

    private static func fileSize(of url: URL) throws -> Int {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { throw DocumentSendError.unreadableFile }
        return size
    }

    /// URL loading errors keep the request URL in their user info, so only their code leaves this function.
    private static func upload(
        _ request: URLRequest,
        fromFile file: URL,
        session: URLSession
    ) async throws -> (Data, URLResponse) {
        do {
            return try await session.upload(for: request, fromFile: file)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled, Task.isCancelled { throw CancellationError() }
            throw DocumentSendError.network(error.code)
        } catch {
            throw DocumentSendError.network(.unknown)
        }
    }

    private struct Answer: Decodable {
        struct Message: Decodable {
            let messageID: Int

            enum CodingKeys: String, CodingKey {
                case messageID = "message_id"
            }
        }

        struct Parameters: Decodable {
            let retryAfter: Int?

            enum CodingKeys: String, CodingKey {
                case retryAfter = "retry_after"
            }
        }

        let ok: Bool
        let description: String?
        let result: Message?
        let parameters: Parameters?
    }
}
