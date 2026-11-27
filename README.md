<p align="center">
  <img src="Support/AppIcon.png" width="128" alt="TypTop icon">
</p>

<h1 align="center">TypTop</h1>

<p align="center">A small, native Markdown editor for the Mac that shows your writing formatted while you type.</p>

---

TypTop opens your `.md` files where they are. Nothing is imported, copied into a library or converted: the file on disk
is always plain Markdown that any other app can read. While you write, headings look like headings, lists like lists and
tables like tables. The Markdown syntax stays out of the way until you need it.

## Download

1. Download the latest **TypTop.app** from the [Releases](../../releases) page and move it to your Applications folder.
2. The first time you open it, macOS may say it can't check the app for malicious software, because TypTop isn't notarized by Apple. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

TypTop needs **macOS 14 Sonoma or later**.

### Make it your default Markdown app

- In TypTop: **TypTop → Make TypTop the Default Markdown App**, or
- In Finder: select any `.md` file → **Get Info** → *Open with:* TypTop → **Change All…**

## Writing

TypTop has three ways to look at a document. Switch with the buttons in the toolbar or the View menu.

- **Formatted** <kbd>⌘1</kbd> : you edit the formatted text directly. Syntax such as `**` or `#` stays hidden; bullets, numbers,
  checkboxes and rules are drawn for you.
- **Source** <kbd>⌘2</kbd> : the plain Markdown, in a monospaced font.
- **Locked** <kbd>⌘3</kbd> : the formatted view, read-only. No cursor, no syntax, and links can be clicked.

TypTop keeps your place when you switch: the text at the top of the window stays at the top.

### Formatting text

- Select some text and a small bar appears above it with **bold**, *italic*, ~~strikethrough~~, `code` and link.
  The same commands are in the Format menu (⌘B, ⌘I, ⇧⌘X, ⌘E, ⌘K).
- It works like a word processor: a button is on when all of the selection has that format, and clicking it removes the
  format or applies it to the whole selection. Unbolding one word in a bold sentence splits the bold around it; spaces at
  the edges of a selection stay outside the formatting.
- Type `/` on an empty line to insert a code block, quote, bulleted, numbered or checklist, table or toggle.

### Lists

- Return continues the list; Return on an empty item ends it.
- Tab and Shift-Tab indent and outdent. Shift-Tab on an item that isn't indented turns it back into plain text, and so
  does Backspace at the start of its text.
- Numbered lists renumber themselves as you add, remove and move items. A blank line or a line of other text starts a
  new list.
- Click a checkbox to tick it.

### Tables

- Edit cells in place; Tab moves to the next cell, and Tab in the last cell adds a row.
- Add rows and columns with the **+** below and beside the table, or from the right-click menu.
- Drag the line between two columns to resize them. Markdown has no column widths, so TypTop keeps them in a comment
  above the table (`<!-- typtop: widths 30% 70% -->`), which other apps ignore.
- Hover over a cell to show the grips of its row and column. Click a grip to select the row or column, drag it to move
  it, or press Delete to remove it.

### Everything else

- Headings show their level (H1–H6) in the margin; click the label to change the level.
- Block quotes, fenced code blocks, horizontal rules, images, links, definition lists (a term with `: text` lines
  under it), toggles (`<details>`) and keys (`<kbd>⌘</kbd>`).
- Links to other Markdown files open in TypTop; web links open in your browser.

## Files

- **Auto Save** is on by default: changes are written to the file about a second after you stop typing. Turn it off in
  Settings or the File menu if you'd rather save yourself.
- **New** (⌘N) creates `Untitled.md` in `~/Documents/TypTop`. If you leave it without writing anything, the empty file
  is removed again.
- The sidebar lists the files you've opened, the most recently changed first. Just viewing a file doesn't reorder the
  list.
- **Add Folder** pins a folder to the sidebar and lists every Markdown file in it, including subfolders. The list stays
  up to date as files are added, renamed or deleted.
- When another app changes the open file, TypTop picks up the change.

## Settings

Open **TypTop → Settings…** (⌘,) to choose light, dark or system appearance, the TypTop or macOS colour theme, the
document font (Atkinson Hyperlegible Next is included) and how much space there is between lines and paragraphs.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘N | New document |
| ⌘O | Open |
| ⌘S / ⇧⌘S | Save / Save As |
| ⌘1 / ⌘2 / ⌘3 | Formatted / Source / Lock editing |
| ⌘B / ⌘I | Bold / Italic |
| ⇧⌘X | Strikethrough |
| ⌘E | Code |
| ⌘K | Link |
| Tab / ⇧Tab | Indent / outdent a list item, next / previous table cell |
| ⌃⌘S | Show or hide the sidebar |

## Building from source

TypTop is a Swift package with no dependencies beyond [swift-markdown](https://github.com/swiftlang/swift-markdown).
With Xcode installed:

```bash
./build.sh install
```

This builds `build/TypTop.app`, copies it to `~/Applications` and registers it with macOS. Run the tests with
`swift test`. You can also open `Package.swift` in Xcode.

```
Sources/TypTop/        the app: window, menus, sidebar, settings and the live editor (AppKit + SwiftUI)
Sources/TypTopCore/    Markdown parsing, tables and inline formatting, without AppKit
Tests/                 parser and model tests, and headless tests of the real editor
Support/               Info.plist, the app icon and bundled fonts
```
