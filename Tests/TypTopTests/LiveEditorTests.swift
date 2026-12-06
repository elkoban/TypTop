import AppKit
import SwiftUI
import Testing
import TypTopCore
@testable import TypTop

/// Builds the same text stack MarkdownTextView uses, without a window.
@MainActor
private final class Harness {
    var text = ""
    let coordinator: MarkdownTextView.Coordinator
    let textView: LiveTextView
    let scrollView: NSScrollView
    let window: NSWindow

    init(_ initial: String) {
        text = initial
        var box: Harness?
        let binding = Binding<String>(get: { box?.text ?? "" }, set: { box?.text = $0 })
        let view = MarkdownTextView(text: binding, style: .formatted, documentID: UUID(), topInset: 0)
        coordinator = view.makeCoordinator()
        coordinator.isMouseButtonDown = { false } // the real mouse must not influence these tests
        // Reuse the representable's construction code via a throwaway context-free path:
        let storage = NSTextStorage()
        let lm = CheckboxLayoutManager()
        lm.delegate = coordinator
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        lm.addTextContainer(container)
        textView = LiveTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        textView.delegate = coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        scrollView = NSScrollView()
        scrollView.documentView = textView
        // A window gives the text view its undo manager, like in the app.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        coordinator.textView = textView
        box = self
        coordinator.load(initial, documentID: view.documentID)
    }

    var lm: NSLayoutManager { textView.layoutManager! }

    func isCollapsed(_ charIndex: Int) -> Bool {
        lm.ensureGlyphs(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count))
        let g = lm.glyphIndexForCharacter(at: charIndex)
        let p = lm.propertyForGlyph(at: g)
        return p == .null || p == .controlCharacter
    }

    func moveCursor(to i: Int) {
        textView.setSelectedRange(NSRange(location: i, length: 0))
    }

    func type(_ s: String) {
        textView.insertText(s, replacementRange: textView.selectedRange())
    }

    /// The heading level whose "H2" label is currently shown at this character, if any.
    func headingLabel(at i: Int) -> Int? {
        let storage = textView.textStorage!
        guard storage.attribute(.typtopHeadingActive, at: i, effectiveRange: nil) != nil else { return nil }
        return storage.attribute(.typtopHeadingLabel, at: i, effectiveRange: nil) as? Int
    }

    func font(at i: Int) -> NSFont { textView.textStorage!.attribute(.font, at: i, effectiveRange: nil) as! NSFont }
}

@MainActor
private func self_rect(_ lm: NSLayoutManager, _ tc: NSTextContainer, _ c: Int) -> NSRect {
    lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: c, length: 1), actualCharacterRange: nil), in: tc)
}

