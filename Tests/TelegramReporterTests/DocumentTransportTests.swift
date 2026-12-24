import Foundation
import Testing
@testable import TelegramReporter

/// Its own stub: the handler of `URLProtocolStub` belongs to the XCTest suites, which may run at the same time.
final class DocumentURLProtocolStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (URLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct DocumentTransportTests {
    private let token = "123:secret-token"

    private struct Sandbox {
        let root: URL
        let uploads: URL
        let file: URL

        init(contents: Data = Data("PK-archive".utf8)) throws {
            root = FileManager.default.temporaryDirectory.appending(path: "document-tests-\(UUID().uuidString)")
            uploads = root.appending(path: "uploads")
            file = root.appending(path: "pack.zip")
            try FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
            try contents.write(to: file)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func leftovers() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: uploads.path) }
    }

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DocumentURLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    private func answer(_ status: Int, _ body: String) {
        DocumentURLProtocolStub.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
    }

    private func send(_ sandbox: Sandbox, file: URL? = nil) async throws -> DocumentReceipt {
        try await DocumentTransport.send(
            token: token,
            chatID: "42",
            fileURL: file ?? sandbox.file,
            fileName: "pack.zip",
            caption: "week",
            session: session(),
            temporaryDirectory: sandbox.uploads
        )
    }

    @Test func confirmedDeliveryReturnsTheMessageAndRemovesTheBodyFile() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        var captured: URLRequest?
        DocumentURLProtocolStub.requestHandler = { request in
            captured = request
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"ok":true,"result":{"message_id":7}}"#.utf8))
        }

        let receipt = try await send(sandbox)

        #expect(receipt == DocumentReceipt(messageID: 7))
        #expect(captured?.url?.absoluteString == "https://api.telegram.org/bot\(token)/sendDocument")
        #expect(captured?.httpMethod == "POST")
        #expect(captured?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        #expect(try sandbox.leftovers().isEmpty)
    }

    @Test(arguments: [
        (200, #"{"ok":false,"description":"chat not found"}"#),
        (400, #"{"ok":false,"description":"Bad Request"}"#),
        (401, #"{"ok":false,"description":"Unauthorized"}"#),
        (413, "Request Entity Too Large"),
        (500, ""),
    ])
    func refusalThrows(status: Int, body: String) async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        answer(status, body)

        await #expect {
            try await send(sandbox)
        } throws: { error in
            guard case let DocumentSendError.rejected(statusCode, _) = error else { return false }
            return statusCode == status
        }
        #expect(try sandbox.leftovers().isEmpty)
    }

    @Test func rateLimitCarriesRetryAfter() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        answer(429, #"{"ok":false,"parameters":{"retry_after":31}}"#)

        await #expect(throws: DocumentSendError.rateLimited(retryAfter: 31)) { try await send(sandbox) }
    }

    @Test func successWithoutAMessageIsNotConfirmed() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        answer(200, #"{"ok":true}"#)

        await #expect(throws: DocumentSendError.notConfirmed) { try await send(sandbox) }
    }

    @Test func nonHTTPResponseIsInvalid() throws {
        let response = URLResponse(url: URL(filePath: "/x"), mimeType: nil, expectedContentLength: 0, textEncodingName: nil)

        #expect(throws: DocumentSendError.invalidResponse) {
            try DocumentTransport.receipt(data: Data(), response: response, token: token)
        }
    }

    @Test func timeoutKeepsOnlyTheCode() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        DocumentURLProtocolStub.requestHandler = { request in
            throw URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: request.url!])
        }

        do {
            _ = try await send(sandbox)
            Issue.record("Expected a timeout")
        } catch {
            #expect(error as? DocumentSendError == .network(.timedOut))
            #expect(!"\(error) \(error.localizedDescription)".contains("secret-token"))
        }
        #expect(try sandbox.leftovers().isEmpty)
    }

    @Test func tokenIsRemovedFromTheDescription() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        answer(404, #"{"ok":false,"description":"no bot 123:secret-token"}"#)

        await #expect(throws: DocumentSendError.rejected(statusCode: 404, description: "no bot <token>")) {
            try await send(sandbox)
        }
    }

    @Test func missingFileFailsBeforeAnyRequest() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        DocumentURLProtocolStub.requestHandler = { _ in
            Issue.record("No request expected")
            throw URLError(.badURL)
        }

        await #expect(throws: DocumentSendError.unreadableFile) {
            try await send(sandbox, file: sandbox.root.appending(path: "absent.zip"))
        }
        await #expect(throws: DocumentSendError.unreadableFile) {
            try await send(sandbox, file: sandbox.uploads)
        }
    }

    @Test func publicMethodReportsAnUnreadableFile() async {
        await #expect(throws: DocumentSendError.unreadableFile) {
            try await TelegramReporter.sendDocument(
                token: token,
                chatID: "42",
                fileURL: URL(filePath: "/nonexistent/pack.zip"),
                fileName: "pack.zip",
                caption: ""
            )
        }
    }

    @Test func oversizedFileIsRefused() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let handle = try FileHandle(forWritingTo: sandbox.file)
        try handle.truncate(atOffset: UInt64(DocumentTransport.maximumBytes) + 1)
        try handle.close()

        await #expect(throws: DocumentSendError.fileTooLarge(bytes: DocumentTransport.maximumBytes + 1)) {
            try await send(sandbox)
        }
    }

    @Test func bodyFileHoldsFieldsAndTheWholeDocument() throws {
        let contents = Data(repeating: 0xAB, count: 3 << 20)
        let sandbox = try Sandbox(contents: contents)
        defer { sandbox.remove() }
        let destination = sandbox.uploads.appending(path: "body")

        try MultipartBodyFile(
            boundary: "B",
            fields: [(name: "chat_id", value: "42")],
            fileField: "document",
            fileName: "a\"b\n.zip",
            mimeType: "application/octet-stream"
        ).write(contentsOf: sandbox.file, to: destination)

        let head = "--B\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n42\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"document\"; filename=\"ab.zip\"\r\n"
            + "Content-Type: application/octet-stream\r\n\r\n"
        #expect(try Data(contentsOf: destination) == Data(head.utf8) + contents + Data("\r\n--B--\r\n".utf8))
    }
}
