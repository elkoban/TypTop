<a name="top"></a>
[![Inkwell banner](https://example.com/inkwell-banner.png)](https://example.com/inkwell)
[![build](https://img.shields.io/badge/build-passing-brightgreen)](https://example.com/ci)
[![version](https://img.shields.io/badge/version-2.4-blue)](https://example.com/releases)
[![platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux-lightgrey)](https://example.com/docs)
[![license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

⭐ If Inkwell saves you time, a star helps others find it! 🙏

<p align="center">
  <img src="docs/logo.png" width="96" alt="Inkwell logo">
</p>

<h1 align="center">Inkwell</h1>

<p align="center">A small, fast note-taking library for <b>plain text</b> files.</p>

Inkwell reads and writes notes as ordinary Markdown files, keeps an index of them, and searches it as you type.
It is an invented project, written for TypTop's tests: a README with the parts real ones have.

## 📑 Contents

- [Quickstart](#-quickstart)
- [Features](#-features)
- [Under the hood](#-under-the-hood)
- [Feedback](#-feedback)
- [License](#-license)

## ⚡ Quickstart

| Step | Command | What it does |
| :--- | :--- | :--- |
| 1 | `inkwell init notes` | Creates a notes folder with an empty index |
| 2 | `inkwell add "First note"` | Adds a note and opens it in your editor |
| 3 | `inkwell search idea` | Lists the notes that mention "idea" |

```bash
brew install inkwell
inkwell init ~/notes
```

<details>
<summary>Installing from source</summary>

Clone the repository and build it with the usual tools:

```bash
git clone https://example.com/inkwell.git
cd inkwell && make install
```

</details>

## ✨ Features

Inkwell keeps out of your way: notes stay files you can open anywhere, and the index can be rebuilt at any time.

- **Fast:** the index is a single file, read in one go.
- *Safe:* every change is written to a new file first, then moved over the old one.
- Plain: nothing but Markdown, so `grep` and Git work as usual.

> Notes are yours. Inkwell never uploads them, and it never changes a file you didn't ask it to.

1. Open a folder of notes.
2. Type to search; press Return to open the first result.
3. Press ⌘N for a new note.

```swift
let notes = try Inkwell(folder: URL(fileURLWithPath: "notes"))
for note in notes.search("idea") { print(note.title) }
```

## 🔍 Searching

Search matches words, phrases in quotes, and tags written as `#tag`. Results are ranked by how recently a note changed.

- **Fast:** the index is a single file, read in one go.
- *Safe:* every change is written to a new file first, then moved over the old one.
- Plain: nothing but Markdown, so `grep` and Git work as usual.

> Notes are yours. Inkwell never uploads them, and it never changes a file you didn't ask it to.

1. Open a folder of notes.
2. Type to search; press Return to open the first result.
3. Press ⌘N for a new note.

```swift
let notes = try Inkwell(folder: URL(fileURLWithPath: "notes"))
for note in notes.search("idea") { print(note.title) }
```

## 🏷️ Tags

A tag is any word starting with `#`. Tags can be nested: `#work/meetings` is found by `#work` too.

- **Fast:** the index is a single file, read in one go.
- *Safe:* every change is written to a new file first, then moved over the old one.
- Plain: nothing but Markdown, so `grep` and Git work as usual.

> Notes are yours. Inkwell never uploads them, and it never changes a file you didn't ask it to.

1. Open a folder of notes.
2. Type to search; press Return to open the first result.
3. Press ⌘N for a new note.

```swift
let notes = try Inkwell(folder: URL(fileURLWithPath: "notes"))
for note in notes.search("idea") { print(note.title) }
```

## 🔗 Links between notes

Write `[[Another note]]` to link to a note by its title. Renaming a note updates the links that point to it.

- **Fast:** the index is a single file, read in one go.
- *Safe:* every change is written to a new file first, then moved over the old one.
- Plain: nothing but Markdown, so `grep` and Git work as usual.

> Notes are yours. Inkwell never uploads them, and it never changes a file you didn't ask it to.

1. Open a folder of notes.
2. Type to search; press Return to open the first result.
3. Press ⌘N for a new note.

```swift
let notes = try Inkwell(folder: URL(fileURLWithPath: "notes"))
for note in notes.search("idea") { print(note.title) }
```

## 🛠️ Under the hood

Under the hood Inkwell is three parts: a reader, an index and a watcher. The reader parses each note's title and tags;
the index keeps them in a sorted table; the watcher notices files changed by other apps and updates the index.

| Part | Language | Lines |
| :--- | :--- | ---: |
| Reader | Swift | 1,200 |
| Index | Swift | 800 |
| Watcher | C | 300 |

<details open>
<summary>Why not a database?</summary>

A database would be faster for millions of notes, but nobody has millions of notes, and files are easier to trust.

</details>

## 💬 Feedback

Report what you run into on the issue tracker, or start a discussion. Every report gets read.

---

## 📄 License

Free use allows personal and commercial projects alike. See [LICENSE](LICENSE) for the full text.

[Back to top](#top)