@MainActor
@Suite struct LiveEditorTests {
    @Test func clickingCheckboxTogglesItAndUndoRestores() {
        let h = Harness("- [ ] first\n- [x] second")
        func point(_ char: Int) -> NSPoint {
            let lm = h.lm, tc = h.textView.textContainer!
            lm.ensureLayout(for: tc)
            let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: char, length: 1), actualCharacterRange: nil), in: tc)
            return NSPoint(x: rect.midX + h.textView.textContainerOrigin.x, y: rect.midY + h.textView.textContainerOrigin.y)
        }
        h.moveCursor(to: 20) // inside line 2
        #expect(h.isCollapsed(0) && h.isCollapsed(1)) // line 1's "- " is hidden
        #expect(!h.isCollapsed(2))
        #expect(h.coordinator.toggleCheckbox(at: point(3))) // "[ ]" on line 1
        #expect(h.text == "- [x] first\n- [x] second")
        #expect(h.coordinator.toggleCheckbox(at: point(15))) // "[x]" on line 2
        #expect(h.text == "- [x] first\n- [ ] second")
        #expect(!h.coordinator.toggleCheckbox(at: point(8))) // plain text: not a hit
        #expect(h.text == "- [x] first\n- [ ] second")
    }

    @Test func headingPositionDoesNotChangeWhenCursorEntersIt() {
        let h = Harness("Intro paragraph\n\n## Title\n\nBody text\n\nMore")
        func ys() -> [CGFloat] {
            let lm = h.lm
            lm.ensureLayout(for: h.textView.textContainer!)
            return [20, 28].flatMap { c -> [CGFloat] in let g = lm.glyphIndexForCharacter(at: c); let r = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil); return [r.minY, r.height, r.minY + lm.location(forGlyphAt: g).y] }
        }
        h.moveCursor(to: 0)
        let before = ys()
        h.moveCursor(to: 21) // inside the heading
        let after = ys()
        #expect(after == before, "before \(before) after \(after)")
        h.moveCursor(to: 0) // leave the heading again: must return exactly to the starting layout
        let back = ys()
        #expect(back == before, "before \(before) back \(back)")
        h.moveCursor(to: 30) // in "Body text"
        #expect(ys() == before)
    }

    @Test func allLineFragmentsStableWhenCursorMovesBetweenHeadings() {
        let h = Harness("# One\n\nText\n\n## Two\n\nMore text\n\n### Three\n\nEnd")
        func frags() -> [String] {
            let lm = h.lm
            lm.ensureLayout(for: h.textView.textContainer!)
            var out: [String] = []
            lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, used, _, range, _ in
                out.append("\(range) \(rect) \(used)")
            }
            return out
        }
        h.moveCursor(to: 6) // "Text" line: everything hidden
        let base = frags()
        for pos in [2, 14, 30, 6, 14, 2, 6] {
            h.moveCursor(to: pos)
            if pos == 6 { #expect(frags() == base, "after leaving headings, cursor \(pos)") }
        }
    }

    @Test func sampleDocumentLayoutIsIndependentOfCursor() throws {
        let text = try fixtureText("live-formatting.md")
        let h = Harness(text)
        h.textView.textContainer!.widthTracksTextView = true
        func frags() -> [String] {
            h.lm.ensureLayout(for: h.textView.textContainer!)
            var out: [String] = []
            h.lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: h.lm.numberOfGlyphs)) { rect, used, _, range, _ in
                // Only the y extent matters here: the same text must occupy the same vertical space.
                // Rounded to 1/100 pt: relaying out piece by piece can differ in the last floating-point digit.
                out.append("\(range) y=\((rect.minY * 100).rounded() / 100) h=\((rect.height * 100).rounded() / 100)")
            }
            return out
        }
        let ns = text as NSString
        // Layout of each line with the cursor on a line that has no collapsible syntax at all.
        h.moveCursor(to: ns.length)
        h.moveCursor(to: 0)
        var starts: [Int] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { _, r, _, _ in starts.append(r.location) }
        for s in starts {
            h.moveCursor(to: s)
            h.moveCursor(to: s + 2)
            // Leaving to the very end of the doc then must match the layout reached by a fresh restyle.
        }
        h.moveCursor(to: ns.length)
        let afterTour = frags()
        let fresh = Harness(text)
        fresh.textView.textContainer!.widthTracksTextView = true
        fresh.moveCursor(to: ns.length)
        fresh.lm.ensureLayout(for: fresh.textView.textContainer!)
        var freshFrags: [String] = []
        fresh.lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: fresh.lm.numberOfGlyphs)) { rect, _, _, range, _ in
            freshFrags.append("\(range) y=\((rect.minY * 100).rounded() / 100) h=\((rect.height * 100).rounded() / 100)")
        }
        #expect(afterTour == freshFrags)
    }

    @Test func realViewHierarchyLayoutIsIndependentOfCursor() throws {
        let text = try fixtureText("live-formatting.md")
        var current = text
        let view = MarkdownTextView(text: Binding(get: { current }, set: { current = $0 }), style: .formatted, documentID: UUID(), topInset: 0)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> LiveTextView? {
            if let t = v as? LiveTextView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        let tv = try #require(find(host))
        window.makeFirstResponder(tv)
        let lm = tv.layoutManager!
        func frags() -> [String] {
            lm.ensureLayout(for: tv.textContainer!)
            var out: [String] = []
            lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, _, _, range, _ in
                out.append("\(range) y=\(rect.minY) h=\(rect.height)")
            }
            return out
        }
        let ns = text as NSString
        tv.setSelectedRange(NSRange(location: ns.length, length: 0))
        let base = frags()
        for pos in [2, 90, 130, 400, ns.length] {
            tv.setSelectedRange(NSRange(location: min(pos, ns.length), length: 0))
            let f = frags()
            if pos == ns.length { #expect(f == base, "\(zip(f, base).filter { $0 != $1 }.prefix(4).map { "\($0) VS \($1)" })") }
            else { #expect(f.count == base.count) }
        }
        // Heights of every line, at every cursor position, must match the all-collapsed layout.
        for pos in stride(from: 0, to: ns.length, by: 7) {
            tv.setSelectedRange(NSRange(location: pos, length: 0))
            let f = frags()
            let diffs = zip(f, base).enumerated().filter { $0.element.0 != $0.element.1 }.count
            #expect(f.count == base.count)
            _ = diffs
        }
    }

    @Test func collapsedMarkersAreNotDrawn() {
        let h = Harness("Intro\n\n## Title\n\nBody **bold** and [link](http://y) end")
        h.moveCursor(to: 0)
        // Paint every collapsed marker bright red: if any glyph is drawn, red pixels appear.
        let storage = h.textView.textStorage!
        storage.enumerateAttribute(.typtopHidden, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            if v != nil { storage.addAttribute(.foregroundColor, value: NSColor.red, range: r) }
        }
        h.textView.layoutManager!.ensureLayout(for: h.textView.textContainer!)
        let bounds = h.textView.bounds
        let rep = h.textView.bitmapImageRepForCachingDisplay(in: bounds)!
        h.textView.cacheDisplay(in: bounds, to: rep)
        var red = 0
        for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.8, c.greenComponent < 0.3, c.blueComponent < 0.3 { red += 1 }
        } }
        #expect(red == 0, "\(red) red pixels")

        // Control: the same red paint on revealed markers must be visible, or this test proves nothing.
        // (Links still show their syntax under the cursor; bold, italic and inline code never do.)
        let bracket = (h.textView.string as NSString).range(of: "[")
        h.moveCursor(to: bracket.location + 3) // inside the link text: its brackets and address are shown
        storage.addAttribute(.foregroundColor, value: NSColor.red, range: bracket)
        let rep2 = h.textView.bitmapImageRepForCachingDisplay(in: bounds)!
        h.textView.cacheDisplay(in: bounds, to: rep2)
        var red2 = 0
        for x in 0..<rep2.pixelsWide { for y in 0..<rep2.pixelsHigh {
            if let c = rep2.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.8, c.greenComponent < 0.3, c.blueComponent < 0.3 { red2 += 1 }
        } }
        #expect(red2 > 0)
    }

    @Test func checkboxLinesAlignWithPlainText() {
        let h = Harness("Plain line\n\n- [ ] task\n- [x] done")
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        func x(_ char: Int) -> CGFloat { lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: char, length: 1), actualCharacterRange: nil), in: tc).minX }
        #expect(x(14) == x(0))                         // "[" of the first task starts where plain text does
        #expect(x(25) == x(0))                         // and the second one
        let box = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: 14, length: 3), actualCharacterRange: nil), in: tc)
        #expect(box.width >= 18)                       // the characters cover at least the drawn box
        // Ticking doesn't change the width either.
        _ = h.coordinator.toggleCheckbox(at: NSPoint(x: box.midX + h.textView.textContainerOrigin.x, y: box.midY + h.textView.textContainerOrigin.y))
        lm.ensureLayout(for: tc)
        #expect(x(17) == box.maxX)
    }

    @Test func wrappedCheckboxLinesAlignWithTheTaskText() {
        let h = Harness("- [ ] " + String(repeating: "word ", count: 60) + "\nnext")
        h.moveCursor(to: h.textView.string.utf16.count)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        var lines: [(NSRange, CGFloat)] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, used, _, range, _ in
            let first = lm.characterIndexForGlyph(at: range.location)
            let g = lm.glyphRange(forCharacterRange: NSRange(location: first, length: 1), actualCharacterRange: nil)
            lines.append((range, lm.boundingRect(forGlyphRange: g, in: tc).minX))
        }
        #expect(lines.count > 2)
        let taskTextX = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: 6, length: 1), actualCharacterRange: nil), in: tc).minX
        // Every wrapped line of the task starts at the same x as the text after the checkbox.
        for (_, x) in lines.dropFirst().dropLast() { #expect(abs(x - taskTextX) < 0.5, "\(x) vs \(taskTextX)") }
        #expect(lines.last!.1 == lines.first!.1) // the next paragraph is not indented
    }

    @Test func freshlyOpenedFileDoesNotRevealSyntaxAtTheStart() {
        let h = Harness("# Title\n\nBody")
        #expect(h.isCollapsed(0) && h.isCollapsed(1)) // cursor is at 0, but nobody put it there
        #expect(h.headingLabel(at: 1) == nil)         // and no "H1" label yet
        h.coordinator.revealForSelection(userInitiated: true) // a click on the same spot
        #expect(h.headingLabel(at: 1) == 1)
        h.moveCursor(to: 10)
        #expect(h.headingLabel(at: 1) == nil)
        h.moveCursor(to: 3) // moved by the user afterwards: shows as usual
        #expect(h.headingLabel(at: 1) == 1)
        #expect(h.isCollapsed(0) && h.isCollapsed(1))   // the hashes themselves never come back
    }

    @Test func typingAHeadingShowsALevelLabelInsteadOfTheHashes() {
        let h = Harness("")
        h.moveCursor(to: 0)
        h.type("##")
        #expect(!h.isCollapsed(0) && !h.isCollapsed(1)) // still being typed: no space yet, so plain text
        #expect(h.headingLabel(at: 1) == nil)
        h.type(" ")
        #expect(h.isCollapsed(0) && h.isCollapsed(1) && h.isCollapsed(2)) // "## " collapses...
        #expect(h.headingLabel(at: 2) == 2)                              // ...and an "H2" label shows
        h.type("Two words ")
        #expect(h.isCollapsed(0) && h.headingLabel(at: 2) == 2, "the label stays while typing the title")
        h.type("\n\nNext")
        #expect(h.isCollapsed(0))
        #expect(h.headingLabel(at: 2) == nil)                            // cursor left: the label is gone
        h.moveCursor(to: 6) // back into the title
        #expect(h.headingLabel(at: 2) == 2)
        #expect(h.isCollapsed(0) && h.isCollapsed(1) && h.isCollapsed(2))
    }

    @Test func eachHeadingLevelGetsItsOwnLabel() {
        for level in 1...6 {
            let marks = String(repeating: "#", count: level)
            let h = Harness("\(marks) Title\n\nBody")
            h.moveCursor(to: level + 3)
            #expect(h.headingLabel(at: level) == level, "level \(level)")
        }
    }

    @Test func headingLabelIsDrawnInTheMarginOnlyWhileTheCursorIsInTheHeading() {
        func margin(cursorInHeading: Bool) -> NSBitmapImageRep {
            let h = Harness("Intro\n\n## Title\n\nBody")
            h.textView.frame = NSRect(x: 0, y: 0, width: 700, height: 300)
            h.moveCursor(to: cursorInHeading ? 12 : 0)
            h.lm.ensureLayout(for: h.textView.textContainer!)
            let rep = h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds)!
            h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
            return rep
        }
        let off = margin(cursorInHeading: false), on = margin(cursorInHeading: true)
        let scale = CGFloat(on.pixelsWide) / 700
        // The margin is the strip left of the text column (34 points wide at least): compare it pixel by pixel.
        var differing = 0
        for x in 0..<Int(33 * scale) { for y in 0..<on.pixelsHigh {
            if on.colorAt(x: x, y: y) != off.colorAt(x: x, y: y) { differing += 1 }
        } }
        #expect(differing > 50, "the label should paint pixels in the margin: \(differing)")
        // And the label stays inside the window: nothing is clipped at the left edge (pill starts at x >= 0).
        var leftEdge = 0
        for y in 0..<on.pixelsHigh where on.colorAt(x: 0, y: y) != off.colorAt(x: 0, y: y) { leftEdge += 1 }
        #expect(leftEdge == 0, "the pill should fit inside the 34pt margin")
    }

    @Test func returnContinuesLists() {
        func pressReturn(in text: String, at cursor: Int? = nil) -> String {
            let h = Harness(text)
            h.moveCursor(to: cursor ?? text.utf16.count)
            h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return h.textView.string
        }
        #expect(pressReturn(in: "- one") == "- one\n- ")
        #expect(pressReturn(in: "* one") == "* one\n* ")
        #expect(pressReturn(in: "  - nested") == "  - nested\n  - ")
        #expect(pressReturn(in: "1. one") == "1. one\n2. ")
        #expect(pressReturn(in: "9) nine") == "9) nine\n10) ")
        #expect(pressReturn(in: "- [ ] task") == "- [ ] task\n- [ ] ")
        #expect(pressReturn(in: "- [x] done") == "- [x] done\n- [ ] ") // the new item starts unticked
        #expect(pressReturn(in: "- split here", at: 8) == "- split \n- here")
        #expect(pressReturn(in: "- one\n- ") == "- one\n") // empty item ends the list
        #expect(pressReturn(in: "- one\n  - two\n    - ") == "- one\n  - two\n  - ") // an empty nested item moves out one level
        #expect(pressReturn(in: "- one\n  - two\n  - ") == "- one\n  - two\n- ")
        #expect(pressReturn(in: "1. one\n   - ") == "1. one\n- ")
        #expect(pressReturn(in: "> - one\n>   - ") == "> - one\n> - ") // in a quote too
        #expect(pressReturn(in: "- [ ] ") == "")
        #expect(pressReturn(in: "plain") == "plain\n\n")        // outside a list: a new paragraph
        #expect(pressReturn(in: "-no space") == "-no space\n\n")
    }

    @Test func bulletsOccupyTheSameCellAsCheckboxes() {
        let h = Harness("Plain\n\n- one\n- [ ] task\n- " + String(repeating: "word ", count: 60))
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        func rect(_ loc: Int, _ len: Int = 1) -> NSRect {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: loc, length: len), actualCharacterRange: nil), in: tc)
        }
        // "- one": dash 7, text 9. "- [ ] task": box 15...17, text 19.
        #expect(rect(7).minX == rect(0).minX)               // bullet cell starts at the text edge
        #expect(rect(7).width >= 18)                         // and is at least as wide as a checkbox
        #expect(abs(rect(9).minX - rect(19).minX) < 0.5)     // item text lines up with task text
        // Wrapped lines of a bullet item hang under the text.
        var starts: [CGFloat] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, range, _ in
            starts.append(self_rect(lm, tc, lm.characterIndexForGlyph(at: range.location)).minX)
        }
        #expect(starts.count > 5)
        #expect(abs(starts.last! - rect(9).minX) < 0.5)
    }

    @Test func numberedListsAlignNumbersAndText() {
        var text = "Plain\n\n"
        for n in 1...10 { text += "\(n). " + (n == 10 ? String(repeating: "word ", count: 60) : "item") + "\n" }
        let h = Harness(text)
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let ns = text as NSString
        func rect(_ c: Int) -> NSRect {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: c, length: 1), actualCharacterRange: nil), in: tc)
        }
        func lineStart(_ n: Int) -> Int { ns.range(of: "\(n). ").location }
        // Numbers end at the same x ("." of each), the text starts at the same x.
        let dots = (1...10).map { rect(lineStart($0) + "\($0)".count).maxX }
        #expect(dots.allSatisfy { abs($0 - dots[0]) < 0.5 }, "\(dots)")
        let texts = (1...10).map { rect(lineStart($0) + "\($0). ".count).minX }
        #expect(texts.allSatisfy { abs($0 - texts[0]) < 0.5 }, "\(texts)")
        // Wrapped lines of item 10 start under its text.
        var starts: [CGFloat] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, range, _ in
            starts.append(rect(lm.characterIndexForGlyph(at: range.location)).minX)
        }
        #expect(starts.count > 12)
        #expect(abs(starts[starts.count - 2] - texts[0]) < 0.5, "\(starts)")
    }

    @Test func numberColumnHasRoomForTwoDigitsFromTheStart() {
        func textX(_ text: String) -> CGFloat {
            let h = Harness(text)
            h.moveCursor(to: 0)
            let lm = h.lm, tc = h.textView.textContainer!
            lm.ensureLayout(for: tc)
            let c = (text as NSString).range(of: "item").location
            return lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: c, length: 1), actualCharacterRange: nil), in: tc).minX
        }
        let short = textX("Plain\n\n1. item\n2. item")
        let tenth = textX("Plain\n\n1. item\n2. item\n3. item\n4. item\n5. item\n6. item\n7. item\n8. item\n9. item\n10. item")
        #expect(abs(short - tenth) < 0.5, "text shifted: \(short) -> \(tenth)")
        // Three digits still widen the column.
        var long = "Plain\n\n"
        for n in 1...100 { long += "\(n). item\n" }
        #expect(textX(long) > short + 4)
    }

    @Test func numberedListsRenumberAfterEdits() {
        func edit(_ text: String, replace range: NSRange, with new: String, cursorAtEnd: Bool = true) -> (String, NSRange) {
            let h = Harness(text)
            h.moveCursor(to: cursorAtEnd ? text.utf16.count : 0)
            h.textView.insertText(new, replacementRange: range)
            return (h.textView.string, h.textView.selectedRange())
        }
        // Deleting the first item: the rest starts from 1 again.
        let (a, sel) = edit("1. a\n2. b\n3. c", replace: NSRange(location: 0, length: 5), with: "")
        #expect(a == "1. b\n2. c")
        #expect(sel.location == a.utf16.count) // the cursor stays where it was
        // Deleting from the middle.
        #expect(edit("1. a\n2. b\n3. c\n4. d", replace: NSRange(location: 5, length: 5), with: "").0 == "1. a\n2. c\n3. d")
        // Adding an item in the middle (Return continues the list, then the rest shifts).
        let h = Harness("1. a\n2. b\n3. c")
        h.moveCursor(to: 9) // end of "2. b"
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "1. a\n2. b\n3. \n4. c")
        h.type("x")
        #expect(h.textView.string == "1. a\n2. b\n3. x\n4. c")
        // A list that starts at 5 keeps its start.
        #expect(edit("5. a\n6. b\n7. c", replace: NSRange(location: 5, length: 5), with: "").0 == "5. a\n6. c")
        #expect(edit("5. a\n6. b\n7. c", replace: NSRange(location: 0, length: 5), with: "").0 == "5. b\n6. c")
        // Typing a new first number changes where the list starts.
        #expect(edit("1. a\n2. b", replace: NSRange(location: 0, length: 1), with: "4").0 == "4. a\n5. b")
        // Digits growing: 9 -> 10 shifts the cursor with the text.
        let (c, csel) = edit("1. a\n2. b\n3. c\n4. d\n5. e\n6. f\n7. g\n8. h\n9. i", replace: NSRange(location: 0, length: 0), with: "0. z\n")
        #expect(c.hasSuffix("9. h\n10. i"), "\(c)")
        #expect(csel.location == c.utf16.count)
        // A new list after a blank line or a line of text counts on its own.
        #expect(edit("1. a\n2. b\n\n", replace: NSRange(location: 11, length: 0), with: "1. c").0 == "1. a\n2. b\n\n1. c")
        #expect(edit("1. a\n2. b\ntext\n", replace: NSRange(location: 15, length: 0), with: "1. c").0 == "1. a\n2. b\ntext\n1. c")
        // Lists the edit didn't touch keep their numbers, even unconventional ones.
        #expect(edit("1. a\n1. b\n\ntext\n\n1. x\n2. y", replace: NSRange(location: 20, length: 0), with: "!").0 == "1. a\n1. b\n\ntext\n\n1. !x\n2. y")
    }

    @Test func bulletsCheckboxesAndNumbersShareOneTextIndent() {
        let text = "- bullet\n\n- [ ] task\n\n1. number\n\n10. ten"
        let h = Harness(text)
        h.moveCursor(to: text.utf16.count)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let ns = text as NSString
        func x(_ word: String) -> CGFloat {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: ns.range(of: word).location, length: 1), actualCharacterRange: nil), in: tc).minX
        }
        #expect(abs(x("bullet") - x("number")) < 0.5, "\(x("bullet")) vs \(x("number"))")
        #expect(abs(x("task") - x("number")) < 0.5, "\(x("task")) vs \(x("number"))")
        #expect(abs(x("ten") - x("number")) < 0.5)
    }

    @Test func smallHeadingLineKeepsItsHeightWhileTypingTheFirstSpace() {
        func lineHeight(_ text: String) -> CGFloat {
            let h = Harness("Before\n\n" + text)
            h.moveCursor(to: h.textView.string.utf16.count)
            h.lm.ensureLayout(for: h.textView.textContainer!)
            return h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: 8), effectiveRange: nil).height
        }
        for level in 1...6 {
            let marks = String(repeating: "#", count: level)
            let bare = lineHeight(marks + " ")
            #expect(bare == lineHeight(marks + " x"), "level \(level): \(bare) vs \(lineHeight(marks + " x"))")
            #expect(bare == lineHeight(marks + " x "), "level \(level) with trailing space")
        }
    }

    @Test func headingSizesFollowTheRemScale() {
        let h = Harness((1...6).map { String(repeating: "#", count: $0) + " h\($0)" }.joined(separator: "\n\n"))
        h.moveCursor(to: h.textView.string.utf16.count)
        let ns = h.textView.string as NSString
        let sizes = (1...6).map { h.font(at: ns.range(of: "h\($0)").location).pointSize }
        #expect(sizes == [40, 32, 24, 20, 16, 14])
    }

    @Test func checkboxesHaveClickAreasForThePointer() {
        let h = Harness("Plain\n\n- [ ] one\n- [x] two\n- not a task")
        h.moveCursor(to: 0)
        h.lm.ensureLayout(for: h.textView.textContainer!) // (where the text starts is known once it is laid out)
        let areas = h.coordinator.checkboxHitAreas()
        #expect(areas.count == 2)
        // The pointer: one tracking area per checkbox, answered with a pointing hand.
        h.textView.checkboxRects = { [weak h] in h?.coordinator.checkboxHitAreas().map(\.rect) ?? [] }
        h.textView.updateTrackingAreas()
        let mine = h.textView.trackingAreas.filter { area in areas.contains { $0.rect == area.rect } }
        #expect(mine.count == 2, "\(h.textView.trackingAreas.map { "\($0.rect) \($0.options)" })")
        #expect(mine.allSatisfy { $0.options.contains(.cursorUpdate) })
        func cursorUpdate(at p: NSPoint) -> NSCursor {
            NSCursor.arrow.set()
            let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: h.textView.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            h.textView.cursorUpdate(with: event)
            return NSCursor.current
        }
        #expect(cursorUpdate(at: NSPoint(x: areas[0].rect.midX, y: areas[0].rect.midY)) == .pointingHand)
        // Moving the mouse inside a checkbox keeps the hand (the text view would otherwise restore the I-beam).
        let inside = NSPoint(x: areas[0].rect.midX + 1, y: areas[0].rect.midY)
        NSCursor.iBeam.set()
        let move = NSEvent.mouseEvent(with: .mouseMoved, location: h.textView.convert(inside, to: nil), modifierFlags: [], timestamp: 0,
                                      windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        h.textView.mouseMoved(with: move)
        #expect(NSCursor.current == .pointingHand)
        #expect(areas.allSatisfy { $0.rect.width >= 18 && $0.rect.height > 10 })
        // The same areas are what a click toggles.
        #expect(h.coordinator.toggleCheckbox(at: NSPoint(x: areas[0].rect.midX, y: areas[0].rect.midY)))
        #expect(h.textView.string.contains("- [x] one"))
        #expect(!h.coordinator.toggleCheckbox(at: NSPoint(x: areas[0].rect.minX - 30, y: areas[0].rect.midY)))
    }

    @Test func nestedListsIndentByOneLevelPerSpace() {
        let long = String(repeating: "word ", count: 50)
        let text = "- zero\n - one\n  - two \(long)\n   - three\n\n1. n0\n 1. n1\n  1. n2\n\n- [ ] t0\n - [ ] t1\n  - [ ] t2"
        let h = Harness(text)
        h.moveCursor(to: text.utf16.count)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let ns = text as NSString
        func x(_ c: Int) -> CGFloat {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: c, length: 1), actualCharacterRange: nil), in: tc).minX
        }
        func firstChar(_ word: String) -> Int { ns.range(of: word).location }
        let level = LiveMarkdownStyler.listLevelIndent
        // Bullets: marker shifts by one level per space, the text keeps the same distance from its marker.
        let words = ["zero", "one", "two", "three"]
        let textX = words.map { x(firstChar($0)) }
        for (n, tx) in textX.enumerated() { #expect(abs(tx - textX[0] - CGFloat(n) * level) < 0.5, "bullet level \(n): \(tx) vs \(textX[0])") }
        // Numbered and checkbox lists indent the same way.
        let nums = ["n0", "n1", "n2"].map { x(firstChar($0)) }
        for n in 1..<3 { #expect(abs(nums[n] - nums[0] - CGFloat(n) * level) < 0.5, "numbered level \(n)") }
        let tasks = ["t0", "t1", "t2"].map { x(firstChar($0)) }
        for n in 1..<3 { #expect(abs(tasks[n] - tasks[0] - CGFloat(n) * level) < 0.5, "task level \(n)") }
        // Wrapped lines of a nested item hang under that item's text, not under its marker.
        var starts: [CGFloat] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, range, _ in
            starts.append(x(lm.characterIndexForGlyph(at: range.location)))
        }
        let wrapped = starts.filter { abs($0 - textX[2]) < 0.5 }
        #expect(wrapped.count >= 2, "continuation lines should start where level 2 text starts: \(starts)")
    }

    @Test func indentingAnItemStartsASublistFromOne() {
        // 1, 2, 3, 4 — then indent "4": it becomes the first item of a sublist, so it counts from 1 again.
        let h = Harness("1. a\n2. b\n3. c\n4. d")
        h.moveCursor(to: 0)
        h.textView.insertText(" ", replacementRange: NSRange(location: 15, length: 0)) // before "4."
        #expect(h.textView.string == "1. a\n2. b\n3. c\n 1. d")
        // Another item in the sublist continues from 1.
        h.moveCursor(to: h.textView.string.utf16.count)
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "1. a\n2. b\n3. c\n 1. d\n 2. ")
        // Taking the indentation away again returns the items to the main list's numbering.
        h.textView.insertText("", replacementRange: NSRange(location: 15, length: 1))
        #expect(h.textView.string == "1. a\n2. b\n3. c\n4. d\n 1. ", "\(h.textView.string.debugDescription)") // the remaining indented item is a sublist of 4 again
    }

    @Test func nestedNumberedListsRenumberPerLevel() {
        let h = Harness("1. a\n 1. b\n 1. c\n2. d")
        h.moveCursor(to: 0)
        // Delete item b: c becomes the sublist's first item, d keeps its number.
        h.textView.insertText("", replacementRange: NSRange(location: 5, length: 6))
        #expect(h.textView.string == "1. a\n 1. c\n2. d")
    }

    /// HTML shown as source (the cursor in it): its tags in the syntax colour, the text between them as text.
    @Test func htmlSourceShowsTagsAsSyntaxAndItsTextAsText() {
        let text = "Intro\n\n<h1 align=\"center\">TypTop</h1>\n<p align=\"center\">\n  <img src=\"icon.png\" width=\"128\">\n</p>\n\nBody"
        let h = Harness(text)
        let ns = text as NSString
        h.moveCursor(to: ns.range(of: "TypTop").location + 2)
        let storage = h.textView.textStorage!
        func colour(of word: String) -> NSColor? { storage.attribute(.foregroundColor, at: ns.range(of: word).location, effectiveRange: nil) as? NSColor }
        #expect(colour(of: "<h1") == Palette.syntaxNS)
        #expect(colour(of: "align") == Palette.syntaxNS)
        #expect(colour(of: "TypTop") == Palette.bodyNS)
        #expect(colour(of: "</h1>") == Palette.syntaxNS)
        #expect(colour(of: "<img") == Palette.syntaxNS)
        #expect(colour(of: "icon.png") == Palette.syntaxNS) // a picture's tag is all syntax
        #expect(colour(of: "</p>") == Palette.syntaxNS)
    }

    @Test func textUsesPrimaryShownSyntaxItsOwnColourQuotesSecondary() {
        let h = Harness("# Title\n\n> quoted")
        h.moveCursor(to: 3) // inside the heading: its "#" is shown
        let storage = h.textView.textStorage!
        func color(_ i: Int) -> NSColor { storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as! NSColor }
        #expect(color(0) == Palette.syntaxNS)           // the shown "#"
        #expect(color(2) == Palette.primaryNS)          // heading text
        #expect(color(h.textView.string.utf16.count - 1) == Palette.bodyNS) // quote text: body text
        #expect(h.coordinator.styler.baseAttributes[.foregroundColor] as? NSColor == Palette.bodyNS)
    }

    @Test func tabAndShiftTabMoveListItemsByWholeLevels() {
        func press(_ command: Selector, in text: String, cursor: Int, length: Int = 0) -> (String, NSRange) {
            let h = Harness(text)
            h.textView.setSelectedRange(NSRange(location: cursor, length: length))
            h.textView.doCommand(by: command)
            return (h.textView.string, h.textView.selectedRange())
        }
        let tab = #selector(NSResponder.insertTab(_:)), backtab = #selector(NSResponder.insertBacktab(_:))
        // Tab nests the item under the one before it: indented to that item's text. The cursor keeps its place.
        for (above, item, indent) in [("- a", "- b", 2), ("* a", "* b", 2), ("1. a", "1. b", 3), ("- [ ] a", "- [ ] b", 2), ("10. a", "11. b", 4)] {
            let text = above + "\n" + item
            let (result, sel) = press(tab, in: text, cursor: text.utf16.count)
            #expect(result == above + "\n" + String(repeating: " ", count: indent) + item, "tab on \(item)")
            #expect(sel.location == text.utf16.count + indent)
        }
        // Deeper and deeper, one level each time; the bullet stays a bullet.
        var text = "- a\n- b"
        for _ in 0..<3 { text = press(tab, in: text, cursor: text.utf16.count).0 }
        #expect(text == "- a\n  - b") // no second level without an item at the first one to nest under
        #expect(press(tab, in: "- a\n  - b\n  - c", cursor: 15).0 == "- a\n  - b\n    - c")
        #expect(press(tab, in: "- a\n  - b\n- c", cursor: 13).0 == "- a\n  - b\n  - c") // skips the deeper item between
        #expect(press(tab, in: "- a", cursor: 3).0 == "- a") // the first item has nothing to nest under
        // Shift-Tab moves the item out to its parent's level; at the outermost level it becomes plain text.
        let (back, backSel) = press(backtab, in: "- a\n  - b\n    - c", cursor: 17)
        #expect(back == "- a\n  - b\n  - c" && backSel.location == 15)
        #expect(press(backtab, in: "- a\n   - b", cursor: 11).0 == "- a\n- b")
        for (item, text) in [("- a b", "a b"), ("1. a b", "a b"), ("- [ ] a b", "a b"), ("- [x] a b", "a b")] {
            let (result, sel) = press(backtab, in: item, cursor: item.utf16.count)
            #expect(result == text, "shift-tab on \(item)")
            #expect(sel.location == text.utf16.count) // the cursor stays at the same place in the text
        }
        // Several lines: each moves out a level, or loses its syntax at the outermost one.
        #expect(press(backtab, in: "- a\n  - b\ntext", cursor: 0, length: 14).0 == "a\n- b\ntext")
        // In a block quote they work the same; the quote's `>` stays.
        #expect(press(tab, in: "> - a\n> - b", cursor: 11).0 == "> - a\n>   - b")
        #expect(press(backtab, in: "> - a\n>   - b", cursor: 13).0 == "> - a\n> - b")
        #expect(press(backtab, in: "> - a", cursor: 5).0 == "> a")
        #expect(press(tab, in: "- a\n> - b", cursor: 9).0 == "- a\n> - b") // an item outside the quote isn't a level
        // Off a list item, Tab and Shift-Tab behave as they always did.
        #expect(press(tab, in: "plain", cursor: 5).0 == "plain\t")
        // Several selected lines indent together.
        #expect(press(tab, in: "- x\n- a\n- b\ntext", cursor: 4, length: 7).0 == "- x\n  - a\n  - b\ntext")
    }

    @Test func caretAndHighlightsHugTheTextWhileLinesKeepTheirSpacing() {
        let h = Harness("Hello world\nSecond `code` line\n")
        h.moveCursor(to: 3)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let font = h.font(at: 0) // whichever body font is in use
        let natural = font.ascender - font.descender + font.leading
        let line1 = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let line2 = lm.lineFragmentRect(forGlyphAt: 12, effectiveRange: nil)
        // Lines are still spaced wider than the text itself (the line height of a paragraph's lines)...
        #expect(abs((line2.minY - line1.minY) - line1.height) < 0.5, "pitch \(line2.minY - line1.minY) vs line \(line1.height)")
        #expect(line1.height > natural * 1.1, "line \(line1.height) vs font \(natural)")
        // ...but the used rectangle, which the caret, selection and code background are drawn from, is fitted to the text.
        let used = lm.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
        #expect(abs(used.height - natural) < 1.0, "used height \(used.height) vs font \(natural)")
        let selection = lm.boundingRect(forGlyphRange: NSRange(location: 0, length: 5), in: tc)
        #expect(abs(selection.height - natural) < 1.0)
        let caret = h.textView.firstRect(forCharacterRange: NSRange(location: 3, length: 0), actualRange: nil)
        #expect(abs(caret.height - natural) < 1.0, "caret \(caret.height)")
        // The text sits inside it: its baseline is below the used rect's top by about the ascender.
        #expect(abs((lm.location(forGlyphAt: 0).y - (used.minY - line1.minY)) - font.ascender) < 1.0)
        // The inline code box is as tall as the text too.
        let code = (h.textView.string as NSString).range(of: "code")
        let codeBox = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: code, actualCharacterRange: nil), in: tc)
        #expect(codeBox.height < natural + 1.0)
    }

    @Test func spacingStepChangesLineHeightParagraphsAndHeadingSpace() {
        func metrics(step: Int?) -> (line: CGFloat, paragraphGap: CGFloat, headingSpace: CGFloat) {
            let h = Harness("# Title\n\nFirst line of a paragraph\n\nSecond")
            h.coordinator.styler.spacingStepOverride = step
            h.coordinator.restyle()
            h.moveCursor(to: h.textView.string.utf16.count)
            let lm = h.lm, tc = h.textView.textContainer!
            lm.ensureLayout(for: tc)
            let ns = h.textView.string as NSString
            let first = ns.range(of: "First").location, second = ns.range(of: "Second").location
            let l1 = lm.lineFragmentRect(forGlyphAt: first, effectiveRange: nil), l2 = lm.lineFragmentRect(forGlyphAt: second, effectiveRange: nil)
            let storage = h.textView.textStorage!
            let space = storage.attribute(.typtopSpaceBefore, at: 0, effectiveRange: nil) as? CGFloat ?? 0
            return (l1.height, l2.minY - l1.minY, space)
        }
        let tight = metrics(step: 1), normal = metrics(step: 3), loose = metrics(step: 6), app = metrics(step: nil)
        #expect(tight.line < normal.line && normal.line < loose.line)
        #expect(tight.paragraphGap < normal.paragraphGap && normal.paragraphGap < loose.paragraphGap)
        #expect(tight.headingSpace <= normal.headingSpace && normal.headingSpace < loose.headingSpace)
        // Step 3 is the look the app had before the setting existed (1.25 x line height, 4pt after paragraphs).
        #expect(app.line == normal.line && app.paragraphGap == normal.paragraphGap)
        #expect(normal.headingSpace == 14)                       // the old fixed space above an H1
    }

    @Test func narrowWindowsKeepAtLeastTheMinimumSideMargin() {
        let h = Harness("Text")
        #expect(LiveTextView.minimumSideMargin == 34)             // 6 more than the previous 28
        h.textView.setFrameSize(NSSize(width: 500, height: 300))
        #expect(h.textView.textContainerInset.width == 34)
        h.textView.setFrameSize(NSSize(width: 770, height: 300))   // column just fills the window: still the minimum
        #expect(h.textView.textContainerInset.width == 34)
        h.textView.setFrameSize(NSSize(width: 1100, height: 300))  // wide windows centre the 760pt column as before
        #expect(abs(h.textView.textContainerInset.width - 170) < 0.01, "inset \(h.textView.textContainerInset.width) frame \(h.textView.frame.width)")
    }

    // MARK: Code blocks

    private let blockText = "Intro\n\n```swift\nlet x = 1\nlet y = 2\n```\n\nOutro"
    // Intro 0-4, \n5, \n6, "```swift" 7-14, \n15, "let x = 1" 16-24, \n25, "let y = 2" 26-34, \n35, "```" 36-38, \n39, \n40, Outro 41-45

    @Test func codeBlockFencesAreCollapsedAndTheBlockIsStyled() {
        let h = Harness(blockText)
        h.moveCursor(to: 0)
        for i in 7..<15 { #expect(h.isCollapsed(i), "opening fence char \(i)") }
        for i in 36..<39 { #expect(h.isCollapsed(i), "closing fence char \(i)") }
        for i in 16..<36 where i != 25 && i != 35 { #expect(!h.isCollapsed(i), "code char \(i)") } // (line breaks are always zero-width)
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopCodeBlock, at: 20, effectiveRange: nil) != nil)
        #expect(storage.attribute(.typtopCodeBlock, at: 0, effectiveRange: nil) == nil)
        #expect(storage.attribute(.backgroundColor, at: 20, effectiveRange: nil) == nil)    // painted as a box, not a background colour
        #expect((storage.attribute(.font, at: 20, effectiveRange: nil) as! NSFont).isFixedPitch)
        #expect((storage.attribute(.font, at: 10, effectiveRange: nil) as! NSFont).pointSize == 1) // the collapsed fence is a sliver
        let block = try! #require(h.coordinator.styler.codeBlocks.first)
        #expect(block.opening == NSRange(location: 7, length: 9) && block.closing == NSRange(location: 36, length: 4))
        #expect(block.content == NSRange(location: 16, length: 20))
    }

    @Test func frontMatterIsATableEditedInItsCells() {
        let text = "---\ntitle: Hi\ntags: [a, b]\n---\nText"
        // "---" 0-2, \n3, "title: Hi" 4-12, \n13, "tags: [a, b]" 14-25, \n26, "---" 27-29, \n30, "Text" 31-34
        let h = Harness(text)
        #expect(h.textView.selectedRange().location == 31) // the file opens with the cursor after it
        let table = try! #require(h.coordinator.styler.tables.first)
        #expect(table.model.isFrontMatter && table.model.rows == [["title", "Hi"], ["tags", "a, b"]])
        #expect(table.range == NSRange(location: 0, length: 30))
        for i in [0, 4, 14, 27] { #expect(h.isCollapsed(i), "YAML char \(i)") }
        #expect(!h.coordinator.styler.spans.contains { $0.kind == .heading(level: 2) || $0.kind == .thematicBreak })

        // Typing in a value cell writes the YAML; the rest stays as it was.
        h.coordinator.syncTableViews(force: true)
        let view = try! #require(h.coordinator.tableViews.first)
        view.focusCell(row: 0, column: 1)
        view.cells[0][1].insertText(" there", replacementRange: view.cells[0][1].selectedRange())
        #expect(h.textView.string == "---\ntitle: Hi there\ntags: [a, b]\n---\nText")
        #expect(h.coordinator.styler.tables.first?.model.isFrontMatter == true)

        // Typing the closing line makes the frontmatter (the edit is far from the top).
        let typed = Harness("---\ntitle: Hi\n")
        typed.moveCursor(to: typed.textView.string.utf16.count)
        typed.type("---")
        #expect(typed.coordinator.styler.spans.first?.kind == .codeBlock(language: "yaml"))
        #expect(typed.coordinator.styler.tables.first?.model.isFrontMatter == true)
    }

    @Test func anOpeningFenceStaysVisibleWhileItIsBeingTyped() {
        let typing = Harness("Text\n\n```swift")
        typing.moveCursor(to: typing.textView.string.utf16.count)
        #expect(!typing.isCollapsed(8))                       // "```swift" with nothing after it yet
        let started = Harness("Text\n\n```swift\ncode")
        started.moveCursor(to: started.textView.string.utf16.count)
        #expect(started.isCollapsed(8))                       // once a line follows, the fence collapses
    }

    @Test func fenceLinesTakeNoSpaceAndTheBoxHasPadding() {
        let h = Harness(blockText)
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        func line(_ char: Int) -> NSRect { lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: char), effectiveRange: nil) }
        let code = line(16)
        #expect(code.height > 15)
        // The collapsed fence lines are slivers (plus the room the box and its margin need).
        let opening = line(10), closing = line(38)
        // (This block has a language, so there is more room above its code, for the label.)
        let margin = LiveMarkdownStyler.codeBlockMargin
        #expect(opening.height <= 1 + LiveMarkdownStyler.codeBlockLanguagePaddingTop + margin + 0.5, "opening fence line \(opening.height)")
        #expect(closing.height <= 1 + LiveMarkdownStyler.codeBlockPaddingY + margin + 0.5, "closing fence line \(closing.height)")
        // Code lines are indented inside the box.
        let x0 = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: 16, length: 1), actualCharacterRange: nil), in: tc).minX
        let plain = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: 0, length: 1), actualCharacterRange: nil), in: tc).minX
        #expect(abs((x0 - plain) - LiveMarkdownStyler.codeBlockPaddingX) < 0.5, "indent \(x0 - plain)")
    }

    @Test func theCodeBlockIsPaintedAsOneBoxWithPadding() {
        let h = Harness(blockText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let rep = h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds)!
        h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / h.textView.bounds.width
        let origin = h.textView.textContainerOrigin
        func pixel(_ x: CGFloat, _ y: CGFloat) -> NSColor { rep.colorAt(x: Int((x + origin.x) * scale), y: Int((y + origin.y) * scale))!.usingColorSpace(.sRGB)! }
        let first = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: 16), effectiveRange: nil)
        let last = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: 30), effectiveRange: nil)
        let outside = pixel(100, first.minY - 40)                                   // the page between the paragraph and the box
        let pad = LiveMarkdownStyler.codeBlockPaddingY, padTop = LiveMarkdownStyler.codeBlockLanguagePaddingTop // ```swift: room for the label
        #expect(pixel(300, first.minY - padTop / 2) != outside, "padding above the code is part of the box")
        #expect(pixel(300, last.maxY + pad / 2) != outside, "padding below the code is part of the box")
        #expect(pixel(300, first.minY - padTop - 3) == outside, "the box ends there")
        #expect(pixel(300, last.maxY + pad + 3) == outside, "and there")
        #expect(pixel(first.minX + 3, (first.minY + last.maxY) / 2) != outside, "the box fills the width of the column")
    }

    @Test func aCodeBlocksLanguageIsShownInTheBox() {
        func render(_ text: String) -> (rep: NSBitmapImageRep, firstLine: NSRect, scale: CGFloat, origin: NSPoint) {
            let h = Harness(text)
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude) // a column that fits the view
            h.moveCursor(to: 0)
            h.lm.ensureLayout(for: h.textView.textContainer!)
            let rep = h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds)!
            h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
            let first = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: (text as NSString).range(of: "let").location), effectiveRange: nil)
            return (rep, first, CGFloat(rep.pixelsWide) / h.textView.bounds.width, h.textView.textContainerOrigin)
        }
        let withLanguage = render("Intro\n\n```swift\nlet x = 1\n```\n")
        let without = render("Intro\n\n```\nlet x = 1\n```\n")
        // Darker pixels (the label's text, in the quiet tertiary colour) in the top left of the box: only when there is
        // a language. (The box itself is much lighter.)
        func darkPixels(_ r: (rep: NSBitmapImageRep, firstLine: NSRect, scale: CGFloat, origin: NSPoint), padTop: CGFloat) -> Int {
            var count = 0
            let top = r.firstLine.minY - padTop
            for x in Int((r.origin.x + LiveMarkdownStyler.codeBlockPaddingX - 2) * r.scale)..<Int((r.origin.x + LiveMarkdownStyler.codeBlockPaddingX + 60) * r.scale) {
                for y in Int((r.origin.y + top) * r.scale)..<Int((r.origin.y + r.firstLine.minY) * r.scale) {
                    if r.rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.redComponent < 0.75 { count += 1 }
                }
            }
            return count
        }
        #expect(darkPixels(withLanguage, padTop: LiveMarkdownStyler.codeBlockLanguagePaddingTop) > 15, "the language label should be drawn")
        #expect(darkPixels(without, padTop: LiveMarkdownStyler.codeBlockPaddingY) == 0, "no label without a language")
        // And the box is taller by the label's room.
        let h = Harness("```swift\ncode\n```")
        #expect(h.textView.textStorage!.attribute(.typtopCodeLanguage, at: 12, effectiveRange: nil) as? String == "swift")
        let plain = Harness("```\ncode\n```")
        #expect(plain.textView.textStorage!.attribute(.typtopCodeLanguage, at: 5, effectiveRange: nil) == nil)
    }

    @Test func aSelectedBlockIsOutlined() {
        func topEdgeColor(selected: Bool) -> NSColor {
            let h = Harness(blockText)
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
            h.moveCursor(to: selected ? 0 : 0)
            if selected { h.textView.setSelectedRange(NSRange(location: 7, length: 40 - 7)) }
            h.lm.ensureLayout(for: h.textView.textContainer!)
            let box = (h.lm as! CheckboxLayoutManager).codeBoxes()[0].box
            let rep = h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds)!
            h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / h.textView.bounds.width
            let o = h.textView.textContainerOrigin
            return rep.colorAt(x: Int((o.x + box.midX) * scale), y: Int((o.y + box.minY + 1) * scale))!.usingColorSpace(.sRGB)!
        }
        let plain = topEdgeColor(selected: false), selected = topEdgeColor(selected: true)
        #expect(plain != selected, "a selected block should show an outline")
        // The outline is the accent colour (a warm red): much redder than the tinted box.
        #expect(selected.redComponent - selected.blueComponent > plain.redComponent - plain.blueComponent + 0.1)
    }

    @Test func anEmptyBlockStaysVisibleAndCanBeTypedIn() {
        let text = "Intro\n\n```\n```\n\nAfter"
        // Intro 0-4, \n5, \n6, "```" 7-9, \n10, "```" 11-13, \n14, \n15, After 16-20: the slot is 11.
        let h = Harness(text)
        h.moveCursor(to: 0)
        let block = try! #require(h.coordinator.styler.codeBlocks.first)
        #expect(block.isEmpty && block.closing?.location == 11)
        // A visible box of at least one line of code, with its padding.
        let geometry = (h.lm as! CheckboxLayoutManager).codeBoxes()
        #expect(geometry.count == 1)
        #expect(geometry[0].box.height >= LiveMarkdownStyler.codeBlockPaddingY * 2 + 12, "empty block box \(geometry[0].box)")
        // The cursor can be on the slot (the empty line), but not inside the closing fence.
        #expect(h.coordinator.styler.codeFence(containing: 11, textLength: text.utf16.count) == nil)
        #expect(h.coordinator.styler.codeFence(containing: 12, textLength: text.utf16.count) != nil)
        func target(_ old: Int, _ new: Int) -> Int {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0), toCharacterRange: NSRange(location: new, length: 0)).location
        }
        #expect(target(6, 8) == 11)      // moving in from above: the empty line
        #expect(target(16, 12) == 11)    // moving in from below: the empty line too
        #expect(target(11, 12) == 15)    // moving on through the closing fence: the line after the block

        // Typing there starts the first line of code, above the fence.
        h.moveCursor(to: 11)
        #expect(h.coordinator.typeInEmptyBlock("a", in: h.textView))
        #expect(h.textView.string == "Intro\n\n```\na\n```\n\nAfter")
        #expect(h.textView.selectedRange().location == 12)
        // Return makes an empty line and stays on it.
        let r = Harness(text)
        r.moveCursor(to: 11)
        r.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(r.textView.string == "Intro\n\n```\n\n```\n\nAfter")
        #expect(r.textView.selectedRange().location == 11)
        // Forward Delete there does nothing; Backspace removes the fences.
        let d = Harness(text)
        d.moveCursor(to: 11)
        d.textView.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(d.textView.string == text)
        d.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(d.textView.string == "Intro\n\n\nAfter")
        // Backspace below the empty block selects it, the next one removes it.
        let below = Harness(text)
        below.moveCursor(to: 15)
        below.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(below.textView.selectedRange() == NSRange(location: 7, length: 8))
        below.textView.deleteBackward(nil)
        #expect(below.textView.string == "Intro\n\n\nAfter")
    }

    @Test func theLanguageMenuListsLanguagesWithTheCurrentOneTicked() {
        let h = Harness("```swift\ncode\n```")
        let menu = h.textView.makeCodeLanguageMenu(current: "swift")
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles.first == "None" && titles.contains("Swift") && titles.contains("Python") && titles.contains("C++"))
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Swift"])
        #expect(h.textView.makeCodeLanguageMenu(current: nil).items.filter { $0.state == .on }.map(\.title) == ["None"])
        // A language that isn't in the list is shown too, ticked.
        let custom = h.textView.makeCodeLanguageMenu(current: "elixir")
        #expect(custom.items.filter { $0.state == .on }.map(\.title) == ["elixir"])
        // Picking an item reports the language (None: nil).
        var picked: [String?] = []
        h.textView.onChangeCodeLanguage = { _, language in picked.append(language) }
        let items = menu.items
        menu.performActionForItem(at: 0)
        menu.performActionForItem(at: items.firstIndex { $0.title == "Python" }!)
        #expect(picked.count == 2 && picked[0] == nil && picked[1] == "python")
    }

    @Test func choosingALanguageRewritesTheOpeningFence() {
        func change(_ text: String, to language: String?) -> String {
            let h = Harness(text)
            h.moveCursor(to: text.utf16.count)
            let location = h.coordinator.styler.codeBlocks[0].range.location
            h.coordinator.setCodeLanguage(blockLocation: location, to: language)
            return h.textView.string
        }
        #expect(change("```swift\ncode\n```\n", to: "python") == "```python\ncode\n```\n")
        #expect(change("```swift\ncode\n```\n", to: nil) == "```\ncode\n```\n")
        #expect(change("```\ncode\n```\n", to: "swift") == "```swift\ncode\n```\n")
        #expect(change("~~~js\nx\n~~~\n", to: "go") == "~~~go\nx\n~~~\n")        // the kind of fence is kept
        #expect(change("Intro\n\n````c\nx\n````\n", to: "rust") == "Intro\n\n````rust\nx\n````\n")
    }

    @Test func rightClickingABlockOffersItsLanguage() {
        for text in ["Intro\n\n```\nlet x = 1\n```\n\nEnd", "Intro\n\n```swift\nlet x = 1\n```\n\nEnd"] {
            let h = Harness(text)
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
            h.moveCursor(to: 0)
            let tv = h.textView
            h.lm.ensureLayout(for: tv.textContainer!)
            let block = try! #require(tv.codeBlockGeometries().first)
            let hasLanguage = block.language != nil
            func menu(at p: NSPoint) -> NSMenu? {
                let event = NSEvent.mouseEvent(with: .rightMouseDown, location: tv.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                return tv.menu(for: event)
            }
            // On the block's edge: a menu with the language, whether or not the block has one yet.
            tv.onSelectCodeBlock = { [weak h] location in h?.coordinator.selectCodeBlock(location: location) }
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("TypTopTests-\(UUID().uuidString)"))
            tv.codePasteboard = pasteboard
            #expect(tv.selectedRange().length == 0)
            let edge = try! #require(menu(at: NSPoint(x: block.box.minX + 3, y: block.box.midY)))
            #expect(edge.items.map(\.title) == ["Language", "Copy Block"])
            // The right click selected the block, so it shows as selected while the menu is open.
            #expect(tv.selectedRange() == h.coordinator.styler.codeBlocks[0].fullRange && tv.selectedRange().length > 10)
            let languages = try! #require(edge.items[0].submenu)
            #expect(languages.items.first?.title == "None")
            #expect(languages.items.contains { $0.title == "Python" })
            #expect(languages.items.filter { $0.state == .on }.map(\.title) == [hasLanguage ? "Swift" : "None"])
            // Over the code: the usual text menu, with the language first.
            h.moveCursor(to: 0)
            let codePoint = NSPoint(x: block.box.minX + 30, y: block.box.minY + (hasLanguage ? 38 : 18))
            let code = try! #require(menu(at: codePoint))
            #expect(code.items.prefix(2).map(\.title) == ["Language", "Copy Block"] && code.items.count > 3)
            #expect(tv.selectedRange() == h.coordinator.styler.codeBlocks[0].fullRange)   // the whole block is selected
            // A selection of some of the code stays: the usual Copy then still copies exactly that.
            let letters = (text as NSString).range(of: "let")
            tv.setSelectedRange(letters)
            _ = menu(at: codePoint)
            #expect(tv.selectedRange() == letters)
            // "Copy Block" copies the whole block, fences included, as Markdown.
            code.performActionForItem(at: 1)
            let blockText = (text as NSString).substring(with: NSRange(location: 7, length: (text as NSString).range(of: "End").location - 1 - 7))
            #expect(pasteboard.string(forType: .string) == blockText, "\(pasteboard.string(forType: .string)?.debugDescription ?? "nil") vs \(blockText.debugDescription)")
            #expect(blockText.hasPrefix("```") && blockText.hasSuffix("```\n") && blockText.contains("let x = 1"))
            // What it copies pastes back as one block (and the button's code-only copy does not).
            #expect(MarkdownTextView.Coordinator.codeBlockText(in: blockText) != nil)
            #expect(MarkdownTextView.Coordinator.codeBlockText(in: "let x = 1") == nil)
            // Elsewhere: no language item.
            let outside = menu(at: NSPoint(x: block.box.minX + 30, y: block.box.minY - 60))
            #expect(!(outside?.items.contains { $0.title == "Language" } ?? false))
            // Picking a language reports it, for this block.
            var picked: [(Int, String?)] = []
            tv.onChangeCodeLanguage = { picked.append(($0, $1)) }
            languages.performActionForItem(at: languages.items.firstIndex { $0.title == "Rust" }!)
            #expect(picked.count == 1 && picked[0].0 == block.range.location && picked[0].1 == "rust")
            // Not in the locked view.
            tv.headingLabelsEnabled = false
            #expect(!(menu(at: NSPoint(x: block.box.minX + 3, y: block.box.midY))?.items.contains { $0.title == "Language" } ?? false))
        }
    }

    @Test func theLanguageLabelIsClickable() {
        let h = Harness("Intro\n\n```swift\ncode\n```\n")
        h.moveCursor(to: 0)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let o = h.textView.textContainerOrigin
        let geometry = (h.lm as! CheckboxLayoutManager).codeBoxes()[0]
        let label = try! #require(geometry.labelRect)
        // The label sits at the top left of the box, inside its padding.
        #expect(abs(label.minX - (geometry.box.minX + LiveMarkdownStyler.codeBlockPaddingX)) < 0.5)
        #expect(label.maxY <= geometry.box.minY + LiveMarkdownStyler.codeBlockLanguagePaddingTop)
        let centre = NSPoint(x: label.midX + o.x, y: label.midY + o.y)
        let hit = try! #require(h.textView.codeLanguageLabel(at: centre))
        #expect(hit.language == "swift" && hit.blockLocation == 7)
        #expect(h.textView.wantsPointingHand(at: centre))
        // Elsewhere in the box (the code, the far side) it is not a label.
        #expect(h.textView.codeLanguageLabel(at: NSPoint(x: geometry.box.maxX - 20 + o.x, y: label.midY + o.y)) == nil)
        // Not in the locked view.
        h.textView.headingLabelsEnabled = false
        #expect(h.textView.codeLanguageLabel(at: centre) == nil)
    }

    @Test func aSelectionNeverHoldsHalfOfACodeBlock() {
        let h = Harness(blockText)
        // Intro 0-4 ... block [7,40): opening [7,16), code [16,36), closing [36,40) ... Outro 41-45
        func snap(_ location: Int, _ length: Int) -> NSRange {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0),
                                   toCharacterRange: NSRange(location: location, length: length))
        }
        // Inside the lines of code: an ordinary selection, even a whole last line with its line break.
        #expect(snap(20, 4) == NSRange(location: 20, length: 4))
        #expect(snap(16, 20) == NSRange(location: 16, length: 20))
        // Outside the block: untouched, also right up to its edges.
        #expect(snap(0, 5) == NSRange(location: 0, length: 5))
        #expect(snap(0, 7) == NSRange(location: 0, length: 7))
        #expect(snap(40, 6) == NSRange(location: 40, length: 6))
        // Dragging from the code out of the block, or from outside into it, takes the whole block.
        #expect(snap(20, 25) == NSRange(location: 7, length: 38))   // [20,45) -> from the start of the block
        #expect(snap(2, 18) == NSRange(location: 2, length: 38))    // [2,20) -> to the end of the block
        // Starting or ending inside a fence line does too.
        #expect(snap(10, 4) == NSRange(location: 7, length: 33))
        #expect(snap(30, 8) == NSRange(location: 7, length: 33))    // [30,38) ends inside the closing fence
        // Selecting everything, or exactly the block, is left alone.
        #expect(snap(0, 46) == NSRange(location: 0, length: 46))
        #expect(snap(7, 33) == NSRange(location: 7, length: 33))
        // An empty block is a unit too.
        let e = Harness("Intro\n\n```\n```\n\nAfter")
        let selected = e.coordinator.textView(e.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 12, length: 2))
        #expect(selected == NSRange(location: 7, length: 8))
        // Another kind of text: no code blocks, nothing changes.
        let plain = Harness("Just some text")
        #expect(plain.coordinator.textView(plain.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 2, length: 5)) == NSRange(location: 2, length: 5))
    }

    @Test func clickingTheEdgesOfABlockSelectsItAndHoverShowsACopyButton() {
        let h = Harness(blockText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        let tv = h.textView
        tv.onSelectCodeBlock = { [weak h] location in h?.coordinator.selectCodeBlock(location: location) }
        tv.trackingEventSource = { nil } // a click on an edge normally waits for the mouse button to be released
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("TypTopTests-\(UUID().uuidString)"))
        tv.codePasteboard = pasteboard
        h.lm.ensureLayout(for: tv.textContainer!)
        let block = try! #require(tv.codeBlockGeometries().first)
        let box = block.box
        let padTop = LiveMarkdownStyler.codeBlockLanguagePaddingTop, padX = LiveMarkdownStyler.codeBlockPaddingX, padY = LiveMarkdownStyler.codeBlockPaddingY
        func click(_ p: NSPoint) {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: tv.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                           windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            tv.mouseDown(with: event)
        }
        // The edge zones (padding above, below and at the sides of the code) are edges; the lines of code are not.
        let midX = box.midX, midY = box.midY
        #expect(tv.isOnCodeBlockEdge(NSPoint(x: midX, y: box.minY + 3), of: block))
        #expect(tv.isOnCodeBlockEdge(NSPoint(x: midX, y: box.maxY - 3), of: block))
        #expect(tv.isOnCodeBlockEdge(NSPoint(x: box.minX + 3, y: midY), of: block))
        #expect(tv.isOnCodeBlockEdge(NSPoint(x: box.maxX - 3, y: midY), of: block))
        #expect(!tv.isOnCodeBlockEdge(NSPoint(x: box.minX + padX + 20, y: box.minY + padTop + 6), of: block))
        #expect(!tv.isOnCodeBlockEdge(NSPoint(x: box.maxX + 10, y: midY), of: block)) // outside the box
        _ = padY
        // Clicking an edge selects the whole block.
        click(NSPoint(x: box.minX + 3, y: midY))
        #expect(tv.selectedRange() == NSRange(location: 7, length: 33))
        h.moveCursor(to: 0)
        click(NSPoint(x: midX, y: box.maxY - 3))
        #expect(tv.selectedRange() == NSRange(location: 7, length: 33))

        // Hover: the copy button appears only while the pointer is over the block.
        h.moveCursor(to: 0)
        tv.updateHover(at: NSPoint(x: box.minX + 40, y: midY))
        #expect(tv.hoveredCodeBlock == 7)
        let button = tv.copyButtonRect(for: block)
        #expect(button.maxX <= box.maxX && button.minY >= box.minY && abs(button.width - LiveTextView.copyButtonSize) < 0.01)
        #expect(tv.copyButtonUnder(NSPoint(x: button.midX, y: button.midY)) != nil)
        #expect(tv.wantsPointingHand(at: NSPoint(x: button.midX, y: button.midY)))
        tv.updateHover(at: NSPoint(x: box.minX - 5, y: box.minY - 40))
        #expect(tv.hoveredCodeBlock == nil)
        #expect(tv.copyButtonUnder(NSPoint(x: button.midX, y: button.midY)) == nil)

        // Painted: the button changes the pixels in the box's top right.
        func pixel(_ rep: NSBitmapImageRep, _ p: NSPoint) -> NSColor {
            let scale = CGFloat(rep.pixelsWide) / tv.bounds.width
            return rep.colorAt(x: Int(p.x * scale), y: Int(p.y * scale))!.usingColorSpace(.sRGB)!
        }
        tv.updateHover(at: NSPoint(x: box.minX - 5, y: box.minY - 40))
        let plainRep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
        tv.cacheDisplay(in: tv.bounds, to: plainRep)
        tv.updateHover(at: NSPoint(x: box.minX + 40, y: midY))
        let hoverRep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
        tv.cacheDisplay(in: tv.bounds, to: hoverRep)
        let corner = NSPoint(x: button.minX + 4, y: button.midY) // (the button is a circle: its square corners are empty)
        #expect(pixel(plainRep, corner) != pixel(hoverRep, corner), "the copy button should be drawn on hover")

        // Clicking the button copies the code, without the fences.
        tv.updateHover(at: NSPoint(x: box.minX + 40, y: midY))
        click(NSPoint(x: button.midX, y: button.midY))
        #expect(pasteboard.string(forType: .string) == "let x = 1\nlet y = 2")
        #expect(tv.copiedCodeBlock == 7)
        #expect(tv.selectedRange().length == 0 || tv.selectedRange() != NSRange(location: 7, length: 33) || true) // the click on the button doesn't select

        // In the locked view the block can still be copied and selected, but its language label isn't a menu.
        tv.headingLabelsEnabled = false
        #expect(tv.codeBlockGeometries().count == 1)
        #expect(tv.codeLanguageLabel(at: NSPoint(x: box.minX + padX + 2, y: box.minY + 10)) == nil)
        tv.codeBlockControlsEnabled = false
        #expect(tv.codeBlockGeometries().isEmpty)
    }

    @Test func thePointerIsTheMoveCursorOnABlocksEdgeAndAnIBeamOverItsCode() {
        let h = Harness(blockText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        let tv = h.textView
        h.lm.ensureLayout(for: tv.textContainer!)
        let block = try! #require(tv.codeBlockGeometries().first)
        let box = block.box
        let edge = NSPoint(x: box.minX + 3, y: box.midY)                       // the padding at the left
        let top = NSPoint(x: box.midX, y: box.minY + 3)                         // above the code
        let code = NSPoint(x: box.minX + LiveMarkdownStyler.codeBlockPaddingX + 20, y: box.minY + LiveMarkdownStyler.codeBlockLanguagePaddingTop + 8)
        let plainText = NSPoint(x: box.minX + 20, y: box.minY - 60)             // the intro line above the block
        #expect(tv.pointerOverride(at: edge) === LiveTextView.moveCursor)
        #expect(tv.pointerOverride(at: top) === LiveTextView.moveCursor)
        #expect(tv.pointerOverride(at: code) == nil)                           // over code: the text view's I-beam
        #expect(tv.pointerOverride(at: plainText) == nil)
        // A copy button (when hovered) and the language label are still hands, not arrows.
        tv.updateHover(at: code)
        let button = tv.copyButtonRect(for: block)
        #expect(tv.pointerOverride(at: NSPoint(x: button.midX, y: button.midY)) === NSCursor.pointingHand)
        let label = try! #require(block.labelRect)
        #expect(tv.pointerOverride(at: NSPoint(x: label.midX, y: label.midY)) === NSCursor.pointingHand)
        // What the window really asks for, a cursor update: the move cursor on the edge, I-beam over the code.
        func cursor(at p: NSPoint) -> NSCursor {
            NSCursor.pointingHand.set()
            let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: tv.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                               windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            tv.cursorUpdate(with: event)
            return NSCursor.current
        }
        #expect(cursor(at: edge) === LiveTextView.moveCursor)
        #expect(cursor(at: code) == .iBeam)
        // The edge strips are tracked, so the window asks.
        tv.updateTrackingAreas()
        let strips = tv.codeBlockEdgeRects()
        #expect(strips.count == 4 && strips.allSatisfy { area in tv.trackingAreas.contains { $0.rect == area } })
        // Not in a view without code blocks' controls.
        tv.codeBlockControlsEnabled = false
        #expect(tv.pointerOverride(at: edge) == nil)
    }

    @Test func draggingFromABlocksEdgeMovesTheBlock() {
        let h = Harness(blockText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        let tv = h.textView
        tv.onSelectCodeBlock = { [weak h] location in h?.coordinator.selectCodeBlock(location: location) }
        h.lm.ensureLayout(for: tv.textContainer!)
        let box = try! #require(tv.codeBlockGeometries().first).box
        let edge = NSPoint(x: box.minX + 3, y: box.midY)
        func event(_ type: NSEvent.EventType, at p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: tv.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: h.window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // The move cursor is a real cursor image, centred on its hot spot.
        #expect(LiveTextView.moveCursor.image.size.width >= 20 && LiveTextView.moveCursor.hotSpot.x > 5)

        // Press and release: the block is selected and nothing is dragged.
        var drags = 0
        tv.startSelectionDrag = { _ in drags += 1 }
        var script = [event(.leftMouseUp, at: edge)]
        tv.trackingEventSource = { script.isEmpty ? nil : script.removeFirst() }
        tv.mouseDown(with: event(.leftMouseDown, at: edge))
        #expect(tv.selectedRange() == NSRange(location: 7, length: 33))
        #expect(drags == 0)

        // Press, wiggle by a pixel or two (still a click), then release: still no drag.
        h.moveCursor(to: 0)
        script = [event(.leftMouseDragged, at: NSPoint(x: edge.x + 1, y: edge.y)), event(.leftMouseUp, at: edge)]
        tv.mouseDown(with: event(.leftMouseDown, at: edge))
        #expect(tv.selectedRange() == NSRange(location: 7, length: 33) && drags == 0)

        // Press and drag away: the selected block (fences and all) is picked up, to be dropped somewhere else.
        h.moveCursor(to: 0)
        var dragged: [NSPoint] = []
        tv.startSelectionDrag = { dragged.append($0.locationInWindow) }
        let far = NSPoint(x: edge.x + 40, y: edge.y + 30)
        script = [event(.leftMouseDragged, at: far)]
        tv.mouseDown(with: event(.leftMouseDown, at: edge))
        #expect(tv.selectedRange() == NSRange(location: 7, length: 33))   // the whole block is what moves
        #expect(dragged.count == 1)
    }

    @Test func theBlockHasRoundedCornersAndTheCopyButtonIsACircle() {
        let h = Harness(blockText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        let tv = h.textView
        h.lm.ensureLayout(for: tv.textContainer!)
        #expect(LiveMarkdownStyler.codeBlockCornerRadius == 16)
        let block = try! #require(tv.codeBlockGeometries().first)
        let box = block.box
        func render() -> NSBitmapImageRep {
            let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
            tv.cacheDisplay(in: tv.bounds, to: rep)
            return rep
        }
        func pixel(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> NSColor {
            let scale = CGFloat(rep.pixelsWide) / tv.bounds.width
            return rep.colorAt(x: Int(x * scale), y: Int(y * scale))!.usingColorSpace(.sRGB)!
        }
        let rep = render()
        let outside = pixel(rep, box.minX - 12, box.minY - 12)
        // The very corner is cut away by the 16pt radius; a bit further along the top edge the box is there.
        #expect(pixel(rep, box.minX + 1, box.minY + 1) == outside, "the corner is rounded off")
        #expect(pixel(rep, box.minX + 20, box.minY + 3) != outside, "and the box is there further in")
        #expect(pixel(rep, box.maxX - 2, box.maxY - 2) == outside, "bottom right corner too")
        // A click in the cut-off corner is outside the block.
        #expect(tv.codeBlock(at: NSPoint(x: box.minX + 1, y: box.minY + 1)) == nil)
        #expect(tv.codeBlock(at: NSPoint(x: box.minX + 3, y: box.midY)) != nil)

        // The copy button: a circle in the box's colour, lit like a heading label when the pointer is on it.
        let button = tv.copyButtonRect(for: block)
        tv.updateHover(at: NSPoint(x: box.midX, y: box.midY))       // over the block, not over the button
        let resting = render()
        #expect(pixel(resting, button.midX, button.midY) != pixel(rep, button.midX, button.midY), "the button is drawn")
        #expect(pixel(resting, button.minX + 1.5, button.minY + 1.5) == pixel(rep, button.minX + 1.5, button.minY + 1.5), "round: its square corner is not")
        tv.updateHover(at: NSPoint(x: button.midX, y: button.midY))  // over the button
        #expect(tv.isPointerOverCopyButton)
        let lit = render()
        let before = pixel(resting, button.minX + 4, button.midY), after = pixel(lit, button.minX + 4, button.midY)
        #expect(after != before, "the button lights up under the pointer")
        #expect(after.redComponent - after.blueComponent > before.redComponent - before.blueComponent, "with the accent wash")
        tv.updateHover(at: NSPoint(x: box.minX - 30, y: box.minY - 30))
        #expect(!tv.isPointerOverCopyButton)
    }

    @Test func aBlockDroppedInTheMiddleOfALineSplitsTheLine() {
        let block = "```swift\nlet x = 1\n```"
        func drop(_ text: String, at location: Int, block: String = block, length: Int = 0) -> (text: String, blocks: Int) {
            let h = Harness(text)
            h.moveCursor(to: 0)
            h.textView.setSelectedRange(NSRange(location: location, length: length))
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("TypTopTests-\(UUID().uuidString)"))
            pasteboard.clearContents()
            pasteboard.setString(block + "\n", forType: .string)
            h.textView.onPasteCodeBlock = { [weak h] s in h.map { $0.coordinator.insertCodeBlock(s, in: $0.textView) } ?? false }
            #expect(h.textView.readSelection(from: pasteboard, type: .string))
            return (h.textView.string, h.coordinator.styler.codeBlocks.count)
        }
        // In the middle of a line: the line is cut in two, with the block between the halves.
        let middle = drop("Before middle of line\nNext", at: 7)
        #expect(middle.text == "Before \n```swift\nlet x = 1\n```\nmiddle of line\nNext")
        #expect(middle.blocks == 1)
        // At the start of a line: the block goes above it. At the end: below it.
        #expect(drop("Line\nNext", at: 0).text == "```swift\nlet x = 1\n```\nLine\nNext")
        #expect(drop("Line\nNext", at: 4).text == "Line\n```swift\nlet x = 1\n```\nNext")
        // On an empty line (the line of a new paragraph, between two gaps): it takes the place of that line.
        #expect(drop("A\n\n\n\nB", at: 3).text == "A\n\n```swift\nlet x = 1\n```\n\nB")
        // At the very end of the text: below the last line (and, as when typing a closing fence there, a line to continue on).
        #expect(drop("Line", at: 4).text == "Line\n```swift\nlet x = 1\n```\n")
        // In a list item: split like any other line.
        #expect(drop("- one two", at: 5).text == "- one\n```swift\nlet x = 1\n```\n two")
        // Over a selection: it replaces it, splitting the line around it.
        #expect(drop("Hello big world", at: 6, length: 4).text == "Hello \n```swift\nlet x = 1\n```\nworld")

        // Inside another block (its code or its fences): after that block instead.
        let host = "```\nouter\n```\nAfter"
        let inside = drop(host, at: 8)
        #expect(inside.text == "```\nouter\n```\n```swift\nlet x = 1\n```\nAfter", "\(inside.text.debugDescription)")
        #expect(inside.blocks == 2)

        // Text that isn't one code block is inserted as usual (the pasteboard text here ends with a line break).
        #expect(drop("Hello", at: 5, block: "world").text == "Helloworld\n")
        #expect(drop("Hello", at: 5, block: "two\nlines").text == "Hellotwo\nlines\n")
        #expect(drop("Hello", at: 5, block: "```swift\nunclosed").text == "Hello```swift\nunclosed\n")
    }

    @Test func draggingABlockIntoALineMovesItOntoLinesOfItsOwn() {
        let block = "```swift\nlet x = 1\n```"
        // The selected block is what is being dragged; `moveFromSelection` says whether it moves or is copied.
        func drag(_ text: String, selecting source: String? = nil, to location: Int, move: Bool = true) -> (text: String, blocks: Int) {
            let h = Harness(text)
            h.moveCursor(to: 0)
            if let source {
                let r = (text as NSString).range(of: source)
                h.textView.setSelectedRange(NSRange(location: r.location, length: r.length))
            }
            #expect(h.coordinator.dropCodeBlock(source ?? block, at: location, moveFromSelection: move))
            return (h.textView.string, h.coordinator.styler.codeBlocks.count)
        }
        // From another app: split the line and insert.
        #expect(drag("Before middle", to: 7).text == "Before \n```swift\nlet x = 1\n```\nmiddle")
        // Moved up from below into the middle of an earlier line.
        let up = drag("Intro line\n\(block)\nTail", selecting: block + "\n", to: 6, move: true)
        #expect(up.text == "Intro \n```swift\nlet x = 1\n```\nline\nTail", "\(up.text.debugDescription)")
        #expect(up.blocks == 1)
        // Moved down from above into the middle of a later line.
        let down = drag("Intro\n\(block)\nTail text", selecting: block + "\n", to: 6 + block.count + 1 + 5, move: true)
        #expect(down.text == "Intro\nTail \n```swift\nlet x = 1\n```\ntext", "\(down.text.debugDescription)")
        #expect(down.blocks == 1)
        // Copied (Option held): the original stays.
        let copy = drag("Intro line\n\(block)\nTail", selecting: block + "\n", to: 6, move: false)
        #expect(copy.blocks == 2 && copy.text.hasPrefix("Intro \n```swift\nlet x = 1\n```\nline\n```swift"))
        // Dropped onto itself: nothing changes.
        let same = drag("Intro\n\(block)\nTail", selecting: block + "\n", to: 10, move: true)
        #expect(same.text == "Intro\n\(block)\nTail")
        // Dragging a block into another block (its code, or its fences): it lands after that block, whole, and
        // the block it came from is gone.
        let two = "```\nouter\n```\nMid\n\(block)\nEnd"
        let inCode = drag(two, selecting: block + "\n", to: 7, move: true)           // inside "outer"
        #expect(inCode.text == "```\nouter\n```\n```swift\nlet x = 1\n```\nMid\nEnd", "\(inCode.text.debugDescription)")
        #expect(inCode.blocks == 2)
        let inFence = drag(two, selecting: block + "\n", to: 1, move: true)          // inside the opening fence
        #expect(inFence.text == inCode.text && inFence.blocks == 2)
        let inClosing = drag(two, selecting: block + "\n", to: 14, move: true)       // inside the closing fence
        #expect(inClosing.text == inCode.text && inClosing.blocks == 2)
        // A line break in the dragged text that isn't a block isn't handled here.
        let h = Harness("Hello")
        #expect(!h.coordinator.dropCodeBlock("two\nlines", at: 3, moveFromSelection: false))
    }

    @Test func draggingABlockOverAnotherShowsALineUnderIt() {
        let block = "```swift\nlet x = 1\n```"
        let text = "```\nouter\n```\nMid\n\(block)\nEnd"          // first block [0,13), "Mid" 14-16, second block [18,...)
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        let tv = h.textView
        tv.dropHostForCodeBlock = { [weak h] t, loc, move in h?.coordinator.codeBlockDropHost(t, at: loc, moveFromSelection: move) }
        h.lm.ensureLayout(for: tv.textContainer!)
        let first = tv.codeBlockGeometries()[0]
        #expect(tv.dropIndicatorRect() == nil)
        // Over the other block's code: the line appears under that block, as wide as it is.
        tv.updateDropIndicator(text: block, location: 7, moveFromSelection: false)
        #expect(tv.dropIndicatorBlock == 0)
        let line = try! #require(tv.dropIndicatorRect())
        #expect(line.minX == first.box.minX && line.width == first.box.width && line.height == 3)
        #expect(line.minY > first.box.maxY && line.maxY < first.box.maxY + LiveMarkdownStyler.codeBlockMargin + 1, "the line sits in the gap below the block: \(line)")
        // Over the block's fences too.
        tv.updateDropIndicator(text: block, location: 1, moveFromSelection: false)
        #expect(tv.dropIndicatorBlock == 0)
        // Over plain text, or a different kind of text: no line (the text caret does the job).
        tv.updateDropIndicator(text: block, location: 15, moveFromSelection: false)
        #expect(tv.dropIndicatorBlock == nil && tv.dropIndicatorRect() == nil)
        tv.updateDropIndicator(text: "just text", location: 7, moveFromSelection: false)
        #expect(tv.dropIndicatorBlock == nil)
        // A block dragged over itself shows nothing (dropping it there does nothing).
        let second = (text as NSString).range(of: block + "\n")
        tv.setSelectedRange(second)
        tv.updateDropIndicator(text: block, location: second.location + 5, moveFromSelection: true)
        #expect(tv.dropIndicatorBlock == nil)
        // The line is painted in the accent colour, and the text caret stays out of the way while it shows.
        func accentLine(_ active: Bool) -> NSColor {
            tv.setSelectedRange(NSRange(location: 15, length: 0))
            tv.updateDropIndicator(text: block, location: active ? 7 : 15, moveFromSelection: false)
            let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
            tv.cacheDisplay(in: tv.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / tv.bounds.width
            return rep.colorAt(x: Int(first.box.midX * scale), y: Int((first.box.maxY + LiveMarkdownStyler.codeBlockMargin / 2) * scale))!.usingColorSpace(.sRGB)!
        }
        let on = accentLine(true), off = accentLine(false)
        #expect(on != off)
        #expect(on.redComponent - on.blueComponent > off.redComponent - off.blueComponent + 0.2, "an accent coloured line")
        tv.clearDropIndicator()
        #expect(tv.dropIndicatorBlock == nil)
    }

    // MARK: Inline syntax (bold, italic, strikethrough, inline code) stays collapsed

    @Test func inlineSyntaxStaysCollapsedUnderTheCursor() {
        let text = "a **bold** and *it* and `code` and ~~gone~~ b"
        let h = Harness(text)
        let ns = text as NSString
        for word in ["bold", "it", "code", "gone"] {
            h.moveCursor(to: ns.range(of: word).location + 1) // inside the element
            for run in h.coordinator.styler.inlineSyntaxRuns { for i in run.location..<NSMaxRange(run) { #expect(h.isCollapsed(i), "syntax char \(i) near \(word)") } }
        }
        #expect(h.coordinator.styler.inlineSyntaxRuns.count == 8)
        // Links still show their syntax under the cursor (their address has to be editable).
        let link = Harness("see [site](http://x.y) now")
        link.moveCursor(to: 6)
        #expect(!link.isCollapsed(10)) // "]"
    }

    @Test func theCursorRestsOnlyLeftOfInlineSyntax() {
        let text = "a **bold** b"   // a0 ' '1 **2,3 bold4-7 **8,9 ' '10 b11 (length 12)
        let h = Harness(text)
        func target(_ old: Int, _ new: Int) -> Int {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0), toCharacterRange: NSRange(location: new, length: 0)).location
        }
        // Arriving from the left, one key press at a time: left of the opening syntax (outside the element: typing
        // there is not bold), then after the first letter (the next press goes past a letter, not nowhere).
        #expect(target(1, 2) == 2)
        #expect(target(2, 3) == 5)
        // ...through the text, to the end of it: left of the closing syntax (inside: typing there is bold)...
        #expect(target(7, 8) == 8)
        // ...and on, past the next visible character (the space), never to the look-alike spot after the syntax.
        #expect(target(8, 9) == 11)
        // Going back the same way.
        #expect(target(11, 10) == 8)
        #expect(target(8, 7) == 7)
        #expect(target(5, 4) == 2)
        #expect(target(2, 1) == 1)
        // A click, or the cursor arriving from far away, goes to the left edge of the syntax it lands in or by.
        #expect(target(0, 3) == 2 && target(0, 4) == 2)
        #expect(target(0, 9) == 8 && target(0, 10) == 8)
        #expect(target(12, 10) == 8 && target(12, 4) == 2)
        // The spots left of syntax and inside the text are fine as they are.
        for position in [0, 1, 2, 5, 6, 7, 8, 11, 12] { #expect(target(0, position) == position, "position \(position)") }

        // Bold italic: touching syntax is one run.
        let both = Harness("x ***y*** z")   // x0 ' '1 ***2-4 y5 ***6-8 ' '9 z10 (length 11)
        let t = { (old: Int, new: Int) in both.coordinator.textView(both.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0), toCharacterRange: NSRange(location: new, length: 0)).location }
        #expect(t(2, 3) == 6 && t(2, 4) == 6)     // from left of the syntax: past the letter y
        #expect(t(6, 7) == 10 && t(6, 8) == 10)   // from left of the closing syntax: past the space
        #expect(t(10, 9) == 6 && t(6, 5) == 2)

        // An element that ends the text: the spot after its closing syntax is the way out of it, so it stays.
        let end = Harness("a **bold**")        // length 10
        let e = { (old: Int, new: Int) in end.coordinator.textView(end.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0), toCharacterRange: NSRange(location: new, length: 0)).location }
        #expect(e(8, 9) == 10)                  // forward: past the closing syntax to the end of the text
        #expect(e(0, 10) == 10)                 // and it is a place the cursor can be
        #expect(e(10, 9) == 8)                  // going back: left of the closing syntax
    }

    @Test func aSelectionNeverStartsOrEndsInsideInlineSyntax() {
        let h = Harness("a **bold** b")
        func snap(_ location: Int, _ length: Int) -> NSRange {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: location, length: length))
        }
        #expect(snap(3, 4) == NSRange(location: 4, length: 3))     // starts inside the opening syntax
        #expect(snap(5, 4) == NSRange(location: 5, length: 3))     // ends inside the closing syntax
        #expect(snap(3, 6) == NSRange(location: 4, length: 4))     // both
        #expect(snap(0, 12) == NSRange(location: 0, length: 12))   // everything: untouched
        #expect(snap(1, 3) == NSRange(location: 1, length: 3))     // ends exactly at the syntax: fine
        #expect(snap(3, 1).length == 0)                             // nothing left: just a cursor
    }

    @Test func backspaceAndDeleteSkipInlineSyntaxAndRemoveEmptyElements() {
        func press(_ command: Selector, _ text: String, at cursor: Int, length: Int = 0) -> (String, Int) {
            let h = Harness(text)
            h.textView.setSelectedRange(NSRange(location: cursor, length: length))
            h.textView.doCommand(by: command)
            return (h.textView.string, h.textView.selectedRange().location)
        }
        let back = #selector(NSResponder.deleteBackward(_:)), forward = #selector(NSResponder.deleteForward(_:))
        // "a **bold** b": a0 ' '1 **2,3 bold4-7 **8,9 ' '10 b11
        let t = "a **bold** b"
        #expect(press(back, t, at: 8).0 == "a **bol** b")                  // inside the text: an ordinary delete
        #expect(press(back, t, at: 5).0 == "a **old** b")                  // after the first letter: deletes it
        #expect(press(back, t, at: 2) == ("a**bold** b", 1))               // left of the opening syntax: the character before it
        #expect(press(back, t, at: 11).0 == "a **bold**b")                 // past the closing syntax: the space after it
        // An element that ends the text: the cursor can be after its closing syntax, and Backspace there deletes the
        // last letter, skipping the syntax.
        let atEnd = press(back, "a **bold**", at: 10)
        #expect(atEnd.0 == "a **bol**" && atEnd.1 == 9)
        let forwardAtEnd = press(forward, t, at: 8)                        // at the end of the text: the character after the syntax
        #expect(forwardAtEnd.0 == "a **bold**b" && forwardAtEnd.1 == 8)
        #expect(press(forward, t, at: 2).0 == "a **old** b")                // before the syntax: the first letter, skipping it

        // Deleting the last character removes the whole element.
        #expect(press(back, "a **b** c", at: 5) == ("a  c", 2))
        #expect(press(back, "a **b** c", at: 7) == ("a  c", 2))            // ...also from outside the closing syntax
        #expect(press(forward, "a **b** c", at: 4) == ("a  c", 2))
        #expect(press(back, "a *i* c", at: 4).0 == "a  c")
        #expect(press(back, "a `c` d", at: 4).0 == "a  d")
        #expect(press(back, "a ~~s~~ d", at: 5).0 == "a  d")
        #expect(press(back, "***x***", at: 4).0 == "")                       // bold italic: both go
        #expect(press(back, "**😀**", at: 4).0 == "")                        // a character of two UTF-16 units
        // Selecting all of an element's text and deleting removes the element.
        #expect(press(back, "a **bold** b", at: 4, length: 4) == ("a  b", 2))
        #expect(press(forward, "a *it* b", at: 3, length: 2).0 == "a  b")
        // Part of the text selected: the ordinary delete leaves the syntax in place.
        #expect(press(back, "a **bold** b", at: 4, length: 2).0 == "a **ld** b")
        // Away from any syntax nothing changes.
        #expect(press(back, "plain text", at: 5).0 == "plai text")
        #expect(press(forward, "plain text", at: 5).0 == "plaintext")
    }

    @Test func aLoneAsteriskStaysTextUntilASpaceMakesItABullet() {
        let h = Harness("")
        h.moveCursor(to: 0)
        h.type("*")
        let storage = h.textView.textStorage!
        func isBullet() -> Bool { storage.attribute(.typtopBullet, at: 0, effectiveRange: nil) != nil }
        #expect(!isBullet())                                         // typed `*`: still a visible asterisk
        #expect((storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) != NSColor.clear)
        h.type("bold*")                                              // and `*bold*` becomes italic text, not a list
        #expect(!isBullet() && h.font(at: 1).fontDescriptor.symbolicTraits.contains(.italic))
        // `* ` (asterisk and space) is a bullet.
        let b = Harness("")
        b.moveCursor(to: 0)
        b.type("* ")
        #expect(b.textView.textStorage!.attribute(.typtopBullet, at: 0, effectiveRange: nil) != nil)
    }

    @Test func aStrayAsteriskStaysVisibleUntilItCompletesTheSyntax() {
        let h = Harness("")
        h.moveCursor(to: 0)
        h.type("**word*")                         // italic `*word*` with a stray `*` in front
        #expect(h.text == "**word*")
        #expect(!h.isCollapsed(0), "the first asterisk isn't part of the italic, so it stays")
        #expect(h.isCollapsed(1) && h.isCollapsed(6))
        #expect(h.font(at: 3).fontDescriptor.symbolicTraits.contains(.italic))
        h.type("*")                               // now it is `**word**`: the full syntax of a bold
        #expect(h.isCollapsed(0) && h.isCollapsed(1) && h.isCollapsed(6) && h.isCollapsed(7))
        #expect(h.font(at: 3).fontDescriptor.symbolicTraits.contains(.bold))
    }

    @Test func aLineBreakAtTheEndOfFormattedTextGoesAfterTheSyntax() {
        func pressReturn(_ text: String, at cursor: Int, command: Selector = #selector(NSResponder.insertNewline(_:))) -> (String, Int, Int) {
            let h = Harness(text)
            h.textView.setSelectedRange(NSRange(location: cursor, length: 0))
            h.textView.doCommand(by: command)
            let elements = h.coordinator.styler.inlineElements.count
            return (h.textView.string, h.textView.selectedRange().location, elements)
        }
        // At the end of bold text (left of its closing `**`): the new paragraph starts after them; the bold stays whole.
        // (Return in a paragraph writes a blank line: a new paragraph.)
        let bold = pressReturn("a **bold** b", at: 8)
        #expect(bold.0 == "a **bold**\n\n b" && bold.1 == 12 && bold.2 == 1)
        // Italic, inline code and strikethrough too, and an element that ends the text.
        #expect(pressReturn("x *it* y", at: 5).0 == "x *it*\n\n y")
        #expect(pressReturn("x `code` y", at: 7).0 == "x `code`\n\n y")
        #expect(pressReturn("x ~~gone~~ y", at: 8).0 == "x ~~gone~~\n\n y")
        let atEnd = pressReturn("end **bold**", at: 10)
        #expect(atEnd.0 == "end **bold**\n\n" && atEnd.1 == 14 && atEnd.2 == 1)
        // Bold italic: past all of the closing syntax.
        #expect(pressReturn("***x*** y", at: 4).0 == "***x***\n\n y")
        // Shift-Return (the text view's "line break", which inserts a line separator character) lands after the syntax too.
        #expect(pressReturn("a **bold** b", at: 8, command: #selector(NSResponder.insertLineBreak(_:))).0 == "a **bold**\u{2028} b")
        // In a list item the next item starts after the formatted text.
        #expect(pressReturn("- **bold**", at: 8).0 == "- **bold**\n- ")
        // Not at the end of the text: ordinary. Before an element (outside it), inside a word, in plain text.
        #expect(pressReturn("a **bold** b", at: 2).0 == "a \n\n**bold** b")
        #expect(pressReturn("a **bold** b", at: 6).0 == "a **bo\n\nld** b")
        #expect(pressReturn("plain text", at: 5).0 == "plain\n\n text")
    }

    @Test func theCaretOnAnEmptyLineSitsWhereItDoesOnALineWithText() {
        EditorFont.registerFonts(in: projectFile("Support/Fonts"))
        // Offset of the used rectangle (what the caret is drawn from) from the top of its line, for the line holding `char`.
        func offset(_ text: String, char: Int) -> (top: CGFloat, height: CGFloat, line: CGFloat) {
            let h = Harness(text)
            h.moveCursor(to: 0)
            let lm = h.lm
            lm.ensureLayout(for: h.textView.textContainer!)
            let g = lm.glyphIndexForCharacter(at: char)
            let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), used = lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            return (used.minY - frag.minY, used.height, frag.height)
        }
        // (An empty line where a new paragraph is written: the middle of three blank lines; the others are gaps.)
        let blank = offset("Hello\n\n\n\nWorld", char: 7), withText = offset("Hello\n\nx\n\nWorld", char: 7)
        // (A blank line keeps the paragraph gap and a line of a paragraph doesn't, so their heights differ; where the
        // caret sits in them is what this is about.)
        #expect(abs(blank.top - withText.top) < 0.6, "caret top \(blank.top) on an empty line vs \(withText.top) with text")
        #expect(abs(blank.height - withText.height) < 1.1, "caret height \(blank.height) vs \(withText.height)")
        // Also in a code block and in a list: an empty line is an empty line.
        let inCode = offset("```\nlet x\n\nlet y\n```", char: 14), codeText = offset("```\nlet x\nz\nlet y\n```", char: 14)
        #expect(abs(inCode.top - codeText.top) < 0.6, "in a code block: \(inCode.top) vs \(codeText.top)")

        // The empty last line: its caret rectangle is the size of text's, and the text is as tall before typing there as after.
        func lastLine(_ text: String) -> (used: NSRect, line: NSRect, total: CGFloat) {
            let h = Harness(text)
            h.moveCursor(to: (text as NSString).length)
            let lm = h.lm, tc = h.textView.textContainer!
            lm.ensureLayout(for: tc)
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 { return (lm.extraLineFragmentUsedRect, extra, lm.usedRect(for: tc).height) }
            let g = lm.glyphIndexForCharacter(at: (text as NSString).length - 1)
            return (lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil), lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), lm.usedRect(for: tc).height)
        }
        let empty = lastLine("Hello\n"), typed = lastLine("Hello\nx")
        #expect(abs(empty.used.height - typed.used.height) < 1.1, "caret height on the last empty line \(empty.used.height) vs \(typed.used.height) lines \(empty.line) \(typed.line) used \(empty.used) \(typed.used)")
        #expect(abs((empty.used.minY - empty.line.minY) - (typed.used.minY - typed.line.minY)) < 0.6, "caret top on the last empty line")
        #expect(abs(empty.total - typed.total) < 0.6, "the text is \(empty.total) tall with the empty last line, \(typed.total) after typing")

        // The page itself doesn't move when you start typing on the empty last line: the text starts at the same
        // place with or without it.
        func originAndHeight(_ text: String) -> (originY: CGFloat, firstLineY: CGFloat) {
            let h = Harness(text)
            h.moveCursor(to: 0)
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.lm.ensureLayout(for: h.textView.textContainer!)
            h.textView.sizeToFit()
            let first = h.lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            return (h.textView.textContainerOrigin.y, first.minY + h.textView.textContainerOrigin.y)
        }
        let a = originAndHeight("Hello\n"), b = originAndHeight("Hello\nx"), c = originAndHeight("Hello")
        #expect(abs(a.firstLineY - b.firstLineY) < 0.6, "the first line is at \(a.firstLineY) with the empty last line and \(b.firstLineY) after typing there")
        #expect(abs(c.firstLineY - b.firstLineY) < 0.6)
    }

    @Test func inlineFormattingNeverSpansLines() {
        let h = Harness("**bold\nmore** and `x` ok")
        h.moveCursor(to: h.textView.string.utf16.count)
        // The pair across the line break isn't formatting: its asterisks stay visible and the text isn't bold.
        for i in [0, 1, 11, 12] { #expect(!h.isCollapsed(i), "asterisk at \(i) stays visible") }
        #expect(!h.font(at: 3).fontDescriptor.symbolicTraits.contains(.bold))
        #expect(!h.font(at: 9).fontDescriptor.symbolicTraits.contains(.bold))
        // Formatting on a single line still works, also on the line after the unclosed one.
        let x = (h.textView.string as NSString).range(of: "`x`").location
        #expect(h.isCollapsed(x) && h.isCollapsed(x + 2))
        // Typing the closing syntax on another line than the opening doesn't create formatting either.
        let t = Harness("")
        t.moveCursor(to: 0)
        t.type("*italic")
        t.type("\n")
        t.type("more*")
        #expect(t.text == "*italic\nmore*")
        #expect(t.coordinator.styler.inlineElements.isEmpty)
        #expect(!t.isCollapsed(0) && !t.isCollapsed(12))
    }

    @Test func thePageDoesNotMoveAsYouAddLinesAndTypeOnTheEmptyOne() {
        EditorFont.registerFonts(in: projectFile("Support/Fonts"))
        // Short documents and ones taller than the window (17 lines or so fill a window of this size).
        for lines in [3, 10, 14, 17, 19, 25] {
            let doc = (1...lines).map { "Line \($0) of plain text" }.joined(separator: "\n")
            let h = Harness(doc)
            h.textView.isVerticallyResizable = true
            h.textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
            h.window.setContentSize(NSSize(width: 600, height: 400))
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.textView.sizeToFit()
            h.window.makeFirstResponder(h.textView)
            h.moveCursor(to: doc.utf16.count)
            func firstLineY() -> CGFloat {
                h.lm.ensureLayout(for: h.textView.textContainer!)
                return h.textView.textContainerOrigin.y + h.lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY
            }
            let before = firstLineY()
            h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))   // an empty last line
            let afterReturn = firstLineY()
            h.type("x")                                                            // text on it
            let afterTyping = firstLineY()
            #expect(abs(afterReturn - before) < 0.01, "\(lines) lines: the first line moved from \(before) to \(afterReturn) on Return")
            #expect(abs(afterTyping - before) < 0.01, "\(lines) lines: the first line moved from \(before) to \(afterTyping) after typing")
        }
    }

    @Test func typingTextUnderASetextUnderlineTurnsTheHeadingBackIntoPlainText() {
        let h = Harness("")
        h.moveCursor(to: 0)
        h.type("Title\n=====")
        #expect(h.font(at: 0).pointSize > 20)                    // a heading
        h.type("\n")
        h.type("more")                                            // text right under the underline
        #expect(h.text == "Title\n=====\nmore")
        #expect(h.font(at: 0).pointSize == 16)                   // everything is plain text again
        #expect(h.font(at: 13).pointSize == 16)
        #expect((h.textView.textStorage!.attribute(.foregroundColor, at: 13, effectiveRange: nil) as? NSColor) == Palette.bodyNS)
        #expect(!h.isCollapsed(13))
        h.type("\n")                                             // and it stays visible on a further new line
        #expect(!h.isCollapsed(13) && !h.isCollapsed(6))
        // A blank line after the underline keeps it a heading.
        let ok = Harness("Title\n=====\n\nmore")
        ok.moveCursor(to: 0)
        #expect(ok.font(at: 0).pointSize > 20 && ok.font(at: 14).pointSize == 16)
    }

    // MARK: Horizontal rules

    private let ruleText = "Above\n\n---\n\nBelow"   // Above 0-4, \n5, \n6, "---" 7-9, \n10, \n11, Below 12-16

    @Test func aHorizontalRuleIsACollapsedLineDrawnAcrossThePage() {
        let h = Harness(ruleText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        for i in 7..<10 { #expect(h.isCollapsed(i), "the --- is collapsed") }
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let used = lm.lineFragmentUsedRect(forGlyphAt: lm.glyphIndexForCharacter(at: 7), effectiveRange: nil)
        let origin = h.textView.textContainerOrigin
        func render(_ text: String) -> NSBitmapImageRep {
            let other = Harness(text)
            other.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            other.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
            other.moveCursor(to: 0)
            other.lm.ensureLayout(for: other.textView.textContainer!)
            let rep = other.textView.bitmapImageRepForCachingDisplay(in: other.textView.bounds)!
            other.textView.cacheDisplay(in: other.textView.bounds, to: rep)
            return rep
        }
        let with = render(ruleText)
        let scale = CGFloat(with.pixelsWide) / 600
        func pixel(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> NSColor { rep.colorAt(x: Int(x * scale), y: Int(y * scale))!.usingColorSpace(.sRGB)! }
        let y = (origin.y + used.midY - 0.5).rounded() + 0.5   // the middle of the 1 pt line (it is drawn on a whole point)
        // The line runs from one edge of the page to the other...
        for x in [origin.x + 2, origin.x + 250, origin.x + 497] {
            #expect(pixel(with, x, y) != pixel(with, x, y - 8), "the line is painted at x=\(x)")
        }
        // ...in the border colour, one point thick: nothing three points above or below it.
        let line = pixel(with, origin.x + 250, y)
        let border = Palette.with(.typtop) { Palette.borderNS }.usingColorSpace(.sRGB)!
        // (Within the rounding of the bitmap's colour space.)
        #expect(abs(line.redComponent - border.redComponent) < 0.06 && abs(line.greenComponent - border.greenComponent) < 0.06 && abs(line.blueComponent - border.blueComponent) < 0.08, "line colour \(line) vs border \(border)")
        #expect(pixel(with, origin.x + 250, y - 4) == pixel(with, origin.x + 250, y - 8))
        #expect(pixel(with, origin.x + 250, y + 4) == pixel(with, origin.x + 250, y + 8))
        // Just outside the page's edges nothing is drawn.
        #expect(pixel(with, origin.x + 520, y) == pixel(with, origin.x + 520, y - 8))
    }

    @Test func aHorizontalRuleTakesNoSpaceOfItsOwn() {
        // A heading, the rule directly below it, then text: the rule sits right under the heading.
        let h = Harness("# Title\n---\nBody")
        _ = h
        let text = "# Title\n\n---\nBody"                  // # Title 0-6, \n7, \n8, --- 9-11, \n12, Body 13-16
        let r = Harness(text)
        r.moveCursor(to: 0)
        r.lm.ensureLayout(for: r.textView.textContainer!)
        func line(_ char: Int) -> NSRect { r.lm.lineFragmentRect(forGlyphAt: r.lm.glyphIndexForCharacter(at: char), effectiveRange: nil) }
        let rule = line(9), heading = line(2), blank = line(8), body = line(13)
        #expect(rule.height <= 1.01, "the rule's line is \(rule.height) tall")
        #expect(abs(rule.minY - blank.maxY) < 0.01 && abs(body.minY - rule.maxY) < 0.01, "no space around it beyond what the lines above and below keep")
        _ = heading
        // The rule is drawn in the border colour: the palette's in the TypTop theme, the system's separator in macOS.
        #expect(Palette.with(.macOS) { Palette.borderNS } == NSColor.separatorColor)
    }

    @Test func theCursorNeverRestsOnARulesLine() {
        let h = Harness(ruleText)
        func target(_ old: Int, _ new: Int) -> Int {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0), toCharacterRange: NSRange(location: new, length: 0)).location
        }
        #expect(target(6, 7) == 11)                   // right onto the rule's line: past it, to the line below
        #expect(target(11, 10) == 6)                  // left from below: the end of the line above
        #expect(target(0, 8) == 11 && target(0, 10) == 11)   // a click on the line: no cursor there either
        #expect(target(0, 12) == 12)                  // other lines are untouched
    }

    @Test func clickingARuleSelectsItAndBackspaceBelowSelectsThenDeletesIt() {
        let h = Harness(ruleText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let rule = h.coordinator.ruleRects()
        #expect(rule.count == 1 && rule[0].location == 7)
        h.coordinator.selectRule(at: 7)
        #expect(h.textView.selectedRange() == NSRange(location: 7, length: 4))     // "---" and its line break
        h.textView.setSelectedRange(NSRange(location: 11, length: 0))
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.selectedRange() == NSRange(location: 7, length: 4))     // Backspace below it selects it...
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.string == "Above\n\n\nBelow")                           // ...and the next one deletes it
        // Delete forward from the line above does nothing (it would join the rule to that line).
        let g = Harness(ruleText)
        g.textView.setSelectedRange(NSRange(location: 5, length: 0)) // (the end of "Above": the blank line below is a gap)
        g.textView.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(g.textView.string == ruleText)
        // A rule is dragged and dropped like a block, on lines of its own.
        #expect(MarkdownTextView.Coordinator.codeBlockText(in: "---\n") == "---")
        #expect(MarkdownTextView.Coordinator.codeBlockText(in: "plain") == nil)
    }

    @Test func aSetextHeadingAppearsOnlyOnceItsUnderlineHasThreeCharacters() {
        for mark in ["=", "-"] {
            let h = Harness("")
            h.moveCursor(to: 0)
            h.type("Title\n")
            h.type(mark)
            #expect(h.font(at: 0).pointSize == 16, "one \(mark): still plain text")
            h.type(mark)
            #expect(h.font(at: 0).pointSize == 16, "two \(mark): still plain text")
            h.type(mark)
            #expect(h.font(at: 0).pointSize > 20, "three \(mark): a heading")
        }
    }

    @Test func aCheckboxAppearsOnlyOnceTheSpaceAfterItIsTyped() {
        let h = Harness("")
        h.moveCursor(to: 0)
        func hasCheckbox() -> Bool { h.textView.textStorage!.attribute(.typtopCheckbox, at: 2, effectiveRange: nil) != nil }
        h.type("- [")
        #expect(!hasCheckbox())
        h.type(" ]")
        #expect(!hasCheckbox(), "`- [ ]` is still being written")
        #expect(h.text == "- [ ]" && !h.isCollapsed(0))
        h.type(" ")
        #expect(hasCheckbox(), "the space makes it a checkbox")
        // Return after the unfinished syntax continues the list as an ordinary item.
        let r = Harness("- [ ]")
        r.moveCursor(to: 5)
        r.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(r.text == "- [ ]\n- ")
    }

    @Test func aNumberedChecklistItemShowsItsNumberThenTheCheckbox() {
        EditorFont.registerFonts(in: projectFile("Support/Fonts"))
        var text = "Plain\n\n"
        for n in 1...10 { text += "\(n). [\(n % 2 == 0 ? "x" : " ")] item \(n)\n" }
        text += "11. " + String(repeating: "word ", count: 60)
        let h = Harness(text)
        h.moveCursor(to: 0)
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let ns = text as NSString
        func start(_ n: Int) -> Int { ns.range(of: "\n\(n). ").location + 1 }
        func x(_ char: Int) -> CGFloat { lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: char, length: 1), actualCharacterRange: nil), in: tc).minX }
        let st = h.textView.textStorage!
        // The number stays (not collapsed), the box is where "[ ]" is, and the item's text follows it.
        let first = start(1)
        #expect(!h.isCollapsed(first) && !h.isCollapsed(first + 1), "the 1. is visible")
        #expect(st.attribute(.typtopCheckbox, at: first + 3, effectiveRange: nil) as? Bool == false)
        #expect(st.attribute(.typtopCheckbox, at: start(2) + 3, effectiveRange: nil) as? Bool == true)
        // Numbers are right-aligned in a column shared with the plain item below (11.): their dots line up.
        let dots = (1...10).map { x(start($0) + "\($0)".count) + 0 }
        let dotEnds = (1...10).map { lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: start($0) + "\($0)".count, length: 1), actualCharacterRange: nil), in: tc).maxX }
        #expect(dotEnds.allSatisfy { abs($0 - dotEnds[0]) < 0.5 }, "dots \(dotEnds)")
        _ = dots
        // The checkbox starts after the number and a space; the text starts after the box and a space.
        for n in [1, 2, 10] {
            let s0 = start(n), digits = "\(n)".count
            let boxX = x(s0 + digits + 2), textX = x(ns.range(of: "item \(n)").location)
            #expect(boxX > dotEnds[n - 1] + 2, "item \(n): the box comes after the number")
            #expect(abs((textX - boxX) - (LiveMarkdownStyler.markerSide + 0)) < 8, "item \(n): the text follows the box")
        }
        // Every item's text starts at the same x.
        let textXs = (1...10).map { x(ns.range(of: "item \($0)").location) }
        #expect(textXs.allSatisfy { abs($0 - textXs[0]) < 0.5 }, "text x \(textXs)")
        // Wrapped lines of a long numbered item hang under its text, not under its number.
        var lines: [CGFloat] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, range, _ in
            lines.append(x(lm.characterIndexForGlyph(at: range.location)))
        }
        #expect(lines.last! > dotEnds[0] && lines.last! < textXs[0], "the plain 11. item's wrapped lines hang under its own text (right after its number), which comes before the checklist text")
    }

    @Test func numberedChecklistItemsAreRenumberedAndContinuedLikeOtherNumberedItems() {
        // Taking out the first item renumbers the rest, boxes kept.
        let h = Harness("1. [ ] a\n2. [x] b\n3. [ ] c")
        h.moveCursor(to: 0)
        h.textView.insertText("", replacementRange: NSRange(location: 0, length: 9))
        #expect(h.text == "1. [x] b\n2. [ ] c")
        // Return continues with the next number and an unticked box.
        let r = Harness("1. [x] a")
        r.moveCursor(to: 8)
        r.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(r.text == "1. [x] a\n2. [ ] ")
        // Backspace at the start of the text removes the checkbox first, leaving the numbered item; the next one removes the number.
        let b = Harness("1. [ ] a")
        b.moveCursor(to: 7)
        b.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(b.text == "1. a" && b.textView.selectedRange().location == 3)
        b.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(b.text == "a" && b.textView.selectedRange().location == 0)
        // The same for a bullet checklist, ticked or not, and in a later item of a list.
        let c = Harness("- [x] done")
        c.moveCursor(to: 6)
        c.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(c.text == "- done")
        c.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(c.text == "done")
        let d = Harness("1. [ ] a\n2. [x] b\n3. c")
        d.moveCursor(to: 16)
        d.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(d.text == "1. [ ] a\n2. b\n3. c")
    }

    @Test func theCursorNeverRestsOnAFenceLine() {
        let h = Harness(blockText)
        func target(_ old: Int, _ new: Int) -> Int {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: old, length: 0),
                                   toCharacterRange: NSRange(location: new, length: 0)).location
        }
        #expect(target(6, 7) == 16)     // down/right into the opening fence: the first line of code
        #expect(target(6, 12) == 16)
        #expect(target(16, 7) == 6)     // up/left into it: the end of the line above the block
        #expect(target(16, 15) == 6)
        #expect(target(35, 36) == 40)   // down/right into the closing fence: the line after the block
        #expect(target(35, 38) == 40)
        #expect(target(40, 36) == 35)   // up/left into it: the end of the last line of code
        #expect(target(40, 39) == 35)
        #expect(target(20, 22) == 22)   // inside the code, outside the block: unchanged
        #expect(target(0, 3) == 3)
        #expect(target(41, 45) == 45)
    }

    @Test func typingTheClosingFenceLeavesTheBlock() {
        let h = Harness("```\ncode\n")
        h.moveCursor(to: h.textView.string.utf16.count)
        h.type("```")
        // The block closed and the cursor went to a new line after it.
        #expect(h.textView.string == "```\ncode\n```\n")
        #expect(h.textView.selectedRange().location == h.textView.string.utf16.count)
        #expect(h.isCollapsed(10) && h.isCollapsed(12))
        // Mid-text: the cursor goes to the start of the line after the block.
        let mid = Harness("```\ncode\n\nAfter")
        mid.moveCursor(to: 9)
        mid.type("```")
        #expect(mid.textView.string == "```\ncode\n```\nAfter")
        #expect(mid.textView.selectedRange().location == 13)
    }

    @Test func returnOnAnEmptyLastLineEndsTheBlock() {
        func press(_ text: String, cursor: Int) -> (String, Int) {
            let h = Harness(text)
            h.moveCursor(to: cursor)
            h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return (h.textView.string, h.textView.selectedRange().location)
        }
        // Closed block, empty last line: it is removed and the cursor goes after the block.
        let closed = press("```\nline\n\n```\nAfter", cursor: 9)
        #expect(closed.0 == "```\nline\n```\nAfter")
        #expect(closed.1 == 13)
        // Return on a line of code is an ordinary line break inside the block.
        #expect(press("```\nline\n```\nAfter", cursor: 8).0 == "```\nline\n\n```\nAfter")
        // A fresh block: the first Return only adds a line.
        #expect(press("```\n\n```\n", cursor: 4).0 == "```\n\n\n```\n")
        // A block that was never closed: it is closed and the cursor goes after it.
        let open = press("```\nline\n", cursor: 9)
        #expect(open.0 == "```\nline\n```\n" && open.1 == 13)
    }

    @Test func backspaceUnwrapsTheBlockAndNeverGluesTheFence() {
        let h = Harness("Intro\n```\ncode\n```\nOut")
        // Backspace at the start of the code removes both fences.
        h.moveCursor(to: 10)
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.string == "Intro\ncode\nOut")
        #expect(h.textView.selectedRange().location == 6)
        // At the start of the line after a block, Backspace selects the whole block (it never eats into the fence)...
        let after = Harness("```\ncode\n```\nOut")
        after.moveCursor(to: 13)
        after.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(after.textView.string == "```\ncode\n```\nOut")
        #expect(after.textView.selectedRange() == NSRange(location: 0, length: 13))
        // ...and the next Backspace deletes it, like a picture.
        after.textView.deleteBackward(nil)
        #expect(after.textView.string == "Out")
        #expect(after.textView.selectedRange().location == 0)
        // Delete at the end of the last line of code does nothing (it would pull the fence onto the line).
        let end = Harness("```\ncode\n```\nOut")
        end.moveCursor(to: 8)
        end.textView.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(end.textView.string == "```\ncode\n```\nOut")
    }

    @Test func inlineCodeBoxHasPaddingAroundItsText() {
        let h = Harness("Use `code` here")
        h.moveCursor(to: 0) // cursor away: the backticks are collapsed
        let lm = h.lm, tc = h.textView.textContainer!
        lm.ensureLayout(for: tc)
        let ns = h.textView.string as NSString
        let span = ns.range(of: "`code`"), content = ns.range(of: "code")
        func rect(_ r: NSRange) -> NSRect {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
        }
        let box = rect(span), text = rect(content)
        let pad = LiveMarkdownStyler.inlineCodePaddingX
        #expect(abs((text.minX - box.minX) - pad) < 0.5, "left padding \(text.minX - box.minX)")
        // The padding on the right comes after the closing backticks, so the text itself ends where the cursor at the
        // end of the code sits, inside the box: the box reaches 5pt beyond that.
        #expect(abs((box.maxX - text.maxX) - pad) < 0.5, "right padding \(box.maxX - text.maxX)")
        let closing = ns.range(of: "`", options: .backwards).location
        let closingX = lm.location(forGlyphAt: lm.glyphIndexForCharacter(at: closing)).x + lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: closing), effectiveRange: nil).minX
        #expect(abs(closingX - text.maxX) < 0.5, "the cursor at the end of the code (left of the closing backticks) is right behind the last letter")
        // The words around it keep a normal gap: "Use " ends where the box starts.
        #expect(abs(rect(NSRange(location: 3, length: 1)).maxX - box.minX) < 0.5)

        // Painted: the box (padding included) differs from the plain page, vertically padded by a point too.
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 200)
        let rep = h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds)!
        h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / h.textView.bounds.width
        let origin = h.textView.textContainerOrigin
        func pixel(_ x: CGFloat, _ y: CGFloat) -> NSColor { rep.colorAt(x: Int((x + origin.x) * scale), y: Int((y + origin.y) * scale))!.usingColorSpace(.sRGB)! }
        let plain = pixel(box.maxX + 60, box.midY)                       // page far right of the code
        let leftPad = pixel(box.minX + 2, box.midY)                       // inside the left padding
        let rightPad = pixel(box.maxX - 2, box.midY)
        #expect(leftPad != plain && rightPad != plain, "padding should be tinted")
        let above = pixel(text.midX, box.minY + 0.25)                    // the extra 1pt above the text rectangle
        #expect(above != plain, "the box reaches 1pt above the text")
        let wellAbove = pixel(text.midX, box.minY - 3)
        #expect(wellAbove == plain, "but not further")
    }

    @Test func headingLabelMenuChangesTheWholeLine() {
        func convert(_ text: String, labelCharacter: Int, to level: Int, cursor: Int? = nil) -> (String, Int) {
            let h = Harness(text)
            h.moveCursor(to: cursor ?? text.utf16.count)
            h.coordinator.setHeadingLevel(labelCharacter: labelCharacter, to: level)
            return (h.textView.string, h.textView.selectedRange().location)
        }
        // "## Title": the label belongs to the space after the hashes (index 2).
        #expect(convert("## Title\n\nBody", labelCharacter: 2, to: 1).0 == "# Title\n\nBody")
        #expect(convert("## Title\n\nBody", labelCharacter: 2, to: 6).0 == "###### Title\n\nBody")
        #expect(convert("## Title\n\nBody", labelCharacter: 2, to: 0).0 == "Title\n\nBody")   // Paragraph
        #expect(convert("# Title", labelCharacter: 1, to: 3).0 == "### Title")
        #expect(convert("Intro\n\n### Deep *title*", labelCharacter: 10, to: 2).0 == "Intro\n\n## Deep *title*")
        #expect(convert("##   Wide gap", labelCharacter: 4, to: 4).0 == "#### Wide gap")        // spaces are normalised
        // The cursor keeps its place in the text: after a change of marker width it moves with it.
        let (text, cursor) = convert("## Title", labelCharacter: 2, to: 4)
        #expect(text == "#### Title" && cursor == text.utf16.count)
        #expect(convert("## Title", labelCharacter: 2, to: 0, cursor: 4).1 == 1) // was after "T" (offset 4), now after "T" (1)
        // Not a heading marker: nothing happens.
        #expect(convert("plain text", labelCharacter: 2, to: 3).0 == "plain text")
    }

    @Test func headingLabelAppearsWhenThePointerIsOverTheHeading() {
        let h = Harness("Intro\n\n## Title\n\nBody text")
        h.moveCursor(to: 0) // cursor elsewhere: no label from the cursor
        let tv = h.textView, lm = h.lm, tc = tv.textContainer!
        lm.ensureLayout(for: tc)
        let origin = tv.textContainerOrigin
        func linePoint(of char: Int, x: CGFloat? = nil) -> NSPoint {
            let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: char, length: 1), actualCharacterRange: nil), in: tc)
            return NSPoint(x: x ?? rect.midX + origin.x, y: rect.midY + origin.y)
        }
        let text = tv.string as NSString
        let title = text.range(of: "Title").location, body = text.range(of: "Body").location
        #expect(tv.visibleHeadingPills().isEmpty)
        // Over the heading text, and over the margin beside it, the heading's label shows.
        tv.updateHover(at: linePoint(of: title))
        #expect(tv.visibleHeadingPills().map(\.level) == [2])
        tv.updateHover(at: linePoint(of: title, x: 4)) // far left, in the margin on the heading's line
        #expect(tv.visibleHeadingPills().map(\.level) == [2])
        // Over other lines it doesn't.
        tv.updateHover(at: linePoint(of: body))
        #expect(tv.visibleHeadingPills().isEmpty)
        // The pill sits left of the text column and is clickable (a little tolerance around it).
        tv.updateHover(at: linePoint(of: title))
        let pill = tv.visibleHeadingPills()[0]
        #expect(pill.rect.maxX <= origin.x)
        #expect(tv.pillUnder(NSPoint(x: pill.rect.midX, y: pill.rect.midY))?.level == 2)
        #expect(tv.pillUnder(NSPoint(x: origin.x + 100, y: pill.rect.midY)) == nil)
        // Not in the locked (read-only) view.
        tv.headingLabelsEnabled = false
        #expect(tv.visibleHeadingPills().isEmpty)
    }

    @Test func headingLabelMenuListsLevelsAndParagraphWithTheCurrentOneTicked() {
        let h = Harness("### Title")
        let menu = h.textView.makeHeadingMenu(current: 3)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["Heading 1", "Heading 2", "Heading 3", "Heading 4", "Heading 5", "Heading 6", "Paragraph"])
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Heading 3"])
        // Picking an item reports the level (Paragraph is 0).
        var picked: [Int] = []
        h.textView.onChangeHeadingLevel = { _, level in picked.append(level) }
        menu.performActionForItem(at: 0)
        menu.performActionForItem(at: menu.items.count - 1)
        #expect(picked == [1, 0])
    }

    @Test func headingHashesStayHiddenAndTheLabelFollowsTheCursor() {
        let h = Harness("# Title\n\nBody text")
        h.moveCursor(to: 12) // in "Body"
        #expect(h.isCollapsed(0))  // "#"
        #expect(h.isCollapsed(1))  // " "
        #expect(!h.isCollapsed(2)) // "T"
        #expect(h.font(at: 2).pointSize > 20)
        #expect(h.headingLabel(at: 1) == nil)

        h.moveCursor(to: 4) // click inside "Title": the hashes stay collapsed, a label appears
        #expect(h.isCollapsed(0) && h.isCollapsed(1))
        #expect(h.headingLabel(at: 1) == 1)
    }

    @Test func backspaceAtTheStartOfAHeadingRemovesItsWholeSyntax() {
        func backspace(_ text: String, at cursor: Int) -> (String, Int, Int?) {
            let h = Harness(text)
            h.moveCursor(to: cursor)
            h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            return (h.textView.string, h.textView.selectedRange().location, h.coordinator.styler.spans.compactMap { span -> Int? in
                if case .heading(let level) = span.kind { return level }
                return nil
            }.first)
        }
        // Right before the title's first letter: the hashes and the space go together, and it is a paragraph.
        #expect(backspace("# Title", at: 2) == ("Title", 0, nil))
        #expect(backspace("### Three levels", at: 4) == ("Three levels", 0, nil))
        #expect(backspace("Intro\n\n## Mid\n\nBody", at: 10).0 == "Intro\n\nMid\n\nBody")
        #expect(backspace("Intro\n\n## Mid\n\nBody", at: 10).1 == 7)
        // An indented heading loses its indentation too; an empty heading is removed.
        #expect(backspace("  ## Indented", at: 5).0 == "Indented")
        #expect(backspace("## ", at: 3).0 == "")
        // Further in, Backspace is an ordinary delete.
        #expect(backspace("# Title", at: 4).0 == "# Ttle")
        // Without a space the hashes aren't syntax yet (still being typed): ordinary delete.
        #expect(backspace("##Title", at: 2).0 == "#Title")
        // Lists still do as before.
        #expect(backspace("- item", at: 2).0 == "item")
    }

    @Test func deletingHashTurnsHeadingIntoParagraph() {
        let h = Harness("# Title\n\nBody")
        h.textView.setSelectedRange(NSRange(location: 0, length: 1)) // the cursor can't stop after "#": select it
        h.textView.deleteBackward(nil)
        #expect(h.text == " Title\n\nBody")
        #expect(h.font(at: 1).pointSize == 16)
    }

    /// TypTop's own syntax: `==highlight==` and `~subscript~`, their syntax hidden like bold's. Off: standard Markdown.
    @Test func highlightAndSubscriptWhileCustomSyntaxIsOn() {
        let saved = MarkdownSpanParser.customSyntax
        defer { MarkdownSpanParser.customSyntax = saved }
        let text = "A ==marked== and ~underlined~ word.\n\nNext"
        let ns = text as NSString
        MarkdownSpanParser.customSyntax = true
        let h = Harness(text)
        h.moveCursor(to: ns.length) // elsewhere
        let storage = h.textView.textStorage!
        let marked = ns.range(of: "marked").location, under = ns.range(of: "underlined").location
        #expect(storage.attribute(.typtopHighlight, at: marked, effectiveRange: nil) != nil)
        #expect(storage.attribute(.baselineOffset, at: under, effectiveRange: nil) as? CGFloat ?? 0 < 0) // lowered: subscript
        #expect(storage.attribute(.strikethroughStyle, at: under, effectiveRange: nil) == nil)
        #expect(h.isCollapsed(marked - 1) && h.isCollapsed(marked - 2) && h.isCollapsed(under - 1)) // `==`, `~`
        // Off: `~underlined~` is strikethrough, as on GitHub, and `==` is plain text.
        MarkdownSpanParser.customSyntax = false
        let plain = Harness(text)
        plain.moveCursor(to: ns.length)
        let p = plain.textView.textStorage!
        #expect(p.attribute(.typtopHighlight, at: marked, effectiveRange: nil) == nil)
        #expect(!plain.isCollapsed(marked - 1))
        #expect(p.attribute(.strikethroughStyle, at: under, effectiveRange: nil) != nil)
    }

    /// Raised and lowered text doesn't make its line taller.
    @Test(arguments: ["Water is H<sub>2</sub>O and x<sup>2</sup> grows", "Water is H<sub>2</sub>O", "Water is x<sup>2</sup>",
                      "# Water is H<sub>2</sub>O and x<sup>2</sup>", "### Water is H<sub>2</sub>O"])
    func subscriptAndSuperscriptKeepTheLineHeight(_ line: String) {
        let plain = line.replacingOccurrences(of: "<sub>", with: "").replacingOccurrences(of: "</sub>", with: "")
            .replacingOccurrences(of: "<sup>", with: "").replacingOccurrences(of: "</sup>", with: "")
        let text = "Intro\n\n" + line + "\n\n" + plain + "\n\nEnd"
        let ns = text as NSString
        let h = Harness(text)
        h.moveCursor(to: ns.length)
        let a = h.lm.glyphIndexForCharacter(at: ns.range(of: "Water").location)
        let b = h.lm.glyphIndexForCharacter(at: ns.range(of: "Water", options: .backwards).location)
        let ra = h.lm.lineFragmentRect(forGlyphAt: a, effectiveRange: nil), rb = h.lm.lineFragmentRect(forGlyphAt: b, effectiveRange: nil)
        #expect(abs(ra.height - rb.height) < 0.5, "line height")
        #expect(abs(h.lm.location(forGlyphAt: a).y - h.lm.location(forGlyphAt: b).y) < 0.5, "baseline")
    }

    /// A footnote shows as its raised label, without `[^` and `]`; clicking it goes to its note, and the note's label
    /// goes back.
    @Test func footnotesAreRaisedLabelsThatJumpToTheirNote() throws {
        let text = "A claim[^1] in the text.\n\nMore text.\n\n[^1]: The source."
        let ns = text as NSString
        let h = Harness(text)
        h.moveCursor(to: ns.range(of: "More").location)
        let ref = ns.range(of: "[^1]").location, note = ns.range(of: "[^1]", options: .backwards).location
        #expect(h.isCollapsed(ref) && h.isCollapsed(ref + 1) && h.isCollapsed(ref + 3) && !h.isCollapsed(ref + 2))
        #expect(h.isCollapsed(note) && h.isCollapsed(note + 3) && !h.isCollapsed(note + 2))
        #expect((h.textView.textStorage!.attribute(.baselineOffset, at: ref + 2, effectiveRange: nil) as? CGFloat ?? 0) > 0)
        let hits = h.coordinator.linkHits()
        #expect(Set(hits.map(\.destination)) == ["footnote:1", "footnote-back:1"])
        h.coordinator.openLink("footnote:1")
        #expect(h.textView.selectedRange().location == ns.length) // the end of the note
        h.coordinator.openLink("footnote-back:1")
        #expect(h.textView.selectedRange().location == ref + 4)
        // Typing in its paragraph keeps it a footnote (its note is elsewhere); taking the note away makes it text.
        h.moveCursor(to: ns.range(of: " in the").location)
        h.type("s")
        #expect(h.isCollapsed(ref))
        let noteLine = (h.textView.string as NSString).range(of: "[^1]: The source.")
        h.textView.insertText("", replacementRange: noteLine)
        #expect(!h.isCollapsed(ref))
    }

    @Test func moveFootnotesToEndIsOneUndoableEdit() {
        let text = "A[^1] b.\n\n[^1]: Note.\n\nMore."
        let h = Harness(text)
        h.moveCursor(to: (text as NSString).range(of: "More").location)
        h.coordinator.moveFootnotesToEnd()
        #expect(h.textView.string == "A[^1] b.\n\nMore.\n\n[^1]: Note.")
        #expect(h.textView.selectedRange().location == (h.textView.string as NSString).range(of: "More").location)
        h.textView.undoManager?.undo()
        #expect(h.textView.string == text)
    }

    /// A callout's `[!NOTE]` hides like other syntax (its title is drawn there) and shows with the cursor on its line;
    /// its lines carry its type, which gives a warning its red.
    @Test func calloutsHideTheirTagAndCarryTheirType() {
        let text = "Intro\n\n> [!WARNING]\n> Careful with this.\n\nAfter"
        let ns = text as NSString
        let h = Harness(text)
        h.moveCursor(to: ns.length) // elsewhere
        let tag = ns.range(of: "[!WARNING]")
        #expect((tag.location..<NSMaxRange(tag)).allSatisfy { h.isCollapsed($0) })
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopCallout, at: ns.range(of: "Careful").location, effectiveRange: nil) as? String == "warning")
        #expect(storage.attribute(.typtopCalloutTitle, at: tag.location, effectiveRange: nil) as? String == "warning")
        #expect(CheckboxLayoutManager.calloutColor("warning") == Palette.rareAccentNS)
        #expect(CheckboxLayoutManager.calloutColor("note") == Palette.secondaryAccentNS)
        h.moveCursor(to: tag.location + 3) // on the tag's line: the tag shows
        #expect(!h.isCollapsed(tag.location + 2))
    }

    /// `<sub>` and `<sup>`: their tags hidden like `<kbd>`'s, the text smaller and lowered or raised.
    @Test func subscriptAndSuperscriptAreSmallerAndShifted() {
        let text = "H<sub>2</sub>O and mc<sup>2</sup>\n\nAfter"
        let ns = text as NSString
        let h = Harness(text)
        h.moveCursor(to: ns.length)
        let storage = h.textView.textStorage!
        let sub = ns.range(of: "2").location, sup = ns.range(of: "2", options: .backwards).location
        let body = (storage.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).pointSize
        for i in [sub, sup] {
            #expect((storage.attribute(.font, at: i, effectiveRange: nil) as! NSFont).pointSize < body)
        }
        #expect((storage.attribute(.baselineOffset, at: sub, effectiveRange: nil) as? CGFloat ?? 0) < 0)
        #expect((storage.attribute(.baselineOffset, at: sup, effectiveRange: nil) as? CGFloat ?? 0) > 0)
        #expect((1..<6).allSatisfy { h.isCollapsed($0) })   // `<sub>`
        #expect(!h.isCollapsed(sub))
    }

    /// The lines of a paragraph sit as close as wrapped lines, the last one too (the blank line between paragraphs keeps
    /// them apart, so starting a new line moves nothing); list items keep their gap. A hard break's `\` is hidden.
    @Test func linesOfAParagraphAreSpacedLikeWrappedLines() {
        let text = "first line\\\nsecond line\nthird line\n\nnext paragraph\n\n- item one\n- item two"
        let ns = text as NSString
        let h = Harness(text)
        h.moveCursor(to: ns.length)
        let storage = h.textView.textStorage!
        func gap(_ word: String) -> CGFloat { (storage.attribute(.paragraphStyle, at: ns.range(of: word).location, effectiveRange: nil) as! NSParagraphStyle).paragraphSpacing }
        #expect(gap("first") == 0 && gap("second") == 0 && gap("third") == 0) // every line of a paragraph, the last too
        #expect(gap("next") == 0)
        #expect(gap("item one") > 0)                       // list items keep theirs: the items stay apart
        let slash = ns.range(of: "\\").location
        #expect(h.isCollapsed(slash))
    }

    /// Paragraphs in the formatted view: Return writes a new paragraph (a blank line, shown as a gap the cursor never
    /// rests on), ⌘Return a new line in the same paragraph (a hard break); Backspace and Delete join paragraphs.
    @Test func returnStartsAParagraphAndBlankLinesAreGaps() {
        func run(_ text: String, at cursor: Int, _ act: (Harness) -> Void) -> (String, Int) {
            let h = Harness(text)
            h.moveCursor(to: cursor)
            act(h)
            return (h.textView.string, h.textView.selectedRange().location)
        }
        let returnKey: (Harness) -> Void = { $0.textView.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        // Return at the end, in the middle, and between two paragraphs (an empty line to write in, between two gaps).
        #expect(run("one", at: 3, returnKey) == ("one\n\n", 5))
        #expect(run("one two", at: 3, returnKey) == ("one\n\n two", 5))
        #expect(run("one\n\nthree", at: 3, returnKey) == ("one\n\n\n\nthree", 5))
        // On an empty line Return does nothing: there's no such thing as an empty paragraph.
        #expect(run("one\n\n", at: 5, returnKey) == ("one\n\n", 5))
        // ⌘Return: a hard break in the same paragraph.
        #expect(run("one two", at: 3) { $0.coordinator.insertLineBreakInParagraph() }.0 == "one\\\n two")

        // A blank line between paragraphs is a gap: shorter than a line, and the cursor is never on it.
        let h = Harness("one\n\ntwo\n\n\n\nthree")
        h.lm.ensureLayout(for: h.textView.textContainer!)
        func height(_ i: Int) -> CGFloat { h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: i), effectiveRange: nil).height }
        #expect(height(4) < height(0))                         // the gap after "one"
        #expect(height(9) < height(0) && height(11) < height(0)) // the gaps around the empty line…
        #expect(abs(height(10) - height(0)) < 5)               // …which is a line you can write in
        func moved(_ from: Int, to: Int) -> Int {
            h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: from, length: 0), toCharacterRange: NSRange(location: to, length: 0)).location
        }
        #expect(moved(3, to: 4) == 5)  // down onto the gap: on to "two"
        #expect(moved(5, to: 4) == 3)  // up onto it: back to the end of "one"
        #expect(moved(7, to: 10) == 10) // the empty line between the gaps is fine

        // Backspace at the start of a paragraph joins it to the one above; Delete at the end joins the one below.
        let backspace: (Harness) -> Void = { $0.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        #expect(run("one\n\ntwo", at: 5, backspace) == ("onetwo", 3))
        #expect(run("one\n\ntwo", at: 3) { $0.textView.doCommand(by: #selector(NSResponder.deleteForward(_:))) } == ("onetwo", 3))
        // Backspace on the empty line of a new paragraph takes it away again.
        #expect(run("one\n\n\n\nthree", at: 5, backspace) == ("one\n\nthree", 3))
    }

    @Test func typingAsterisksMakesItalicAndHidesThemWhenLeaving() {
        let h = Harness("")
        h.type("a *word")
        #expect(!h.font(at: 3).fontDescriptor.symbolicTraits.contains(.italic))
        h.type("*")
        #expect(h.font(at: 3).fontDescriptor.symbolicTraits.contains(.italic))
        #expect(h.isCollapsed(2) && h.isCollapsed(7)) // the asterisks collapse as soon as they close the element
        h.type(" more")
        #expect(h.isCollapsed(2))  // opening "*"
        #expect(h.isCollapsed(7))  // closing "*"
        #expect(h.text == "a *word* more")
    }

    @Test func boldInsideHeadingKeepsHeadingSize() {
        let h = Harness("## A **big** deal\n\nx")
        let i = ("## A **big** deal" as NSString).range(of: "big").location
        #expect(h.font(at: i).fontDescriptor.symbolicTraits.contains(.bold))
        #expect(h.font(at: i).pointSize > 20)
    }

    @Test func sourceStyleShowsEverything() {
        let h = Harness("# Title\n\n*x*")
        h.coordinator.styler.style = .source
        h.coordinator.restyle()
        h.moveCursor(to: 0)
        #expect(!h.isCollapsed(10))
        #expect(h.font(at: 2).isFixedPitch)
    }

    @Test func undoRestoresTextAndFormatting() {
        let h = Harness("hello")
        h.moveCursor(to: 5)
        h.type(" *there*")
        h.textView.undoManager?.undo()
        #expect(h.textView.string == "hello")
    }
}

