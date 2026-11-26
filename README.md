# TypTop

A small, native macOS Markdown reader/editor that opens files **in place** — nothing is copied or imported.

## Build & install

```bash
./build.sh install
```

This builds `build/TypTop.app`, copies it to `~/Applications`, and registers it with macOS.

## Make it your default Markdown app

Either:

- In TypTop: **TypTop menu → Make TypTop the Default Markdown App**, or
- In Finder: select any `.md` file → **Get Info** → *Open with:* TypTop → **Change All…**

## Features

- Two views: **Formatted** (`⌘1`, live editing: formatted text, syntax like `#` or `*` appears where the cursor is) and **Source** (`⌘2`, raw Markdown). In Formatted, a small lock next to the switcher (`⌘3`) locks editing: a read-only preview with no syntax shown, where links are clickable
- Sidebar with recently viewed files (right-click to reveal in Finder or remove)
- Toolbar shows the current document name and has a **New Document** button
- File menu: New, Open, Save, Save As, Revert to Saved, **Auto Save** (on by default: edits are saved to the file about a second after you stop typing)
- **New** (`⌘N`) creates `Untitled.md` (or `Untitled 2.md`, …) in `~/Documents/TypTop`; if you leave it without writing anything, the empty file is deleted again
- Picks up changes made to the file by other apps when you switch back
- Links to other `.md` files open in TypTop; web links open in your browser

| Shortcut | Action |
|---|---|
| ⌘N | New document |
| ⌘O | Open |
| ⌘S | Save |
| ⇧⌘S | Save As |

## Project layout

```
Sources/TypTop/
  main.swift                 entry point
  App/                       AppDelegate (window, file-open events), menus, default-app registration
  Model/                     AppState (all file actions), MarkdownDocument, RecentFiles
  Views/                     ContentView (split view + toolbar), sidebar, editor
  Editor/                    live editor: NSTextView + styler that hides/reveals syntax markers
Sources/TypTopCore/          Markdown → styled spans (ranges + syntax markers); no AppKit
Tests/                       parser tests and headless editor tests (`swift test`)
Support/Info.plist           bundle info + Markdown file-type declarations
```

You can also open `Package.swift` in Xcode to work on it there.

- [ ] Task lists render too
- [x] Like this
