import AppKit
import BilbyCore
import SwiftUI
import Testing

@testable import BilbyUI

@MainActor
@Suite("Caption windows")
struct CaptionWindowsTests {
    @Test("growing near the upper edge keeps the beginning of the caption on screen")
    func upperEdge() throws {
        _ = NSApplication.shared
        let bounds = try #require(NSScreen.main?.visibleFrame)
        let text = String(repeating: "a longer sentence ", count: 32)
        let panel = CaptionPanel(
            content: Text(text).font(.system(size: 22)).fixedSize(horizontal: false, vertical: true),
            rememberPosition: false)
        defer { panel.close() }
        panel.fitContent()
        let inset = bounds.height - panel.frame.height - 20
        panel.placeAtBottom(inset: inset)
        let original = panel.frame
        panel.setWidth(480)
        panel.fitContent()
        #expect(panel.frame.height > original.height + 20)
        #expect(panel.frame.maxY <= bounds.maxY + 1)
        panel.setWidth(880)
        #expect(abs(panel.frame.minY - original.minY) <= 1)
    }

    @Test("the floating panel accommodates the same wrapped text as a constrained preview")
    func wrappedHeight() {
        _ = NSApplication.shared
        let model = CaptionModel()
        model.type = TextSize.large.type(systemScale: 1)
        model.apply(
            .live(
                "Never deploy the new version of the billing service to production before "
                    + "the database migration has finished on all three servers"))
        model.apply(
            .draft(
                "Никогда не выпускайте новую версию платёжного сервиса, пока миграция "
                    + "базы данных не завершится на всех трёх серверах"))
        let bar = CaptionBar(model: model, perform: { _ in })
        let panel = CaptionPanel(content: bar, rememberPosition: false)
        defer { panel.close() }
        panel.setWidth(560)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.fitContent()
        let constrained = NSHostingView(rootView: bar.frame(width: 560))
        let required = constrained.fittingSize.height
        #expect(required > 300)
        #expect(panel.frame.height >= required - 1)
    }

    /// The owner's call, on 2026-10-01: a recording or a screenshot of a
    /// captions app should have its captions in it. They were hidden from all
    /// capture, which on macOS is one switch for screen sharing, screenshots
    /// and screen recordings alike.
    @Test("the bar and the column show up in screenshots, recordings and screen sharing")
    func capturable() {
        _ = NSApplication.shared
        #expect(CaptionPanel(content: EmptyView()).sharingType == .readOnly)
        #expect(HistoryPanel(content: EmptyView()).sharingType == .readOnly)
    }
}