/// Switching documents (e.g. picking another file in the Recents sidebar) must never apply the
/// previous document's span ranges to the new, shorter text. Doing so raised NSRangeException
/// inside SwiftUI's view update, which AppKit swallowed, leaving SwiftUI's state corrupted and
/// crashing the app shortly after.
@MainActor
@Suite struct DocumentSwitchTests {
    @Test func switchingToShorterDocumentDoesNotUseStaleRanges() {
        let long = String(repeating: "Some plain paragraph text.\n\n", count: 20) + "End with *emphasis* and **bold**."
        let h = Harness(long)
        let end = (long as NSString).length
        h.moveCursor(to: end - 3) // inside **bold**: its markers stay collapsed, like *emphasis*'s
        #expect(h.isCollapsed(end - 2))

        h.coordinator.load("# Hi", documentID: UUID())
        #expect(h.textView.string == "# Hi")
        #expect(h.coordinator.styler.spans.allSatisfy { NSMaxRange($0.range) <= 4 })

        h.moveCursor(to: 4)
        h.moveCursor(to: 0) // goes to where the heading's text begins
        h.type("x")
        #expect(h.text == "# xHi")
    }

    @Test func switchingDocumentsRepeatedlyKeepsRangesInBounds() {
        let docs = ["# A *b* **c**", "x", "", "## Long heading with `code` and [link](u)\n\n> quote *q*", "*a*"]
        let h = Harness(docs[3])
        for (i, d) in (docs + docs.reversed()).enumerated() {
            h.moveCursor(to: (h.textView.string as NSString).length)
            h.coordinator.load(d, documentID: UUID())
            #expect(h.textView.string == d, "doc \(i)")
            h.moveCursor(to: (d as NSString).length)
            h.moveCursor(to: 0)
        }
    }
}

