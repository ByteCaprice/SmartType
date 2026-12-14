@testable import SwiftType
import AppKit
import InputMethodKit
import XCTest

/// Tests for `CandidateWindow` show/hide and literal-slot edge cases.
@MainActor final class CandidateWindowUpdateTests: XCTestCase {
    override func setUp() async throws {
        CandidateWindow.shared.hide()
    }

    override func tearDown() async throws {
        CandidateWindow.shared.hide()
    }

    // MARK: - show() guard: empty candidates + nil literal hides

    func testShowWithEmptyCandidatesAndNilLiteralHides() {
        // First show something
        CandidateWindow.shared.show(candidates: ["alpha"], client: nil)
        XCTAssertTrue(CandidateWindow.shared.isVisible)

        // Then show empty
        CandidateWindow.shared.show(candidates: [], client: nil)
        XCTAssertFalse(CandidateWindow.shared.isVisible)
    }

    func testShowWithEmptyCandidatesButLiteralTextStaysVisible() {
        CandidateWindow.shared.show(candidates: [], literalText: "hel", client: nil)
        XCTAssertTrue(CandidateWindow.shared.isVisible)
    }

    func testRepeatedPresentationSkipsIdenticalFramesButKeepsGeometryFresh() {
        let panel = RecordingCandidatePanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        let window = CandidateWindow(panel: panel)
        let client = CandidateGeometryClient()
        if let visibleFrame = NSScreen.main?.visibleFrame {
            client.cursorRect.origin = NSPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        }
        client.cursorRect.origin.y += 0.25 // Exercise AppKit's fractional-frame rounding.
        defer { window.hide() }

        window.show(candidates: ["hello", "help"], layout: .vertical, client: client)
        let initialFrame = panel.frame
        let frameUpdates = panel.frameUpdateCount

        window.show(candidates: ["hello", "help"], layout: .vertical, client: client)

        XCTAssertEqual(panel.frame, initialFrame)
        XCTAssertEqual(panel.frameUpdateCount, frameUpdates)
        XCTAssertEqual(client.geometryQueryCount, 2)
        XCTAssertEqual(client.windowLevelQueryCount, 2)
        XCTAssertTrue(window.isVisible)

        var shiftedFrame = panel.frame
        shiftedFrame.origin.x += 10
        panel.setFrame(shiftedFrame, display: false)
        let shiftedFrameUpdates = panel.frameUpdateCount
        window.show(candidates: ["hello", "help"], layout: .vertical, client: client)

        XCTAssertEqual(panel.frame, initialFrame)
        XCTAssertEqual(panel.frameUpdateCount, shiftedFrameUpdates + 1)

        client.cursorRect.origin.x += 30
        client.windowLevelValue = 8
        window.show(candidates: ["hello", "help"], layout: .vertical, client: client)

        XCTAssertNotEqual(panel.frame.origin, initialFrame.origin)
        XCTAssertGreaterThan(panel.frameUpdateCount, frameUpdates)
        XCTAssertEqual(panel.level.rawValue, 9)
        XCTAssertEqual(client.geometryQueryCount, 4)
    }

    func testRepeatedHideOnlyOrdersOutOnceAndClearsActions() {
        let panel = RecordingCandidatePanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        let window = CandidateWindow(panel: panel)
        var selectedIndex: Int?
        window.show(
            candidates: ["hello"],
            client: nil,
            candidateSelectionHandler: { selectedIndex = $0 }
        )
        let orderOutCount = panel.orderOutCount

        window.hide()
        window.hide()

        XCTAssertEqual(panel.orderOutCount, orderOutCount + 1)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(window.accessibilityCandidateLabels.isEmpty)
        XCTAssertFalse(window.performAccessibilityCandidateSelection(at: 0))
        XCTAssertNil(selectedIndex)
    }

    func testEmptyGridFitsInsetsAndCanBeReusedAfterClearing() throws {
        let view = CandidateView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let grid = try XCTUnwrap(view.subviews.compactMap { $0 as? NSGridView }.first)
        XCTAssertGreaterThanOrEqual(view.fittingSize.width, 16)

        let state = GridCandidateState(
            columnCount: 2,
            hasLiteral: false,
            maxVisibleRows: 3,
            predictions: ["hello", "help"]
        )
        view.updateGrid(state, showsSelection: false)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.frame.minX, view.bounds.minX, accuracy: 0.5)
        XCTAssertEqual(grid.frame.maxX, view.bounds.maxX, accuracy: 0.5)
        let firstCell = try XCTUnwrap(grid.cell(atColumnIndex: 0, rowIndex: 0).contentView)
        let secondCell = try XCTUnwrap(grid.cell(atColumnIndex: 1, rowIndex: 0).contentView)
        XCTAssertGreaterThan(firstCell.frame.width, 0)
        XCTAssertGreaterThan(secondCell.frame.width, 0)
        XCTAssertLessThanOrEqual(firstCell.frame.maxX, secondCell.frame.minX)
        view.clearAccessibilityCandidates()

