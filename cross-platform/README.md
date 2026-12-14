# Paperdesk 2.2 for Windows and the web

## Start reading

Open Paperdesk.html in current Chrome or Edge. It works offline. To serve it from a static website, use a copy named index.html.

On Windows 10 or 11 x64, extract the entire Windows ZIP and open Paperdesk.exe. Keep the files in the extracted folder together. This is a portable build without a publisher certificate. Windows may show a warning.

Open a document, drop it into the window or choose **Try a sample PDF**. The app processes files on your device. It remembers PDF pages, bookmarks and zoom in local browser storage when available.

## Autosave and recovery

By default, Paperdesk saves an editable draft after a short pause. Reopen it under **Saved on this device** on the start screen. Use **×** to delete individual drafts. Wait for **Saved locally** or **File saved** before closing. Drafts include the document and up to 60 PDF undo and redo steps, including previously deleted content. Older page arrangements have a separate size limit. This history stays in the same browser profile or app. It is separate from an exported PDF or project. Clearing site data or removing the app can delete them. Keep a separate copy of important work.

Click the save status or **… → Autosave settings**. In supported browsers such as Chrome on ChromeOS, use **Choose autosave file…** to keep a file updated during this session. Choose a new filename to protect your original. File autosave pauses if another app changes that file. Reconnect the file when resuming a draft. Exported PDFs have the drawing fixed onto the page. Resume the draft or reopen a saved project to edit the strokes.

## Ink and shapes

Choose **Draw** or press **D**. Use the Pen, Line, Circle, Rectangle or Eraser. Choose a color and width, then drag on a PDF. Hold Shift to snap lines to 45° steps or draw a square. **Done** or Escape returns to reading. Undo restores an erased stroke or shape.

With a compatible Chromebook pen or pressure-sensitive Apple Pencil on iPad, leave **Pressure** checked. Turn on **Pen only** for stylus writing and single-finger navigation. Touch input is ignored while the pen is down. Use two fingers to move and pinch to zoom. With a mouse, choose the **Hand** icon, drag with the middle button, or hold Space and drag to temporarily pan. A two-finger trackpad scroll also moves the page. For MacBook Force Touch pressure, use the native Mac app. Pressure varies the width if your device and browser report it. Turn Pressure off for constant-width strokes.

## PDF tools

- Use **Pages** for thumbnails, **Outline** for embedded chapters and **Notes** for bookmarks and annotations. **Find** searches page text and added notes. The reference button beside Search pins a snapshot on the right. Refresh it to replace the snapshot.
- Choose **Add Text**, click on the page and type. Choose a size, bold weight and one of 16 colors or a custom color. Press Ctrl+Enter to apply or Escape to cancel. Click finished text to edit it or drag it to move it.
- Select individual words or letters. Choose the style beside **Highlight** to underline or strike through text. Choose a color before selecting the passage.
- **Text Lens** opens a selection or the current page in a larger text view. For a page without text it runs English OCR locally. Check recognition before copying. The **…** menu also includes reading aloud on devices with a local voice.
- Use **…** to insert a PDF or image, move, rotate, delete or extract pages, print, or export notes to Markdown. Page ranges accept entries such as 1, 3–5.
- **Save** downloads a separate PDF with your markup fixed onto the pages. **Save editable project** creates a .paperdesk file containing your source PDF and editable notes. Reopen projects in either the web or Windows app. Keep a project if you plan to move text later. Check the saved file before closing the editor.

## Shortcuts

Use Ctrl+O to open, Ctrl+S to save, Ctrl+Z to undo and Ctrl+Y to redo. Ctrl+F finds text. Ctrl+G moves through matching pages. Ctrl+Shift+P pins a reference, Ctrl+Shift+F opens Focus mode, and Escape exits. Use the arrow keys or Page Up and Page Down for navigation. Browsers reserve some shortcuts. The toolbar also provides these controls.

## Formats and limits

PNG and JPEG images open as single-page PDFs. TXT and Markdown open as plain text. New notes use basic RTF with bold, italic and underline. DOCX imports text into RTF. Advanced formatting, embedded objects and images may be lost. Keep the original. Password-protected PDFs are unsupported. Non-ASCII PDF notes are exported as high-resolution images. Text Lens does not add a searchable text layer. The reader displays one main page at a time and uses a translucent toolbar to approximate macOS glass.

## Build

Use Node 24 or later and Python 3.10 or later. Run npm ci --ignore-scripts followed by npm run build. Run npm run windows to download and verify the Electron x64 runtime and package the Windows ZIP. Run npm test and open test.html in Chrome to run the regression suite on generated documents. The HTML embeds the application, icon, PDF libraries, Tesseract worker and English language data. The source uses the Paperdesk Mac icon.
