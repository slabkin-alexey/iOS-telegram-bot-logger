/// Proof that Telegram accepted a document: the API answered `ok` with the message it created.
public struct DocumentReceipt: Sendable, Equatable {
    public let messageID: Int

    public init(messageID: Int) {
        self.messageID = messageID
    }
}
