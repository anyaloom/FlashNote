import AppKit
import Foundation

@MainActor
final class ClipboardService {
    private var clearTask: Task<Void, Never>?

    func copy(_ text: String, autoClearAfter seconds: TimeInterval? = nil) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        clearTask?.cancel()
        if let seconds {
            let expected = text
            let changeCount = pb.changeCount
            clearTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                let currentPB = NSPasteboard.general
                if currentPB.changeCount == changeCount,
                   currentPB.string(forType: .string) == expected {
                    currentPB.clearContents()
                }
                _ = self
            }
        }
    }
}