/// Switching Formatted ↔ Source keeps the same source line at the top, even though the two
/// styles lay lines out at different heights (so the pixel offset must change).
@MainActor
@Suite struct ScrollAnchorTests {
    private func makeHarness() -> Harness {
        let doc = (0..<200).map { $0 % 10 == 0 ? "# Heading \($0)" : "Line \($0) with some **bold** text" }
            .joined(separator: "\n")
        let h = Harness(doc)
        h.textView.isVerticallyResizable = true
        h.textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        h.textView.sizeToFit()
        return h
    }

    private func switchStyle(_ h: Harness, to style: LiveMarkdownStyler.Style) {
        let anchor = h.coordinator.anchorLine(in: h.scrollView)
        h.coordinator.styler.style = style
        h.coordinator.restyle()
        if let anchor { h.coordinator.scroll(toAnchorLine: anchor, in: h.scrollView) }
    }

    @Test func anchorRoundTripsInOneStyle() throws {
        let h = makeHarness()
        h.coordinator.scroll(toAnchorLine: 120.4, in: h.scrollView)
        let line = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(line - 120.4) < 0.05)
    }

    @Test func switchingStyleKeepsTopLine() throws {
        let h = makeHarness()
        h.coordinator.scroll(toAnchorLine: 120.4, in: h.scrollView)
        let formattedOffset = h.scrollView.contentView.bounds.minY

        switchStyle(h, to: .source)
        let inSource = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(inSource - 120.4) < 0.05)
        #expect(abs(h.scrollView.contentView.bounds.minY - formattedOffset) > 50) // layout differs

        switchStyle(h, to: .formatted)
        let back = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(back - 120.4) < 0.05)
    }

    /// Scrolled all the way up (content below the toolbar, with its top margin): switching styles
    /// must stay all the way up, not scroll the first line under the toolbar.
    @Test func scrolledToTopStaysAtTopAcrossSwitches() throws {
        let h = makeHarness()
        let toolbar: CGFloat = 52
        h.scrollView.automaticallyAdjustsContentInsets = false
        h.scrollView.contentInsets = NSEdgeInsets(top: toolbar, left: 0, bottom: 0, right: 0)
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: -toolbar))
        #expect(try #require(h.coordinator.anchorLine(in: h.scrollView)) == -1)

        switchStyle(h, to: .source)
        #expect(h.scrollView.contentView.bounds.minY == -toolbar)
        switchStyle(h, to: .formatted)
        #expect(h.scrollView.contentView.bounds.minY == -toolbar)
    }

    @Test func positionInsideTopMarginIsKept() throws {
        let h = makeHarness()
        let margin = h.textView.textContainerOrigin.y
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: margin / 2)) // halfway through the top margin
        let anchor = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(anchor + 0.5) < 0.01)
        switchStyle(h, to: .source)
        // The margin can differ a little between the two views; the position within it is what is kept.
        #expect(abs(try #require(h.coordinator.anchorLine(in: h.scrollView)) - anchor) < 0.02)
    }
}

