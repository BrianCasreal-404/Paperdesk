// Use in-memory documents only. No open panels or personal documents are needed.
func makeTestDocument() -> PDFDocument {
  let bytes = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 612, height: 792)
  let output = CGDataConsumer(data: bytes)!
  let context = CGContext(consumer: output, mediaBox: &box, nil)!
  for i in 1...4 {
    context.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ("Chapter \(i)    Glacier field notes" as NSString).draw(
      at: NSPoint(x: 80, y: 655), withAttributes: [.font: NSFont.systemFont(ofSize: 16)])
    NSGraphicsContext.restoreGraphicsState()
    context.endPDFPage()
  }
  context.closePDF()
  return PDFDocument(data: bytes as Data)!
}

func flushEvents() {
  RunLoop.current.run(until: Date().addingTimeInterval(0.12))
}

func exerciseReader() {
  desk.applicationWillFinishLaunching(Notification(name: .init("Testing")))
  let book = makeTestDocument()
  desk.show(book, nil, "pdf", nil)
  flushEvents()
  let firstPage = book.page(at: 0)!
  let start = (firstPage.string! as NSString).range(of: "Glacier").location
  assert(start != NSNotFound)
  desk.pdf.select(firstPage, start, start + 1)
  assert(desk.pdf.currentSelection?.string == "G")
  desk.pdf.select(firstPage, start, start + 7)
  assert(desk.pdf.currentSelection?.string == "Glacier")
  desk.highlight()
  desk.togglePin()
  assert(desk.dirty && desk.pins == [0])
  desk.back()
  flushEvents()
  assert(!desk.dirty && desk.pins == [0])
  assert(desk.activePage!.annotations.isEmpty)
  desk.forwardEdit()
  flushEvents()
  assert(desk.dirty && desk.pins == [0] && desk.activePage!.annotations.count == 1)
  print("Passed selection, markup, bookmark preservation and undo/redo")

  desk.search.stringValue = "Glacier"
  desk.findNext()
  flushEvents()
  assert(desk.matches.count == 4)
  desk.highlight()
  assert(desk.matches.count == 4)
  desk.findNext()
  flushEvents()
  assert(desk.selectedMatch == 1 && desk.index == 1)
  desk.findPrevious()
  flushEvents()
  assert(desk.selectedMatch == 0 && desk.index == 0)
  desk.resetFind()
  desk.toggleReference()
  flushEvents()
  desk.turn(1)
  flushEvents()
  assert(desk.refIndex == 0 && desk.index == 1)
  assert(desk.reference.document?.pageCount == 1)
  desk.closeReference()
  desk.travelBack()
  flushEvents()
  assert(desk.index == 0)
  print("Passed search, reference view and navigation")

  desk.begin(desk.activePage!, NSPoint(x: 135, y: 530), nil)
  desk.draft!.string = "Moraine"
  desk.swatch.color = NSColor(srgbRed: 0.23, green: 0.41, blue: 0.57, alpha: 1)
  desk.restyle(desk.swatch)
  let position = desk.draft!.frame
  assert(desk.commit())
  let saved = desk.serialized(desk.doc!)!
  // Compressed fonts can share a page with newly embedded uncompressed fonts.
  assert(completeFontLengths(saved) == saved)
  let rawPDF = String(decoding: saved, as: UTF8.self)
  assert(rawPDF.range(of: #"<< /Length1 [0-9]+ >> \nstream\n"#, options: .regularExpression) == nil)
  let reopened = PDFDocument(data: saved)!
  desk.show(reopened, nil, "pdf", nil)
  flushEvents()
  desk.refresh()
  let note = reopened.page(at: 0)!.annotations.first { $0.contents == "Moraine" }!
  assert(abs(desk.noteColor(note).blueComponent - 0.57) < 0.001)
  let box = desk.live[ObjectIdentifier(note)]!.frame
  assert(abs(box.minX - position.minX) < 0.1 && abs(box.minY - position.minY) < 0.1)
  desk.showPanel(2)
  assert(desk.notesMarkdown().contains("Moraine"))
  assert(desk.pageNumbers("4, 1–2, 2", 4) == [3, 0, 1])
  for invalid in ["", "0", "1,5", "3-1", "1-"] { assert(desk.pageNumbers(invalid, 4) == nil) }
  let pages = PDFDocument(data: desk.extracted([3, 0, 1])!)!
  assert(pages.pageCount == 3 && pages.page(at: 0)!.string == reopened.page(at: 3)!.string)
  assert(pages.page(at: 1)!.annotations.contains { $0.contents == "Moraine" })
  print("Passed text alignment, color, notes and page extraction")

  desk.show(nil, nil, "rtf", NSAttributedString(string: "Field observations"))
  let image = NSImage(size: NSSize(width: 640, height: 320), flipped: false) { rect in
    NSColor.white.setFill()
    rect.fill()
    return true
  }
  let scan = PDFDocument()
  scan.insert(PDFPage(image: image)!, at: 0)
  desk.show(scan, nil, "pdf", nil)
  flushEvents()
  assert(desk.activePage === scan.page(at: 0))
  assert(desk.pdf.currentPage != nil)
  print("Passed document switching")
}
exerciseReader()
