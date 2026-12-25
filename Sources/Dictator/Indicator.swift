import AppKit
import SwiftUI

@MainActor final class Indicator: ObservableObject {
    @Published var message = ""
    @Published private(set) var preview = ""
    @Published var levels = Array(repeating: Float.zero, count: 16)
    @Published var symbol = "mic.fill"
    @Published var error = false
    @Published var recording = false
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, _ icon: String, active: Bool = false, failure: Bool = false) {
        hideTask?.cancel()
        if !active { preview = "" }
        message = text
        symbol = icon
        error = failure
        recording = active
        if panel == nil {
            let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.isFloatingPanel = true
            window.level = .statusBar
            window.hidesOnDeactivate = false
            window.becomesKeyOnlyIfNeeded = true
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = true
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            window.contentView = NSHostingView(rootView: IndicatorView(state: self))
            panel = window
        }
        guard let panel, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let frame = screen.visibleFrame
        let w: CGFloat = failure ? min(510, frame.width - 32) : !preview.isEmpty ? min(430, frame.width - 32) : active ? 240 : 160
        let h: CGFloat = failure ? 64 : preview.isEmpty ? 44 : 91
        panel.setFrame(NSRect(x: frame.midX - w / 2, y: frame.minY + 22, width: w, height: h), display: true)
        panel.orderFrontRegardless()
        if failure {
            hideTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                self?.hide()
            }
        }
    }

    func updatePreview(_ text: String) {
        guard recording, !text.isEmpty else { return }
        let expand = preview.isEmpty
        preview = text
        if expand { show(message, symbol, active: true) }
    }

    func meter(_ value: Float) {
        levels = Array(levels.dropFirst()) + [value]
    }
    func hide() {
        hideTask?.cancel()
        panel?.orderOut(nil)
        preview = ""
        recording = false
        levels = Array(repeating: 0, count: 16)
    }
}

private struct IndicatorView: View {
    @ObservedObject var state: Indicator
    var body: some View {
        VStack(spacing: 6) {
        HStack(spacing: 10) {
            Image(systemName: state.symbol)
                .foregroundStyle(state.error ? Color.orange : Color.mint)
            Text(state.message).font(.system(size: 13, weight: .medium)).lineLimit(3)
            if state.recording {
                HStack(spacing: 3) {
                    ForEach(state.levels.indices, id: \.self) { i in
                        Capsule().fill(Color.mint).frame(width: 3, height: max(3, CGFloat(state.levels[i]) * 25))
                    }
                }
            }
        }
        if !state.preview.isEmpty {
            Text(state.preview)
                .font(.system(size: 13)).lineLimit(2).truncationMode(.head)
                .foregroundStyle(.white.opacity(0.88)).multilineTextAlignment(.center)
        }
        }
        .padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white).background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(white: 0.105).opacity(0.96)))
    }
}