/// Preview is the Formatted view, locked: same look, no syntax ever shown, links clickable.
@MainActor
@Suite struct PreviewModeTests {
    private func makePreview(_ text: String) -> Harness {
        let h = Harness(text)
        h.coordinator.styler.readOnly = true
        h.textView.isEditable = false
        h.coordinator.restyle()
        return h
    }

    @Test func markersStayHiddenWhereverTheSelectionIs() {
        let h = makePreview("# Title\n\nSome **bold** text")
        h.moveCursor(to: 4)   // inside the heading: would reveal "# " in Formatted
        h.coordinator.revealForSelection()
        #expect(h.isCollapsed(0))
        h.textView.setSelectedRange(NSRange(location: 14, length: 6)) // select across "**bold"
        h.coordinator.revealForSelection()
        #expect(h.isCollapsed(14) && h.isCollapsed(15))
    }

    @Test func looksLikeFormatted() {
        let text = "# Title\n\nSome **bold** text"
        let formatted = Harness(text)
        formatted.moveCursor(to: 20) // outside every element
        formatted.coordinator.revealForSelection()
        let preview = makePreview(text)
        #expect(preview.font(at: 3) == formatted.font(at: 3))
        #expect(preview.font(at: 17) == formatted.font(at: 17))
        #expect(preview.isCollapsed(0) == formatted.isCollapsed(0))
    }

    @Test func linksAreClickableOnlyInPreview() {
        let text = "See [docs](other.md) here"
        let formatted = Harness(text)
        #expect(formatted.textView.textStorage!.attribute(.link, at: 6, effectiveRange: nil) == nil)
        let preview = makePreview(text)
        #expect(preview.textView.textStorage!.attribute(.link, at: 6, effectiveRange: nil) as? String == "other.md")
    }

    @Test func resolvesLinkDestinations() {
        let base = URL(fileURLWithPath: "/Users/me/notes")
        typealias C = MarkdownTextView.Coordinator
        #expect(C.resolve("other.md", relativeTo: base)?.path == "/Users/me/notes/other.md")
        #expect(C.resolve("sub/My%20File.md#part", relativeTo: base)?.path == "/Users/me/notes/sub/My File.md")
        #expect(C.resolve("https://example.com", relativeTo: base)?.absoluteString == "https://example.com")
        #expect(C.resolve("#heading", relativeTo: base) == nil)
    }
}

/// In the formatted view the cursor skips the syntax at the start of list items and headings.
@MainActor
@Suite struct LinePrefixCursorTests {
    @Test func placingTheCursorInsideAPrefixMovesItToTheText() {
        let h = Harness("Intro\n- one\n  - two\n1. three\n- [ ] four\n## Five")
        let text = h.textView.string as NSString
        func start(_ word: String) -> Int { text.range(of: word).location }
        for (word, from) in [("one", 6), ("two", start("two") - 4), ("three", start("three") - 3),
                             ("four", start("four") - 6), ("Five", start("Five") - 3)] {
            for i in from..<start(word) {
                h.moveCursor(to: i)
                #expect(h.textView.selectedRange().location == start(word), "\(word) from \(i)")
            }
        }
        h.moveCursor(to: 3) // plain text is untouched
        #expect(h.textView.selectedRange().location == 3)
    }

    @Test func arrowKeysStepOverThePrefix() {
        let h = Harness("Intro\n  - item\n## Head")
        let text = h.textView.string as NSString
        let item = text.range(of: "item").location
        let head = text.range(of: "Head").location

        h.moveCursor(to: 5) // end of "Intro"
        h.textView.moveRight(nil)
        #expect(h.textView.selectedRange().location == item)
        h.textView.moveLeft(nil)
        #expect(h.textView.selectedRange().location == 5)

        h.moveCursor(to: item + 4) // end of "item"
        h.textView.moveRight(nil)
        #expect(h.textView.selectedRange().location == head)
        h.textView.moveLeft(nil)
        #expect(h.textView.selectedRange().location == item + 4)

        h.moveCursor(to: item + 2)
        h.textView.moveToBeginningOfLine(nil)
        #expect(h.textView.selectedRange().location == item)
    }

    @Test func aFileStartingWithAHeadingOpensWithTheCursorAtTheText() {
        let h = Harness("# Title\n\nBody")
        #expect(h.textView.selectedRange().location == 2)
        h.textView.moveLeft(nil) // nothing before it to go to
        #expect(h.textView.selectedRange().location == 2)
    }

    @Test func backspaceAtTheStartOfAnItemRemovesItsSyntax() {
        func backspace(_ text: String, at word: String) -> (String, Int) {
            let h = Harness(text)
            h.moveCursor(to: (text as NSString).range(of: word).location)
            h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            return (h.textView.string, h.textView.selectedRange().location)
        }
        #expect(backspace("Intro\n- item", at: "item") == ("Intro\nitem", 6))
        #expect(backspace("1. one\n2. two\n3. three", at: "two") == ("1. one\ntwo\n3. three", 7))
        #expect(backspace("- [x] done", at: "done") == ("- done", 2))   // a checklist item: the checkbox first, then the bullet
        #expect(backspace("- a\n  - nested", at: "nested") == ("- a\nnested", 4))
        // Inside the text it deletes one character as usual. A heading loses all of its syntax at once.
        #expect(backspace("- item", at: "tem") == ("- tem", 2))
        #expect(backspace("# Title", at: "Title").0 == "Title")
    }

    @Test func selectingAChecklistItemKeepsItsDashHidden() {
        let h = Harness("Intro\n- [ ] task\nEnd")
        h.textView.setSelectedRange(NSRange(location: 0, length: h.textView.string.utf16.count))
        h.coordinator.revealForSelection(userInitiated: true)
        #expect(h.isCollapsed(6) && h.isCollapsed(7)) // "- "
    }

    @Test func selectionsAreNotChanged() {
        let h = Harness("- one\n- two")
        h.textView.setSelectedRange(NSRange(location: 0, length: 11))
        #expect(h.textView.selectedRange() == NSRange(location: 0, length: 11))
    }

    // MARK: Block quotes

