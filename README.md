<p align="center">
  <img src="Support/AppIcon.png" width="128" alt="TypTop icon">
</p>

<h1 align="center">TypTop</h1>

<p align="center">A Markdown editor for the files on your Mac. Open a file, edit it, done.</p>

---

Most note apps want your Markdown inside them: they import it into a library, ask you to set up a vault, or keep your notes in their own database and sync them through their own service. TypTop doesn't. It opens the `.md` file you double-clicked, right where it is, and saves your changes back to that same file. No library, no vault, no account, no copies.

What's on disk is always plain Markdown, so your files keep working in Git, in other editors and on GitHub.

## Download

1. Download **TypTop.app** from the [Releases](../../releases) page and move it to your Applications folder.
2. Open it. TypTop needs **macOS 14 Sonoma** or later.

<details>
<summary>macOS says TypTop can't be opened</summary>

TypTop isn't notarized by Apple, so macOS blocks it the first time. Open **System Settings → Privacy & Security**,
scroll down and click **Open Anyway**. You only need to do this once.

</details>

To open all your Markdown files with TypTop, choose **TypTop → Make TypTop the Default Markdown App**.

## What it's like

- **Formatted while you write.** Headings, lists, tables and code look like they will on GitHub, and the Markdown syntax stays out of the way.
- **Saves as you type.** Changes go to the file a moment after you stop typing. If another app changes the file, TypTop picks that up.
- **Your folders in the sidebar.** Pin any folder to see every Markdown file in it, subfolders included. The sidebar also lists the files you've opened recently.
- **New files stay tidy.** <kbd>⌘N</kbd> creates `Untitled.md` in `~/Documents/TypTop`, or in a pinned folder. If you close it without writing anything, it's deleted again.
- **Tables you can work with.** Edit cells in place, drag column borders to resize, and drag rows and columns to reorder them. Column widths are kept in an HTML comment that other apps ignore.
- **READMEs look right.** The HTML that READMEs use for centred headers and logos is shown the way GitHub shows it.

Three views, one file:

| View | Shortcut | For |
|---|:-:|---|
| Formatted | <kbd>⌘1</kbd> | Writing, with the syntax out of the way |
| Source | <kbd>⌘2</kbd> | The plain Markdown |
| Locked | <kbd>⌘3</kbd> | Reading, with nothing to edit by accident |

Choose a light or dark appearance, a font (Atkinson Hyperlegible Next is included) and the line spacing in
**Settings** (<kbd>⌘,</kbd>).

<details>
<summary>Building from source</summary>

TypTop is a Swift package. With Xcode installed:

```bash
./build.sh install
```

This builds the app, copies it to `~/Applications` and registers it with macOS. `swift test` runs the tests.

</details>
