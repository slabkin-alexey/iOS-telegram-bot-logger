import Foundation

extension TelegramReporter {
    /// Sends a file of any type with `sendDocument` and returns only when Telegram confirmed it.
    /// The body is streamed from a temporary file, so the document is not held in memory.
    /// - Parameters:
    ///   - fileURL: A local file of at most 50 MB.
    ///   - fileName: The name shown in the chat.
    ///   - caption: At most 1024 characters.
    /// - Throws: `DocumentSendError`, or `CancellationError` when the task is cancelled.
    public static func sendDocument(
        token: String,
        chatID: String,
        fileURL: URL,
        fileName: String,
        caption: String
    ) async throws -> DocumentReceipt {
        try await DocumentTransport.send(
            token: token,
            chatID: chatID,
            fileURL: fileURL,
            fileName: fileName,
            caption: caption
        )
    }
}