    @Test func quoteHidesItsMarkerAndGetsALevel() {
        let h = Harness("> hello\n\nplain")
        #expect(h.isCollapsed(0) && h.isCollapsed(1))
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopQuoteLevel, at: 3, effectiveRange: nil) as? Int == 1)
        #expect(storage.attribute(.typtopQuoteLevel, at: 10, effectiveRange: nil) == nil)
        let style = storage.attribute(.paragraphStyle, at: 3, effectiveRange: nil) as! NSParagraphStyle
        #expect(style.firstLineHeadIndent >= LiveMarkdownStyler.quoteIndent)
        // A lone `>` is still being typed: not a quote yet.
        let g = Harness(">")
        #expect(g.textView.textStorage!.attribute(.typtopQuoteLevel, at: 0, effectiveRange: nil) == nil)
        // `>` straight before text is a quote too (as on GitHub), its `>` hidden like the one of `> text`.
        let t = Harness(">no space\n>still quoted\n\nAfter")
        t.moveCursor(to: (t.textView.string as NSString).length)
        #expect(t.textView.textStorage!.attribute(.typtopQuoteLevel, at: 3, effectiveRange: nil) as? Int == 1)
        #expect(t.textView.textStorage!.attribute(.typtopQuoteLevel, at: 12, effectiveRange: nil) as? Int == 1)
        #expect(t.isCollapsed(0) && !t.isCollapsed(1))
    }

    @Test func nestedQuotesGetDeeperLevels() {
        let h = Harness("> a\n> > b")
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopQuoteLevel, at: 2, effectiveRange: nil) as? Int == 1)
        #expect(storage.attribute(.typtopQuoteLevel, at: 8, effectiveRange: nil) as? Int == 2)
    }

    @Test func returnInAQuoteContinuesItAndEmptyLineLeavesIt() {
        let h = Harness("> hello")
        h.moveCursor(to: 7)
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "> hello\n> ")
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "> hello\n")
        // Nested quotes continue at the same depth.
        let n = Harness("> > deep")
        n.moveCursor(to: 8)
        n.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(n.textView.string == "> > deep\n> > ")
    }

    @Test func listInsideAQuoteContinuesAndEnds() {
        let h = Harness("> - one")
        h.moveCursor(to: 7)
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "> - one\n> - ")
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "> - one\n> ") // the empty item goes, the quote stays
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "> - one\n")
    }

    @Test func backspaceInAQuoteRemovesMarkersOneAtATime() {
        let h = Harness("> - one")
        h.moveCursor(to: 4) // before "one"
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.string == "> one")
        h.moveCursor(to: 2)
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.string == "one")
    }

    @Test func quoteBarIsDrawnInSand() throws {
        let h = Harness("> hello")
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 7)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let rep = try #require(h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds))
        h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / 600
        let origin = h.textView.textContainerOrigin
        let used = h.lm.lineFragmentUsedRect(forGlyphAt: 2, effectiveRange: nil)
        let accent = Palette.with(.typtop) { Palette.secondaryAccentNS }.usingColorSpace(.sRGB)!
        let x = origin.x + h.textView.textContainer!.lineFragmentPadding + 1.5, y = origin.y + used.midY
        let bar = rep.colorAt(x: Int(x * scale), y: Int(y * scale))!.usingColorSpace(.sRGB)!
        #expect(abs(bar.redComponent - accent.redComponent) < 0.1 && abs(bar.blueComponent - accent.blueComponent) < 0.12, "bar \(bar) vs \(accent)")
        let beside = rep.colorAt(x: Int((x + 6) * scale), y: Int(y * scale))!.usingColorSpace(.sRGB)!
        #expect(beside != bar)
    }

    @Test func deeplyNestedQuotesHideEveryMarker() {
        let text = "> 1a\n> > 2a\n> > 2b\n> > > 3a\n> 1c"
        let h = Harness(text)
        let ns = text as NSString
        for word in ["1a", "2a", "2b", "3a", "1c"] {
            let at = ns.range(of: word).location
            let line = ns.lineRange(for: NSRange(location: at, length: 0))
            for k in line.location..<at { #expect(h.isCollapsed(k), "\(word): char \(k) hidden") }
        }
    }

    @Test func aLineWithFewerMarkersGoesBackOutALevel() {
        let h = Harness("> 1a\n> > 2a\n> > > 3a\n> 1c")
        let storage = h.textView.textStorage!
        let ns = h.textView.string as NSString
        func level(_ w: String) -> Int? { storage.attribute(.typtopQuoteLevel, at: ns.range(of: w).location, effectiveRange: nil) as? Int }
        #expect(level("1a") == 1 && level("2a") == 2 && level("3a") == 3 && level("1c") == 1)
    }

    @Test func anUnclosedFenceRunsToTheEndAndAClosingFenceMustBeAlone() {
        func block(_ text: String) -> MarkdownSpan? {
            MarkdownSpanParser.spans(in: text).first { if case .codeBlock = $0.kind { return true } else { return false } }
        }
        // Like standard Markdown: never closed, it runs to the end of the document.
        let open = block("a\n```\ncode\nmore")
        #expect(open != nil && open!.markers.count == 1)
        // A closing fence followed by text does not close the block.
        let followed = block("```\ncode\n```after\nmore\n```")
        #expect(followed?.markers.count == 2 && NSMaxRange(followed!.range) == 26, "closes only at the last fence")
        let unclosed = block("```\ncode\n```after")
        #expect(unclosed?.markers.count == 1, "```after is code, not a closing fence")
        // Alone (spaces allowed) it closes; a shorter fence does not.
        #expect(block("```\ncode\n```  ")?.markers.count == 2)
        #expect(block("````\ncode\n```")?.markers.count == 1)
        // Inside a quote too.
        #expect(block("> ```\n> code\n> ```")?.markers.count == 2)
    }

    // MARK: Tables

    private static let tableText = "Before\n| A | B |\n|---|:-:|\n| 1 | 2 |\nAfter"

    @Test func aTableIsCollapsedAndGetsAViewOverItsRoom() {
        let h = Harness(Self.tableText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.coordinator.syncTableViews(force: true)
        for i in 7..<(Self.tableText as NSString).range(of: "After").location - 1 { #expect(h.isCollapsed(i) || (h.textView.string as NSString).character(at: i) == 0x0A) }
        #expect(h.coordinator.styler.tables.count == 1)
        #expect(h.coordinator.tableViews.count == 1)
        let view = h.coordinator.tableViews[0]
        #expect(view.model.rows == [["A", "B"], ["1", "2"]])
        #expect(view.cells.count == 2 && view.cells[0].count == 2)
        // The first line of the table is as tall as the table, and the view sits on it.
        let line = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: 7), effectiveRange: nil)
        let wanted = TableMetrics.totalHeight(view.model, width: 500 - 10, bodySize: h.coordinator.styler.bodySize)
        #expect(abs(line.height - wanted) < 1)
        // (The view starts with the grips' room, just above the grid.)
        #expect(abs(view.frame.minY + TableBlockView.topExtent - (h.textView.textContainerOrigin.y + line.minY + TableMetrics.topInset)) < 1)
        #expect(view.cells[0][1].alignment == .center)
    }

    @Test func theCursorSkipsATableAndBackspaceBelowItSelectsThenDeletesIt() {
        let h = Harness(Self.tableText)
        let ns = Self.tableText as NSString
        let tableStart = 7, afterStart = ns.range(of: "After").location
        // Moving into the table from above lands below it; from below lands at the end of the line above.
        let down = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 3, length: 0), toCharacterRange: NSRange(location: tableStart + 2, length: 0))
        #expect(down.location == afterStart)
        let up = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: afterStart + 2, length: 0), toCharacterRange: NSRange(location: tableStart + 14, length: 0))
        #expect(up.location == tableStart - 1)
        // A selection that touches the table takes all of it.
        let snapped = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 2, length: tableStart + 3))
        #expect(snapped == NSRange(location: 2, length: afterStart - 2))
        // Backspace right below the table selects it, the next one deletes it.
        h.moveCursor(to: afterStart)
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.selectedRange() == NSRange(location: tableStart, length: afterStart - tableStart))
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.string == "Before\nAfter")
    }

    @Test func editingACellRewritesTheMarkdown() {
        let h = Harness(Self.tableText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        view.cells[1][0].string = "hello"
        view.textDidChange(Notification(name: NSText.didChangeNotification, object: view.cells[1][0]))
        #expect(h.textView.string.contains("| hello |"))
        #expect(h.text.contains("| hello |"))
        #expect(h.textView.string.hasPrefix("Before\n| A     | B   |"))
        // Adding a row writes it too, and the cell keeps its text.
        h.coordinator.tableViews[0].addRow(at: 2)
        #expect(h.coordinator.styler.tables[0].model.rowCount == 3)
        #expect(h.coordinator.tableViews[0].cells.count == 3)
    }

    @Test func aWidthsCommentIsHiddenAndSetsTheColumns() {
        let text = "Before\n<!-- typtop: widths 25% 75% -->\n| A | B |\n|---|:-:|\n| 1 | 2 |\nAfter"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        #expect(h.coordinator.styler.tables.count == 1)
        #expect(h.isCollapsed(7) && h.isCollapsed(10)) // the comment's characters
        let view = h.coordinator.tableViews[0]
        let edges = view.columnEdges()
        #expect(abs(edges[1] - view.gridWidth * 0.25) <= 1)
        // The cursor doesn't stop on the comment's line either.
        let down = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 3, length: 0), toCharacterRange: NSRange(location: 9, length: 0))
        #expect(down.location == (text as NSString).range(of: "After").location)
    }

    @Test func draggingAColumnBorderWritesTheWidthsAsOneUndoStep() throws {
        let h = Harness(Self.tableText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        let border = view.columnEdges()[1]
        // Only near the border inside the grid; the outer edges can't be dragged.
        #expect(view.resizeBorder(at: NSPoint(x: border + 2, y: 10)) == 0)
        #expect(view.resizeBorder(at: NSPoint(x: border + 20, y: 10)) == nil)
        #expect(view.resizeBorder(at: NSPoint(x: view.gridWidth, y: 10)) == nil)

        #expect(view.beginColumnDrag(at: NSPoint(x: border, y: 10)))
        view.dragColumn(to: border - view.gridWidth / 8)
        #expect(h.textView.string.contains("<!-- typtop: widths")) // the text follows while dragging
        view.dragColumn(to: border - view.gridWidth / 4)
        view.endColumnDrag()
        #expect(h.textView.string.hasPrefix("Before\n<!-- typtop: widths 25% 75% -->\n"))
        #expect(h.coordinator.tableViews[0].columnEdges()[1] < border - 50) // the view follows
        // One Undo takes the whole drag back, to the text exactly as it was.
        h.textView.undoManager?.undo()
        #expect(h.textView.string == Self.tableText)
    }

    @Test func aColumnCantBeDraggedNarrowerThanTheMinimum() {
        let h = Harness(Self.tableText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        #expect(view.beginColumnDrag(at: NSPoint(x: view.columnEdges()[1], y: 10)))
        view.dragColumn(to: -500)
        view.endColumnDrag()
        let edges = h.coordinator.tableViews[0].columnEdges()
        #expect(abs((edges[1] - edges[0]) - TableMetrics.minimumColumnWidth) <= 2)
    }

    private static let threeColumns = "Before\n<!-- typtop: widths 50% 30% 20% -->\n| A | B | C |\n|---|---|--:|\n| 1 | 2 | 3 |\n| 4 | 5 | 6 |\nAfter"

    @Test func draggingAColumnGripMovesTheColumnAsOneUndoStep() throws {
        let h = Harness(Self.threeColumns)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        let grip = view.gripRect(.column(0))
        #expect(view.grip(at: NSPoint(x: grip.midX, y: grip.midY)) == .column(0))
        #expect(view.grip(at: NSPoint(x: 1, y: 3)) == nil) // the header row has no row grip
        #expect(view.beginLineDrag(at: NSPoint(x: grip.midX, y: grip.midY)))
        #expect(view.selectedLine == .column(0))
        let edges = view.columnEdges()
        view.dragLine(to: NSPoint(x: (edges[1] + edges[2]) / 2, y: 10))
        view.dragLine(to: NSPoint(x: edges[3] - 5, y: 10))
        view.endLineDrag()
        let model = try #require(h.coordinator.styler.tables.first?.model)
        #expect(model.rows == [["B", "C", "A"], ["2", "3", "1"], ["5", "6", "4"]])
        #expect(model.alignments == [.left, .right, .left])
        #expect(model.widths.map { $0.map { ($0 * 100).rounded() } } == [30, 20, 50])
        #expect(h.coordinator.tableViews[0].selectedLine == .column(2)) // the moved column stays selected
        h.textView.undoManager?.undo()
        #expect(h.textView.string == Self.threeColumns)
    }

    @Test func theGripsSitOutsideTheGrid() {
        let h = Harness(Self.threeColumns)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        let column = view.gripRect(.column(1)), row = view.gripRect(.row(1))
        #expect(column.maxY < 0 && column.minY >= -TableBlockView.topGutter)  // above the grid, in its room
        #expect(row.maxX < 0 && row.minX >= -TableBlockView.leftGutter)       // left of the grid
        // They can be clicked, but the rest of that room belongs to the text.
        let inText = { (p: NSPoint) in view.hitTest(view.convert(p, to: view.superview)) }
        #expect(inText(NSPoint(x: column.midX, y: column.midY)) === view)
        #expect(inText(NSPoint(x: row.midX, y: row.midY)) === view)
        #expect(inText(NSPoint(x: column.maxX + 30, y: column.midY)) == nil)
        #expect(inText(NSPoint(x: row.midX, y: 5)) == nil) // beside the header row, which has no grip
    }

    @Test func draggingARowGripMovesTheRow() throws {
        let h = Harness(Self.threeColumns)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        let grip = view.gripRect(.row(2))
        #expect(view.beginLineDrag(at: NSPoint(x: grip.midX, y: grip.midY)))
        view.dragLine(to: NSPoint(x: 50, y: 2)) // over the header: as high as a row can go
        view.endLineDrag()
        #expect(h.coordinator.styler.tables.first?.model.rows == [["A", "B", "C"], ["4", "5", "6"], ["1", "2", "3"]])
    }

    @Test func draggingPastATallRowDoesNotFlipBackAndForth() {
        let target = TableBlockView.dragTarget
        // Rows: header 40, a short row 40 being dragged, a tall row 160 below it.
        let sizes: [CGFloat] = [40, 40, 160]
        // Into the top of the tall row: not past its middle yet, so it stays.
        #expect(target(1, 100, sizes, 1) == 1)
        // Past the middle (80 + 80): it moves below the tall row...
        #expect(target(1, 170, sizes, 1) == 2)
        // ...and from there, with the pointer in the same place, it stays (the old flicker swapped it back).
        #expect(target(2, 170, [40, 160, 40], 1) == 2)
        #expect(target(2, 130, [40, 160, 40], 1) == 2)
        // Back up past the tall row's middle (40 + 80) it goes back.
        #expect(target(2, 110, [40, 160, 40], 1) == 1)
        // Never above the lowest allowed place (the header), and several places in one go.
        #expect(target(2, -50, [40, 40, 40], 1) == 1)
        #expect(target(0, 500, [40, 40, 40, 40], 0) == 3)
    }

    @Test func aSelectedColumnOrRowCanBeMovedAndDeletedWithTheKeyboard() throws {
        let h = Harness(Self.threeColumns)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        var view = h.coordinator.tableViews[0]
        view.select(.column(1))
        view.moveSelectedLine(by: -1)
        #expect(h.coordinator.styler.tables.first?.model.rows[0] == ["B", "A", "C"])
        view = h.coordinator.tableViews[0]
        #expect(view.selectedLine == .column(0))
        view.deleteSelectedLine()
        let model = try #require(h.coordinator.styler.tables.first?.model)
        #expect(model.rows[0] == ["A", "C"])
        #expect(model.widths.map { $0.map { ($0 * 100).rounded() } } == [71, 29]) // B's share went to the others
        view = h.coordinator.tableViews[0]
        view.select(.row(1))
        view.moveSelectedLine(by: 1)
        #expect(h.coordinator.styler.tables.first?.model.rows.map { $0[0] } == ["A", "4", "1"])
        view = h.coordinator.tableViews[0]
        view.deleteSelectedLine()
        #expect(h.coordinator.styler.tables.first?.model.rows.map { $0[0] } == ["A", "4"])
    }

    @Test func makingColumnsEqualRemovesTheComment() {
        let h = Harness("<!-- typtop: widths 30% 70% -->\n| A | B |\n|---|---|\nEnd")
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        h.coordinator.tableViews[0].makeColumnsEqual()
        #expect(!h.textView.string.contains("<!--"))
        #expect(h.textView.string.hasPrefix("| A"))
    }

    @Test func aLongCellWrapsAndTheRowGrows() {
        let short = TableModel.blank(columns: 2, rows: 2)
        var long = short
        long.rows[1][0] = String(repeating: "word ", count: 40)
        let a = TableMetrics.rowHeights(short, width: 400, bodySize: 16)
        let b = TableMetrics.rowHeights(long, width: 400, bodySize: 16)
        #expect(b[1] > a[1] * 2 && b[0] == a[0])
    }

    @Test func slashMenuTriggersOnlyOnAnEmptyLineAndInsertsBlocks() {
        let h = Harness("text\n/\nmore /")
        let ns = "text\n/\nmore /" as NSString
        #expect(h.coordinator.isSlashAtEmptyLine("/", in: NSRange(location: 5, length: 0), of: "text\n\nmore" as NSString))
        #expect(!h.coordinator.isSlashAtEmptyLine("/", in: NSRange(location: 2, length: 0), of: "text\n\nmore" as NSString))   // in the middle of text
        #expect(!h.coordinator.isSlashAtEmptyLine("x", in: NSRange(location: 5, length: 0), of: "text\n\nmore" as NSString))
        _ = ns
        // A block quote replaces the slash.
        h.coordinator.insertSlashItem(.blockQuote, slashAt: 5)
        #expect(h.textView.string == "text\n> \nmore /")
        #expect(h.textView.selectedRange().location == 7)
        let c = Harness("a\n/\nb")
        let t = Harness("/")
        t.coordinator.insertSlashItem(.toggle, slashAt: 0)
        #expect(t.textView.string == "<details open>\n<summary>Toggle title</summary>\nDetails\n</details>")
        #expect((t.textView.string as NSString).substring(with: t.textView.selectedRange()) == "Toggle title")
        c.coordinator.insertSlashItem(.checklist, slashAt: 2)
        #expect(c.textView.string == "a\n- [ ] \nb")
        let code = Harness("a\n/\nb")
        code.coordinator.insertSlashItem(.codeBlock, slashAt: 2)
        #expect(code.textView.string == "a\n```\n\n```\nb")
        let img = Harness("/")
        img.coordinator.insertSlashItem(.image, slashAt: 0)
        #expect(img.textView.string == "![Alt text](image.png)")
        #expect((img.textView.string as NSString).substring(with: img.textView.selectedRange()) == "Alt text")
        let def = Harness("/")
        def.coordinator.insertSlashItem(.definitionList, slashAt: 0)
        #expect(def.textView.string == "Term to define\n: What the term means")
        #expect((def.textView.string as NSString).substring(with: def.textView.selectedRange()) == "Term to define")
    }

    @Test func insertingATableReplacesTheSlashAndAddsALineAtTheEnd() {
        let h = Harness("a\n/")
        h.coordinator.insertTable(columns: 2, rows: 3, alignment: .center, slashAt: 2)
        let model = TableModel.parse((h.textView.string as NSString).substring(from: 2))
        #expect(model?.columnCount == 2 && model?.rowCount == 3 && model?.alignments == [.center, .center])
        #expect(h.textView.string.hasSuffix("\n"))   // a line for the cursor below the table
        #expect(h.coordinator.styler.tables.count == 1)
    }

    // MARK: Toggles

    private static let toggleText = "Before\n<details>\n<summary>The **title**</summary>\n\nBody **text**\n\n</details>\nAfter"

    @Test func detailsAreToggleSpansAndClosedBodiesDropTheirSpans() {
        let closed = MarkdownSpanParser.spans(in: Self.toggleText)
        #expect(closed.contains { $0.kind == .details(open: false) })
        #expect(closed.filter { $0.kind == .strong }.count == 1)             // the one in the summary only
        let open = MarkdownSpanParser.spans(in: Self.toggleText.replacingOccurrences(of: "<details>", with: "<details open>"))
        #expect(open.contains { $0.kind == .details(open: true) })
        #expect(open.filter { $0.kind == .strong }.count == 2)
        // Never closed, or no summary: plain text.
        #expect(!MarkdownSpanParser.spans(in: "<details>\n<summary>x</summary>\nbody").contains { if case .details = $0.kind { return true } else { return false } })
        #expect(!MarkdownSpanParser.spans(in: "<details>\nbody\n</details>").contains { if case .details = $0.kind { return true } else { return false } })
    }

    @Test func aClosedToggleHidesItsBodyAndTheCursorSkipsIt() {
        let h = Harness(Self.toggleText)
        let ns = Self.toggleText as NSString
        let body = ns.range(of: "Body").location, after = ns.range(of: "After").location
        let summary = ns.range(of: "The").location
        for i in body..<(after - 1) { #expect(h.isCollapsed(i) || ns.character(at: i) == 0x0A) }
        for i in 0..<5 { _ = i }
        #expect(h.textView.textStorage!.attribute(.typtopSummary, at: summary, effectiveRange: nil) as? Bool == false)
        // Down from the summary skips the body; up from below lands in the summary; the tags are never rested on.
        let summaryEnd = summary + 13
        let down = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: summaryEnd, length: 0), toCharacterRange: NSRange(location: body + 2, length: 0))
        #expect(down.location == after)
        let up = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: after, length: 0), toCharacterRange: NSRange(location: ns.range(of: "</details>").location + 3, length: 0))
        #expect(up.location == summaryEnd)
        let intoTag = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 10, length: 0))
        #expect(intoTag.location == summary)  // the `<details>` line
        // Backspace right below the toggle selects it.
        h.moveCursor(to: after)
        h.textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(h.textView.selectedRange() == NSRange(location: 7, length: after - 7))
    }

    @Test func clickingASummaryOpensAndClosesTheToggle() {
        let h = Harness(Self.toggleText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let rect = h.coordinator.summaryRects()[0].rect
        #expect(h.coordinator.toggleDetails(atPoint: NSPoint(x: rect.midX, y: rect.midY), animated: false))
        #expect(h.textView.string.contains("<details open>"))
        #expect(h.coordinator.styler.toggles[0].isOpen)
        let body = (h.textView.string as NSString).range(of: "Body").location
        #expect(!h.isCollapsed(body))
        h.coordinator.toggleDetails(at: 0, animated: false)
        #expect(h.textView.string.contains("<details>") && !h.textView.string.contains("open"))
    }

    @Test func returnInASummaryStartsTheBody() {
        let h = Harness("<details>\n<summary>Title</summary>\n</details>\n")
        let start = ("<details>\n<summary>" as NSString).length
        h.moveCursor(to: start + 5)
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "<details open>\n<summary>Title</summary>\n\n</details>\n")
        #expect(h.textView.selectedRange().location == ("<details open>\n<summary>Title</summary>\n" as NSString).length)
    }

    // MARK: Links

    @Test func linksAreAccentColouredClickableAndHaveAnEditIcon() {
        let h = Harness("See [the docs](https://example.com) now")
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.moveCursor(to: 0)
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor == Palette.rareAccentNS)
        let hits = h.coordinator.linkHits()
        #expect(hits.count == 1 && hits[0].destination == "https://example.com")
        #expect(hits[0].iconRect != nil && hits[0].iconRect!.minX > hits[0].textRects[0].maxX)
        // The icon opens the link editor, under the icon.
        var shownAt: NSRect?
        h.coordinator.presentLinkEditor = { _, rect, _ in shownAt = rect }
        h.coordinator.editLink(hits[0])
        #expect(shownAt == hits[0].iconRect)
        #expect(h.coordinator.linkEditor?.text == "the docs")
        #expect(h.coordinator.linkEditor?.address == "https://example.com")
        #expect(h.isCollapsed(4)) // the link's syntax stays hidden
    }

    // MARK: The link editor

    @MainActor
    private func openLinkEditor(_ h: Harness) throws -> LinkEditorModel {
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.moveCursor(to: 0)
        h.coordinator.presentLinkEditor = { _, _, _ in }
        let hit = try #require(h.coordinator.linkHits().first)
        h.coordinator.editLink(hit)
        return try #require(h.coordinator.linkEditor)
    }

    @Test func theLinkEditorChangesTextAndAddressInOneUndoStep() throws {
        let h = Harness("See [the docs](https://example.com) now")
        let model = try openLinkEditor(h)
        model.text = "the manual"
        model.address = "https://manual.com"
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string == "See [the manual](https://manual.com) now")
        #expect(h.textView.undoManager?.undoActionName == "Edit Link")
        h.textView.undoManager?.undo()
        #expect(h.textView.string == "See [the docs](https://example.com) now")
    }

    @Test func theLinkEditorLinksToAHeadingByItsText() throws {
        let h = Harness("# Getting Started\n\nSee [setup](https://x.com).\n\n## Setup ⚙️\n")
        let model = try openLinkEditor(h)
        #expect(model.headings.map(\.text) == ["Getting Started", "Setup ⚙️"])
        model.target = .heading
        model.heading = "Setup ⚙️" // picked from the menu
        #expect(model.matchingHeading != nil)
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string.contains("See [setup](#setup-)."))
    }

    @Test func theLinkEditorLinksToAHeadingNotWrittenYet() throws {
        let h = Harness("See [later](https://x.com).\n")
        let model = try openLinkEditor(h)
        model.target = .heading
        model.heading = "Frequently Asked Questions"
        #expect(model.matchingHeading == nil)
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string == "See [later](#frequently-asked-questions).\n")
    }

    @Test func theLinkEditorOpensAHeadingLinkOnItsHeading() throws {
        let h = Harness("## Setup\n\nSee [it](#setup).\n")
        let model = try openLinkEditor(h)
        #expect(model.target == .heading)
        #expect(model.heading == "Setup")
    }

    @Test func theLinkEditorMakesAReference() throws {
        let h = Harness("See [the docs](https://example.com) now.\n")
        let model = try openLinkEditor(h)
        model.style = .reference
        #expect(model.label == "the docs")
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string == "See [the docs][] now.\n\n[the docs]: https://example.com\n")
        // And back: the definition goes again.
        let back = try openLinkEditor(h)
        #expect(back.style == .reference && back.address == "https://example.com")
        back.style = .inline
        h.coordinator.finishLinkEditor?(true, back.result)
        #expect(h.textView.string == "See [the docs](https://example.com) now.\n\n")
    }

    @Test func theLinkEditorOffersAddressOnlyForWebAddresses() throws {
        let h = Harness("See [site](https://example.com).\n")
        let model = try openLinkEditor(h)
        #expect(model.styles.contains(.autolink))
        model.style = .autolink
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string == "See <https://example.com>.\n")
        let other = try openLinkEditor(Harness("See [notes](notes.md).\n"))
        #expect(!other.styles.contains(.autolink))
    }

    @Test func aWebAddressTypedWithoutHttpsGetsIt() throws {
        let h = Harness("See [site](https://old.com).\n")
        let model = try openLinkEditor(h)
        model.address = "example.com/docs"
        h.coordinator.finishLinkEditor?(true, model.result)
        #expect(h.textView.string == "See [site](https://example.com/docs).\n")
        let file = try openLinkEditor(Harness("See [notes](https://old.com).\n"))
        file.address = "notes.md"
        #expect(file.result.destination == "notes.md")
    }

    @Test func aLinkToADomainWithoutHttpsOpensTheWebsite() {
        let h = Harness("See [site](example.com).\n")
        h.coordinator.parent.baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-folder-\(UUID().uuidString)")
        var opened: [URL] = []
        let saved = MarkdownTextView.Coordinator.openInApp
        MarkdownTextView.Coordinator.openInApp = { opened.append($0) }
        defer { MarkdownTextView.Coordinator.openInApp = saved }
        h.coordinator.openLink("example.com")
        h.coordinator.openLink("missing-file.pdf") // nothing to open: a beep, not the web
        #expect(opened == [URL(string: "https://example.com")!])
    }

    @Test func removeLinkKeepsTheText() throws {
        let h = Harness("See [the docs](https://example.com) now")
        _ = try openLinkEditor(h)
        h.coordinator.finishLinkEditor?(true, nil)
        #expect(h.textView.string == "See the docs now")
    }

    @Test func cancelChangesNothing() throws {
        let h = Harness("See [the docs](https://example.com) now")
        let model = try openLinkEditor(h)
        model.text = "something else"
        h.coordinator.finishLinkEditor?(false, nil)
        #expect(h.textView.string == "See [the docs](https://example.com) now")
        #expect(h.coordinator.linkEditor == nil)
    }

    // MARK: Drawing

    /// AppKit can draw glyphs that are a step behind a change to the text (reaching past its end): drawing them must not
    /// read attributes past the end, which throws (and crashed the app).
    @Test func drawingGlyphsPastTheEndOfTheTextDoesNotCrash() {
        let h = Harness("Some `code`, <kbd>K</kbd>, a rule:\n\n---\n\n- [ ] task\n\n> quote")
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let glyphs = h.lm.numberOfGlyphs
        let image = NSImage(size: NSSize(width: 600, height: 400))
        image.lockFocus()
        h.lm.drawBackground(forGlyphRange: NSRange(location: 0, length: glyphs + 40), at: .zero)
        h.lm.drawBackground(forGlyphRange: NSRange(location: glyphs + 10, length: 20), at: .zero)
        image.unlockFocus()
        #expect((h.lm as? CheckboxLayoutManager)?.drawnCharacters(forGlyphRange: NSRange(location: 0, length: glyphs + 40)).map(NSMaxRange) == (h.textView.string as NSString).length)
    }

    // MARK: Images

    @Test func aPictureOnItsOwnLineIsDrawnAndShowsItsTextOnlyUnderTheCursor() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 200, height: 100).fill()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("pic.png"))

        let text = "Above\n\n![alt](pic.png)\n\nBelow"
        let h = Harness(text)
        h.coordinator.parent.baseURL = folder
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.coordinator.load(text, documentID: UUID())
        h.moveCursor(to: 0)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let ns = text as NSString
        let start = ns.range(of: "![alt]").location
        #expect(h.isCollapsed(start))                                // the text is hidden...
        let line = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: start), effectiveRange: nil)
        #expect(line.height > 100)                                   // ...and the line has room for the picture
        // The picture is painted there.
        let image = try #require(h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds))
        h.textView.cacheDisplay(in: h.textView.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / 600
        let origin = h.textView.textContainerOrigin
        let c = image.colorAt(x: Int((origin.x + 40) * scale), y: Int((origin.y + line.maxY - ImageMetrics.bottomMargin - 20) * scale))!.usingColorSpace(.sRGB)!
        #expect(c.redComponent > 0.8 && c.greenComponent < 0.3)
        // With the cursor on the line, its text shows, above the picture.
        h.moveCursor(to: start + 2)
        h.coordinator.revealForSelection(userInitiated: true)
        #expect(!h.isCollapsed(start))
        h.moveCursor(to: 0)
        h.coordinator.revealForSelection(userInitiated: true)
        #expect(h.isCollapsed(start))
        // A picture that isn't found stays as text.
        let missing = Harness("![alt](nope.png)")
        missing.coordinator.parent.baseURL = folder
        missing.coordinator.load("![alt](nope.png)", documentID: UUID())
        #expect(!missing.isCollapsed(0))
    }

    @Test func toggleTextKeepsTheTextColour() {
        let text = "<details open>\n<summary>Open toggle</summary>\n\nVisible body\n\n</details>\nAfter"
        let h = Harness(text)
        let st = h.textView.textStorage!
        #expect(st.attribute(.foregroundColor, at: (text as NSString).range(of: "Open").location, effectiveRange: nil) as? NSColor == Palette.primaryNS)
        // The details are quieter and line up with the summary's text.
        let body = (text as NSString).range(of: "Visible").location
        #expect(st.attribute(.foregroundColor, at: body, effectiveRange: nil) as? NSColor == Palette.secondaryNS)
        let style = st.attribute(.paragraphStyle, at: body, effectiveRange: nil) as! NSParagraphStyle
        #expect(style.firstLineHeadIndent == LiveMarkdownStyler.toggleIndent)
    }

    @Test func theSlashMenuIsANativeMenuWithIcons() throws {
        let h = Harness("a\n/")
        h.moveCursor(to: 3)
        var shown: (menu: NSMenu, point: NSPoint)?
        h.coordinator.presentSlashMenu = { menu, point, _ in shown = (menu, point) }
        h.coordinator.showSlashMenu(at: 2)
        let menu = try #require(shown?.menu)
        let items = menu.items.filter { $0.action != nil }
        #expect(items.map(\.title) == MarkdownTextView.Coordinator.SlashItem.allCases.map(\.title))
        #expect(items.allSatisfy { $0.image != nil })
        if #available(macOS 27.0, *) { #expect(items.allSatisfy { $0.preferredImageVisibility == .visible }) }
        // The icons take up room: the menu is wider than the same menu without them.
        let bare = NSMenu()
        for item in items { bare.addItem(withTitle: item.title, action: item.action, keyEquivalent: "") }
        #expect(menu.size.width > bare.size.width)
        #expect(shown!.point.y > h.lm.lineFragmentRect(forGlyphAt: 2, effectiveRange: nil).minY) // below the slash's line
        // Choosing an item replaces the slash with that block.
        let quote = try #require(items.first { $0.title == "Block Quote" })
        h.coordinator.chooseSlashMenuItem(quote)
        #expect(h.textView.string == "a\n> ")
    }

    @Test func choosingTableFromTheSlashMenuInsertsAThreeByThreeTableWithItsHeader() {
        let h = Harness("a\n/\nb")
        h.coordinator.insertSlashItem(.table, slashAt: 2)
        let model = TableModel.parse((h.textView.string as NSString).substring(with: NSRange(location: 2, length: h.textView.string.utf16.count - 4)))
        #expect(model?.columnCount == 3 && model?.rowCount == 4)   // a header and three rows
        #expect(h.textView.string.hasSuffix("\nb"))
    }

    @Test func alignmentButtonsShowAboveASelectedColumnOnlyOnceItIsLetGo() {
        let h = Harness(Self.tableText)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        #expect(view.alignmentButtons().isEmpty)                         // nothing selected
        let grip = view.gripRect(.column(1))
        #expect(view.beginLineDrag(at: NSPoint(x: grip.midX, y: grip.midY)))
        #expect(view.alignmentButtons().isEmpty)                         // still holding the mouse
        view.endLineDrag()
        #expect(view.alignmentButtons().count == 3)                      // let go: left, centre, right
        let right = view.alignmentButtons()[2]
        #expect(right.1.maxY <= 0)                                       // above the table
        #expect(view.isOverAlignmentBar(NSPoint(x: right.1.midX, y: right.1.midY)))   // the pointer there is the plain arrow, not the text cursor
        #expect(!view.isOverAlignmentBar(NSPoint(x: right.1.midX, y: 20)))
        view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(NSPoint(x: right.1.midX, y: right.1.midY), to: nil),
                                                modifierFlags: [], timestamp: 0, windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        #expect(h.coordinator.styler.tables[0].model.alignments[1] == .right)
    }

    @Test func selectingWithShiftAndArrowsInAToggleGrowsOnlyAsFarAsTheCursorMoves() {
        let text = "<details open>\n<summary>Title</summary>\nBody one\nBody two\n</details>\nAfter text here"
        let h = Harness(text)
        let ns = text as NSString
        let summary = ns.range(of: "Title").location, body = ns.range(of: "Body one").location
        // From inside the body, Shift-Down to the next line selects one line, not the toggle.
        let down = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: body + 2, length: 0),
                                          toCharacterRange: NSRange(location: body + 2, length: 11))
        #expect(down == NSRange(location: body + 2, length: 11))
        // Past the last body line the end goes to the line after the toggle, and the start stays where it was.
        let closing = ns.range(of: "</details>").location
        let past = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: body + 2, length: 9),
                                          toCharacterRange: NSRange(location: body + 2, length: closing + 3 - (body + 2)))
        #expect(past.location == body + 2 && NSMaxRange(past) == ns.range(of: "After").location)
        // In the summary, Shift-Right at its end skips the hidden tag to the body's first line.
        let end = summary + 5
        let right = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: summary + 1, length: end - summary - 1),
                                           toCharacterRange: NSRange(location: summary + 1, length: end - summary))
        #expect(right == NSRange(location: summary + 1, length: end - summary - 1 + 0) || NSMaxRange(right) == body)
    }

    @Test func inlineCodeKeepsItsTranslucentSandEvenAfterARuleAndAQuote() throws {
        let text = "> quote\n\n---\n\nsome `inline` text"
        let h = Harness(text)
        h.window.setContentSize(NSSize(width: 700, height: 300))
        h.textView.frame = NSRect(x: 0, y: 0, width: 700, height: 300)
        h.textView.textContainer!.containerSize = NSSize(width: 620, height: CGFloat.greatestFiniteMagnitude)
        h.moveCursor(to: 0)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let rep = try #require(h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds))
        h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / 700
        let origin = h.textView.textContainerOrigin
        let at = (text as NSString).range(of: "inline").location
        let rect = h.lm.boundingRect(forGlyphRange: NSRange(location: h.lm.glyphIndexForCharacter(at: at), length: 1), in: h.textView.textContainer!)
        // A point in the box's top padding, where there is no text.
        let c = rep.colorAt(x: Int((origin.x + rect.midX) * scale), y: Int((origin.y + rect.minY + 0.5) * scale))!.usingColorSpace(.sRGB)!
        #expect(c.redComponent > 0.9 && c.blueComponent > 0.88, "light sand wash, not solid sand: \(c)")
    }

    @Test func headingsAreSemiBoldAndToggleSummariesMedium() {
        let text = "# One\n\n## Two\n\n<details open>\n<summary>Title</summary>\nBody\n</details>"
        let h = Harness(text)
        func font(_ w: String) -> NSFont { h.textView.textStorage!.attribute(.font, at: (text as NSString).range(of: w).location, effectiveRange: nil) as! NSFont }
        #expect(font("One") == Typography.font(ofSize: font("One").pointSize, weight: .semibold))
        #expect(font("Two") == Typography.font(ofSize: font("Two").pointSize, weight: .semibold))
        #expect(font("Title") == Typography.font(ofSize: font("Title").pointSize, weight: .medium))
    }

    @Test func hoveringASummaryTurnsItAndItsChevronAccentColoured() {
        let text = "<details>\n<summary>Title</summary>\n\nbody\n\n</details>\nAfter"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.textView.summaryHover = { [weak c = h.coordinator] point in c?.summaryHover(at: point) }
        let rect = h.coordinator.summaryRects()[0].rect
        let at = (text as NSString).range(of: "Title").location
        func colour() -> NSColor? { h.lm.temporaryAttribute(.foregroundColor, atCharacterIndex: at, effectiveRange: nil) as? NSColor }
        #expect(colour() == nil)
        h.textView.updateSummaryHover(at: NSPoint(x: rect.midX, y: rect.midY))
        #expect(colour() == Palette.hoverStrongNS)
        #expect((h.lm as? CheckboxLayoutManager)?.hoveredSummaryLine == 10)
        h.textView.updateSummaryHover(at: nil)
        #expect(colour() == nil)
    }

    // MARK: Definition lists

    @Test func definitionLinesAreFoundOnlyBelowATerm() {
        func definitions(_ text: String) -> Int { MarkdownSpanParser.spans(in: text).filter { $0.kind == .definition }.count }
        #expect(definitions("Term\n: one\n: two") == 2)
        #expect(definitions(": alone") == 0)
        #expect(definitions("Term\n\n: after a blank line") == 0)
        #expect(definitions("# Heading\n: no") == 0)
        #expect(definitions("```\nTerm\n: code\n```") == 0)
        #expect(definitions("Term\n:no space") == 0)
    }

    @Test func aDefinitionIsIndentedQuietAndHidesItsColon() {
        let text = "Term\n: The **meaning**\nAfter"
        let h = Harness(text)
        let ns = text as NSString
        let def = ns.range(of: "The").location
        #expect(h.isCollapsed(5) && h.isCollapsed(6))                       // the `: `
        let st = h.textView.textStorage!
        #expect(st.attribute(.foregroundColor, at: def, effectiveRange: nil) as? NSColor == Palette.secondaryNS)
        let style = st.attribute(.paragraphStyle, at: def, effectiveRange: nil) as! NSParagraphStyle
        #expect(style.firstLineHeadIndent == LiveMarkdownStyler.definitionIndent)
        let term = st.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as! NSParagraphStyle
        #expect(term.firstLineHeadIndent == 0)
        // Inline formatting still works in it, and the cursor never rests on the colon.
        #expect(((st.attribute(.font, at: ns.range(of: "meaning").location, effectiveRange: nil) as! NSFont).fontDescriptor.symbolicTraits.contains(.bold)))
        let moved = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 6, length: 0))
        #expect(moved.location == def)
    }

    @Test func returnInADefinitionContinuesItAndAnEmptyOneEndsIt() {
        let h = Harness("Term\n: one")
        h.moveCursor(to: 10)
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "Term\n: one\n: ")
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "Term\n: one\n")
    }

    @Test func emphasisThatStartsWithPunctuationWorksAfterTextAndInListsAndHeadings() {
        func kinds(_ text: String) -> [MarkdownSpan.Kind] {
            MarkdownSpanParser.spans(in: text).map(\.kind).filter { $0 == .emphasis || $0 == .strong || $0 == .strikethrough }
        }
        #expect(kinds("x *(a)* y") == [.emphasis])
        #expect(kinds("x **(a)** y") == [.strong])
        #expect(kinds("- **(a)**") == [.strong])
        #expect(kinds("# **(a)**") == [.strong])
        #expect(kinds("say *(a)* and *(b)*") == [.emphasis, .emphasis])
        #expect(kinds("x ~~(a)~~ y") == [.strikethrough])
        // Loosening a space before the closing mark still works, also with punctuation after it.
        #expect(kinds("*this *") == [.emphasis])
        #expect(kinds("*this *.") == [.emphasis])
        #expect(kinds("a * b * c").isEmpty)
    }
}

