import Foundation

/// Why a document was not confirmed as delivered. No case carries the request URL, which holds the bot token.
public enum DocumentSendError: Error, Equatable, Sendable, LocalizedError {
    case invalidURL
    case unreadableFile
    case fileTooLarge(bytes: Int)
    case rateLimited(retryAfter: Int?)
    case rejected(statusCode: Int, description: String)
    case invalidResponse
    case notConfirmed
    case network(URLError.Code)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Invalid Telegram API URL (check bot token)"
        case .unreadableFile:
            "The document could not be read or prepared for upload"
        case let .fileTooLarge(bytes):
            "The document has \(bytes) bytes, more than the Bot API accepts"
        case let .rateLimited(retryAfter):
            if let retryAfter {
                "Telegram API rate limit, retry after \(retryAfter) seconds"
            } else {
                "Telegram API rate limit"
            }
        case let .rejected(statusCode, description):
            "Telegram API error (HTTP \(statusCode)): \(description)"
        case .invalidResponse:
            "Invalid HTTP response from Telegram API"
        case .notConfirmed:
            "Telegram API did not confirm the message"
        case let .network(code):
            "Network error \(code.rawValue)"
        }
    }
}
