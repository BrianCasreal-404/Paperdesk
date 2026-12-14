// Use generated documents and disposable files. No open panels or personal documents are needed.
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
  let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    .appendingPathExtension("pdf")
  let textFile = scratch.appendingPathExtension("txt")
  defer {
    try? FileManager.default.removeItem(at: scratch)
    try? FileManager.default.removeItem(at: textFile)
  }
  desk.historyDirectory = scratch.appendingPathExtension("history")
  defer {
    desk.historyWriter.sync {}
    try? FileManager.default.removeItem(at: desk.historyDirectory)
  }
  let inkDoc = makeTestDocument()
  try! inkDoc.dataRepresentation()!.write(to: scratch)
  desk.automatic = true
  desk.show(inkDoc, scratch, "pdf", nil)
  flushEvents()
  desk.setDrawing(true)
  flushEvents()
  assert(!desk.drawingRow.isHidden && desk.surface.frame.width > 100)
  assert((0...5).allSatisfy { desk.penTools.image(forSegment: $0) != nil })
  assert(desk.surface.pressureConfiguration?.pressureBehavior == .primaryGeneric)
  let ip = inkDoc.page(at: 0)!
  func drag(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
    let location = desk.pdf.convert(desk.pdf.convert(NSPoint(x: x, y: y), from: ip), to: nil)
    let event = NSEvent.mouseEvent(
      with: type, location: location, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: desk.w.windowNumber,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5)!
    assert(
      desk.w.contentView!.hitTest(location) === desk.surface,
      "Miss \(location) \(desk.surface.convert(desk.surface.bounds,to:nil)) hit \(String(describing:desk.w.contentView!.hitTest(location)))"
    )
    let target = desk.w.contentView!.hitTest(location)!
    switch type {
    case .leftMouseDown: target.mouseDown(with: event)
    case .leftMouseDragged: target.mouseDragged(with: event)
    case .leftMouseUp: target.mouseUp(with: event)
    default: assertionFailure()
    }
    if type == .leftMouseDown && !desk.surface.isHand {
      assert(desk.surface.page === ip, "down missed \(desk.w.isKeyWindow) \(desk.surface.points)")
    }
    if type == .leftMouseUp { assert(desk.surface.page == nil, "up missed") }
  }
  desk.penTools.selectedSegment = 0
  drag(.leftMouseDown, 100, 430)
  desk.surface.force = 0.08
  drag(.leftMouseDragged, 130, 435)
  let thin = desk.surface.points.last!.width
  desk.surface.force = 0.96
  drag(.leftMouseDragged, 160, 440)
  assert(desk.surface.points.last!.width > thin * 1.6)
  desk.surface.resetInput()
  for i in 0...3 {
    desk.penTools.selectedSegment = i
    let y = CGFloat(420 + i * 78)
    drag(.leftMouseDown, 100, y)
    drag(.leftMouseDragged, 140, y + 20)
    drag(.leftMouseUp, 160, y + 60)
  }
  assert(
    ip.annotations.filter { $0.type == "Ink" }.count == 4,
    "\(ip.annotations.map{$0.type}) \(desk.hint.stringValue)")
  desk.penTools.selectedSegment = 5
  let clip = desk.pdf.documentView!.enclosingScrollView!.contentView
  let oldOrigin = clip.bounds.origin
  drag(.leftMouseDown, 120, 460)
  drag(.leftMouseDragged, 120, 520)
  drag(.leftMouseUp, 120, 520)
  assert(
    clip.bounds.origin != oldOrigin && ip.annotations.count == 4, "Hand must pan without inking")
  desk.penTools.selectedSegment = 0
  desk.refresh()
  assert(desk.visibleInk.count == 4)
  func waitForSave() { RunLoop.current.run(until: Date().addingTimeInterval(1.6)) }
  waitForSave()
  assert(!desk.dirty)
  let rd = PDFDocument(url: scratch)!
  assert(rd.page(at: 0)!.annotations.filter { $0.type == "Ink" }.count == 4)
  let img = rd.page(at: 0)!.thumbnail(of: NSSize(width: 612, height: 792), for: .mediaBox)
  let bitmap = NSBitmapImageRep(data: img.tiffRepresentation!)!
  // Check the center of the straight line, away from all printed content.
  let sample = bitmap.colorAt(
    x: 130 * bitmap.pixelsWide / 612, y: (792 - 528) * bitmap.pixelsHigh / 792)!.usingColorSpace(
      .sRGB)!
  assert(sample.blueComponent > sample.redComponent + 0.2, "Ink placement \(sample)")
  desk.show(rd, scratch, "pdf", nil)
  flushEvents()
  assert(desk.undoList.count == 4 && desk.redoList.isEmpty, "Resume saved edits")
  desk.back()
  waitForSave()
  assert(desk.doc!.page(at: 0)!.annotations.count == 3)
  desk.show(PDFDocument(url: scratch)!, scratch, "pdf", nil)
  flushEvents()
  assert(
    desk.undoList.count == 3 && desk.redoList.count == 1, "Preserve redo when closing after undo")
  desk.forwardEdit()
  waitForSave()
  assert(desk.doc!.page(at: 0)!.annotations.count == 4)
  let restored = PDFDocument(url: scratch)!
  desk.show(restored, scratch, "pdf", nil)
  flushEvents()
  desk.refresh()
  let layer = desk.inkViews[ObjectIdentifier(restored.page(at: 0)!)]!
  let firstWidth = layer.convertToBacking(layer.bounds).width
  desk.pdf.autoScales = false
  desk.pdf.scaleFactor *= 1.4
  flushEvents()
  desk.refresh()
  assert(layer.convertToBacking(layer.bounds).width > firstWidth * 1.3)
  let onScreen = layer.bitmapImageRepForCachingDisplay(in: layer.bounds)!
  layer.cacheDisplay(in: layer.bounds, to: onScreen)
  let pos = NSPoint(x: 130, y: 528).applying(layer.transform)
  let pixel = onScreen.colorAt(
    x: Int(pos.x * CGFloat(onScreen.pixelsWide) / layer.bounds.width),
    y: Int((1 - pos.y / layer.bounds.height) * CGFloat(onScreen.pixelsHigh)))!.usingColorSpace(
      .sRGB)!
  assert(
    pixel.alphaComponent > 0.5 && pixel.blueComponent > pixel.redComponent + 0.2,
    "Crisp ink at zoom \(pixel)")
  desk.setDrawing(true)
  desk.penTools.selectedSegment = 4
  desk.finishInk(restored.page(at: 0)!, [InkPoint(p: NSPoint(x: 100, y: 420), width: 3)])
  assert(restored.page(at: 0)!.annotations.count == 3, "Reopened ink must be erasable")
  desk.back()
  flushEvents()
  assert(desk.doc!.page(at: 0)!.annotations.count == 4)
  desk.forwardEdit()
  flushEvents()
  assert(desk.doc!.page(at: 0)!.annotations.count == 3)
  let changed = makeTestDocument().dataRepresentation()!
  try! changed.write(to: scratch, options: .atomic)
  waitForSave()
  assert(desk.dirty && desk.autoPaused && (try! Data(contentsOf: scratch)) == changed)
  desk.show(PDFDocument(url: scratch)!, scratch, "pdf", nil)
  assert(desk.undoList.isEmpty && desk.redoList.isEmpty, "Reject history for external replacement")
  print("Passed Hand, pressure configuration, vector display at zoom and saved undo/redo")
  try! Data("one".utf8).write(to: textFile)
  desk.show(nil, textFile, "txt", NSAttributedString(string: "one"))
  desk.editor.string = "two"
  desk.textDidChange(Notification(name: NSText.didChangeNotification, object: desk.editor))
  waitForSave()
  assert(!desk.dirty && (try! String(contentsOf: textFile, encoding: .utf8)) == "two")
  print(
    "Passed pointer drawing, shapes, eraser, undo, redo, PDF and text autosave and external edits")
}
exerciseReader()