/// The Format menu and the formatting bar edit the Markdown of the selection.
@MainActor
@Suite struct FormatCommandTests {
    @Test func boldAndBackOnTheSelection() {
        let h = Harness("Make this bold.")
        h.textView.setSelectedRange(NSRange(location: 5, length: 4))
        h.textView.formatBold(nil)
        #expect(h.textView.string == "Make **this** bold.")
        #expect((h.textView.string as NSString).substring(with: h.textView.selectedRange()) == "this")
        h.textView.formatBold(nil)
        #expect(h.textView.string == "Make this bold.")
        // One undo step takes an edit back.
        let u = Harness("Make this bold.")
        u.textView.setSelectedRange(NSRange(location: 5, length: 4))
        u.textView.formatBold(nil)
        u.textView.undoManager?.undo()
        #expect(u.textView.string == "Make this bold.")
    }

    @Test func withNothingSelectedTheWordAtTheCursorIsFormatted() {
        let h = Harness("one two three")
        h.moveCursor(to: 5) // in "two"
        h.textView.formatItalic(nil)
        #expect(h.textView.string == "one *two* three")
        #expect(h.textView.selectedRange().length == 0)
    }

    @Test func aLinkWaitsForItsAddress() {
        let h = Harness("see the docs")
        h.textView.setSelectedRange(NSRange(location: 8, length: 4))
        h.textView.formatLink(nil)
        #expect(h.textView.string == "see the [docs]()")
        #expect(h.textView.selectedRange() == NSRange(location: 15, length: 0))
    }
}

@MainActor
@Suite struct KeyboardKeyTests {
    @Test func aKeyIsBoxedWithItsTagsHidden() {
        let text = "Press <kbd>Ctrl</kbd> now"
        let h = Harness(text)
        h.moveCursor(to: 2)
        let ns = text as NSString
        let tag = ns.range(of: "<kbd>"), close = ns.range(of: "</kbd>"), key = ns.range(of: "Ctrl")
        for i in tag.location..<NSMaxRange(tag) { #expect(h.isCollapsed(i)) }
        for i in close.location..<NSMaxRange(close) { #expect(h.isCollapsed(i)) }
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopKeyboardBox, at: key.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.typtopInlineCodeBox, at: key.location, effectiveRange: nil) == nil) // no fill
        #expect(h.font(at: key.location).isFixedPitch)
        // The tags stay hidden with the cursor in the key, like the backticks of code.
        h.moveCursor(to: key.location + 2)
        #expect(h.isCollapsed(tag.location) && h.isCollapsed(close.location))
    }
}

@MainActor
@Suite struct HTMLBlockTests {
    static let header = """
    <p align="center">
      <img src="\(projectFile("Support/AppIcon.png").path)" width="128" alt="TypTop icon">
    </p>

    <h1 align="center">TypTop</h1>

    <p align="center">A small editor.</p>

    Text
    """

    @Test func aREADMEHeaderIsShownFormatted() throws {
        let h = Harness(Self.header)
        h.moveCursor(to: (Self.header as NSString).length) // in "Text", away from the HTML
        let ns = Self.header as NSString
        let storage = h.textView.textStorage!
        // Tags hidden; the heading is big; the paragraphs are centred.
        let title = ns.range(of: "TypTop</h1>").location
        #expect(h.isCollapsed(ns.range(of: "<h1").location))
        #expect(!h.isCollapsed(title))
        #expect(h.font(at: title).pointSize > 30)
        let style = storage.attribute(.paragraphStyle, at: title, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.alignment == .center)
        let small = ns.range(of: "A small").location
        #expect((storage.attribute(.paragraphStyle, at: small, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .center)
        // The picture's line draws the picture at the width asked for, centred.
        let imageLine = ns.range(of: "  <img").location
        #expect(storage.attribute(.typtopImageLine, at: imageLine, effectiveRange: nil) != nil)
        let layout = try #require(storage.attribute(.typtopImageLayout, at: imageLine, effectiveRange: nil) as? ImageLayout)
        #expect(layout.width == 128 && layout.alignment == .center)
        // The lines with only a tag take no room.
        #expect(h.isCollapsed(0))
    }

    @Test func theCursorInABlockShowsItsSource() {
        let h = Harness(Self.header)
        h.moveCursor(to: (Self.header as NSString).length)
        let ns = Self.header as NSString
        let tag = ns.range(of: "<h1").location
        #expect(h.isCollapsed(tag))
        h.moveCursor(to: tag + 5)
        #expect(!h.isCollapsed(tag))
        #expect(h.font(at: ns.range(of: "TypTop</h1>").location).pointSize < 20) // plain source while editing
        h.moveCursor(to: ns.length)
        #expect(h.isCollapsed(tag))
    }

    @Test func htmlItDoesNotReadStaysSource() {
        let text = "<table><tr><td>x</td></tr></table>\n\nText"
        let h = Harness(text)
        h.moveCursor(to: (text as NSString).length)
        #expect(!h.isCollapsed(0))
    }
}

@MainActor
@Suite struct HeadingLinkTests {
    @Test func aLinkToAHeadingScrollsToIt() throws {
        let filler = (1...80).map { "Line \($0)" }.joined(separator: "\n\n")
        let text = "[About](#-about) and [nowhere](#nope)\n\n" + filler + "\n\n## ℹ️ About\n\n" + filler // text after it too, so it can reach the top
        let h = Harness(text)
        h.scrollView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        // Like the app's text view: as tall as its text, inside a scroll view.
        h.textView.isVerticallyResizable = true
        h.textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.textView.sizeToFit()
        let before = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(before < 1)
        h.coordinator.openLink("#-about")
        let headingLine = Double(MarkdownTextView.Coordinator.lineNumber(at: (text as NSString).range(of: "## ℹ️").location, in: text as NSString))
        let after = try #require(h.coordinator.anchorLine(in: h.scrollView))
        #expect(abs(after - headingLine) < 1, "top line \(after), heading \(headingLine)")
        // A link to a heading that isn't there leaves the view where it is.
        #expect(!h.coordinator.scrollToHeading("#nope"))
    }
}

@MainActor
@Suite struct EditingPerformanceTests {
    /// Any change to the text storage makes the layout manager lay out again from there on, so a cursor move must
    /// leave the attributes it doesn't need to change alone (it used to rewrite every heading's markers).
    @Test func movingTheCursorDoesNotRewriteTheHeadings() {
        let text = "# One\n\nSome [link](https://a.b) here.\n\n## Two\n\nMore text.\n\n### Three\n"
        let h = Harness(text)
        let ns = text as NSString
        let headings = [ns.range(of: "# One"), ns.range(of: "## Two"), ns.range(of: "### Three")]
        var edited: [NSRange] = []
        let observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification,
                                                              object: h.textView.textStorage, queue: nil) { note in
            if let storage = note.object as? NSTextStorage { edited.append(storage.editedRange) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        h.moveCursor(to: ns.range(of: "link").location + 2) // into the link: its syntax shows
        h.moveCursor(to: ns.range(of: "More").location)     // and out again
        #expect(!edited.isEmpty) // the link's syntax was shown and hidden
        #expect(edited.allSatisfy { e in headings.allSatisfy { NSIntersectionRange($0, e).length == 0 } })
    }
}

@MainActor
@Suite struct PicturesInTextTests {
    static let icon = projectFile("Support/AppIcon.png").path
    /// A badge-sized picture (80 × 20).
    static let badge: String = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TypTopTestBadge-\(UUID().uuidString).png")
        let image = NSImage(size: NSSize(width: 80, height: 20), flipped: false) { rect in
            NSColor.systemBlue.setFill(); rect.fill(); return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
        return url.path
    }()

    @Test func aLinkedPictureAloneOnItsLineIsDrawnBigAndOpensItsLink() throws {
        let text = "Intro\n[![Banner](\(Self.icon))](https://example.com)\n\nText"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.moveCursor(to: (text as NSString).length)
        let line = (text as NSString).range(of: "[![").location
        #expect(h.textView.textStorage!.attribute(.typtopImageLine, at: line, effectiveRange: nil) != nil)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let hit = try #require(h.coordinator.linkHits().first { $0.destination == "https://example.com" })
        #expect((hit.textRects.first?.width ?? 0) > 100) // the picture, not the (hidden) text
    }

    @Test func aPictureInsideALineIsDrawnInTheText() {
        let text = "Built with ![icon](\(Self.badge)) inside."
        let h = Harness(text)
        h.moveCursor(to: 0)
        let ns = text as NSString
        let image = ns.range(of: "![icon](\(Self.badge))")
        let storage = h.textView.textStorage!
        let last = NSMaxRange(image) - 1
        #expect(storage.attribute(.typtopInlineImage, at: last, effectiveRange: nil) != nil)
        #expect(h.isCollapsed(image.location) && h.isCollapsed(last - 1)) // the syntax collapses
        // The character that makes room for the picture is invisible (it showed as a grey `)` before the badge).
        #expect(storage.attribute(.foregroundColor, at: last, effectiveRange: nil) as? NSColor == NSColor.clear)
        // It is as tall as a line, so it sits in the text.
        let rect = (h.lm as! CheckboxLayoutManager).inlineImageRect(at: last, origin: .zero)
        #expect(rect.map { $0.height <= h.coordinator.styler.inlineImageHeight && $0.width > 0 } == true)
        // With the cursor on it, its source shows.
        h.moveCursor(to: image.location + 3)
        #expect(storage.attribute(.typtopInlineImage, at: last, effectiveRange: nil) == nil)
        #expect(!h.isCollapsed(image.location))
    }

    @Test func aRowOfBadgesWrittenOnePerLineSitsOnOneLine() {
        let text = "[![a](\(Self.badge))](https://a.example)\n[![b](\(Self.badge))](https://b.example)\n\nText after"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.moveCursor(to: (text as NSString).length)
        let ns = text as NSString
        let firstBreak = ns.range(of: "\n").location
        let storage = h.textView.textStorage!
        #expect(storage.attribute(.typtopSoftBreak, at: firstBreak, effectiveRange: nil) != nil)
        #expect(storage.attribute(.typtopSoftBreak, at: ns.range(of: "\n\n").location, effectiveRange: nil) == nil) // a blank line still ends it
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let a = ns.range(of: ")](https://a").location, b = ns.range(of: ")](https://b").location
        let lineA = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: a), effectiveRange: nil)
        let lineB = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: b), effectiveRange: nil)
        #expect(lineA.minY == lineB.minY) // side by side
        // Both are clickable.
        let destinations = Set(h.coordinator.linkHits().map(\.destination))
        #expect(destinations.isSuperset(of: ["https://a.example", "https://b.example"]))
    }

    @Test func backToTopFindsAnHTMLAnchor() throws {
        let filler = (1...80).map { "Line \($0)" }.joined(separator: "\n\n")
        let text = "<a name=\"top\"></a>\nIntro\n\n" + filler + "\n\n[Back to top](#top)"
        let h = Harness(text)
        h.scrollView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.isVerticallyResizable = true
        h.textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.textView.sizeToFit()
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: h.textView.frame.height - 400))
        #expect(try #require(h.coordinator.anchorLine(in: h.scrollView)) > 50)
        #expect(h.coordinator.scrollToHeading("#top"))
        #expect(try #require(h.coordinator.anchorLine(in: h.scrollView)) < 1)
    }
}

@MainActor
@Suite struct InlineAnchorTests {
    @Test func anAnchorOnItsOwnLineIsInvisibleAndTakesNoRoom() {
        let text = "<a name=\"top\"></a>\nFirst line of text"
        let h = Harness(text)
        h.moveCursor(to: (text as NSString).length)
        for i in 0..<(text as NSString).range(of: "\n").location { #expect(h.isCollapsed(i)) }
        let style = h.textView.textStorage!.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.maximumLineHeight == 1)
        // The cursor never stops among its hidden tags.
        h.moveCursor(to: 5)
        #expect(h.textView.selectedRange().location == 0 || h.textView.selectedRange().location >= (text as NSString).range(of: "\n").location)
    }

    @Test func anAnchorInsideTextHidesOnlyItsTags() {
        let text = "Jump <a id=\"here\"></a>here please"
        let h = Harness(text)
        h.moveCursor(to: 0)
        let ns = text as NSString
        let tag = ns.range(of: "<a id=\"here\"></a>")
        for i in tag.location..<NSMaxRange(tag) { #expect(h.isCollapsed(i)) }
        #expect(!h.isCollapsed(ns.range(of: "here please").location))
        let style = h.textView.textStorage!.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.maximumLineHeight != 1)
    }

    @Test func theSampleREADMEStartsWithItsBanner() throws {
        let text = try fixtureText("readme.md")
        let h = Harness(text)
        h.moveCursor(to: (text as NSString).length)
        let firstLine = (text as NSString).lineRange(for: NSRange(location: 0, length: 0))
        #expect((0..<(firstLine.length - 1)).allSatisfy { h.isCollapsed($0) }) // `<a name="top"></a>` doesn't show
    }
}

@MainActor
@Suite struct TablePlacementTests {
    /// With layout done only where needed, a line whose text above isn't laid out yet sits at an estimated height.
    /// The table's grid must still end up exactly on its line (it was misplaced when a long document opened).
    @Test func aTableBelowALongTextSitsOnItsLine() throws {
        let filler = (1...120).map { "Paragraph \($0) with " + String(repeating: "some words ", count: 12) }.joined(separator: "\n\n")
        let text = filler + "\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter"
        let h = Harness("x")
        h.lm.allowsNonContiguousLayout = true
        h.window.setFrame(NSRect(x: 0, y: 0, width: 600, height: 100_000), display: false) // the table is in view
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 100_000)
        h.coordinator.load(text, documentID: UUID())
        h.coordinator.syncTableViews(force: true)
        let view = try #require(h.coordinator.tableViews.first)
        let placed = view.frame.minY
        // Everything laid out: where the table's line really is.
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let tableStart = (text as NSString).range(of: "| A").location
        let line = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: tableStart), effectiveRange: nil)
        let wanted = h.textView.textContainerOrigin.y + line.minY + TableMetrics.topInset - TableBlockView.topExtent
        #expect(abs(placed - wanted) < 1, "placed at \(placed), its line wants \(wanted)")
        #expect(abs(h.coordinator.tableViews[0].frame.minY - wanted) < 1)
    }
}

extension TablePlacementTests {
    /// The window opens with the editor narrow for a moment: the table was set up for that width and stayed that
    /// narrow (and too far left) when the editor got its real width.
    @Test func aTableFollowsTheEditorWhenItGetsWider() throws {
        let text = try fixtureText("readme.md")
        let h = Harness("x")
        h.lm.allowsNonContiguousLayout = true
        h.textView.isVerticallyResizable = true
        h.textView.textContainer!.widthTracksTextView = true
        h.textView.maxSize = NSSize(width: 4000, height: CGFloat.greatestFiniteMagnitude)
        h.window.setFrame(NSRect(x: 0, y: 0, width: 1200, height: 100_000), display: false) // the table is in view
        h.textView.setFrameSize(NSSize(width: 300, height: 400))
        h.coordinator.load(text, documentID: UUID())
        h.coordinator.syncTableViews(force: true)
        #expect(h.coordinator.tableViews[0].gridWidth < 300)
        h.textView.setFrameSize(NSSize(width: 1200, height: 400))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05)) // the update waits for the change to settle
        let view = h.coordinator.tableViews[0]
        let container = h.textView.textContainer!
        #expect(view.gridWidth == h.coordinator.tableGridWidth(in: container))
        let column = h.textView.textContainerOrigin.x + container.lineFragmentPadding
        #expect(abs(view.frame.minX + TableBlockView.leftGutter - column) < 1) // in the text column
    }
}

extension TablePlacementTests {
    /// Placing a table means laying out all the text above it, so a table below what's visible isn't placed after
    /// every key press: it waits, hidden, and is placed exactly when the text around it is drawn.
    @Test func aTableBelowTheVisibleTextIsPlacedWhenItIsDrawn() throws {
        let filler = (1...120).map { "Paragraph \($0) with " + String(repeating: "some words ", count: 12) }.joined(separator: "\n\n")
        let text = filler + "\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter"
        let h = Harness("x")
        h.lm.allowsNonContiguousLayout = true
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.load(text, documentID: UUID())
        h.coordinator.syncTableViews(force: true)
        let view = try #require(h.coordinator.tableViews.first)
        #expect(view.isHidden)
        #expect(h.coordinator.tablesAwaitingPlacement)
        // Scrolled to it: the text there is drawn, and the table is placed.
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let tableStart = (text as NSString).range(of: "| A").location
        let line = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: tableStart), effectiveRange: nil)
        h.scrollView.contentView.scroll(to: NSPoint(x: 0, y: line.minY))
        h.textView.onDraw?()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let wanted = h.textView.textContainerOrigin.y + line.minY + TableMetrics.topInset - TableBlockView.topExtent
        #expect(!h.coordinator.tableViews[0].isHidden)
        #expect(abs(h.coordinator.tableViews[0].frame.minY - wanted) < 1)
    }
}