        XCTAssertGreaterThanOrEqual(view.fittingSize.width, 16)
        XCTAssertTrue(view.accessibilityCandidateLabels.isEmpty)
        view.updateGrid(state, showsSelection: false)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(grid.frame.maxX, view.bounds.maxX, accuracy: 0.5)
        XCTAssertEqual(view.accessibilityCandidateLabels, ["1, hello", "2, help"])
        XCTAssertGreaterThan(view.fittingSize.height, 0)
    }

    func testPresentationSizeTracksTextRowsAndSpaceHintWithoutForcedLayout() {
        let panel = RecordingCandidatePanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        let window = CandidateWindow(panel: panel)
        let client = CandidateGeometryClient()
        defer { window.hide() }

        window.show(candidates: ["hi"], layout: .vertical, client: client)
        let compactSize = panel.frame.size
        window.show(candidates: [String(repeating: "w", count: 30)], layout: .vertical, client: client)
        XCTAssertGreaterThan(panel.frame.width, compactSize.width)

        window.show(candidates: ["hi", "hello"], layout: .vertical, client: client)
        let twoRowSize = panel.frame.size
        XCTAssertGreaterThan(twoRowSize.height, compactSize.height)
        window.show(
            candidates: ["hi", "hello"],
            literalSpaceText: "hi",
            layout: .vertical,
            client: client
        )
        XCTAssertGreaterThan(panel.frame.height, twoRowSize.height)

        window.show(candidates: ["hi"], layout: .vertical, client: client)
        XCTAssertEqual(panel.frame.size, compactSize)
    }

    func testRepeatedGridUpdateSkipsUnchangedTextButRefreshesActionsAndSpaceTarget() throws {
        let view = CandidateView(frame: .zero)
        let grid = try XCTUnwrap(view.subviews.compactMap { $0 as? NSGridView }.first)
        let container = try XCTUnwrap(grid.cell(atColumnIndex: 0, rowIndex: 0).contentView)
        let label = try XCTUnwrap(container.subviews.compactMap { $0 as? NSTextField }.first)
        let cell = RecordingCandidateTextCell(textCell: "")
        label.cell = cell
        var state = GridCandidateState(
            columnCount: 1,
            hasLiteral: false,
            maxVisibleRows: Constants.gridMaxVisibleRows,
            predictions: ["hello", "help"]
        )
        state.isExpanded = true
        let presentation = CandidateSpacePresentation(
            action: .prediction(index: 0),
            reason: .prefixCompletion,
            literalText: "hel"
        )
        var selectedIndex: Int?
        view.candidateSelectionHandler = { selectedIndex = $0 }
        view.updateGrid(state, layout: .vertical, showsSelection: false, spacePresentation: presentation)
        let textUpdates = cell.attributedTextUpdateCount
        XCTAssertGreaterThan(textUpdates, 0)

        view.candidateSelectionHandler = { selectedIndex = $0 + 10 }
        view.updateGrid(state, layout: .vertical, showsSelection: false, spacePresentation: presentation)

        XCTAssertEqual(cell.attributedTextUpdateCount, textUpdates)
        XCTAssertTrue(view.performAccessibilityCandidateSelection(at: 0))
        XCTAssertEqual(selectedIndex, 10, "unchanged labels must still receive the current action")

        view.updateGrid(
            state,
            layout: .vertical,
            showsSelection: false,
            spacePresentation: CandidateSpacePresentation(
                action: .prediction(index: 1),
                reason: .prefixCompletion,
                literalText: "hel"
            )
        )

        XCTAssertGreaterThan(cell.attributedTextUpdateCount, textUpdates)
        XCTAssertEqual(view.accessibilityCandidateLabels, ["1, hello", "2, help, Space accepts help"])
    }

    func testSameCandidatesUpdateLiteralReasonAndResetExplicitSelection() throws {
        CandidateWindow.shared.show(
            candidates: ["apply", "apple"],
            defaultSpaceReason: .exactCompletion,
            literalSpaceText: "app",
            layout: .vertical,
            client: nil
        )
        XCTAssertTrue(try XCTUnwrap(CandidateWindow.shared.spaceHintText).contains("Exact match"))
        CandidateWindow.shared.moveActiveRowDown()
        XCTAssertNotNil(CandidateWindow.shared.selectedCandidate())

        CandidateWindow.shared.show(
            candidates: ["apply", "apple"],
            defaultSpaceReason: .fallbackLiteral,
            literalSpaceText: "app",
            layout: .vertical,
            client: nil
        )

        XCTAssertTrue(try XCTUnwrap(CandidateWindow.shared.spaceHintText).contains("Keep typed"))
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
        XCTAssertNil(CandidateWindow.shared.accessibilitySelectedCandidateLabel)
    }

    // MARK: - Accessibility

    func testVisibleCandidatesExposeOrderedAccessibilityLabels() {
        CandidateWindow.shared.show(candidates: ["hello", "help"], layout: .vertical, client: nil)

        XCTAssertEqual(CandidateWindow.shared.accessibilityCandidateLabels, ["1, hello", "2, help"])
    }

    func testNavigationUpdatesAccessibleSelection() {
        CandidateWindow.shared.show(candidates: ["hello", "help"], layout: .vertical, client: nil)
        XCTAssertNil(CandidateWindow.shared.accessibilitySelectedCandidateLabel)

        CandidateWindow.shared.moveActiveRowDown()

        XCTAssertEqual(
            CandidateWindow.shared.accessibilitySelectedCandidateLabel,
            "1, hello, Space accepts hello"
        )
    }

    func testDefaultCandidateExposesSpaceActionWithoutSelectingIt() throws {
        CandidateWindow.shared.show(
            candidates: ["apply", "apple"],
            defaultSpaceAction: .prediction(index: 0),
            literalSpaceText: "appl",
            layout: .vertical,
            client: nil
        )

        XCTAssertEqual(
            CandidateWindow.shared.accessibilityCandidateLabels,
            ["1, apply, Space accepts apply", "2, apple"]
        )
        XCTAssertNil(CandidateWindow.shared.accessibilitySelectedCandidateLabel)
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
        XCTAssertNil(CandidateWindow.shared.spaceHintText)
        let visualLabel = try XCTUnwrap(CandidateWindow.shared.visualCandidateLabels.first)
        XCTAssertFalse(visualLabel.contains("Space"))
        XCTAssertTrue(
            visualLabel.contains("\u{FFFC}") || visualLabel.contains("␣"),
            "the visual default marker must be an icon rather than the word Space"
        )
    }

    func testExplicitNavigationMovesSpaceIndicatorToSelection() {
        CandidateWindow.shared.show(
            candidates: ["apply", "apple"],
            defaultSpaceAction: .prediction(index: 0),
            literalSpaceText: "appl",
            layout: .vertical,
            client: nil
        )

        CandidateWindow.shared.moveActiveRowDown()
        CandidateWindow.shared.moveActiveRowDown()

        XCTAssertEqual(CandidateWindow.shared.selectedCandidate(), "apple")
        XCTAssertEqual(
            CandidateWindow.shared.accessibilityCandidateLabels,
            ["1, apply", "2, apple, Space accepts apple"]
        )
        XCTAssertEqual(
            CandidateWindow.shared.accessibilitySelectedCandidateLabel,
            "2, apple, Space accepts apple"
        )
    }

    func testGridNavigationMovesSpaceIndicatorWithoutChangingIndexes() {
        CandidateWindow.shared.show(
            candidates: ["apply", "apple", "application"],
            defaultSpaceAction: .prediction(index: 0),
            literalSpaceText: "appl",
            layout: .grid,
            client: nil
        )

        CandidateWindow.shared.moveActiveColumnRight()
        CandidateWindow.shared.moveActiveColumnRight()

        XCTAssertEqual(CandidateWindow.shared.selectedCandidate(), "apple")
        XCTAssertEqual(CandidateWindow.shared.selectedPredictionIndex, 1)
        XCTAssertEqual(CandidateWindow.shared.predictionIndexAt(gridColumn: 1), 1)
        XCTAssertEqual(
            CandidateWindow.shared.accessibilityCandidateLabels,
            ["1, apply", "2, apple, Space accepts apple", "3, application"]
        )
    }

    func testLiteralSpaceActionShowsCheckmarkWithoutRepeatingWord() throws {
        CandidateWindow.shared.show(
            candidates: ["appreciate", "apply"],
            defaultSpaceAction: .literal,
            defaultSpaceReason: .exactCompletion,
            literalSpaceText: "app",
            layout: .vertical,
            client: nil
        )

        let indicator = try XCTUnwrap(CandidateWindow.shared.spaceHintText)
        XCTAssertFalse(indicator.contains("Space"))
        XCTAssertFalse(indicator.contains("app"))
        XCTAssertTrue(indicator.contains("Exact match"))
        XCTAssertTrue(indicator.contains("\u{FFFC}") || indicator.contains("✓"))
        XCTAssertEqual(CandidateWindow.shared.accessibilityCandidateLabels, ["1, appreciate", "2, apply"])
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
        XCTAssertEqual(CandidateWindow.shared.predictionIndexAt(gridColumn: 0), 0)
    }

    func testNonExactLiteralUsesKeepTypedLabel() throws {
        CandidateWindow.shared.show(
            candidates: ["example"],
            defaultSpaceAction: .literal,
            defaultSpaceReason: .fallbackLiteral,
            literalSpaceText: "xqzpl",
            client: nil
        )

        let indicator = try XCTUnwrap(CandidateWindow.shared.spaceHintText)
        XCTAssertTrue(indicator.contains("Keep typed"))
        XCTAssertFalse(indicator.contains("Exact match"))
        XCTAssertFalse(indicator.contains("xqzpl"))
    }

    func testHideClearsSpaceHint() {
        CandidateWindow.shared.show(
            candidates: ["appreciate"],
            literalSpaceText: "app",
            client: nil
        )

        CandidateWindow.shared.hide()

        XCTAssertNil(CandidateWindow.shared.spaceHintText)
    }

    func testAccessibilityPressSelectsPredictionByIndex() {
        var selectedIndex: Int?
        CandidateWindow.shared.show(
            candidates: ["hello", "help"],
            layout: .vertical,
            client: nil,
            candidateSelectionHandler: { selectedIndex = $0 }
        )

        XCTAssertTrue(CandidateWindow.shared.performAccessibilityCandidateSelection(at: 1))
        XCTAssertEqual(selectedIndex, 1)
    }

    func testAccessibilityPressAccountsForLiteralSlot() {
        var selectedIndex: Int?
        CandidateWindow.shared.show(
            candidates: ["hello"],
            literalText: "hel",
            layout: .vertical,
            client: nil,
            candidateSelectionHandler: { selectedIndex = $0 }
        )

        XCTAssertFalse(CandidateWindow.shared.performAccessibilityCandidateSelection(at: 0))
        XCTAssertTrue(CandidateWindow.shared.performAccessibilityCandidateSelection(at: 1))
        XCTAssertEqual(selectedIndex, 0)
    }

    func testHideRemovesAccessibilityCandidates() {
        var selectedIndex: Int?
        CandidateWindow.shared.show(
            candidates: ["hello"],
            layout: .vertical,
            client: nil,
            candidateSelectionHandler: { selectedIndex = $0 }
        )
        CandidateWindow.shared.hide()

        XCTAssertTrue(CandidateWindow.shared.accessibilityCandidateLabels.isEmpty)
        XCTAssertFalse(CandidateWindow.shared.performAccessibilityCandidateSelection(at: 0))
        XCTAssertNil(selectedIndex)
    }

    func testChangingToNarrowerGridRemovesStaleAccessibilityCells() {
        let originalColumns = Constants.gridMaxVisibleCols
        defer { ThemeManager.shared.setGridCols(originalColumns) }
        ThemeManager.shared.setGridCols(6)
        CandidateWindow.shared.show(candidates: ["a", "b", "c", "d", "e", "f"], layout: .grid, client: nil)
        XCTAssertEqual(CandidateWindow.shared.accessibilityCandidateLabels.count, 6)

        ThemeManager.shared.setGridCols(4)
        CandidateWindow.shared.show(candidates: ["a", "b", "c", "d"], layout: .grid, client: nil)

        XCTAssertEqual(CandidateWindow.shared.accessibilityCandidateLabels, ["1, a", "2, b", "3, c", "4, d"])
        XCTAssertFalse(CandidateWindow.shared.performAccessibilityCandidateSelection(at: 4))
    }

    // MARK: - Cursor geometry

    func testZeroAndNonFiniteCursorRectsAreRejected() {
        XCTAssertNil(CandidateWindow.usableCursorRect(.zero))
        XCTAssertNil(CandidateWindow.usableCursorRect(NSRect(x: CGFloat.infinity, y: 2, width: 1, height: 20)))
    }

    func testNegativeCursorDimensionsAreStandardized() {
        let rect = CandidateWindow.usableCursorRect(NSRect(x: 30, y: 40, width: -2, height: -20))

        XCTAssertEqual(rect, NSRect(x: 28, y: 20, width: 2, height: 20))
    }

    // MARK: - hide() resets grid state

    func testHideResetsIsLiteralSelected() {
        CandidateWindow.shared.show(candidates: ["a"], literalText: "x", client: nil)
        XCTAssertTrue(CandidateWindow.shared.isLiteralSelected)
        CandidateWindow.shared.hide()
        XCTAssertFalse(CandidateWindow.shared.isLiteralSelected)
    }

    func testHideResetsSelectedCandidate() {
        CandidateWindow.shared.show(candidates: ["a", "b"], client: nil)
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
        CandidateWindow.shared.moveActiveColumnRight()
        XCTAssertNotNil(CandidateWindow.shared.selectedCandidate())
        CandidateWindow.shared.hide()
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
    }

    func testHideResetsPredictionIndexAt() {
        CandidateWindow.shared.show(candidates: ["a"], client: nil)
        XCTAssertNotNil(CandidateWindow.shared.predictionIndexAt(gridColumn: 0))
        CandidateWindow.shared.hide()
        XCTAssertNil(CandidateWindow.shared.predictionIndexAt(gridColumn: 0))
    }

    // MARK: - isLiteralAt edge cases

    func testIsLiteralAtCol0WhenNoLiteralIsFalse() {
        CandidateWindow.shared.show(candidates: ["a", "b"], client: nil)
        XCTAssertFalse(CandidateWindow.shared.isLiteralAt(gridColumn: 0))
    }

    func testIsLiteralAtCol1WithLiteralIsFalse() {
        CandidateWindow.shared.show(candidates: ["a"], literalText: "x", client: nil)
        XCTAssertFalse(CandidateWindow.shared.isLiteralAt(gridColumn: 1))
    }

    func testIsLiteralAtWhenHiddenIsFalse() {
        XCTAssertFalse(CandidateWindow.shared.isLiteralAt(gridColumn: 0))
    }

    // MARK: - show() replaces previous state

    func testShowReplacesGridState() {
        CandidateWindow.shared.show(candidates: ["a"], literalText: "x", client: nil)
        XCTAssertTrue(CandidateWindow.shared.isLiteralSelected)

        // Show without literal replaces the state
        CandidateWindow.shared.show(candidates: ["b", "c"], client: nil)
        XCTAssertFalse(CandidateWindow.shared.isLiteralSelected)
        XCTAssertNil(CandidateWindow.shared.selectedCandidate())
    }

}

