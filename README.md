# Paperdesk 2.2

**[Open Paperdesk in your browser](https://briancasreal-404.github.io/Paperdesk/)** · [Download for Mac](https://github.com/BrianCasreal-404/Paperdesk/releases/download/v2.2.0/Paperdesk-Mac.zip)

Open a PDF or try the sample. Documents stay on your device.

[Windows x64](https://github.com/BrianCasreal-404/Paperdesk/releases/download/v2.2.0/Paperdesk-Windows-x64.zip) · [Offline web app](https://github.com/BrianCasreal-404/Paperdesk/releases/download/v2.2.0/Paperdesk-Web.zip) · [Web and Windows guide](cross-platform/README.md)

Extract the full Windows ZIP and open Paperdesk.exe. For offline browser use, unzip the web app and open Paperdesk.html in Chrome or Edge.

## Handwriting on the web and Windows

Choose **Draw**. Turn on **Pressure** with a compatible Chromebook stylus or pressure-sensitive Apple Pencil in a browser that reports pen pressure. Use **Pen only** to write with your stylus and pan with a finger. Drag two fingers to move, pinch to zoom, or hold Space and drag. After closing, resume the draft under **Saved on this device** in the same app or browser profile to recover undo and redo. An exported PDF has its ink fixed to the page.

## Mac

**[Download Paperdesk for Mac](https://github.com/BrianCasreal-404/Paperdesk/releases/latest/download/Paperdesk-Mac.zip)** · [Release notes](https://github.com/BrianCasreal-404/Paperdesk/releases/latest)

Requires Apple silicon and macOS 13 or later. Unzip the download and move Paperdesk to Applications. This local build is ad-hoc signed and has no Apple notarization, so macOS may block it.

Paperdesk is a native alternative to Apple’s Preview for PDFs, scans and notes. Built with Swift, AppKit, PDFKit and Vision, it recognizes text on your Mac.

Drop a document on the start screen or press **⌘O** to open one. The toolbar shows text formatting controls while you edit a text box and switches back to reading controls when you finish.

## Autosave and drawing on Mac

**Autosave is on by default.** Paperdesk updates an existing editable PDF, TXT, Markdown or RTF file about a second after you stop editing. Finish a PDF text box with **⌘Return** to save it. For a new document, imported image or Word document, save once to choose a destination. To keep an original untouched, duplicate it before editing or switch off autosave in **File → Toggle Autosave**. If the file changes in another app, autosave pauses. Use **⇧⌘S** to keep your edits separately.

Choose **Draw** and drag on a PDF with the Pen, Line, Circle or Rectangle tool. Set the ink color and width. Use **Pressure** with a Force Touch trackpad or pressure-sensitive drawing tablet. Use **Hand**, hold Space and drag, or scroll the trackpad to move around a zoomed page without leaving Draw. Hold Shift for a horizontal or vertical line or a square. The eraser removes whole Paperdesk strokes and shapes, including after reopening the PDF. Use **⌘Z** to undo and **Done** to return to text selection.

**Reopen the same saved PDF** on this Mac for undo and redo. Press **⌘Z** or **⇧⌘Z**. Paperdesk keeps up to 15 recent PDF edits per file, subject to size limits. A file moved or modified outside Paperdesk starts a fresh history. Previous versions can contain deleted content. They stay in the local Application Support folder. Choose **File → Clear PDF Edit History** to remove the history for the open PDF. A PDF you share does not include this separate history.

## Reading and studying

| To do this | Use |
| --- | --- |
| Jump to a page | **⌘L**, type a number and press Return |
| Return from a jump or go forward | **⌘[** or **⌘]** |
| Fit a page or fit its width | **⌘0** or **⌘1** |
| Keep a diagram beside the text | **⇧⌘P** pins a snapshot on the right. Use the refresh button to replace it with the current page. |
| Hide the toolbar and sidebar | **⇧⌘F** for Focus. Press **Esc** to return. |
| Show or hide the sidebar | **⇧⌘L** |
| Bookmark the current page | **⌘D** toggles a bookmark. Find bookmarks under **Notes**. |
| Search | **⌘F** searches PDF text and added notes. Use **⌘G** or **⇧⌘G** to step through matches. Press **Esc** in Search to clear it. |
| Listen to a selection or page | **⇧⌘R** starts or stops reading aloud. |

Use **Pages** for thumbnails or **Outline** for a PDF's built-in table of contents. Paperdesk remembers your last reading position, zoom and bookmarks on this Mac by file path. Moving or renaming a file starts a new reading history. **File → Clear Recent Documents** clears the list on the start screen.

## Editing PDFs

- **Select precisely.** Drag over individual letters, double-click a word or triple-click a line. Extend the selection with Shift and the left or right arrow. Add Option to move by word. For selections spanning pages, use **… → Use Standard Selection**.
- **Add text.** Choose **Add Text**, then click a page. Pick a font size, bold weight, preset color or custom color. Press **⌘Return** to apply or **Esc** to cancel. Click a saved box to edit it, drag to move it or hold Shift to move in a straight line. During editing, drag its border or hold Option while dragging. Text boxes are annotations. The printed text underneath stays intact.
- **Review.** Select text and use the arrow beside Highlight to choose a color, underline or strike through. Click an entry under **Notes** to jump to it. **Export notes** saves your bookmarks and annotations in Markdown with page numbers.
- **Read a scan.** Open **Text Lens** to recognize a scanned page on this Mac. Resize the text with **A−** and **A+**, then select a passage or copy everything. Check recognition for errors, especially in tables. Text Lens leaves the original page unchanged.
- **Organize pages.** The **…** menu includes rotate, move, insert and delete. **⇧⌘E** extracts pages into a new PDF. Enter a list such as `2, 4–6, 9`. Duplicates are skipped. The original document stays open.
- **Save.** Use **⌘S** to save edits or **⇧⌘S** to save a separate copy and keep working in the original. Paperdesk warns if the original has changed on disk. Encrypted PDFs open for reading only.

## Other documents

Use **⌘N** for a rich-text note. Paperdesk edits RTF, UTF-8 plain text and Markdown source. Word documents import into RTF and complex layouts or images may change. PNG, JPEG, TIFF and HEIC images open as single-page PDFs. Saving an import creates a separate document.

## Run and build

The included app is built for Apple silicon with macOS 13 or later. macOS 26 and later use native Liquid Glass controls. Earlier systems use a translucent toolbar. The build is signed locally and has no Apple notarization.

To rebuild, install Xcode Command Line Tools with the macOS 26 SDK or newer. From the project folder run

```sh
bash build.sh
open Paperdesk.app
```

Run `bash Tests/run.sh` from a logged-in Mac desktop to test the reader. It generates a four-page PDF and a sample image in memory, then checks selection, markup, undo, bookmarks, search, navigation, note placement, colors, page extraction and switching documents. It uses temporary files to check ink placement, erasing, autosave and conflicts.