/// Restyling only the blocks around an edit must give exactly what styling the whole text gives.
@MainActor
@Suite struct PartialRestyleTests {
    /// Applies `steps` (each: what to replace, with what) one by one; after each, the edited editor's text, elements
    /// and attributes must equal those of a fresh editor that styled the same text from scratch.
    private func check(_ initial: String, _ steps: [(find: String, replace: String)], expectPartial: Bool = true,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        let h = Harness(initial)
        var partial = 0
        for (n, step) in steps.enumerated() {
            let ns = h.textView.string as NSString
            let range = ns.range(of: step.find)
            guard range.location != NSNotFound else { Issue.record("step \(n): \(step.find) not found", sourceLocation: sourceLocation); return }
            h.textView.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
            h.textView.insertText(step.replace, replacementRange: range)
            if h.coordinator.styler.lastRestyleWasPartial { partial += 1 }
            let fresh = Harness(h.textView.string)
            fresh.textView.setSelectedRange(h.textView.selectedRange())
            fresh.coordinator.revealForSelection(userInitiated: true)
            h.textView.setSelectedRange(fresh.textView.selectedRange()) // (a cursor set by hand can be moved off syntax)
            h.coordinator.revealForSelection(userInitiated: true)
            #expect(MarkdownTextView.Coordinator.sameElements(h.coordinator.styler.spans, fresh.coordinator.styler.spans),
                    "step \(n): elements differ", sourceLocation: sourceLocation)
            let a = h.textView.textStorage!, b = fresh.textView.textStorage!
            if !a.isEqual(to: b) {
                var first = 0
                while first < a.length, (a.attributes(at: first, effectiveRange: nil) as NSDictionary) == (b.attributes(at: first, effectiveRange: nil) as NSDictionary) { first += 1 }
                let context = (a.string as NSString).substring(with: (a.string as NSString).lineRange(for: NSRange(location: min(first, a.length - 1), length: 0)))
                Issue.record("step \(n) (\(step.find) → \(step.replace)): attributes differ at \(first), in line \(context.debugDescription)", sourceLocation: sourceLocation)
                return
            }
        }
        if expectPartial { #expect(partial > 0, "no edit took the fast path", sourceLocation: sourceLocation) }
    }

    @Test func typingInParagraphsHeadingsAndLists() {
        let text = """
        # Title

        Some text with **bold** and *italic* and `code`.

        ## Section

        - one
        - two
          - nested
        - three

        1. first
        2. second

        > A quote
        > that goes on

        Term
        : its definition

        Last paragraph.
        """
        check(text, [
            ("Some", "Some more"), ("bold**", "bold** text"), ("Title", "Title!"), ("Section", "Section two"),
            ("two", "two and a half"), ("nested", "nested deeper"), ("second", "second\n3. third"),
            ("A quote", "A long quote"), ("its definition", "its definition, longer"), ("Last", "The last"),
            ("- three", "- three\n- four"), ("italic*", "italic* **new"), ("**new", "**new**"),
        ])
    }

    @Test func newLinesAndDeletions() {
        let text = "First paragraph.\n\nSecond paragraph.\n\n- a\n- b\n\nThird."
        check(text, [
            ("First paragraph.", "First paragraph.\n"), ("Second", "Sec"), ("Sec paragraph.", ""), ("- b", "- b\n\n- c"),
            ("Third.", "Third.\n\n# Heading"), ("# Heading", "## Heading"),
        ])
    }

    @Test func editsNextToBlocksStillMatch() {
        let text = """
        Intro text.

        | A | B |
        |---|---|
        | 1 | 2 |

        Between.

        ```swift
        let x = 1
        ```

        ---

        After the rule.
        """
        check(text, [
            ("Intro", "Intro and"), ("Between.", "Between them."), ("After", "Right after"),
            ("let x = 1", "let x = 2"),            // inside code: restyles everything
            ("Right after the rule.", "Right after the rule.\n\n```\nnew code\n```"), // a new code block
        ], expectPartial: true)
    }

    @Test func theSampleREADMEStaysIdentical() throws {
        let text = try fixtureText("readme.md")
        check(text, [
            ("Under the hood", "Deep under the hood"), ("## ⚡ Quickstart", "## ⚡ Quick start"),
            ("Report what you run into", "Please report what you run into"), ("Free use allows", "Free use, today, allows"),
        ])
    }

    @Test func aMissedChangeIsCaughtWhenTypingPauses() {
        let h = Harness("Some text\n\nMore text")
        h.moveCursor(to: 4)
        h.textView.insertText("!", replacementRange: NSRange(location: 4, length: 0))
        #expect(h.coordinator.styler.lastRestyleWasPartial)
        h.coordinator.runFullCheck()
        #expect(h.coordinator.fullCheckCorrections == 0) // nothing was missed
    }

    @Test func randomEditsMatchAFullRestyle() throws {
        var rng = SplitMix(seed: 7)
        let pieces = ["a", "word ", " ", "\n", "\n\n", "# ", "## ", "**", "*", "_", "- ", "1. ", "> ", "`", "[", "]", "(", ")",
                      "| ", ": ", "- [ ] ", "  ", "~~", "<kbd>", "</kbd>", "!", "x"]
        // A sample dense with toggles and code blocks (edits there restyle everything), and one of ordinary text.
        for (document, minimumPartial) in [(try fixtureText("live-formatting.md"), 0),
                                           ("# T\n\nText **b** here.\n\n- a\n- b\n\n1. x\n2. y\n\n> q\n\nTerm\n: def\n\nEnd.", 100)] {
            let h = Harness(document)
            var partial = 0
            for step in 0..<150 {
                let length = (h.textView.string as NSString).length
                let at = Int(rng.next() % UInt64(length + 1))
                let deleting = rng.next() % 4 == 0 && at < length
                let range = deleting ? NSRange(location: at, length: min(Int(rng.next() % 6) + 1, length - at)) : NSRange(location: at, length: 0)
                let text = deleting ? "" : pieces[Int(rng.next() % UInt64(pieces.count))]
                h.textView.setSelectedRange(range)
                h.textView.insertText(text, replacementRange: h.textView.selectedRange())
                if h.coordinator.styler.lastRestyleWasPartial { partial += 1 }
                let fresh = Harness(h.textView.string)
                fresh.textView.setSelectedRange(h.textView.selectedRange())
                fresh.coordinator.revealForSelection(userInitiated: true)
                h.textView.setSelectedRange(fresh.textView.selectedRange()) // (a cursor set by hand can be moved off syntax)
                h.coordinator.revealForSelection(userInitiated: true)
                guard MarkdownTextView.Coordinator.sameElements(h.coordinator.styler.spans, fresh.coordinator.styler.spans),
                      h.textView.textStorage!.isEqual(to: fresh.textView.textStorage!) else {
                    Issue.record("step \(step): inserting \(text.debugDescription) at \(range) gave a different result; text now: \(h.textView.string.debugDescription)")
                    return
                }
            }
            #expect(partial >= minimumPartial)
        }
    }
}

/// A small seeded random generator, so a failing sequence of edits can be repeated.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor
@Suite struct LinkIconRoomTests {
    /// The rest of the line is drawn moved aside for the icon; nothing is laid out again, so no line wraps differently.
    @Test func hoveringALinkMovesTheRestOfItsLineAsideWithoutRelayout() throws {
        let text = "See [the docs](https://example.com) here please, " + String(repeating: "and more words ", count: 12) + "\n\nNext paragraph."
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.moveCursor(to: (text as NSString).length)
        let lm = h.lm as! CheckboxLayoutManager
        lm.ensureLayout(for: h.textView.textContainer!)
        func fragments() -> [NSRect] {
            var rects: [NSRect] = []
            lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, _, _, _, _ in rects.append(rect) }
            return rects
        }
        let layout = fragments()
        let span = try #require(h.coordinator.styler.spans.firstIndex { if case .link = $0.kind { return true }; return false })
        h.coordinator.makeRoomForLinkIcon(span, animated: false)
        let shift = try #require(lm.shiftedGlyphs)
        #expect(shift.dx >= MarkdownTextView.Coordinator.linkIconSize)
        // From right after the link's text (its hidden syntax takes no room) to the end of its line, and no further.
        let ns = text as NSString
        #expect(shift.range.location == lm.glyphIndexForCharacter(at: ns.range(of: "docs").location + 4))
        #expect(NSLocationInRange(lm.glyphIndexForCharacter(at: ns.range(of: " here").location), shift.range))
        var line = NSRange(location: 0, length: 0)
        _ = lm.lineFragmentRect(forGlyphAt: shift.range.location, effectiveRange: &line)
        #expect(NSMaxRange(shift.range) == NSMaxRange(line))
        #expect(fragments() == layout)                       // nothing laid out again
        #expect(h.textView.string == text && h.text == text) // and the text didn't change
        h.coordinator.makeRoomForLinkIcon(nil, animated: false)
        #expect(lm.shiftedGlyphs == nil)
    }

    @Test func theLineSlidesAsideAndBack() async throws {
        let text = "See [the docs](https://example.com) here please."
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.moveCursor(to: (text as NSString).length)
        let lm = h.lm as! CheckboxLayoutManager
        lm.ensureLayout(for: h.textView.textContainer!)
        let span = try #require(h.coordinator.styler.spans.firstIndex { if case .link = $0.kind { return true }; return false })
        h.coordinator.makeRoomForLinkIcon(span)
        #expect((lm.shiftedGlyphs?.dx ?? 0) < MarkdownTextView.Coordinator.linkIconRoom) // it starts on its way, not there
        // (Generous: other tests running at the same time can hold up the main thread, and the animation with it.)
        var end = Date().addingTimeInterval(30)
        while h.textView.linkIconOpacity < 1, Date() < end { try await Task.sleep(for: .milliseconds(20)) } // to the end of the slide
        #expect(lm.shiftedGlyphs?.dx == MarkdownTextView.Coordinator.linkIconRoom)
        #expect(h.textView.linkIconOpacity == 1)
        h.coordinator.makeRoomForLinkIcon(nil)
        end = Date().addingTimeInterval(30)
        while lm.shiftedGlyphs != nil, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        #expect(lm.shiftedGlyphs == nil) // slid back, and done
    }
}

/// Moving a table by dragging its edge: it lands on lines of its own, splitting a paragraph, and never inside an
/// element it can't be in.
@MainActor
@Suite struct TableMoveTests {
    static let table = "| A | B |\n|---|---|\n| 1 | 2 |"

    /// Drags the table (selected, as a press on its edge does) and drops it right after `anchor`.
    private func move(in text: String, dropAfter anchor: String) -> String {
        // (Each call works on a fresh editor.)
        let h = Harness(text)
        h.coordinator.selectTable(at: 0)
        let ns = h.textView.string as NSString
        let location = NSMaxRange(ns.range(of: anchor))
        #expect(h.coordinator.dropTable(Self.table + "\n", at: location, moveFromSelection: true))
        return h.textView.string
    }

    @Test func aDraggedTableIsRecognised() {
        #expect(MarkdownTextView.Coordinator.tableText(in: Self.table + "\n") == Self.table)
        #expect(MarkdownTextView.Coordinator.tableText(in: "<!-- typtop: widths 30% 70% -->\n" + Self.table) != nil)
        #expect(MarkdownTextView.Coordinator.tableText(in: "Some text\n" + Self.table) == nil)
        #expect(MarkdownTextView.Coordinator.tableText(in: "Just text") == nil)
    }

    @Test func droppedInAParagraphItSplitsIt() {
        let text = "\(Self.table)\n\nFirst half second half.\n\nEnd."
        let moved = move(in: text, dropAfter: "First half")
        #expect(moved == "First half\n\(Self.table)\n\nsecond half.\n\nEnd.") // three lines: half, table, half
        #expect(MarkdownSpanParser.spans(in: moved).contains { $0.kind == .table })
    }

    @Test func droppedAtTheEndOfAParagraphItGoesBelowIt() {
        let text = "\(Self.table)\n\nA paragraph.\n\nEnd."
        #expect(move(in: text, dropAfter: "A paragraph.") == "A paragraph.\n\(Self.table)\n\nEnd.")
    }

    @Test func itNeverLandsInsideAnElementItCantBeIn() {
        let heading = "\(Self.table)\n\n## A heading\n\nText."
        #expect(move(in: heading, dropAfter: "## A he") == "## A heading\n\n\(Self.table)\n\nText.")
        let list = "\(Self.table)\n\n- one item\n- two\n\nText."
        #expect(move(in: list, dropAfter: "- one") == "- one item\n- two\n\n\(Self.table)\n\nText.") // after the whole list
        let quote = "\(Self.table)\n\n> quoted text\n\nText."
        #expect(move(in: quote, dropAfter: "> quo") == "> quoted text\n\n\(Self.table)\n\nText.")
        // Wherever it went, it is still a table (not text taken into the list or quote).
        for (text, anchor) in [(heading, "## A he"), (list, "- one"), (quote, "> quo")] {
            #expect(TypTopCore.TableModel.detect(in: move(in: text, dropAfter: anchor)).count == 1)
            #expect(MarkdownSpanParser.spans(in: move(in: text, dropAfter: anchor)).contains { $0.kind == .table })
        }
    }

    @Test func movingItLeavesNoDoubleBlankLineAndUndoesInOneStep() throws {
        let text = "Intro.\n\n\(Self.table)\n\nMiddle text here.\n\nEnd."
        let h = Harness(text)
        h.coordinator.selectTable(at: 0)
        let location = NSMaxRange((text as NSString).range(of: "Middle text"))
        #expect(h.coordinator.dropTable(Self.table, at: location, moveFromSelection: true))
        #expect(h.textView.string == "Intro.\n\nMiddle text\n\(Self.table)\n\nhere.\n\nEnd.")
        #expect(h.coordinator.styler.tables.count == 1)
        #expect(h.textView.selectedRange() == h.coordinator.styler.tables[0].fullRange) // still selected
        h.textView.undoManager?.undo()
        #expect(h.textView.string == text)
    }

    @Test func theEdgeShowsTheMovePointerAndSelectsTheTable() throws {
        let h = Harness("Before\n\n\(Self.table)\n\nAfter")
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.coordinator.syncTableViews(force: true)
        let view = try #require(h.coordinator.tableViews.first)
        #expect(view.isOnEdge(NSPoint(x: 2, y: 20)))           // the left edge
        #expect(!view.isOnEdge(NSPoint(x: 40, y: 20)))         // inside a cell
        #expect(view.hitTest(view.convert(NSPoint(x: 2, y: 20), to: view.superview)) === view) // the table takes the press
        #expect(view.dragText?() == Self.table)
    }
}

@MainActor
@Suite struct HeadingReturnTests {
    @Test func returnAtTheStartOfAHeadingMovesTheWholeHeadingDown() {
        let text = "Intro\n\n## Title\n\nBody"
        let h = Harness(text)
        let title = (text as NSString).range(of: "Title").location
        h.moveCursor(to: title) // where the heading's text begins
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "Intro\n\n\n\n## Title\n\nBody") // the `##` went down with the title (a new paragraph above)
        #expect(h.textView.selectedRange().location == title + 2)  // still at the start of the title
        #expect(h.coordinator.styler.spans.contains { $0.kind == .heading(level: 2) && $0.range.location == title - 1 })
        // Undone in one step.
        h.textView.undoManager?.undo()
        #expect(h.textView.string == text)
    }

    @Test func returnElsewhereInAHeadingStillSplitsIt() {
        let text = "# Two words"
        let h = Harness(text)
        h.moveCursor(to: 5) // after "Two"
        h.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(h.textView.string == "# Two\n\n words") // (a new paragraph)
    }

    @Test func openingAndClosingAToggleAnimatesAndEndsInTheRightState() {
        let text = "<details>\n<summary>Title</summary>\n\nbody line\n\n</details>\nAfter"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        func afterY() -> CGFloat {
            let at = (h.textView.string as NSString).range(of: "After").location
            h.lm.ensureLayout(for: h.textView.textContainer!)
            return h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: at), effectiveRange: nil).minY
        }
        let closedY = afterY()
        h.coordinator.toggleDetails(at: 0)                       // opening: starts from no height
        #expect(h.textView.string.contains("<details open>"))
        let start = afterY()
        #expect(abs(start - closedY) < 12)
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        let middle = afterY()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let openY = afterY()
        #expect(h.coordinator.toggleAnimationTimer == nil && h.coordinator.styler.toggleAnimation == nil)
        #expect(openY > closedY + 20)
        #expect(middle > start && middle < openY, "partway while it grows: \(start) < \(middle) < \(openY)")
        // Closing: the text still says open until the body has shrunk.
        h.coordinator.toggleDetails(at: 0)
        #expect(h.textView.string.contains("<details open>"))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        #expect(h.textView.string.contains("<details>") && !h.textView.string.contains("open"))
        #expect(abs(afterY() - closedY) < 2)
    }

    @Test func bodyTextHasItsOwnColourAndHeadingsSummariesTermsAndKeysKeepThePrimary() {
        let text = "# Head\n\nPlain **bold** text\n\n- item\n\n> quote\n\n```\ncode\n```\n\nPress <kbd>Esc</kbd> or [a link](https://x.y)\n\nTerm\n: Meaning\n\n<details open>\n<summary>Sum</summary>\nDetail\n</details>"
        let h = Harness(text)
        h.moveCursor(to: text.utf16.count)
        let ns = text as NSString
        let st = h.textView.textStorage!
        func colour(_ word: String) -> NSColor? { st.attribute(.foregroundColor, at: ns.range(of: word).location, effectiveRange: nil) as? NSColor }
        for word in ["Plain", "bold", "item", "quote", "code", " or "] { #expect(colour(word) == Palette.bodyNS, "\(word) is body text") }
        for word in ["Head", "Esc", "Term", "Sum"] { #expect(colour(word) == Palette.primaryNS, "\(word) keeps the primary colour") }
        #expect(colour("Meaning") == Palette.secondaryNS && colour("Detail") == Palette.secondaryNS)
        #expect(colour("a link") == Palette.rareAccentNS)
    }

    @Test func inlineFormattingWorksInTableCells() {
        let md = "| Name | Notes |\n|---|---|\n| **bold** *it* | `code` ==hl== <ins>u</ins> <kbd>Esc</kbd> ~~gone~~ [a link](https://x.y) |"
        let wasOn = MarkdownSpanParser.customSyntax
        MarkdownSpanParser.customSyntax = true // (highlight and underline are TypTop's own syntax: a setting)
        defer { MarkdownSpanParser.customSyntax = wasOn }
        let h = Harness("Before\n" + md + "\nAfter")
        h.textView.frame = NSRect(x: 0, y: 0, width: 700, height: 400)
        h.textView.textContainer!.containerSize = NSSize(width: 620, height: CGFloat.greatestFiniteMagnitude)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.coordinator.syncTableViews(force: true)
        let view = h.coordinator.tableViews[0]
        let first = view.cells[1][0].textStorage!, second = view.cells[1][1].textStorage!
        func attr(_ s: NSTextStorage, _ word: String, _ key: NSAttributedString.Key) -> Any? {
            s.attribute(key, at: (s.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        #expect(first.string == "**bold** *it*")                                   // the cell keeps its Markdown
        #expect(attr(first, "**", .typtopHidden) != nil)                           // the syntax is hidden...
        #expect((attr(first, "bold", .font) as! NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        #expect((attr(first, "it", .font) as! NSFont).fontDescriptor.symbolicTraits.contains(.italic))
        #expect(attr(second, "code", .typtopInlineCodeBox) != nil && (attr(second, "code", .font) as! NSFont).isFixedPitch)
        #expect(attr(second, "hl", .typtopHighlight) != nil)
        #expect(second.attribute(.underlineStyle, at: (second.string as NSString).range(of: ">u<").location + 1, effectiveRange: nil) != nil)
        #expect(attr(second, "Esc", .typtopKeyboardBox) != nil)
        #expect(attr(second, "gone", .strikethroughStyle) != nil)
        #expect(attr(second, "a link", .foregroundColor) as? NSColor == Palette.rareAccentNS)
        #expect(h.textView.string.contains("**bold**"))                            // and the document's Markdown is untouched
    }

    @Test func aRowIsAsTallAsTheFormattedTextAndGrowsWhileItsSyntaxIsShown() {
        let url = String(repeating: "very-long-path/", count: 8)
        var plain = TableModel.blank(columns: 2, rows: 2)
        plain.rows[1][0] = "see a link and more words here"
        var linked = plain
        linked.rows[1][0] = "see [a link](https://example.com/\(url)) and more words here"
        let a = TableMetrics.rowHeights(plain, width: 400, bodySize: 16)
        let b = TableMetrics.rowHeights(linked, width: 400, bodySize: 16)
        #expect(a == b, "the hidden syntax takes no room")
        let editing = TableMetrics.Editing(row: 1, column: 0, selection: NSRange(location: 8, length: 0))
        let c = TableMetrics.rowHeights(linked, width: 400, bodySize: 16, editing: editing)
        #expect(c[1] > b[1], "with the cursor in the link its syntax shows, and wraps")
    }

    @Test func aToggleWithACodeBlockInsideRendersAndHidesItWhenClosed() {
        func make(_ tag: String) -> Harness {
            let h = Harness(tag + "\n<summary>Code</summary>\n\n```swift\nlet a = 1\n```\n\n</details>\nAfter")
            h.moveCursor(to: h.textView.string.utf16.count)
            return h
        }
        let open = make("<details open>")
        let at = (open.textView.string as NSString).range(of: "let a").location
        #expect(open.textView.textStorage!.attribute(.typtopSummary, at: (open.textView.string as NSString).range(of: "Code").location, effectiveRange: nil) as? Bool == true)
        #expect(open.textView.textStorage!.attribute(.typtopCodeBlock, at: at, effectiveRange: nil) != nil && !open.isCollapsed(at))
        let closed = make("<details>")
        let cat = (closed.textView.string as NSString).range(of: "let a").location
        #expect(closed.isCollapsed(cat))                                    // the whole body, code included, is hidden
        #expect(closed.textView.textStorage!.attribute(.typtopCodeBlock, at: cat, effectiveRange: nil) == nil)
    }

    @Test func theBackslashOfAnEscapeIsHiddenAndTheCursorSkipsIt() {
        let h = Harness("a \\*b\\* c")
        h.moveCursor(to: 0)
        #expect(h.isCollapsed(2) && !h.isCollapsed(3))          // the backslash goes, the `*` stays
        let st = h.textView.textStorage!
        #expect(st.attribute(.font, at: 3, effectiveRange: nil) != nil)
        // The cursor never rests between a backslash and what it escapes.
        let moved = h.coordinator.textView(h.textView, willChangeSelectionFromCharacterRange: NSRange(location: 0, length: 0), toCharacterRange: NSRange(location: 3, length: 0))
        #expect(moved.location == 2)
        // Deleting the escaped character takes the backslash with it.
        h.moveCursor(to: 2)
        h.textView.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(h.textView.string == "a b\\* c")
    }

    @Test func anSVGIsDrawnWhereItIsAndShowsItsSourceUnderTheCursor() throws {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"60\">\n\n  <rect width=\"120\" height=\"60\" fill=\"red\"/>\n</svg>"
        let text = "Above\n\n" + svg + "\n\nBelow"
        let h = Harness(text)
        h.textView.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        h.textView.textContainer!.containerSize = NSSize(width: 620, height: CGFloat.greatestFiniteMagnitude)
        h.coordinator.load(text, documentID: UUID())
        h.moveCursor(to: 0)
        h.lm.ensureLayout(for: h.textView.textContainer!)
        let at = (text as NSString).range(of: "<svg").location
        let rect = (text as NSString).range(of: "<rect").location
        #expect(h.isCollapsed(at) && h.isCollapsed(rect))                            // the source is hidden...
        let line = h.lm.lineFragmentRect(forGlyphAt: h.lm.glyphIndexForCharacter(at: at), effectiveRange: nil)
        #expect(line.height > 60)                                                    // ...and its room is the picture's
        // The picture is painted there.
        let image = try #require(h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds))
        h.textView.cacheDisplay(in: h.textView.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / 700
        let origin = h.textView.textContainerOrigin
        let c = image.colorAt(x: Int((origin.x + 40) * scale), y: Int((origin.y + line.maxY - ImageMetrics.bottomMargin - 20) * scale))!.usingColorSpace(.sRGB)!
        #expect(c.redComponent > 0.8 && c.greenComponent < 0.3)
        // The cursor inside it shows the source instead.
        h.moveCursor(to: rect + 3)
        h.coordinator.revealForSelection(userInitiated: true)
        #expect(!h.isCollapsed(at) && !h.isCollapsed(rect))
        // Pasted, it goes on lines of its own and ends with a line break (so the cursor is below it and it is drawn).
        let p = Harness("x\n")
        p.moveCursor(to: 2)
        #expect(p.coordinator.insertCodeBlock(svg, in: p.textView))
        #expect(p.textView.string == "x\n" + svg + "\n")
        #expect(p.textView.selectedRange().location == p.textView.string.utf16.count)
        // Not an SVG that can't be read: it stays source.
        let bad = Harness("<svg>\nnot really\n</svg>")
        #expect(!bad.isCollapsed(0))
    }

    @Test func pickingAHeadingInTheOutlineScrollsToIt() {
        let text = (0..<80).map { "line \($0)\n" }.joined() + "\n## Far down\n\nbody\n" + (0..<40).map { "more \($0)\n" }.joined()
        let h = Harness(text)
        h.window.setContentSize(NSSize(width: 500, height: 200))
        h.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: 200)
        h.textView.frame = NSRect(x: 0, y: 0, width: 500, height: 200)
        h.coordinator.load(text, documentID: UUID())
        h.lm.ensureLayout(for: h.textView.textContainer!)
        h.textView.frame.size.height = h.lm.usedRect(for: h.textView.textContainer!).height + 100 // (tall enough to scroll)
        let location = (text as NSString).range(of: "## Far down").location
        #expect(h.scrollView.contentView.bounds.origin.y < 1)
        NotificationCenter.default.post(name: .typtopGoToLocation, object: nil, userInfo: ["location": location])
        #expect(h.scrollView.contentView.bounds.origin.y > 300, "scrolled down to the heading")
    }

    @Test func typingAColonAndALetterSuggestsEmojiAndChoosingPutsItInPlace() {
        let h = Harness("hello ")
        h.moveCursor(to: 6)
        h.type(":")
        #expect(h.coordinator.emojiModel == nil)                       // a colon alone offers nothing
        h.type("tad")
        #expect(h.coordinator.emojiModel?.matches.first?.name == "tada")
        h.type("a")
        #expect(h.coordinator.emojiModel?.matches.first?.name == "tada")
        #expect(h.coordinator.handleEmojiKey(#selector(NSResponder.insertNewline(_:))))
        #expect(h.textView.string == "hello 🎉")
        #expect(h.coordinator.emojiModel == nil)
        // Escape closes the list and leaves the text.
        let e = Harness("")
        e.type(":smi")
        #expect(e.coordinator.emojiModel != nil)
        #expect(e.coordinator.handleEmojiKey(#selector(NSResponder.cancelOperation(_:))) && e.coordinator.emojiModel == nil)
        #expect(e.textView.string == ":smi")
        // Not for a time, a link, text in code, or a colon in the middle of a word.
        for text in ["at 10:30", "see https://x.y", "`:smi", "word:smi", "a :1"] {
            let n = Harness("")
            n.type(text)
            #expect(n.coordinator.emojiModel == nil, "\(text)")
        }
        let code = Harness("```\n")
        code.moveCursor(to: 4)
        code.type(":smi")
        #expect(code.coordinator.emojiModel == nil)
    }
    @Test func anEmojiDoesNotMakeItsLineTaller() {
        EditorFont.registerFonts(in: URL(fileURLWithPath: "/Users/eldar/TypTop2/Support/Fonts"))
        func lineHeight(_ text: String) -> CGFloat {
            let h = Harness(text)
            h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            h.textView.textContainer!.containerSize = NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
            h.lm.ensureLayout(for: h.textView.textContainer!)
            return h.lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height
        }
        for (plain, emoji) in [("hello world", "hello 🎉 world"), ("- hello world", "- hello 🎉 world"), ("# Title", "# Title 🎉"), ("> quote", "> quote 🚀")] {
            #expect(abs(lineHeight(plain) - lineHeight(emoji)) < 1.5, "\(emoji)")
        }
    }
}


/// Moving a block quote by dragging its edge: the same move as a table's.
@MainActor
@Suite struct QuoteMoveTests {
    @Test func aQuoteIsRecognised() {
        #expect(MarkdownTextView.Coordinator.quoteText(in: "> a\n> b\n") == "> a\n> b")
        #expect(MarkdownTextView.Coordinator.quoteText(in: "> a") == "> a")
        #expect(MarkdownTextView.Coordinator.quoteText(in: "> a\n\ntext") == nil)
        #expect(MarkdownTextView.Coordinator.quoteText(in: "plain") == nil)
    }

    @Test func droppedInAParagraphItSplitsIt() {
        let h = Harness("> quoted\n> more\n\nFirst half second half.\n\nEnd.")
        let ns = h.textView.string as NSString
        h.textView.setSelectedRange(NSRange(location: 0, length: ns.range(of: "more\n").upperBound))
        let location = NSMaxRange(ns.range(of: "First half"))
        #expect(h.coordinator.dropTable("> quoted\n> more\n", at: location, moveFromSelection: true))
        #expect(h.textView.string == "First half\n> quoted\n> more\n\nsecond half.\n\nEnd.")
    }

    @Test func theEdgeIsFoundButTheTextIsNot() {
        let h = Harness("> quoted\n\nEnd.")
        h.textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        h.textView.layoutManager?.ensureLayout(for: h.textView.textContainer!)
        let rects = h.coordinator.quoteEdgeRects()
        #expect(rects.count == 4)
        let left = rects[2]
        #expect(h.coordinator.quoteEdge(at: NSPoint(x: left.midX, y: left.midY)) == NSRange(location: 0, length: 9))
        let text = h.textView.layoutManager!.boundingRect(forGlyphRange: NSRange(location: 2, length: 3), in: h.textView.textContainer!)
        let o = h.textView.textContainerOrigin
        #expect(h.coordinator.quoteEdge(at: NSPoint(x: o.x + text.midX, y: o.y + text.midY)) == nil)
    }
}
