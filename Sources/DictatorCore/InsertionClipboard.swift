import AppKit
import Carbon

/// A short, local-only paste transaction. Never restore over a copy made meanwhile.
@MainActor
final class InsertionClipboard {
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private let board: NSPasteboard
    private var restore: Task<Void, Never>?
    private var recovery: Task<Void, Never>?
    private var saved = [NSPasteboardItem]()
    private var ownership: Int?

    init(board: NSPasteboard = .general) {
        self.board = board
    }

    func waitForPaste() async {
        while let restore { await restore.value }
    }

    /// Keep the failed transcription available for a manual paste. The
    /// previous clipboard is restored only while this transaction still owns it.
    func offer(_ text: String, duration: Duration = .seconds(45), validate: () throws -> Void) throws {
        guard !text.isEmpty else { throw InsertionError.empty }
        try validate()
        try stage(text)
        do { try validate() }
        catch { finish(); throw error }
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.finish()
        }
    }

    func paste(_ text: String, pid: pid_t, validate: () throws -> Void) throws {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { throw InsertionError.paste }
        down.flags = .maskCommand
        up.flags = .maskCommand
        try stage(text)
        do {
            // Reading promised data or a clipboard prompt may have changed focus.
            try validate()
            guard board.changeCount == ownership else { throw InsertionError.clipboard }
            down.postToPid(pid)
            up.postToPid(pid)
        } catch {
            finish()
            throw error
        }
        // The client reads the pasteboard asynchronously. Do not charge this delay
        // to insertion or let a second paste overwrite the first one too soon.
        restore = Task {
            do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
            finish()
        }
    }

    func stage(_ text: String) throws {
        if recovery != nil { finish() }
        guard ownership == nil else { throw InsertionError.clipboard }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny {
            throw InsertionError.clipboard
        }
        let version = board.changeCount
        guard let items = board.pasteboardItems else { throw InsertionError.clipboard }
        // Leave password-manager and file-promise contents entirely alone.
        for item in items {
            if item.types.contains(where: {
                $0 == Self.concealed || $0.rawValue.localizedCaseInsensitiveContains("1password")
                    || $0.rawValue.localizedCaseInsensitiveContains("filepromise")
            }) {
                throw InsertionError.clipboard
            }
        }
        // Snapshot each item's representations separately, including e.g. TIFF and RTF.
        let snapshot = try items.map { source in
            let copy = NSPasteboardItem()
            for type in source.types {
                guard let bytes = source.data(forType: type), copy.setData(bytes, forType: type)
                else { throw InsertionError.clipboard }
            }
            guard !copy.types.isEmpty else { throw InsertionError.clipboard }
            return copy
        }
        let dictated = NSPasteboardItem()
        guard dictated.setString(text, forType: .string),
              dictated.setData(Data(), forType: Self.transient),
              board.changeCount == version else { throw InsertionError.clipboard }
        saved = snapshot
        ownership = board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([dictated]) else {
            finish()
            throw InsertionError.clipboard
        }
        ownership = board.changeCount
    }

    /// End an optional manual-paste offer on a privacy transition. An
    /// already dispatched automatic paste keeps its short restoration timer.
    func withdrawOffer() {
        if recovery != nil { finish() }
    }

    func finish() {
        recovery?.cancel()
        recovery = nil
        restore?.cancel()
        restore = nil
        defer { ownership = nil; saved.removeAll() }
        guard let ownership, ownership == board.changeCount else { return }
        board.prepareForNewContents(with: .currentHostOnly)
        if !saved.isEmpty { board.writeObjects(saved) }
    }
}
