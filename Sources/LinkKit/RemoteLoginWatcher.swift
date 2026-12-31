import Foundation

/// Reads along at the start of a relayed Screen Sharing session and says whether the device behind it signed in to the Mac.
///
/// The link proves which device is calling, not that its owner may see this Mac: that is what the account name and password are for. Whatever
/// shows the screen by another way than Screen Sharing itself waits for this answer. Only Apple's login with an account (type 30) counts.
public struct RemoteLoginWatcher: Sendable {
    private static let accountLogin: UInt8 = 30
    private static let maxKeyLength = 1024

    private enum Step { case typeCount, types(Int), challengeHead, challenge(Int), result, done }

    public private(set) var isSignedIn = false
    private var step = Step.typeCount
    private var server: [UInt8] = []
    private var client: [UInt8] = []

    /// The server's version line has been passed on already.
    public init() {}

    /// Call before the bytes are passed on, so that an answer is never seen before its question.
    public mutating func fromClient(_ data: Data) {
        // Version line, then the chosen type.
        if client.count < 13 { client.append(contentsOf: data.prefix(13 - client.count)) }
    }

    public mutating func fromServer(_ data: Data) {
        if case .done = step { return }
        server.append(contentsOf: data.prefix(8192))
        while advance() {}
    }

    private mutating func take(_ count: Int) -> [UInt8]? {
        guard server.count >= count else { return nil }
        defer { server.removeFirst(count) }
        return Array(server[..<count])
    }

    private mutating func advance() -> Bool {
        switch step {
        case .typeCount:
            guard let count = take(1)?.first else { return false }
            step = count == 0 ? .done : .types(Int(count))
        case .types(let count):
            guard take(count) != nil else { return false }
            step = .challengeHead
        case .challengeHead:
            guard server.count >= 4 else { return false }
            guard client.count == 13, client[12] == Self.accountLogin, let head = take(4) else { return finish() }
            let length = Int(head[2]) << 8 | Int(head[3])
            guard (1...Self.maxKeyLength).contains(length) else { return finish() }
            step = .challenge(length * 2)
        case .challenge(let count):
            guard take(count) != nil else { return false }
            step = .result
        case .result:
            guard let result = take(4) else { return false }
            isSignedIn = result == [0, 0, 0, 0]
            return finish()
        case .done: return false
        }
        return true
    }

    private mutating func finish() -> Bool {
        step = .done
        server = []
        return false
    }
}
