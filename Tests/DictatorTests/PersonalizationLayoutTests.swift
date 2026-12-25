import AppKit
import SwiftUI
import XCTest
import DictatorCore
@testable import Dictator

/// Offscreen renders of the actual SwiftUI panes. Construct a controller but
/// never call its application startup, install shortcuts or open user stores.
@MainActor final class PersonalizationLayoutTests: XCTestCase {
    private func render<V: View>(_ value: V, _ label: String, width: CGFloat, height: CGFloat,
                                 dark: Bool = false) async throws {
        let rootView = value.formStyle(.grouped).frame(width: width, height: height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let container = NSHostingView(rootView: rootView)
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = container
        container.frame = rect
        container.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(container.frame.size, rect.size)
        let bitmap = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in: container.bounds))
        container.cacheDisplay(in: container.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 5_000)
        if let directory = ProcessInfo.processInfo.environment["DICTATOR_LAYOUT_OUTPUT"] {
            let output = URL(fileURLWithPath: directory).appendingPathComponent(label + ".png")
            try png.write(to: output)
        }
        window.contentView = nil
    }

    func testProductionPagesInMemory() async throws {
        _ = NSApplication.shared
        let app = Controller()
        app.section = .corrections
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        app.improvements.load(directory: folder.appendingPathComponent("navigation"), preferences: app.preferences)
        try await render(SettingsView(app: app), "Navigation", width: 780, height: 565)
        let engine = try? SpellingInferenceTests.worker()
        defer { engine?.suspend(permanently: true) }
        let center = ImprovementCenter(scorer: engine)
        center.load(directory: folder, preferences: app.preferences)
        try await render(PersonalizationView(app: app, center: center), "Empty", width: 530, height: 540)
        try center.update { ledger in
            for raw in ["Use the Q Z R library.", "Test the Q Z R project.", "The model needs an understanding of contacts."] {
                let input = ReviewInput(raw: raw, final: raw, options: .init())
                ledger.delivered(input.id, considered: [], applied: [], observable: true)
                if let review = AutonomousReview.evaluate(input) { ledger.reviewed(review) }
            }
            for _ in 0..<2 {
                ledger.edited(UUID(), inserted: "Meet Jonathon outside.", edited: "Meet Jonathan outside.", context: .init())
            }
        }
        for page in PersonalizationView.Page.allCases {
            try await render(PersonalizationView(app: app, center: center, page: page), page.rawValue,
                             width: 530, height: 540, dark: page == .rules)
            try await render(PersonalizationView(app: app, center: center, page: page), page.rawValue + "-alternate",
                             width: 610, height: 650, dark: page != .rules)
        }
        let item = try XCTUnwrap(center.ledger.rules.first)
        try await render(RuleInspector(center: center, existing: item), "Details", width: 506, height: 514)
        try await render(RuleInspector(center: center, existing: nil), "New", width: 506, height: 342, dark: true)
        try await render(RuleInspector(center: center, existing: item), "Details-dark", width: 506, height: 514, dark: true)
        try await render(RuleInspector(center: center, existing: nil), "New-light", width: 506, height: 342)
        center.flush()
    }
}
