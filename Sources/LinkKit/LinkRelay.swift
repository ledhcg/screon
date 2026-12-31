import Foundation
import RFBKit

/// Pumps bytes both ways between two streams until either side closes, then closes both.
/// The helper uses it to connect an authenticated session to the Screen Sharing server on 127.0.0.1.
public enum LinkRelay {
    private static let chunk = 65536

    /// `onBytes` sees every chunk before it is passed on; `true` means it came from `a`.
    public static func run(_ a: any ByteStream, _ b: any ByteStream, onBytes: (@Sendable (Data, Bool) -> Void)? = nil) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await pump(from: a, to: b) { onBytes?($0, true) } }
            group.addTask { await pump(from: b, to: a) { onBytes?($0, false) } }
            // Whichever direction ends first, closing both streams makes the other direction's read fail and end too.
            await group.next()
            await a.close()
            await b.close()
            await group.waitForAll()
        }
    }

    private static func pump(from source: any ByteStream, to sink: any ByteStream, seen: @Sendable (Data) -> Void) async {
        do {
            while true {
                let bytes = try await source.readSome(maxCount: chunk)
                seen(bytes)
                try await sink.write(bytes)
            }
        } catch {
            // Either end closed or failed: the relay is over. There is nobody to report the reason to.
        }
    }
}