@MainActor private final class RecordingCandidatePanel: NSPanel {
    private(set) var frameUpdateCount = 0
    private(set) var orderOutCount = 0

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        frameUpdateCount += 1
        super.setFrame(frameRect, display: flag)
    }

    override func orderOut(_ sender: Any?) {
        orderOutCount += 1
        super.orderOut(sender)
    }
}

@MainActor private final class RecordingCandidateTextCell: NSTextFieldCell {
    private(set) var attributedTextUpdateCount = 0

    override var attributedStringValue: NSAttributedString {
        get { super.attributedStringValue }
        set {
            attributedTextUpdateCount += 1
            super.attributedStringValue = newValue
        }
    }
}

private final class CandidateGeometryClient: NSObject, IMKTextInput {
    var cursorRect = NSRect(x: 100, y: 500, width: 1, height: 20)
    var windowLevelValue: CGWindowLevel = 0
    private(set) var geometryQueryCount = 0
    private(set) var windowLevelQueryCount = 0

    func attributes(
        forCharacterIndex _: Int,
        lineHeightRectangle: UnsafeMutablePointer<NSRect>?
    ) -> [AnyHashable: Any]? {
        geometryQueryCount += 1
        lineHeightRectangle?.pointee = cursorRect
        return [:]
    }

    func windowLevel() -> CGWindowLevel {
        windowLevelQueryCount += 1
        return windowLevelValue
    }

    func insertText(_: Any, replacementRange _: NSRange) {}
    func setMarkedText(_: Any, selectionRange _: NSRange, replacementRange _: NSRange) {}
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func attributedSubstring(from _: NSRange) -> NSAttributedString! { nil }
    func length() -> Int { 0 }
    func characterIndex(
        for _: NSPoint,
        tracking _: IMKLocationToOffsetMappingMode,
        inMarkedRange _: UnsafeMutablePointer<ObjCBool>!
    ) -> Int { 0 }

    func validAttributesForMarkedText() -> [Any] { [] }
    func overrideKeyboard(withKeyboardNamed _: String!) {}
    func selectMode(_: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "com.apple.TextEdit" }
    func supportsProperty(_: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "candidate-geometry-client" }
    func string(from _: NSRange, actualRange _: NSRangePointer!) -> String! { nil }
    func firstRect(forCharacterRange _: NSRange, actualRange _: NSRangePointer!) -> NSRect { .zero }
}
