# Paperdesk

Paperdesk is a native Mac app for reading PDFs, marking up pages, and editing notes. It uses Swift, AppKit, PDFKit, and Vision. Text recognition runs on the Mac. It allows you have a better experience on reading files such as PDFs than Apple's Preview.

## Run on Apple silicon

The included Paperdesk-Mac.zip contains an ad-hoc signed build for macOS 13 or later. It is not notarized. To build locally, install Xcode Command Line Tools with the macOS 26 SDK or newer, then run these commands in the repository folder.

```sh
bash build.sh
open Paperdesk.app
```

## Working with PDFs

- Drag to select letters or double-click a word. Use Shift with the arrow keys for characters and Option-Shift with the arrow keys for words.
- Choose Add Text and click the page. Use Command-Return to apply or Escape to cancel. Drag a finished note to move it, or Option-drag while editing.
- Highlight selected text, rotate pages, insert a PDF or image, and move or delete pages. Use Save Copy to preserve the original.
- Open Text Lens to copy the current selection or extract text from a scanned page. Check recognized text for errors.

Text boxes are annotations. They do not replace the original printed text. Paperdesk also edits UTF-8 plain text, Markdown source, and rich text. Word files import as rich text and complex layouts may change.
