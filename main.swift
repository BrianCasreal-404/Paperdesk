import AVFoundation
import Cocoa
import CryptoKit
import PDFKit
import QuartzCore
import UniformTypeIdentifiers
import Vision

let types = ["pdf", "txt", "md", "rtf", "docx", "png", "jpg", "jpeg", "tiff", "heic"]
func stack(_ views: [NSView], _ vertical: Bool = false, _ gap: CGFloat = 8) -> NSStackView {
  let s = NSStackView(views: views)
  s.orientation = vertical ? .vertical : .horizontal
  s.alignment = vertical ? .centerX : .centerY
  s.spacing = gap
  return s
}
func label(_ value: String, _ size: CGFloat = 13, _ bold: Bool = false) -> NSTextField {
  let l = NSTextField(labelWithString: value)
  l.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
  return l
}
func fill(_ child: NSView, _ parent: NSView, _ inset: CGFloat = 0) {
  parent.addSubview(child)
  child.translatesAutoresizingMaskIntoConstraints = false
  NSLayoutConstraint.activate([
    child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
    child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
    child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
    child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
  ])
}

// Custom controls keep the reader lightweight and native.
let accent = NSColor(srgbRed: 0.025, green: 0.49, blue: 0.48, alpha: 1)
func symbol(_ name: String, _ size: CGFloat = 15) -> NSImage? {
  NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
    .init(pointSize: size, weight: .medium))
}
func hairline(_ vertical: Bool = false) -> NSView {
  let v = NSBox()
  v.boxType = .separator
  if vertical {
    v.widthAnchor.constraint(equalToConstant: 1).isActive = true
    v.heightAnchor.constraint(equalToConstant: 18).isActive = true
  } else {
    v.heightAnchor.constraint(equalToConstant: 1).isActive = true
  }
  return v
}
class DropZone: NSView {
  var receive: ((URL) -> Void)?
  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL])
    wantsLayer = true
    layer?.cornerRadius = 14
  }
  required init?(coder: NSCoder) { fatalError() }
  func file(_ sender: NSDraggingInfo) -> URL? {
    guard
      let files = sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      files.count == 1, let u = files.first, types.contains(u.pathExtension.lowercased())
    else { return nil }
    return u
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard file(sender) != nil else { return [] }
    layer?.borderWidth = 2
    layer?.borderColor = accent.cgColor
    return .copy
  }
  override func draggingExited(_ sender: NSDraggingInfo?) { layer?.borderWidth = 0 }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    layer?.borderWidth = 0
    guard let u = file(sender) else { return false }
    receive?(u)
    return true
  }
}
struct Entry {
  let page: Int
  let title: String
  let detail: String
  let icon: String
  var range: NSRange? = nil
  var annotation: PDFAnnotation? = nil
  var destination: PDFDestination? = nil
}
struct Place: Codable {
  let page: Int
  let point: NSPoint
  let zoom: CGFloat
  let auto: Bool
}
struct Snapshot: Codable {
  let data: Data
  let place: Place
  let pins: Set<Int>
  let revision: Int
  let structure: Int
}
class ResultCell: NSTableCellView {
  let top = label("", 11, true), line = label("", 12)
  let badge = NSImageView()
  override init(frame: NSRect) {
    super.init(frame: frame)
    badge.contentTintColor = accent
    badge.widthAnchor.constraint(equalToConstant: 16).isActive = true
    let header = stack([badge, top, NSView()], false, 6)
    line.maximumNumberOfLines = 2
    line.lineBreakMode = .byTruncatingTail
    line.usesSingleLineMode = false
    line.cell?.wraps = true
    line.preferredMaxLayoutWidth = 203
    line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    top.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    top.lineBreakMode = .byTruncatingTail
    let col = stack([header, line], true, 4)
    col.alignment = .leading
    addSubview(col)
    col.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      col.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
      col.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
      col.centerYAnchor.constraint(equalTo: centerYAnchor),
      header.widthAnchor.constraint(equalTo: col.widthAnchor),
      line.widthAnchor.constraint(equalTo: col.widthAnchor),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
}
// Strokes live in PDF page coordinates. The temporary overlay only handles input.
struct InkPoint {
  let p: NSPoint
  let width: CGFloat
}
// Render PDF ink in page coordinates at the current display resolution.
// PDFKit still owns the standard annotations for printing and saving.
func pageTransform(_ p: PDFPage, _ pdf: PDFView, _ view: NSView) -> CGAffineTransform {
  func convert(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    view.convert(pdf.convert(NSPoint(x: x, y: y), from: p), from: pdf)
  }
  let origin = convert(0, 0)
  let right = convert(100, 0)
  let up = convert(0, 100)
  return CGAffineTransform(
    a: (right.x - origin.x) / 100, b: (right.y - origin.y) / 100, c: (up.x - origin.x) / 100,
    d: (up.y - origin.y) / 100, tx: origin.x, ty: origin.y)
}
final class VectorInkView: NSView {
  var annotations = [PDFAnnotation]()
  var resolution: CGFloat = 0
  var transform = CGAffineTransform.identity
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  func update(_ page: PDFPage, _ pdf: PDFView, _ host: NSView, _ next: [PDFAnnotation]) {
    if superview !== host { host.addSubview(self) }
    let box = host.convert(pdf.convert(page.bounds(for: pdf.displayBox), from: page), from: pdf)
    if frame != box { frame = box }
    let matrix = pageTransform(page, pdf, self)
    let pixels = convertToBacking(bounds).width
    let changed =
      abs(resolution - pixels) > 0.1 || transform != matrix
      || !annotations.elementsEqual(next, by: { $0 === $1 })
    if changed {
      resolution = pixels
      annotations = next
      transform = matrix
      needsDisplay = true
    }
    for a in next where a.shouldDisplay { a.shouldDisplay = false }
  }
  func detach() {
    for a in annotations where a.page != nil { a.shouldDisplay = true }
    removeFromSuperview()
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.setShouldAntialias(true)
    ctx.concatenate(transform)
    for a in annotations where a.bounds.applying(transform).intersects(dirtyRect) {
      ctx.saveGState()
      ctx.translateBy(x: a.bounds.minX, y: a.bounds.minY)
      a.color.setStroke()
      for path in a.paths ?? [] {
        path.lineWidth = a.border?.lineWidth ?? 1
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
      }
      ctx.restoreGState()
    }
  }
}

struct SavedEdits: Codable {
  let digest: Data
  let revision: Int
  let structure: Int
  let undo: [Snapshot]
  let redo: [Snapshot]
}

final class DrawingSurface: NSView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  weak var desk: Desk?
  weak var page: PDFPage?
  var points = [InkPoint]()
  override var acceptsFirstResponder: Bool { true }
  var spaceHeld = false
  var panning: NSPoint?
  var force: CGFloat?
  var isHand: Bool { spaceHeld || desk?.penTools.selectedSegment == 5 }
  override func resetCursorRects() {
    addCursorRect(bounds, cursor: isHand ? .openHand : .crosshair)
  }
  override func scrollWheel(with e: NSEvent) {
    if page == nil { desk?.pdf.documentView?.enclosingScrollView?.scrollWheel(with: e) }
  }
  override func magnify(with e: NSEvent) {
    guard let pdf = desk?.pdf, page == nil else { return }
    pdf.autoScales = false
    pdf.scaleFactor = min(
      pdf.maxScaleFactor, max(pdf.minScaleFactor, pdf.scaleFactor * (1 + e.magnification)))
  }
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 49 {
      spaceHeld = true
      window?.invalidateCursorRects(for: self)
    } else if e.keyCode == 53 {
      desk?.setDrawing(false)
    } else {
      super.keyDown(with: e)
    }
  }
  override func keyUp(with e: NSEvent) {
    if e.keyCode == 49 {
      spaceHeld = false
      window?.invalidateCursorRects(for: self)
    } else {
      super.keyUp(with: e)
    }
  }
  override func resignFirstResponder() -> Bool {
    spaceHeld = false
    return super.resignFirstResponder()
  }
  override func pressureChange(with e: NSEvent) {
    guard page != nil, desk?.usePressure.state == .on, e.stage > 0 else { return }
    force = min(1, max(0, CGFloat(e.pressure)))
  }
  override func mouseDown(with e: NSEvent) {
    guard let d = desk else { return }
    window?.makeFirstResponder(self)
    if isHand {
      panning = e.locationInWindow
      NSCursor.closedHand.set()
      return
    }
    guard let p = d.pdf.page(for: d.pdf.convert(e.locationInWindow, from: nil), nearest: false)
    else { return }
    page = p
    points = []
    force = nil
    sample(e)
  }
  override func mouseDragged(with e: NSEvent) {
    if let start = panning, let scroll = desk?.pdf.documentView?.enclosingScrollView {
      let clip = scroll.contentView
      let from = clip.convert(start, from: nil)
      let to = clip.convert(e.locationInWindow, from: nil)
      let pos = NSPoint(x: clip.bounds.minX + from.x - to.x, y: clip.bounds.minY + from.y - to.y)
      clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: pos, size: clip.bounds.size)).origin)
      scroll.reflectScrolledClipView(clip)
      panning = e.locationInWindow
      return
    }
    sample(e)
  }
  override func mouseUp(with e: NSEvent) {
    if panning != nil {
      panning = nil
      window?.invalidateCursorRects(for: self)
      return
    }
    guard let page = page, let d = desk else { return }
    sample(e)
    if page.document === d.doc { d.finishInk(page, points) }
    resetInput()
  }
  func resetInput() {
    force = nil
    panning = nil
    spaceHeld = false
    points = []
    page = nil
    needsDisplay = true
  }
  func sample(_ e: NSEvent) {
    guard let d = desk, let p = page else { return }
    var v = d.pdf.convert(d.pdf.convert(e.locationInWindow, from: nil), to: p)
    let bounds = p.bounds(for: d.pdf.displayBox)
    v.x = min(bounds.maxX, max(bounds.minX, v.x))
    v.y = min(bounds.maxY, max(bounds.minY, v.y))
    let tool = d.penTools.selectedSegment
    let pressure: CGFloat =
      d.usePressure.state == .on
      ? (e.subtype == .tabletPoint ? CGFloat(e.pressure) : force ?? 0.5) : 0.5
    let rawWidth = d.inkWidth * (tool == 0 ? 0.24 + 1.52 * pressure : 1)
    let width = max(
      0.5, (((points.last?.width ?? rawWidth) * 0.25 + 0.75 * rawWidth) * 2).rounded() / 2)
    if let first = points.first, (1...3).contains(tool) {
      let dx = v.x - first.p.x
      let dy = v.y - first.p.y
      if tool == 2 || (tool == 3 && e.modifierFlags.contains(.shift)) {
        let side = min(
          max(abs(dx), abs(dy)), dx < 0 ? first.p.x - bounds.minX : bounds.maxX - first.p.x,
          dy < 0 ? first.p.y - bounds.minY : bounds.maxY - first.p.y)
        v = NSPoint(x: first.p.x + (dx < 0 ? -side : side), y: first.p.y + (dy < 0 ? -side : side))
      } else if tool == 1 && e.modifierFlags.contains(.shift) {
        if abs(dx) > abs(dy) { v.y = first.p.y } else { v.x = first.p.x }
      }
      points = [first, InkPoint(p: v, width: width)]
    } else {
      if let prev = points.last, hypot(prev.p.x - v.x, prev.p.y - v.y) < 0.25 { return }
      points.append(InkPoint(p: v, width: width))
    }
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let d = desk, let page = page, !points.isEmpty else { return }
    let tool = d.penTools.selectedSegment
    if tool == 4 {
      NSColor.systemRed.setStroke()
      let v = convert(d.pdf.convert(points.last!.p, from: page), from: d.pdf)
      NSBezierPath(ovalIn: NSRect(x: v.x - 6, y: v.y - 6, width: 12, height: 12)).stroke()
      return
    }
    let samples = Desk.inkVertices(points, tool)
    d.inkWell.color.setStroke()
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.setShouldAntialias(true)
    ctx.concatenate(pageTransform(page, d.pdf, self))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    var width: CGFloat = 0
    for i in 1..<samples.count {
      let v = samples[i]
      if v.width != width {
        if width > 0 { ctx.strokePath() }
        ctx.setLineWidth(v.width)
        width = v.width
        ctx.move(to: samples[i - 1].p)
      }
      ctx.addLine(to: v.p)
    }
    ctx.strokePath()
  }
}

class Reader: PDFView {
  var onEscape: (() -> Bool)?
  var onLink: (() -> Void)?
  var place: ((PDFPage, NSPoint) -> Void)?
  var edit: ((PDFPage, PDFAnnotation) -> Void)?
  var finish: (() -> Bool)?
  var report: ((String) -> Void)?
  var precise = true
  weak var source: PDFPage?
  var anchor = 0, edge = 0
  var trackingText = false
  func select(_ page: PDFPage, _ start: Int, _ end: Int) {
    source = page
    anchor = start
    edge = end
    let range = NSRange(location: min(start, end), length: abs(end - start))
    guard range.length > 0, let selection = page.selection(for: range) else {
      clearSelection()
      report?("")
      return
    }
    setCurrentSelection(selection, animate: false)
    report?(selection.string ?? "")
  }
  // PDFKit glyph indices can diverge from selection offsets in structured tables.
  weak var indexedPage: PDFPage?
  var hits = [(Int, NSRect)]()
  func hit(_ pg: PDFPage, _ pt: NSPoint) -> (Int, NSRect)? {
    if indexedPage !== pg {
      indexedPage = pg
      hits.removeAll(keepingCapacity: true)
      let n = (pg.string as NSString?)?.length ?? 0
      if n < 16000 {
        for i in 0..<n {
          if let b = pg.selection(for: NSRange(location: i, length: 1))?.bounds(for: pg),
            b.width > 0, b.height > 0
          {
            hits.append((i, b))
          }
        }
      }
    }
    if hits.isEmpty {
      let i = pg.characterIndex(at: pt)
      guard i >= 0, i < pg.numberOfCharacters else { return nil }
      return (i, pg.characterBounds(at: i))
    }
    var best: (Int, NSRect)?
    var distance: CGFloat = 5
    for (i, b) in hits where pt.y >= b.minY - 1 && pt.y <= b.maxY + 1 {
      let d = max(0, abs(pt.x - b.midX) - b.width / 2) + abs(pt.y - b.midY) * 0.12
      if d < distance {
        best = (i, b)
        distance = d
      }
    }
    return best
  }
  override func mouseDown(with e: NSEvent) {
    trackingText = false
    guard finish?() != false else { return }
    let p = convert(e.locationInWindow, from: nil)
    guard let pg = page(for: p, nearest: false) else {
      super.mouseDown(with: e)
      return
    }
    let pt = convert(p, to: pg)
    if let f = place {
      f(pg, pt)
      return
    }
    if let a = pg.annotations.last(where: { $0.type == "FreeText" && $0.bounds.contains(pt) })
      ?? pg.annotation(at: pt)
    {
      if a.type == "FreeText" {
        edit?(pg, a)
        return
      }
      if a.type == "Link" || a.type == "Widget" {
        if a.type == "Link" { onLink?() }
        super.mouseDown(with: e)
        return
      }
    }
    if precise, !e.modifierFlags.contains(.option), let (pos, b) = hit(pg, pt),
      let str = pg.string as NSString?, pos < str.length
    {
      let i = pos + (pt.x > b.midX ? 1 : 0)
      window?.makeFirstResponder(self)
      if e.clickCount >= 2 {

        let range =
          e.clickCount == 2
          ? NSAttributedString(string: str as String).doubleClick(at: pos)
          : str.lineRange(for: NSRange(location: pos, length: 0))
        select(pg, range.location, NSMaxRange(range))
      } else {
        select(pg, e.modifierFlags.contains(.shift) && source === pg ? anchor : i, i)
      }
      trackingText = true
      return
    }
    source = nil
    super.mouseDown(with: e)
  }
  override func mouseDragged(with e: NSEvent) {
    guard trackingText, let pg = source else {
      super.mouseDragged(with: e)
      return
    }
    let pt = convert(convert(e.locationInWindow, from: nil), to: pg)
    if let (pos, b) = hit(pg, pt) { select(pg, anchor, pos + (pt.x > b.midX ? 1 : 0)) }
  }
  override func mouseUp(with e: NSEvent) {
    if trackingText {
      trackingText = false
      return
    }
    super.mouseUp(with: e)
  }
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 53 {
      if onEscape?() == true { return }
      place = nil
      source = nil
      clearSelection()
      report?("")
      return
    }
    if let pg = source, pg === currentPage, pg.document === document,
      let str = pg.string as NSString?, [123, 124].contains(e.keyCode),
      !e.modifierFlags.contains(.command)
    {
      let right = e.keyCode == 124
      var i = edge
      if e.modifierFlags.contains(.option) {
        i = NSAttributedString(string: str as String).nextWord(from: i, forward: right)
      } else if right && i < str.length {
        i = NSMaxRange(str.rangeOfComposedCharacterSequence(at: i))
      } else if !right && i > 0 {
        i = str.rangeOfComposedCharacterSequence(at: i - 1).location
      }
      select(pg, e.modifierFlags.contains(.shift) ? anchor : i, i)
      return
    }
    super.keyDown(with: e)
  }
}
class Draft: NSTextView {
  var note: PDFAnnotation?
  var passive = false
  var dragBox: ((NSEvent) -> Void)?
  override func resetCursorRects() {
    if passive {
      super.resetCursorRects()
      return
    }
    if note != nil {
      addCursorRect(bounds, cursor: .openHand)
    } else {
      super.resetCursorRects()
      addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: 5), cursor: .openHand)
    }
  }
  override func mouseDown(with event: NSEvent) {
    if passive {
      super.mouseDown(with: event)
      return
    }
    let p = convert(event.locationInWindow, from: nil)
    if note != nil || event.modifierFlags.contains(.option) || p.y < 5 || p.x < 3
      || p.x > bounds.width - 5 || p.y > bounds.height - 5
    {
      dragBox?(event)
      return
    }
    super.mouseDown(with: event)
  }

  var done: (() -> Void)?
  var cancel: (() -> Void)?
  let history = UndoManager()
  override var undoManager: UndoManager? { history }
  override func keyDown(with e: NSEvent) {
    if e.keyCode == 53 {
      cancel?()
      return
    }
    if e.keyCode == 36 && e.modifierFlags.contains(.command) {
      done?()
      return
    }
    super.keyDown(with: e)
  }
}
func loadPDF(_ u: URL) -> PDFDocument? {
  if u.pathExtension.lowercased() == "pdf" { return PDFDocument(url: u) }
  guard let image = NSImage(contentsOf: u), let page = PDFPage(image: image) else { return nil }
  let d = PDFDocument()
  d.insert(page, at: 0)
  return d
}
// Some PDFKit versions emit a TrueType font stream with only /Length1 after a
// FreeText edit. Keep the font bytes unchanged and add the missing /Length.
// Handle only the exact single-table layout produced by PDFKit. An unfamiliar
// layout, existing length, or a mismatched stream boundary leaves the data alone.
func completeFontLengths(_ bytes: Data) -> Data {
  let marker = Data("<< /Length1 ".utf8)
  guard bytes.startIndex == 0, bytes.range(of: marker) != nil,
    let start = bytes.range(of: Data("\nstartxref\n".utf8), options: .backwards),
    let xref = Int(
      String(decoding: bytes[start.upperBound...].prefix(while: { $0 != 10 }), as: UTF8.self)),
    xref > 0, xref < start.lowerBound, bytes[xref...].starts(with: "xref\n0 ".utf8),
    let headerEnd = bytes[(xref + 7)...].firstIndex(of: 10),
    let count = Int(String(decoding: bytes[(xref + 7)..<headerEnd], as: UTF8.self)),
    count > 1, count <= min(1_000_000, (start.lowerBound - headerEnd - 1) / 20)
  else { return bytes }
  let base = headerEnd + 1
  let tableEnd = base + count * 20
  let trailer = bytes[tableEnd..<start.lowerBound]
  guard trailer.starts(with: "\ntrailer\n".utf8), trailer.range(of: Data("/Prev".utf8)) == nil,
    trailer.range(of: Data("/Encrypt".utf8)) == nil, trailer.range(of: Data("/XRefStm".utf8)) == nil
  else { return bytes }
  var offsets = [(offset: Int, id: Int)]()
  for id in 1..<count {
    let line = base + id * 20
    guard bytes[(line + 10)..<(line + 20)].elementsEqual(" 00000 n \n".utf8),
      let offset = Int(String(decoding: bytes[line..<(line + 10)], as: UTF8.self)),
      offset > 0, offset < xref
    else { return bytes }
    offsets.append((offset, id))
  }
  offsets.sort { $0.offset < $1.offset }
  var table = bytes[base..<tableEnd]
  var result = Data()
  var cursor = 0
  for (index, item) in offsets.enumerated() {
    let end = index + 1 < offsets.count ? offsets[index + 1].offset : xref
    let header = "\(item.id) 0 obj\n".utf8
    guard item.offset < end, bytes[item.offset..<end].starts(with: header) else { return bytes }
    let shift = result.count - cursor
    if shift > 0 {
      let line = base + item.id * 20
      let digits = String(format: "%010lld", Int64(item.offset + shift))
      guard digits.utf8.count == 10 else { return bytes }
      table.replaceSubrange(line..<(line + 10), with: digits.utf8)
    }
    let dict = item.offset + header.count
    guard bytes[dict..<end].starts(with: marker) else { continue }
    let value = dict + marker.count
    let digits = bytes[value..<end].prefix(10).prefix(while: { $0 >= 48 && $0 <= 57 })
    guard let length = Int(String(decoding: digits, as: UTF8.self)), length > 0 else {
      return bytes
    }
    let stream = " >> \nstream\n".utf8
    let after = value + digits.count
    let tail = after + stream.count + length
    guard bytes[after..<end].starts(with: stream) else { continue }
    guard tail < end, bytes[tail..<end].starts(with: "\nendstream\nendobj\n".utf8)
    else { return bytes }
    result.append(bytes[cursor..<after])
    result.append(contentsOf: " /Length \(length)".utf8)
    cursor = after
  }
  guard cursor > 0 else { return bytes }
  result.append(bytes[cursor..<xref])
  let updated = result.count
  result.append(bytes[xref..<base])
  result.append(table)
  result.append(trailer)
  result.append(contentsOf: "\nstartxref\n\(updated)\n%%EOF\n".utf8)
  return result
}

class Desk: NSObject, AVSpeechSynthesizerDelegate, NSApplicationDelegate, NSWindowDelegate,
  NSTextViewDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate
{
  let sidebar = NSView(), sideBody = NSView(), sideTitle = label("", 11, true),
    sideEmpty = NSTextField(wrappingLabelWithString: "")
  let sections = NSSegmentedControl(
    labels: ["Pages", "Outline", "Notes", "Find"], trackingMode: .selectOne, target: nil,
    action: nil)
  let rows = NSTableView(), results = NSScrollView()
  let pageField = NSTextField(), stats = label("", 12), readingProgress = NSProgressIndicator()
  var footer = NSStackView(), sideActions = NSStackView(), normalTop = NSView()
  var pin = NSButton(), exitFocus = NSButton(), backJump = NSButton(), nextJump = NSButton(),
    erase = NSButton(), saveButton = NSButton()
  var panelMode = 0, focusMode = false, preFocusSidebar = true, transition = false
  var pins = Set<Int>(), entries = [Entry](), matches = [Entry](), selectedMatch = -1,
    activeQuery = ""
  var history = [Place](), future = [Place]()
  var searchGeneration = 0, searchRunning = false, scanGeneration = 0
  var revision = 0, nextRevision = 0, savedRevision = 0, structure = 0, savedStructure = 0
  var searchJob: DispatchWorkItem?, rememberJob: DispatchWorkItem?
  var highlightColor = NSColor.systemYellow, highlightKind = PDFAnnotationSubtype.highlight
  var highlightButton = NSButton()
  var recentFiles = [URL]()
  var statsJob: DispatchWorkItem?
  let speech = AVSpeechSynthesizer()
  var fileDate: Date?
  var importedName: String?
  var documentName: String {
    file?.deletingPathExtension().lastPathComponent ?? importedName ?? "Untitled"
  }
  var sideListWidth: NSLayoutConstraint!
  var zoomPopup = NSPopUpButton()
  var prevFind = NSButton(), nextFind = NSButton()
  let findCount = label("", 11, true)
  var findStrip = NSStackView()

  let w = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
    styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
  let pdf = Reader(), thumbs = PDFThumbnailView(), editor = NSTextView(), scroll = NSScrollView()
  let area = DropZone(), hint = label(""), count = label("", 13, true), search = NSSearchField()
  var pdfbar = NSStackView(), textbar = NSStackView(), bar = NSStackView()
  var file: URL?, format = "pdf"
  // MARK: - Drawing and autosave
  var inkViews = [ObjectIdentifier: VectorInkView]()
  var visibleInk: [PDFAnnotation] { inkViews.values.flatMap { $0.annotations } }
  var historyDirectory = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
      "Paperdesk/Edit History", isDirectory: true)
  let historyWriter = DispatchQueue(label: "Paperdesk.History", qos: .utility)
  func historyPath(_ file: URL) -> URL {
    historyDirectory.appendingPathComponent(keyFor(file)).appendingPathExtension("edits")
  }
  var currentDigest: Data?
  func storeHistory(_ data: Data? = nil) {
    guard let file = file, let d = doc, !d.isEncrypted, !dirty else { return }
    if let data = data { currentDigest = Data(SHA256.hash(data: data)) }
    guard let digest = currentDigest else { return }
    let archive = SavedEdits(
      digest: digest, revision: revision, structure: structure, undo: undoList, redo: redoList)
    let dest = historyPath(file)
    let dir = historyDirectory
    historyWriter.async { [weak self] in
      let fm = FileManager.default
      do {
        if archive.undo.isEmpty && archive.redo.isEmpty {
          if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
          return
        }
        try fm.createDirectory(
          at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(archive)
        try data.write(to: dest, options: .atomic)
        let list = try fm.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        var total = data.count
        let older = list.filter { $0 != dest && $0.pathExtension == "edits" }.compactMap {
          u -> (URL, Date, Int)? in
          guard
            let info = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
          else { return nil }
          return (u, info.contentModificationDate ?? .distantPast, info.fileSize ?? 0)
        }.sorted { $0.1 > $1.1 }
        for (index, item) in older.enumerated() {
          total += item.2
          if total > 256 * 1024 * 1024 || index >= 19 { try? fm.removeItem(at: item.0) }
        }
      } catch {
        DispatchQueue.main.async {
          if self?.file == file {
            self?.hint.stringValue = "Saved PDF • Could not keep edit history"
          }
        }
      }
    }
  }
  func resumeEdits() {
    currentDigest = nil
    guard let file = file, let d = doc, !d.isEncrypted else { return }
    historyWriter.sync {}
    let path = historyPath(file)
    guard FileManager.default.fileExists(atPath: path.path),
      let data = try? Data(contentsOf: file, options: .mappedIfSafe)
    else { return }
    let digest = Data(SHA256.hash(data: data))
    guard let raw = try? Data(contentsOf: path, options: .mappedIfSafe),
      let record = try? PropertyListDecoder().decode(SavedEdits.self, from: raw),
      record.digest == digest
    else { return }
    currentDigest = digest
    undoList = record.undo
    redoList = record.redo
    savedRevision = record.revision
    revision = record.revision
    savedStructure = record.structure
    structure = record.structure
    nextRevision = max(nextRevision, revision, (undoList + redoList).map { $0.revision }.max() ?? 0)
    hint.stringValue = "History restored • ⌘Z undo • ⇧⌘Z redo"
  }
  @objc func forgetEdits() {
    guard let file = file, doc != nil,
      alert(
        "Clear edit history for this PDF?",
        "This removes undo and redo steps from this Mac. The PDF stays unchanged.",
        ["Clear History", "Cancel"]) == 0
    else { return }
    historyWriter.sync {}
    let path = historyPath(file)
    if FileManager.default.fileExists(atPath: path.path) {
      do { try FileManager.default.removeItem(at: path) } catch {
        _ = alert("Couldn’t clear history", error.localizedDescription)
        return
      }
    }
    undoList = []
    redoList = []
    hint.stringValue = "Undo and redo history cleared"
  }
  let surface = DrawingSurface()
  let inkWell = NSColorWell()
  let penTools = NSSegmentedControl(
    labels: ["Pen", "Line", "Circle", "Rectangle", "Eraser", "Hand"], trackingMode: .selectOne,
    target: nil,
    action: nil)
  let nib = NSPopUpButton()
  let usePressure = NSButton(checkboxWithTitle: "Pressure", target: nil, action: nil)
  var drawingRow = NSView(), drawButton = NSButton(), autosaveButton = NSButton()
  var inkWidth: CGFloat { CGFloat(Double(nib.titleOfSelectedItem ?? "") ?? 3) }
  var drawing: Bool { surface.superview != nil }
  func makeDrawingRow() -> NSView {
    surface.desk = self
    surface.pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryGeneric)
    penTools.segmentStyle = .rounded
    penTools.target = self
    penTools.action = #selector(changeTool)
    for (i, icon) in [
      "pencil.tip", "line.diagonal", "circle", "rectangle", "eraser", "hand.raised",
    ].enumerated() {
      let name = penTools.label(forSegment: i) ?? ""
      penTools.setImage(symbol(icon, 15), forSegment: i)
      penTools.setToolTip(i == 5 ? "Pan • Space and drag" : name, forSegment: i)
    }
    penTools.selectedSegment = 0
    inkWell.color = NSColor(srgbRed: 0.085, green: 0.26, blue: 0.67, alpha: 1)
    inkWell.widthAnchor.constraint(equalToConstant: 48).isActive = true
    inkWell.toolTip = "Ink color"
    usePressure.state = .on
    usePressure.toolTip = "Use pressure from a Force Touch trackpad or a drawing tablet"
    nib.addItems(withTitles: ["0.5", "1", "2", "3", "4", "6", "8", "10", "14"])
    nib.selectItem(withTitle: "3")
    let row = stack([
      penTools, hairline(true), inkWell, nib, label("pt", 12), usePressure, NSView(),
      pill("Done", "checkmark") { self.setDrawing(false) },
    ])
    let result = glass(row, 42)
    result.isHidden = true
    return result
  }
  @objc func changeTool() {
    w.makeFirstResponder(surface)
    w.invalidateCursorRects(for: surface)
    hint.stringValue =
      surface.isHand ? "Drag to move the page" : "Space + drag to pan • Esc to finish"
  }
  func setDrawing(_ enable: Bool) {
    if enable {
      if penTools.selectedSegment >= 4 { penTools.selectedSegment = 0 }
      guard let d = doc, !d.isEncrypted, d.allowsCommenting, commit() else {
        hint.stringValue = "Drawing requires an editable PDF."
        return
      }
      if focusMode { toggleFocus() }
      pdf.place = nil
      pdf.source = nil
      pdf.clearSelection()
      surface.frame = pdf.bounds
      surface.autoresizingMask = [.width, .height]
      pdf.addSubview(surface, positioned: .above, relativeTo: nil)
      w.makeFirstResponder(surface)
      hint.stringValue = "Drag to draw • Space + drag to pan • Shift constrains shapes"
    } else {
      surface.resetInput()
      surface.removeFromSuperview()
      if doc != nil { w.makeFirstResponder(pdf) }
      hint.stringValue = ""
    }
    drawButton.contentTintColor = enable ? accent : nil
    drawingRow.isHidden = !enable
    w.contentView?.layoutSubtreeIfNeeded()
  }
  static func inkVertices(_ input: [InkPoint], _ tool: Int) -> [InkPoint] {
    guard let a = input.first, let b = input.last else { return [] }
    func pt(_ x: CGFloat, _ y: CGFloat) -> InkPoint {
      InkPoint(p: NSPoint(x: x, y: y), width: a.width)
    }
    if tool == 2 {
      let x = (a.p.x + b.p.x) / 2
      let y = (a.p.y + b.p.y) / 2
      let r = abs(b.p.x - a.p.x) / 2
      let segments = max(96, Int(ceil(sqrt(r) * 16)))
      return (0...segments).map { i in
        let angle = CGFloat(i) * CGFloat.pi * 2 / CGFloat(segments)
        return pt(x + cos(angle) * r, y + sin(angle) * r)
      }
    }
    if tool == 3 { return [a, pt(b.p.x, a.p.y), b, pt(a.p.x, b.p.y), a] }
    if input.count == 1 { return [a, pt(a.p.x + 0.05, a.p.y + 0.05)] }
    return input
  }
  static let inkGroup = PDFAnnotationKey(rawValue: "/PaperdeskInk")
  func finishInk(_ p: PDFPage, _ samples: [InkPoint]) {
    guard let start = samples.first, let last = samples.last else { return }
    let tool = penTools.selectedSegment
    if tool == 4 {
      let hits = p.annotations.filter { a in
        guard a.type == "Ink", a.value(forAnnotationKey: Self.inkGroup) is String else {
          return false
        }
        let r = 6 / max(0.01, pdf.scaleFactor) + (a.border?.lineWidth ?? 1) / 2
        let near = samples.filter { a.bounds.insetBy(dx: -r, dy: -r).contains($0.p) }
        if near.isEmpty { return false }
        for path in a.paths ?? [] {
          var prev = NSPoint.zero
          for i in 0..<path.elementCount {
            var pts = [NSPoint](repeating: .zero, count: 3)
            let kind = path.element(at: i, associatedPoints: &pts)
            let v = pts[0]
            if kind == .lineTo {
              let dx = v.x - prev.x
              let dy = v.y - prev.y
              for sample in near {
                let x = sample.p.x - a.bounds.minX - prev.x
                let y = sample.p.y - a.bounds.minY - prev.y
                let t = min(1, max(0, (x * dx + y * dy) / max(0.00001, dx * dx + dy * dy)))
                if hypot(x - t * dx, y - t * dy) <= r { return true }
              }
            }
            prev = v
          }
        }
        return false
      }
      let ids = Set(hits.compactMap { $0.value(forAnnotationKey: Self.inkGroup) as? String })
      guard !ids.isEmpty, checkpoint(comment: true) else { return }
      for a in p.annotations {
        if let id = a.value(forAnnotationKey: Self.inkGroup) as? String, ids.contains(id) {
          a.shouldDisplay = true
          p.removeAnnotation(a)
        }
      }
      refresh()
      hint.stringValue = "Drawing erased • ⌘Z to undo"
      return
    }
    if tool != 0 && hypot(start.p.x - last.p.x, start.p.y - last.p.y) < 0.5 { return }
    let vertices = Self.inkVertices(samples, tool)
    guard checkpoint(comment: true) else { return }
    let id = UUID().uuidString
    // Group adjacent segments by pressure so one action remains a single undo step.
    let pad = (vertices.map { $0.width }.max() ?? 1) + 1
    var box = NSRect(origin: start.p, size: NSSize(width: 0.01, height: 0.01))
    for point in vertices {
      box = box.union(NSRect(origin: point.p, size: NSSize(width: 0.01, height: 0.01)))
    }
    box = box.insetBy(dx: -pad, dy: -pad)
    var groups = [Int: PDFAnnotation]()
    func local(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x - box.minX, y: p.y - box.minY) }
    var previousKey = -1
    var path = NSBezierPath()
    for i in 1..<vertices.count {
      let key = max(1, Int((vertices[i].width * 2).rounded()))
      if key != previousKey {
        if let old = groups[previousKey] { old.add(path) }
        path = NSBezierPath()
        path.move(to: local(vertices[i - 1].p))
        previousKey = key
        if groups[key] == nil {
          let a = PDFAnnotation(bounds: box, forType: .ink, withProperties: nil)
          let border = PDFBorder()
          border.lineWidth = CGFloat(key) / 2
          a.border = border
          a.color = inkWell.color.usingColorSpace(.sRGB) ?? inkWell.color
          a.userName = "Paperdesk"
          a.shouldPrint = true
          a.setValue(id, forAnnotationKey: Self.inkGroup)
          groups[key] = a
        }
      }
      path.line(to: local(vertices[i].p))
    }
    groups[previousKey]?.add(path)
    for annotation in groups.values { p.addAnnotation(annotation) }
    refresh()
    hint.stringValue = "Drawing added • ⌘Z to undo"
  }
  var autosaveJob: DispatchWorkItem?
  var automatic = !UserDefaults.standard.bool(forKey: "disableAutomaticSave")
  var autoPaused = false
  func modified(_ url: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
  }
  func displaySaveState() {
    let state =
      !automatic
      ? "Autosave off"
      : autoPaused ? "Save paused" : file == nil ? "Save first" : dirty ? "Pending" : "Autosave on"
    autosaveButton.title = state
    autosaveButton.toolTip =
      file == nil ? "Save once to start autosaving" : "Toggle autosave for this Mac"
    autosaveButton.contentTintColor = autoPaused ? .systemOrange : automatic ? accent : nil
  }
  @objc func toggleAutomatic() {
    if footer.isHidden { return }
    automatic.toggle()
    UserDefaults.standard.set(!automatic, forKey: "disableAutomaticSave")
    autoPaused = false
    scheduleSave()
  }
  func scheduleSave() {
    autosaveJob?.cancel()
    autosaveJob = nil
    displaySaveState()
    guard automatic, dirty, !transition, !autoPaused, let u = file, doc?.isEncrypted != true else {
      return
    }
    let job = DispatchWorkItem { [weak self] in
      guard let self = self, self.file == u, self.dirty, self.automatic, !self.autoPaused,
        !self.transition
      else { return }
      if self.draft != nil || self.surface.page != nil || NSApp.modalWindow != nil {
        self.scheduleSave()
        return
      }
      _ = self.save(false, automaticWrite: true)
    }
    autosaveJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: job)
  }

  var dirty = false {
    didSet {
      w.isDocumentEdited = dirty
      scheduleSave()
    }
  }
  var undoList = [Snapshot](), redoList = [Snapshot]()
  var actions = [() -> Void]()
  var doc: PDFDocument? { pdf.document }
  var activePage: PDFPage? {
    guard let d = doc, d.pageCount > 0 else { return nil }
    if let p = pdf.currentPage, p.document === d { return p }
    return pdf.visiblePages.first(where: { $0.document === d }) ?? d.page(at: 0)
  }
  var index: Int {
    guard let p = activePage, let d = doc else { return 0 }
    return min(d.index(for: p), max(0, d.pageCount - 1))
  }
  func button(_ name: String, _ icon: String = "", _ f: @escaping () -> Void) -> NSButton {
    let b = NSButton(title: name, target: self, action: #selector(runButton))
    b.tag = actions.count
    actions.append(f)
    b.bezelStyle = .rounded
    if !icon.isEmpty {
      b.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
      b.imagePosition = .imageLeading
    }
    return b
  }
  @objc func runButton(_ b: NSButton) {
    if draft != nil && !["Undo", "Redo", "Done", "Cancel", "Delete", "Duplicate"].contains(b.title)
      && !commit()
    {
      return
    }
    actions[b.tag]()
  }
  // MARK: - App lifecycle and file handling
  func menus() {
    let m = NSMenu()
    for (name, items) in [
      ("Paperdesk", [("Quit Paperdesk", "q", "terminate:")]),
      (
        "File",
        [
          ("New Note", "n", "newNote"), ("Open…", "o", "choose"), ("Save", "s", "saveFile"),
          ("Save Copy…", "S", "copyFile"), ("Print…", "p", "printDoc"),
          ("Extract Pages…", "E", "extract"), ("Close", "w", "performClose:"),
        ]
      ),
      (
        "Edit",
        [
          ("Undo", "z", "back"), ("Redo", "Z", "forwardEdit"), ("Cut", "x", "cut:"),
          ("Copy", "c", "copy:"), ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
          ("Find", "f", "focusFind"), ("Find Next", "g", "findNext"),
          ("Find Previous", "G", "findPrevious"),
        ]
      ),
      (
        "View",
        [
          ("Go to Page…", "l", "focusPage"), ("Back", "[", "travelBack"),
          ("Forward", "]", "travelForward"), ("Bookmark Page", "d", "togglePin"),
          ("Show or Hide Sidebar", "L", "toggleSidebar"), ("Focus Mode", "F", "toggleFocus"),
          ("Toggle Reference Page", "P", "referenceShortcut"), ("Fit Page", "0", "fitCurrent"),
          ("Fit Width", "1", "fitWidth"), ("Zoom In", "=", "zoomIn"), ("Zoom Out", "-", "zoomOut"),
          ("Read Aloud or Stop", "R", "speak"),
        ]
      ),
    ] {
      let sub = NSMenu(title: name)
      m.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      for (title, key, sel) in items {
        let item = sub.addItem(
          withTitle: title, action: NSSelectorFromString(sel), keyEquivalent: key.lowercased())
        item.keyEquivalentModifierMask = key != key.lowercased() ? [.command, .shift] : [.command]
        if !sel.contains(":") { item.target = self }
      }
    }
    if let fileMenu = m.items.first(where: { $0.title == "File" })?.submenu {
      fileMenu.addItem(
        withTitle: "Toggle Autosave", action: #selector(toggleAutomatic), keyEquivalent: ""
      ).target = self
      fileMenu.addItem(
        withTitle: "Clear PDF Edit History…", action: #selector(forgetEdits), keyEquivalent: ""
      ).target = self
      fileMenu.addItem(.separator())
      fileMenu.addItem(
        withTitle: "Clear Recent Documents", action: #selector(clearHistory), keyEquivalent: ""
      ).target = self
    }
    NSApp.mainMenu = m
  }
  func applicationWillFinishLaunching(_ n: Notification) {
    menus()
    speech.delegate = self
    w.delegate = self
    w.isReleasedWhenClosed = false
    w.minSize = NSSize(width: 890, height: 510)
    if let screen = NSScreen.main?.visibleFrame {
      w.setFrame(
        NSRect(
          x: 0, y: 0, width: min(screen.width - 20, 1120), height: min(screen.height - 20, 812)),
        display: false)
    }
    w.center()
    setupUI()
    pdf.onEscape = { [weak self] in
      guard let self = self, self.focusMode, self.pdf.place == nil else { return false }
      self.toggleFocus()
      return true
    }
    pdf.onLink = { [weak self] in self?.record() }
    pdf.edit = { [weak self] p, a in self?.begin(p, .zero, a) }
    pdf.finish = { [weak self] in self?.commit() ?? true }
    pdf.report = { [weak self] text in
      self?.hint.stringValue =
        text.isEmpty
        ? "Drag to select • Shift + arrows for letters • Option + Shift + arrows for words"
        : "\(text.count) \(text.count==1 ? "character":"characters")   •   "
          + text.replacingOccurrences(of: "\n", with: " ")
    }
    pdf.autoScales = true
    pdf.displayMode = .singlePageContinuous
    pdf.backgroundColor = .underPageBackgroundColor
    thumbs.pdfView = pdf
    thumbs.thumbnailSize = NSSize(width: 148, height: 181)
    NotificationCenter.default.addObserver(
      self, selector: #selector(updateCount), name: .PDFViewPageChanged, object: pdf)
    for name in [
      Notification.Name.PDFViewScaleChanged, .PDFViewVisiblePagesChanged, .PDFViewDocumentChanged,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(scheduleRefresh), name: name, object: pdf)
    }
    editor.isRichText = true
    editor.allowsUndo = true
    editor.textContainerInset = NSSize(width: 36, height: 28)
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.autoresizingMask = [.width]
    editor.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.widthTracksTextView = true
    editor.delegate = self
    scroll.hasVerticalScroller = true
    scroll.documentView = editor
    scroll.borderType = .bezelBorder
    home()
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    w.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func recent(_ url: URL) {
    NSDocumentController.shared.noteNewRecentDocumentURL(url)
    let paths = UserDefaults.standard.stringArray(forKey: "localRecentFiles") ?? []
    UserDefaults.standard.set(
      Array(([url.path] + paths.filter { $0 != url.path }).prefix(8)), forKey: "localRecentFiles")
  }
  @objc func clearHistory() {
    NSDocumentController.shared.clearRecentDocuments(nil)
    UserDefaults.standard.removeObject(forKey: "localRecentFiles")
    if footer.isHidden {
      area.subviews.forEach { $0.removeFromSuperview() }
      home()
    } else {
      hint.stringValue = "Recent documents cleared"
    }
  }
  func home() {
    tools.isHidden = true
    w.title = "Paperdesk"
    normalTop.isHidden = true
    footer.isHidden = true
    readingProgress.isHidden = true
    textbar.isHidden = true
    let logo = NSImageView(image: NSApp.applicationIconImage)
    logo.imageScaling = .scaleProportionallyUpOrDown
    logo.widthAnchor.constraint(equalToConstant: 104).isActive = true
    logo.heightAnchor.constraint(equalToConstant: 104).isActive = true
    let open = pill("Open Document", "folder") { self.choose() }
    open.controlSize = .large
    open.keyEquivalent = "\r"
    let note = pill("New Note", "square.and.pencil") { self.newNote() }
    note.controlSize = .large
    let subtitle = label("Drop a PDF, document or image here", 16)
    subtitle.textColor = .secondaryLabelColor
    let welcome = stack(
      [logo, label("Paperdesk", 36, true), subtitle, stack([open, note], false, 12)], true, 14)
    welcome.setCustomSpacing(25, after: subtitle)
    let local = (UserDefaults.standard.stringArray(forKey: "localRecentFiles") ?? []).map {
      URL(fileURLWithPath: $0)
    }
    recentFiles = Array(
      (local.isEmpty ? NSDocumentController.shared.recentDocumentURLs : local).filter {
        types.contains($0.pathExtension.lowercased())
          && FileManager.default.fileExists(atPath: $0.path)
      }.prefix(4))
    if !recentFiles.isEmpty {
      let title = label("RECENT DOCUMENTS", 11, true)
      title.textColor = .secondaryLabelColor
      let clear = NSButton(title: "Clear", target: self, action: #selector(clearHistory))
      clear.isBordered = false
      clear.contentTintColor = .secondaryLabelColor
      clear.font = .systemFont(ofSize: 11)
      let header = stack([title, NSView(), clear])
      header.widthAnchor.constraint(equalToConstant: 360).isActive = true
      let list = stack([header], true, 7)
      list.alignment = .leading
      for u in recentFiles {
        let row = button(u.lastPathComponent, "doc.text") { [weak self] in _ = self?.open(u) }
        row.isBordered = false
        row.alignment = .left
        row.toolTip = u.path
        row.lineBreakMode = .byTruncatingMiddle
        row.widthAnchor.constraint(equalToConstant: 360).isActive = true
        list.addArrangedSubview(row)
      }
      welcome.setCustomSpacing(28, after: welcome.views.last!)
      welcome.addArrangedSubview(list)
    }
    area.addSubview(welcome)
    welcome.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      welcome.centerXAnchor.constraint(equalTo: area.centerXAnchor),
      welcome.centerYAnchor.constraint(equalTo: area.centerYAnchor),
    ])
  }
  func alert(
    _ title: String, _ info: String = "", _ buttons: [String] = ["OK"], _ view: NSView? = nil
  ) -> Int {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = info
    a.accessoryView = view
    for b in buttons { a.addButton(withTitle: b) }
    if let v = view { a.window.initialFirstResponder = v }
    return a.runModal().rawValue - 1000
  }
  func confirm() -> Bool {
    guard commit() else { return false }
    if !dirty { return true }
    if automatic && !autoPaused && file != nil && save(false, automaticWrite: true) { return true }
    switch alert("Save your changes?", w.title, ["Save", "Cancel", "Discard Changes"]) {
    case 0: return save(false)
    case 2: return true
    default: return false
    }
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    remember()
    return confirm()
  }
  func applicationWillTerminate(_ notification: Notification) { historyWriter.sync {} }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    remember()
    return !w.isVisible || confirm() ? .terminateNow : .terminateCancel
  }
  func application(_ sender: NSApplication, openFile filename: String) -> Bool {
    open(URL(fileURLWithPath: filename))
  }
  func pick(_ exts: [String]) -> URL? {
    let p = NSOpenPanel()
    p.allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
    return p.runModal() == .OK ? p.url : nil
  }
  @objc func choose() { if let u = pick(types) { _ = open(u) } }
  @objc func newNote() { if confirm() { show(nil, nil, "rtf", NSAttributedString(string: "")) } }
  func open(_ u: URL) -> Bool {
    guard confirm() else { return false }
    let ext = u.pathExtension.lowercased()
    do {
      if ["txt", "md", "rtf", "docx"].contains(ext) {
        let t: NSAttributedString
        if ["txt", "md"].contains(ext) {
          t = NSAttributedString(
            string: try String(contentsOf: u, encoding: .utf8),
            attributes: [.font: NSFont.systemFont(ofSize: 16)])
        } else {
          t = try NSAttributedString(
            url: u,
            options: [
              .documentType: ext == "docx" ? NSAttributedString.DocumentType.officeOpenXML : .rtf
            ], documentAttributes: nil)
        }
        show(
          nil, ext == "docx" ? nil : u, ext == "docx" ? "rtf" : ext, t,
          imported: ext == "docx" ? u : nil)
        if ext == "docx" {
          hint.stringValue =
            "Word import • Check formatting before saving as RTF. Complex layouts and images may change."
        }
      } else {
        guard let d = loadPDF(u) else { throw CocoaError(.fileReadCorruptFile) }
        if d.isLocked {
          let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 26))
          while d.isLocked {
            guard alert("Unlock PDF", u.lastPathComponent, ["Open", "Cancel"], password) == 0 else {
              return false
            }
            if !d.unlock(withPassword: password.stringValue) {
              password.stringValue = ""
              _ = alert("Incorrect password")
            }
          }
        }
        guard d.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
        show(d, ext == "pdf" ? u : nil, "pdf", nil, imported: ext == "pdf" ? nil : u)
      }
      recent(u)
      return true
    } catch {
      _ = alert(
        "Couldn’t open this document",
        "Check the file format and whether the document is password protected.")
      return false
    }
  }
  func show(
    _ d: PDFDocument?, _ url: URL?, _ ext: String, _ t: NSAttributedString?, imported: URL? = nil
  ) {
    remember()
    transition = true
    autosaveJob?.cancel()
    autoPaused = false
    if drawing { setDrawing(false) }
    closeReference()
    scanGeneration += 1
    panelMode = 0
    resetFind()
    speech.stopSpeaking(at: .immediate)
    pins = []
    history = []
    future = []
    focusMode = false
    sidebar.isHidden = false
    footer.isHidden = false
    revision = 0
    savedRevision = 0
    structure = 0
    savedStructure = 0
    fileDate = url.flatMap(modified)
    clearOverlays()
    thumbs.pdfView = nil
    pdf.place = nil
    pdf.document = nil
    if let old = pdf.superview as? NSStackView {
      for child in [sidebar, pdf, referencePane] {
        old.removeArrangedSubview(child)
        child.removeFromSuperview()
      }
    }
    area.subviews.forEach { $0.removeFromSuperview() }
    undoList = []
    redoList = []
    file = url
    format = ext
    search.stringValue = ""
    lensWindow?.close()
    pdf.source = nil
    pdf.indexedPage = nil
    if d == nil {
      updateUI()
    } else {
      normalTop.isHidden = false
      textbar.isHidden = true
      tools.isHidden = true
      readingProgress.isHidden = false
    }
    importedName = imported?.deletingPathExtension().lastPathComponent
    w.title = url?.lastPathComponent ?? (documentName + "." + ext)
    if let t = t {
      fill(scroll, area)
      area.layoutSubtreeIfNeeded()
      editor.frame = NSRect(origin: .zero, size: scroll.contentSize)
      editor.isRichText = ext == "rtf"
      editor.textStorage?.setAttributedString(t)
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      if t.length == 0 { editor.font = .systemFont(ofSize: 16) }
      editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
      w.makeFirstResponder(editor)
      editor.undoManager?.removeAllActions()
      hint.stringValue =
        ext == "rtf" ? "Rich text • Select text to change its style." : "Plain text • UTF-8"
    } else {
      let split = stack([sidebar, pdf, referencePane], false, 8)
      fill(split, area)
      refConstraint = referencePane.widthAnchor.constraint(equalTo: pdf.widthAnchor)
      refConstraint?.priority = .defaultHigh
      for v in [sidebar, pdf, referencePane] {
        v.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true
      }
      w.contentView!.layoutSubtreeIfNeeded()
      pdf.autoScales = true
      pdf.document = d
      thumbs.pdfView = pdf
      showPanel(0)
      w.contentView!.layoutSubtreeIfNeeded()
      pdf.layoutDocumentView()
      pdf.autoScales = true
      if let first = d?.page(at: 0) { pdf.go(to: first) }
      if url == nil { fitPage() }
      updateCount()
      w.makeFirstResponder(pdf)
      hint.stringValue = "Drag to select letters • Double-click a word • Text Lens reads scans"
    }
    transition = false
    dirty = false
    resume()
    resumeEdits()
    updateUI()
    autosaveButton.isEnabled = doc?.isEncrypted != true
    if doc?.isEncrypted == true {
      autosaveButton.title = "Read only"
      hint.stringValue = "Protected PDF • Read-only"
    }
  }
  func textDidChange(_ notification: Notification) {
    if let t = notification.object as? Draft, t === draft {
      layoutDraft()
      return
    }
    dirty = true
    hint.stringValue = "Unsaved changes"
    statsJob?.cancel()
    let job = DispatchWorkItem { [weak self] in
      guard let self = self, self.doc == nil else { return }
      self.updateUI()
    }
    statsJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: job)
  }
  func style(_ mask: NSFontTraitMask) {
    w.makeFirstResponder(editor)
    let r = editor.selectedRange()
    let f =
      (r.length > 0
      ? editor.textStorage?.attribute(.font, at: r.location, effectiveRange: nil)
      : editor.typingAttributes[.font]) as? NSFont ?? .systemFont(ofSize: 16)
    let fm = NSFontManager.shared
    let remove = fm.traits(of: f).contains(mask)
    func change(_ font: NSFont) -> NSFont {
      remove ? fm.convert(font, toNotHaveTrait: mask) : fm.convert(font, toHaveTrait: mask)
    }
    if r.length == 0 {
      editor.typingAttributes[.font] = change(f)
      return
    }
    let value = NSMutableAttributedString(
      attributedString: editor.attributedString().attributedSubstring(from: r))
    value.enumerateAttribute(.font, in: NSRange(location: 0, length: value.length)) { v, range, _ in
      value.addAttribute(.font, value: change(v as? NSFont ?? f), range: range)
    }
    editor.insertText(value, replacementRange: r)
    editor.setSelectedRange(r)
    dirty = true
  }
  @objc func saveFile() { _ = save(false) }
  @objc func copyFile() { _ = save(true) }
  func save(_ copy: Bool, automaticWrite: Bool = false) -> Bool {
    if automaticWrite && (file == nil || doc?.isEncrypted == true || draft != nil) { return false }

    guard commit() else { return false }
    if footer.isHidden { return false }
    if doc?.isEncrypted == true {
      _ = alert(
        "Protected PDF",
        "Paperdesk opens encrypted PDFs for reading. Saving changes could remove password protection."
      )
      return false
    }
    var target = copy ? nil : file
    if target == nil {
      let p = NSSavePanel()
      p.allowedContentTypes = [UTType(filenameExtension: format)!]
      p.nameFieldStringValue = documentName + (copy ? " Copy" : "") + "." + format
      guard p.runModal() == .OK else { return false }
      target = p.url
    }
    guard let u = target else { return false }
    if copy, let original = file, u.standardizedFileURL == original.standardizedFileURL {
      _ = alert("Choose a different name for the copy")
      return false
    }
    if !copy, file == u, fileDate != modified(u) || (automaticWrite && fileDate == nil) {
      if automaticWrite {
        autoPaused = true
        displaySaveState()
        hint.stringValue = "File changed outside Paperdesk • Save a copy to keep your edits"
        return false
      }
      switch alert(
        "This file changed on disk", "Save a copy to keep both versions.",
        ["Save Copy", "Cancel", "Replace"])
      {
      case 0:
        _ = save(true)
        return false
      case 2: break
      default: return false
      }
    }
    do {
      let data: Data
      if let d = doc {
        guard let bytes = serialized(d) else { throw CocoaError(.fileWriteUnknown) }
        data = bytes
      } else if format == "rtf" {
        data = try editor.attributedString().data(
          from: NSRange(location: 0, length: editor.attributedString().length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
      } else {
        data = Data(editor.string.utf8)
      }
      try data.write(to: u, options: .atomic)
      if !copy {
        file = u
        autoPaused = false
        dirty = false
        w.title = u.lastPathComponent
        savedRevision = revision
        savedStructure = structure
        remember()
        fileDate = modified(u)
        storeHistory(data)
      }
      if !automaticWrite { recent(u) }
      hint.stringValue = (automaticWrite ? "Autosaved " : "Saved ") + u.lastPathComponent
      return true
    } catch {
      if automaticWrite {
        autoPaused = true
        displaySaveState()
        hint.stringValue = "Autosave paused • " + error.localizedDescription
        return false
      }
      _ = alert("Couldn’t save", error.localizedDescription)
      return false
    }
  }
  @objc func updateCount() {
    scheduleRefresh()
    guard !transition, doc != nil else { return }
    updateUI()
    rememberJob?.cancel()
    let job = DispatchWorkItem { [weak self] in self?.remember() }
    rememberJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: job)
  }
  @objc func fitCurrent() {
    if commit() {
      fitPage()
      updateUI()
    }
  }
  // MARK: - PDF editing and revision history
  func checkpoint(comment: Bool = false, keepSearch: Bool = false) -> Bool {
    guard let d = doc, !d.isEncrypted, comment ? d.allowsCommenting : d.allowsDocumentChanges,
      let data = serialized(d)
    else {
      _ = alert("Editing unavailable")
      return false
    }
    undoList.append(
      Snapshot(data: data, place: location(), pins: pins, revision: revision, structure: structure))
    nextRevision += 1
    revision = nextRevision
    if !comment {
      closeReference()
      history = []
      future = []
      structure = revision
    }
    invalidateLists(keepSearch: keepSearch)
    while undoList.count > 1
      && (undoList.count > 15 || undoList.reduce(0, { $0 + $1.data.count }) > 128 * 1024 * 1024)
    { undoList.removeFirst() }
    redoList = []
    dirty = true
    pdf.place = nil
    return true
  }
  func restore(_ redo: Bool) {
    if let t = draft {
      if redo { t.history.redo() } else { t.history.undo() }
      return
    }
    if let field = w.firstResponder as? NSTextView, field.isFieldEditor && !field.string.isEmpty {
      if redo { field.undoManager?.redo() } else { field.undoManager?.undo() }
      return
    }
    guard let d = doc else {
      if redo { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
      return
    }
    guard let item = redo ? redoList.last : undoList.last, let old = PDFDocument(data: item.data),
      let data = serialized(d)
    else { return }
    let now = Snapshot(
      data: data, place: location(), pins: pins, revision: revision, structure: structure)
    if redo {
      undoList.append(now)
      redoList.removeLast()
    } else {
      redoList.append(now)
      undoList.removeLast()
    }
    transition = true
    pdf.source = nil
    pdf.place = nil
    clearOverlays()
    thumbs.pdfView = nil
    pdf.document = old
    thumbs.pdfView = pdf
    // Markup edits leave independent reading bookmarks intact.
    if structure != item.structure { pins = item.pins }
    revision = item.revision
    structure = item.structure
    transition = false
    history = []
    future = []
    apply(item.place)
    dirty = revision != savedRevision
    if !dirty, let url = file, fileDate == modified(url) {
      if currentDigest == nil, let fileData = try? Data(contentsOf: url, options: .mappedIfSafe) {
        currentDigest = Data(SHA256.hash(data: fileData))
      }
      storeHistory()
    }
    hint.stringValue = redo ? "Edit restored" : "Edit undone"
    invalidateLists()
    refresh()
  }
  @objc func back() { restore(false) }
  @objc func forwardEdit() { restore(true) }
  func go(_ i: Int) {
    if let d = doc, i >= 0, i < d.pageCount, let p = d.page(at: i) { pdf.go(to: p) }
    updateCount()
  }
  func fitPage() {
    guard let p = activePage else { return }
    pdf.layoutSubtreeIfNeeded()
    let page = pdf.convert(p.bounds(for: pdf.displayBox), from: p)
    guard page.width > 0, page.height > 0 else { return }
    let factor =
      pdf.scaleFactor
      * min((pdf.bounds.width - 32) / page.width, (pdf.bounds.height - 32) / page.height)
    pdf.autoScales = false
    pdf.scaleFactor = factor
    pdf.go(to: p)
  }
  func rotate() {
    guard let p = activePage, checkpoint() else { return }
    let i = index
    p.rotation = (p.rotation + 90) % 360
    pdf.layoutDocumentView()
    go(i)
    fitPage()
    hint.stringValue = "Page rotated"
  }
  func movePage() {
    guard let d = doc, let p = activePage else { return }
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 150, height: 26))
    field.integerValue = index + 1
    guard
      alert(
        "Move page to position", "Enter a number from 1 to " + String(d.pageCount),
        ["Move", "Cancel"], field) == 0
    else { return }
    guard let dest = Int(field.stringValue), (1...d.pageCount).contains(dest) else {
      hint.stringValue = "Enter a valid page number."
      return
    }
    guard dest != index + 1, checkpoint() else { return }
    let from = index
    let to = dest - 1
    pins = Set(
      pins.map { n in
        if n == from { return to }
        if from < to && n > from && n <= to { return n - 1 }
        if from > to && n >= to && n < from { return n + 1 }
        return n
      })
    d.removePage(at: from)
    d.insert(p, at: to)
    pdf.layoutDocumentView()
    go(dest - 1)
    hint.stringValue = "Page moved"
  }
  func removePage() {
    guard let d = doc, d.pageCount > 1 else {
      _ = alert("Keep at least one page")
      return
    }
    let i = index
    guard alert("Delete page \(i+1)?", "You can undo this change.", ["Cancel", "Delete"]) == 1,
      checkpoint()
    else { return }
    pins = Set(pins.filter { $0 != i }.map { $0 > i ? $0 - 1 : $0 })
    d.removePage(at: i)
    pdf.layoutDocumentView()
    go(min(i, d.pageCount - 1))
    hint.stringValue = "Page deleted"
  }
  func insert() {
    guard let d = doc, let u = pick(["pdf", "png", "jpg", "jpeg", "heic", "tiff"]) else { return }
    guard let other = loadPDF(u), !other.isLocked, !other.isEncrypted, other.allowsCopying,
      other.pageCount > 0
    else {
      _ = alert("Couldn’t insert this file")
      return
    }
    guard checkpoint() else { return }
    let i = index + 1
    let before = d.pageCount
    for j in (0..<other.pageCount).reversed() {
      if let p = other.page(at: j)?.copy() as? PDFPage { d.insert(p, at: i) }
    }
    pins = Set(pins.map { $0 >= i ? $0 + d.pageCount - before : $0 })
    pdf.layoutDocumentView()
    go(i)
    hint.stringValue = "Inserted " + u.lastPathComponent
  }
  func highlight() {
    guard let s = pdf.currentSelection, !(s.string ?? "").isEmpty else {
      hint.stringValue = "Drag across PDF text first, then click Highlight."
      return
    }
    guard checkpoint(comment: true, keepSearch: true) else { return }
    for line in s.selectionsByLine() {
      for p in line.pages {
        let a = PDFAnnotation(
          bounds: line.bounds(for: p), forType: highlightKind, withProperties: nil)
        a.color = highlightColor
        a.userName = "Paperdesk"
        if doc?.allowsCopying == true { a.contents = line.string }
        p.addAnnotation(a)
      }
    }
    pdf.clearSelection()
    pdf.source = nil
    w.makeFirstResponder(pdf)
    hint.stringValue = "Markup added • Review in Notes"
  }
  // MARK: - Editable text annotations
  let swatch = NSColorWell()
  var live = [ObjectIdentifier: Draft]()
  var refreshPending = false
  var moving = false, modifiedBox = false
  var lastAdded: PDFAnnotation?
  func noteFont(_ a: PDFAnnotation) -> NSFont {
    if let settings = a.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/PaperdeskFont"))
      as? [NSNumber], settings.count == 2, (1...512).contains(settings[0].doubleValue),
      let f = NSFont(
        name: settings[1].boolValue ? "Helvetica-Bold" : "Helvetica", size: settings[0].doubleValue)
    {
      return f
    }
    return a.font ?? NSFont.systemFont(ofSize: 15)
  }
  func noteColor(_ a: PDFAnnotation) -> NSColor {
    if let rgb = a.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/PaperdeskRGB"))
      as? [NSNumber], rgb.count == 3
    {
      return NSColor(
        srgbRed: rgb[0].doubleValue, green: rgb[1].doubleValue, blue: rgb[2].doubleValue, alpha: 1)
    }
    return a.fontColor ?? .black
  }
  func scale(_ p: PDFPage) -> CGFloat {
    let b = p.bounds(for: pdf.displayBox)
    let r = pdf.convert(b, from: p)
    return (pdf.documentView?.convert(r, from: pdf).width ?? r.width)
      / max(1, p.rotation % 180 == 0 ? b.width : b.height)
  }
  func serialized(_ d: PDFDocument) -> Data? {
    let notes = (live.values.compactMap { $0.note } + visibleInk).filter { !$0.shouldDisplay }
    for a in notes { a.shouldDisplay = true }
    defer { for a in notes { a.shouldDisplay = false } }
    return d.dataRepresentation().map(completeFontLengths)
  }
  func clearOverlays() {
    inkViews.values.forEach { $0.detach() }
    inkViews.removeAll()
    for v in live.values {
      v.note?.shouldDisplay = true
      v.removeFromSuperview()
    }
    live.removeAll()
  }
  @objc func scheduleRefresh() {
    guard !refreshPending else { return }
    refreshPending = true
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.refreshPending = false
      self.refresh()
      self.renderReference()
      if self.doc != nil && !self.transition { self.updateUI() }
    }
  }
  func windowDidResize(_ notification: Notification) {
    compactToolbar()
    scheduleRefresh()
  }
  var compact = false
  var optionalLabels = [NSButton]()
  func compactToolbar() {
    let small = w.frame.width < 1100
    if compact == small { return }
    compact = small
    for button in optionalLabels {
      button.imagePosition = small ? .imageOnly : .imageLeading
      button.toolTip = button.title
    }
  }
  func refresh() {
    guard let host = pdf.documentView, doc != nil, !moving else { return }
    var keep = Set<ObjectIdentifier>()
    var pages = pdf.visiblePages
    if let current = activePage, !pages.contains(where: { $0 === current }) {
      pages.append(current)
    }
    var activeInk = Set<ObjectIdentifier>()
    for p in pages {
      let key = ObjectIdentifier(p)
      let ink = p.annotations.filter {
        $0.type == "Ink" && $0.value(forAnnotationKey: Self.inkGroup) is String
          && ($0.shouldDisplay || inkViews[key] != nil)
      }
      if !ink.isEmpty {
        activeInk.insert(key)
        let layer = inkViews[key] ?? VectorInkView()
        layer.update(p, pdf, host, ink)
        inkViews[key] = layer
      }
      for a in p.annotations
      where a.type == "FreeText"
        && (a.userName == "Paperdesk"
          || (a.font?.familyName == "Helvetica" && a.alignment == .left && a.shouldDisplay
            && a.shouldPrint)
          || a === original || live[ObjectIdentifier(a)] != nil)
      {
        let id = ObjectIdentifier(a)
        if !a.shouldDisplay && live[id] == nil { continue }
        keep.insert(id)
        let v = live[id] ?? Draft(frame: .zero)
        if live[id] == nil {
          v.note = a
          v.isEditable = false
          v.isSelectable = false
          v.drawsBackground = false
          v.isVerticallyResizable = false
          v.isHorizontallyResizable = false
          v.wantsLayer = true
          v.toolTip = "Drag to move • Click to edit"
          v.dragBox = { [weak self, weak v] event in if let v = v { self?.moveBox(v, event) } }
          live[id] = v
        }
        if v.superview !== host { host.addSubview(v) }
        if a.shouldDisplay { a.shouldDisplay = false }
        v.isHidden = a === original
        let rect = host.convert(pdf.convert(a.bounds, from: p), from: pdf)
        if v.frame != rect { v.frame = rect }
        let font = noteFont(a)
        let f = NSFontManager.shared.convert(font, toSize: font.pointSize * scale(p))
        if v.string != a.contents { v.string = a.contents ?? "" }
        if v.font != f { v.font = f }
        v.textColor = noteColor(a)
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        if a === lastAdded {
          animate(v)
          lastAdded = nil
        }
      }
    }
    for id in Array(inkViews.keys) where !activeInk.contains(id) {
      inkViews.removeValue(forKey: id)?.detach()
    }
    for id in Array(live.keys) where !keep.contains(id) {
      if let v = live.removeValue(forKey: id) {
        v.note?.shouldDisplay = true
        v.removeFromSuperview()
      }
    }
    if let t = draft {
      if t.superview !== host { host.addSubview(t) }
      layoutDraft()
    }
  }
  func animate(_ view: NSView) {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let flash = CABasicAnimation(keyPath: "opacity")
    flash.fromValue = 0.45
    flash.toValue = 1
    flash.duration = 0.18
    view.layer?.add(flash, forKey: "appear")
    let glow = CAKeyframeAnimation(keyPath: "borderWidth")
    glow.values = [1.5, 1.5, 0]
    glow.duration = 0.45
    view.layer?.borderColor = NSColor.systemTeal.cgColor
    if view !== draft { view.layer?.add(glow, forKey: "confirm") }
  }
  func moveBox(_ v: Draft, _ event: NSEvent) {
    guard let host = v.superview, let p = v.note?.page ?? draftPage else { return }
    if v !== draft && !commit() { return }
    if v.note != nil && (p.document?.isEncrypted == true || p.document?.allowsCommenting != true) {
      hint.stringValue = "This page does not allow comments."
      return
    }
    let area = host.convert(pdf.convert(p.bounds(for: pdf.displayBox), from: p), from: pdf)
    let start = host.convert(event.locationInWindow, from: nil)
    let initial = v.frame
    moving = true
    var changed = false
    NSCursor.closedHand.push()
    while let e = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      let pt = host.convert(e.locationInWindow, from: nil)
      var dx = pt.x - start.x
      var dy = pt.y - start.y
      if !changed && hypot(dx, dy) < 2 {
        if e.type == .leftMouseUp { break }
        continue
      }
      if e.modifierFlags.contains(.shift) { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
      changed = true
      v.setFrameOrigin(
        NSPoint(
          x: max(area.minX, min(area.maxX - initial.width, initial.minX + dx)),
          y: max(area.minY, min(area.maxY - initial.height, initial.minY + dy))))
      if e.type == .leftMouseUp { break }
    }
    NSCursor.pop()
    moving = false
    if let a = v.note {
      if !changed {
        begin(p, .zero, a)
        return
      }
      guard checkpoint(comment: true) else {
        v.frame = initial
        return
      }
      a.bounds = pdf.convert(host.convert(v.frame, to: pdf), to: p)
      animate(v)
      hint.stringValue = "Text moved • ⌘Z to undo"
    } else {
      if changed { modifiedBox = true }
      let rect = host.convert(v.frame, to: pdf)
      origin = pdf.convert(NSPoint(x: rect.minX, y: pdf.isFlipped ? rect.minY : rect.maxY), to: p)
      w.makeFirstResponder(v)
    }
    refresh()
  }
  func duplicate() {
    guard let t = draft, let p = draftPage, !t.string.isEmpty else {
      hint.stringValue = "Click a text box first to duplicate it."
      return
    }
    let text = t.string
    let pt = pdf.convert(origin, from: p)
    let step = pdf.convert(t.bounds, from: t).height + 6
    guard commit() else { return }
    begin(
      p, pdf.convert(NSPoint(x: pt.x + 16, y: pt.y + (pdf.isFlipped ? step : -step)), to: p), nil)
    draft?.string = text
    layoutDraft()
    draft?.selectAll(nil)
  }
  let size = NSPopUpButton(), ink = NSPopUpButton(),
    weight = NSButton(checkboxWithTitle: "Bold", target: nil, action: nil)
  let colors: [NSColor] = [
    .black, .darkGray, .gray, .white, .systemRed, .systemOrange, .systemYellow, .systemGreen,
    .systemMint, .systemTeal, .systemCyan, .systemBlue, .systemIndigo, .systemPurple, .systemPink,
    .brown,
  ]
  var draft: Draft?, original: PDFAnnotation?, draftPage: PDFPage?
  var origin = NSPoint.zero
  var tools = NSView(), lensWindow: NSPanel?
  var selectedColor: NSColor?
  var currentFont: NSFont {
    let pts = CGFloat(Int(size.titleOfSelectedItem ?? "") ?? 15)
    return NSFont(name: weight.state == .on ? "Helvetica-Bold" : "Helvetica", size: pts)
      ?? .systemFont(ofSize: pts)
  }
  var currentInk: NSColor {
    selectedColor ?? colors[min(colors.count - 1, max(0, ink.indexOfSelectedItem))]
  }
  func makeTools() -> NSView {
    size.addItems(withTitles: [
      "9", "11", "12", "14", "15", "16", "18", "20", "24", "28", "32", "40", "48", "64",
    ])
    size.selectItem(withTitle: "15")
    ink.addItems(withTitles: [
      "Black", "Graphite", "Gray", "White", "Red", "Orange", "Yellow", "Green", "Mint", "Teal",
      "Cyan", "Blue", "Indigo", "Purple", "Pink", "Brown", "Custom",
    ])
    swatch.color = .black
    swatch.target = self
    swatch.action = #selector(restyle(_:))
    swatch.toolTip = "Choose a custom text color"
    swatch.widthAnchor.constraint(equalToConstant: 44).isActive = true
    for c in [size, ink, weight] as [NSControl] {
      c.target = self
      c.action = #selector(restyle(_:))
    }
    let row = stack(
      [
        label("Text box", 13, true), hairline(true), size, ink, swatch, weight, NSView(),
        button("Duplicate", "plus.square.on.square") { self.duplicate() },
        button("Delete") { self.deleteNote() }, button("Cancel") { self.cancelNote() },
        button("Done", "checkmark") { _ = self.commit() },
      ], false, 8)
    return glass(row, 46)
  }
  @objc func restyle(_ c: NSControl) {
    modifiedBox = true
    if c === ink {
      if ink.indexOfSelectedItem == colors.count {
        selectedColor = swatch.color
        swatch.activate(true)
      } else {
        selectedColor = nil
        swatch.color = currentInk
      }
    } else if c === swatch {
      selectedColor = swatch.color.usingColorSpace(.sRGB) ?? swatch.color
      ink.selectItem(at: colors.count)
    }
    layoutDraft()
    if let t = draft { w.makeFirstResponder(t) }
  }
  func arm() {
    if drawing { setDrawing(false) }
    guard let d = doc, !d.isEncrypted, d.allowsCommenting else {
      hint.stringValue = "This page does not allow comments."
      return
    }
    if pdf.place != nil {
      cancelNote()
      return
    }
    guard commit() else { return }
    pdf.source = nil
    pdf.clearSelection()
    w.makeFirstResponder(pdf)
    hint.stringValue = "Click a page to type. Press Escape to cancel."
    pdf.place = { [weak self] p, pt in self?.begin(p, pt, nil) }
  }
  func begin(_ p: PDFPage, _ pt: NSPoint, _ a: PDFAnnotation?) {
    guard let host = pdf.documentView, doc?.isEncrypted == false, doc?.allowsCommenting == true
    else {
      hint.stringValue = "This page does not allow comments."
      return
    }
    pdf.place = nil
    pdf.clearSelection()
    pdf.source = nil
    draftPage = p
    original = a
    origin = pt
    modifiedBox = false
    if let a = a {
      let rect = pdf.convert(a.bounds, from: p)
      origin = pdf.convert(NSPoint(x: rect.minX, y: pdf.isFlipped ? rect.minY : rect.maxY), to: p)
      do {
        let f = noteFont(a)
        let n = String(Int(f.pointSize.rounded()))
        if size.item(withTitle: n) == nil { size.addItem(withTitle: n) }
        size.selectItem(withTitle: n)
        weight.state = NSFontManager.shared.traits(of: f).contains(.boldFontMask) ? .on : .off
      }
      selectedColor = noteColor(a)
      swatch.color = noteColor(a)
      ink.selectItem(at: colors.firstIndex(where: { $0 == noteColor(a) }) ?? colors.count)
    }
    let t = Draft(frame: NSRect(x: 0, y: 0, width: 260, height: 60))
    t.isRichText = false
    t.allowsUndo = true
    t.textContainerInset = .zero
    t.textContainer?.lineFragmentPadding = 0
    t.dragBox = { [weak self, weak t] e in if let t = t { self?.moveBox(t, e) } }
    t.isVerticallyResizable = false
    t.isHorizontallyResizable = false
    t.textContainer?.widthTracksTextView = true
    t.wantsLayer = true
    t.layer?.borderWidth = 1
    t.layer?.borderColor = NSColor.systemTeal.cgColor
    t.done = { [weak self] in _ = self?.commit() }
    t.cancel = { [weak self] in self?.cancelNote() }
    t.string = a?.contents ?? ""
    t.delegate = self
    draft = t
    updateUI()
    w.contentView?.layoutSubtreeIfNeeded()
    refresh()
    if t.superview == nil { host.addSubview(t) }
    layoutDraft()
    animate(t)
    w.makeFirstResponder(t)
    t.setSelectedRange(NSRange(location: (t.string as NSString).length, length: 0))
    hint.stringValue = "Drag the border or Option-drag to move • ⌘Return applies • Esc cancels"
  }
  func layoutDraft() {
    guard let t = draft, let p = draftPage, let host = t.superview else { return }
    let s = scale(p)
    let font = NSFontManager.shared.convert(currentFont, toSize: currentFont.pointSize * s)
    t.font = font
    t.textColor = currentInk
    t.backgroundColor =
      (currentInk.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) > 0.75 ? .darkGray : .white
    let page = host.convert(pdf.convert(p.bounds(for: pdf.displayBox), from: p), from: pdf)
    let pt = host.convert(pdf.convert(origin, from: p), from: pdf)
    let natural = (t.string as NSString).size(withAttributes: [.font: currentFont])
    let width = min(page.width, max(t.string.isEmpty ? 140 : 42, (ceil(natural.width) + 14) * s))
    let h = (t.string + " ").boundingRect(
      with: NSSize(width: max(1, width - 4), height: 100000),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
    ).height
    let height = min(page.height, max(22, (ceil(natural.height * 1.12) + 6) * s, ceil(h) + 5))
    t.frame = NSRect(
      x: max(page.minX, min(pt.x, page.maxX - width)),
      y: max(page.minY, min(host.isFlipped ? pt.y : pt.y - height, page.maxY - height)),
      width: width, height: height)
  }
  func cancelNote() {
    pdf.place = nil
    draft?.removeFromSuperview()
    draft = nil
    draftPage = nil
    original = nil
    updateUI()
    refresh()
    w.makeFirstResponder(pdf)
    hint.stringValue = "Drag across letters • Double-click a word • Click added text to edit"
  }
  func deleteNote() {
    guard let a = original, let p = draftPage else {
      cancelNote()
      return
    }
    guard checkpoint(comment: true) else { return }
    p.removeAnnotation(a)
    cancelNote()
    hint.stringValue = "Text deleted • Undo to restore"
  }
  @discardableResult func commit() -> Bool {
    guard let t = draft, let p = draftPage, let host = t.superview else { return true }
    let value = t.string
    if let a = original, !modifiedBox, value == a.contents {
      cancelNote()
      return true
    }
    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      cancelNote()
      return true
    }

    let s = scale(p)
    let visible = host.convert(t.frame, to: pdf)
    let rect = pdf.convert(visible, to: p)

    let page = host.convert(pdf.convert(p.bounds(for: pdf.displayBox), from: p), from: pdf)
    let width = min(page.width / s, max(1, t.frame.width / s))
    let textHeight = (value as NSString).boundingRect(
      with: NSSize(width: max(1, width - 12), height: 100000),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: currentFont]
    ).height
    if textHeight * 1.1 + 8 > page.height / s {
      _ = alert("Text exceeds the page", "Reduce the font size or split the note.")
      return false
    }
    guard checkpoint(comment: true) else { return false }
    let a = PDFAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
    a.userName = "Paperdesk"
    a.font = currentFont
    a.fontColor = currentInk.usingColorSpace(.sRGB) ?? currentInk
    a.color = .clear
    a.contents = value
    a.setValue(
      [currentFont.pointSize, weight.state == .on ? CGFloat(1) : CGFloat(0)],
      forAnnotationKey: PDFAnnotationKey(rawValue: "/PaperdeskFont"))
    if let c = currentInk.usingColorSpace(.sRGB) {
      a.setValue(
        [c.redComponent, c.greenComponent, c.blueComponent],
        forAnnotationKey: PDFAnnotationKey(rawValue: "/PaperdeskRGB"))
    }
    if let old = original { p.removeAnnotation(old) }
    p.addAnnotation(a)
    lastAdded = a
    cancelNote()
    hint.stringValue = "Drag text to move • Click to edit • Hold Shift to move straight"
    return true
  }
  // MARK: - Toolbar and reference page
  func icon(_ image: String, _ title: String, _ f: @escaping () -> Void) -> NSButton {
    let b = button("", image, f)
    b.image = symbol(image)
    b.imagePosition = .imageOnly
    b.bezelStyle = .accessoryBarAction
    b.isBordered = false
    b.toolTip = title
    b.setAccessibilityLabel(title)
    b.widthAnchor.constraint(equalToConstant: 29).isActive = true
    b.heightAnchor.constraint(equalToConstant: 28).isActive = true
    return b
  }
  func pill(_ name: String, _ image: String, _ f: @escaping () -> Void) -> NSButton {
    let b = button(name, image, f)
    b.image = symbol(image, 13)
    b.bezelStyle = .rounded
    b.controlSize = .regular
    return b
  }
  func glass(_ row: NSView, _ height: CGFloat) -> NSView {
    let shell = NSView()
    let outer: NSView
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView()
      glass.cornerRadius = height / 2
      glass.contentView = shell
      outer = glass
    } else {
      let material = NSVisualEffectView()
      material.material = .headerView
      material.wantsLayer = true
      material.layer?.cornerRadius = height / 2
      fill(shell, material)
      outer = material
    }
    shell.addSubview(row)
    row.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      row.centerYAnchor.constraint(equalTo: shell.centerYAnchor),
      row.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: 12),
      row.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -12),
      outer.heightAnchor.constraint(equalToConstant: height),
    ])
    return outer
  }
  // Keep an independent snapshot of one page on screen while reading elsewhere.
  var referenceLabels = [Draft]()
  func renderReference() {
    guard let host = reference.documentView, let page = reference.document?.page(at: 0) else {
      return
    }
    for v in referenceLabels {
      guard let a = v.note else { continue }
      if v.superview !== host { host.addSubview(v) }
      v.frame = host.convert(reference.convert(a.bounds, from: page), from: reference)
    }
  }
  let reference = PDFView(), referencePane = NSView(), refTitle = label("", 12, true)
  var refConstraint: NSLayoutConstraint?
  var priorSide = true
  var refControl = NSButton()
  var refIndex: Int?
  func makeReference() {
    NotificationCenter.default.addObserver(
      self, selector: #selector(scheduleRefresh), name: .PDFViewScaleChanged, object: reference)
    let close = icon("xmark.circle", "Close reference") { self.closeReference() }
    let replace = icon("arrow.triangle.2.circlepath", "Replace with current page") {
      self.toggleReference(replace: true)
    }
    let smaller = icon("minus", "Zoom out of reference") { self.reference.zoomOut(nil) }
    let bigger = icon("plus", "Zoom in on reference") { self.reference.zoomIn(nil) }
    let header = stack([refTitle, NSView(), smaller, bigger, replace, close], false, 4)
    refTitle.textColor = accent
    refTitle.lineBreakMode = .byTruncatingTail
    refTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    reference.displayMode = .singlePageContinuous
    reference.backgroundColor = .underPageBackgroundColor
    let body = stack([header, reference], true, 4)
    fill(body, referencePane)
    for v in [header, reference] {
      v.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
    referencePane.isHidden = true
  }
  @objc func referenceShortcut() { toggleReference() }
  func closeReference() {
    guard refIndex != nil else { return }
    for v in referenceLabels { v.removeFromSuperview() }
    referenceLabels = []
    refIndex = nil
    refConstraint?.isActive = false
    referencePane.isHidden = true
    reference.document = nil
    if !focusMode { sidebar.isHidden = !priorSide }
    refControl.contentTintColor = .secondaryLabelColor
    refControl.toolTip = "Pin this page beside the document  ⌘⇧P"
    refControl.setAccessibilityLabel("Pin this page beside the document")
    w.contentView?.layoutSubtreeIfNeeded()
    scheduleRefresh()
    w.makeFirstResponder(pdf)
  }
  func toggleReference(replace: Bool = false) {
    guard doc != nil, commit() else { return }
    if refIndex != nil && !replace {
      closeReference()
      hint.stringValue = ""
      return
    }
    guard let d = doc, let original = activePage, d.allowsCopying else {
      hint.stringValue = "This PDF restricts copying."
      return
    }
    if focusMode { toggleFocus() }
    let n = index
    let onPage = (live.values.compactMap { $0.note } + visibleInk).filter {
      $0.page === original && !$0.shouldDisplay
    }
    for note in onPage { note.shouldDisplay = true }
    let copy = original.copy() as? PDFPage
    for note in onPage { note.shouldDisplay = false }
    guard let page = copy else {
      hint.stringValue = "Couldn’t copy this page."
      return
    }
    let snapshot = PDFDocument()
    snapshot.insert(page, at: 0)
    for a in page.annotations where a.type == "Widget" { a.isReadOnly = true }
    if refIndex == nil {
      priorSide = !sidebar.isHidden
      sidebar.isHidden = true
    }
    refIndex = n
    refTitle.stringValue = "Reference   ·   Page \(n+1)"
    referencePane.isHidden = false
    refConstraint?.isActive = true
    refControl.contentTintColor = accent
    refControl.toolTip = "Close reference  ⌘⇧P"
    refControl.setAccessibilityLabel("Close reference")
    w.contentView?.layoutSubtreeIfNeeded()
    for v in referenceLabels { v.removeFromSuperview() }
    referenceLabels = []
    for a in page.annotations
    where a.type == "FreeText" && a.shouldDisplay
      && (a.userName == "Paperdesk"
        || (a.font?.familyName == "Helvetica" && a.alignment == .left && a.shouldPrint))
    {
      let v = Draft(frame: .zero)
      v.isEditable = false
      v.isSelectable = true
      v.drawsBackground = false
      v.isVerticallyResizable = false
      v.isHorizontallyResizable = false
      v.string = a.contents ?? ""
      v.font = noteFont(a)
      v.textColor = noteColor(a)
      v.textContainer?.widthTracksTextView = true
      v.textContainerInset = .zero
      v.textContainer?.lineFragmentPadding = 0
      v.note = a
      v.passive = true
      a.shouldDisplay = false
      referenceLabels.append(v)
    }
    reference.document = snapshot
    reference.autoScales = true
    renderReference()
    w.makeFirstResponder(pdf)
    scheduleRefresh()
    hint.stringValue = "Page \(n+1) pinned • Change the page on the left"
  }
  func setupUI() {
    w.minSize = NSSize(width: 890, height: 510)
    search.placeholderString = "Search document"
    let preferredSearch = search.widthAnchor.constraint(equalToConstant: 185)
    preferredSearch.priority = .init(245)
    preferredSearch.isActive = true
    search.widthAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
    search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    search.target = self
    search.action = #selector(findNext)
    search.sendsWholeSearchString = true
    search.delegate = self
    search.setAccessibilityLabel("Search document")
    let sidebarToggle = icon("sidebar.left", "Toggle sidebar  ⌘⇧L") { self.toggleSidebar() }
    saveButton = pill("Save", "square.and.arrow.down") { self.saveFile() }
    let open = pill("Open", "folder") { self.choose() }
    let undo = icon("arrow.uturn.backward", "Undo  ⌘Z") { self.back() }
    let redo = icon("arrow.uturn.forward", "Redo  ⌘⇧Z") { self.forwardEdit() }
    let group = stack([open, saveButton, hairline(true), undo, redo], false, 5)
    highlightButton = pill("Highlight", "highlighter") { self.highlight() }
    highlightButton.contentTintColor = .systemOrange
    let colors = icon("chevron.down", "Markup style and color") { self.markupMenu() }
    colors.image = symbol("chevron.down", 11)
    let add = pill("Add Text", "textformat") { self.arm() }
    drawButton = pill("Draw", "pencil.tip") { self.setDrawing(!self.drawing) }
    drawingRow = makeDrawingRow()
    optionalLabels = [open, saveButton, highlightButton, add, drawButton]
    compactToolbar()
    let lens = icon("text.viewfinder", "Text Lens • Read a scan") { self.lens() }
    let more = icon("ellipsis.circle", "Page tools, export and print") { self.moreMenu() }
    pdfbar = stack([highlightButton, colors, add, drawButton, lens], false, 2)
    let focus = icon("arrow.up.left.and.arrow.down.right", "Focus mode  ⌘⇧F") { self.toggleFocus() }
    let extra = stack([sidebarToggle, hairline(true)], false, 6)
    extra.identifier = .init("PDFSidebar")
    focus.identifier = .init("PDFFocus")
    refControl = icon("rectangle.split.2x1", "Pin this page beside the document  ⌘⇧P") {
      self.toggleReference()
    }
    refControl.identifier = .init("PDFReference")
    prevFind = icon("chevron.up", "Previous match  ⌘⇧G") { self.findPrevious() }
    nextFind = icon("chevron.down", "Next match  ⌘G") { self.findNext() }
    findCount.textColor = .secondaryLabelColor
    findStrip = stack([findCount, prevFind, nextFind], false, 1)
    findStrip.isHidden = true
    let finder = stack([search, findStrip], false, 8)
    bar = stack(
      [extra, group, NSView(), pdfbar, NSView(), finder, refControl, focus, more], false, 8)
    normalTop = glass(bar, 46)
    tools = makeTools()
    textbar = stack([
      pill("Bold", "bold") { self.style(.boldFontMask) },
      pill("Italic", "italic") { self.style(.italicFontMask) },
      pill("Underline", "underline") { self.editor.underline(nil) },
      pill("Fonts", "textformat.size") {
        self.w.makeFirstResponder(self.editor)
        NSFontManager.shared.orderFrontFontPanel(nil)
      }, NSView(), pill("New Note", "square.and.pencil") { self.newNote() },
    ])
    configureSidebar()
    makeReference()
    pageField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    pageField.alignment = .center
    pageField.bezelStyle = .roundedBezel
    pageField.widthAnchor.constraint(equalToConstant: 52).isActive = true
    pageField.target = self
    pageField.action = #selector(jumpField)
    pageField.toolTip = "Go to page  ⌘L"
    pageField.setAccessibilityLabel("Page number")
    pageField.delegate = self
    count.textColor = .secondaryLabelColor
    backJump = icon("arrow.backward", "Back to previous view  ⌘[") { self.travelBack() }
    nextJump = icon("arrow.forward", "Forward  ⌘]") { self.travelForward() }
    pin = icon("bookmark", "Bookmark page  ⌘D") { self.togglePin() }
    let prev = icon("chevron.left", "Previous page") { self.turn(-1) }
    let next = icon("chevron.right", "Next page") { self.turn(1) }
    zoomPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    zoomPopup.addItems(withTitles: [
      "100%", "Fit page", "Fit width", "Actual size", "75%", "100%", "125%", "150%", "200%", "300%",
    ])
    zoomPopup.target = self
    zoomPopup.action = #selector(setZoom)
    zoomPopup.widthAnchor.constraint(equalToConstant: 85).isActive = true
    zoomPopup.isBordered = false
    zoomPopup.toolTip = "Zoom and page fit"
    let minus = icon("minus", "Zoom out  ⌘−") { self.zoom(false) }
    let plus = icon("plus", "Zoom in  ⌘+") { self.zoom(true) }
    exitFocus = pill("Exit Focus", "arrow.down.right.and.arrow.up.left") { self.toggleFocus() }
    exitFocus.isHidden = true
    stats.textColor = .secondaryLabelColor
    let navigation = stack(
      [backJump, nextJump, hairline(true), prev, pageField, count, next, pin], false, 4)
    let zoomGroup = stack([minus, zoomPopup, plus], false, 2)
    autosaveButton = button("Autosave on") {
      if self.file == nil && self.automatic { self.saveFile() } else { self.toggleAutomatic() }
    }
    autosaveButton.isBordered = false
    autosaveButton.font = .systemFont(ofSize: 11, weight: .medium)
    footer = stack(
      [navigation, autosaveButton, NSView(), hint, NSView(), stats, zoomGroup, exitFocus], false, 8)
    stats.isHidden = true
    readingProgress.isIndeterminate = false
    readingProgress.style = .bar
    readingProgress.controlSize = .mini
    readingProgress.minValue = 0
    readingProgress.maxValue = 1
    let root = stack(
      [normalTop, tools, drawingRow, textbar, area, readingProgress, footer], true, 6)
    fill(root, w.contentView!, 10)
    for v in [normalTop, tools, drawingRow, textbar, area, footer, readingProgress] {
      v.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }
    navigation.identifier = .init("PDFNav")
    zoomGroup.identifier = .init("PDFZoom")
    hint.lineBreakMode = .byTruncatingTail
    hint.textColor = .secondaryLabelColor
    hint.font = .systemFont(ofSize: 12)
    hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    hint.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.48).isActive =
      true
    area.receive = { [weak self] u in _ = self?.open(u) }
  }
  func updateUI() {
    let isPDF = doc != nil
    normalTop.isHidden = focusMode || draft != nil
    tools.isHidden = draft == nil
    textbar.isHidden = isPDF || format != "rtf"
    pdfbar.isHidden = !isPDF
    for v in bar.views + footer.views where v.identifier?.rawValue.hasPrefix("PDF") == true {
      v.isHidden = !isPDF
    }
    stats.isHidden = isPDF
    readingProgress.isHidden = !isPDF
    exitFocus.isHidden = !focusMode
    if let active = doc {
      if pageField.currentEditor() == nil { pageField.stringValue = String(index + 1) }
      count.stringValue = "of \(active.pageCount)"
      pin.image = symbol(pins.contains(index) ? "bookmark.fill" : "bookmark")
      pin.contentTintColor = pins.contains(index) ? accent : .secondaryLabelColor
      pin.setAccessibilityLabel(pins.contains(index) ? "Remove bookmark" : "Bookmark page")
      pin.toolTip = pins.contains(index) ? "Remove bookmark  ⌘D" : "Bookmark page  ⌘D"
      readingProgress.doubleValue = Double(index + 1) / Double(max(1, active.pageCount))
      zoomPopup.item(at: 0)?.title = "\(Int((pdf.scaleFactor*100).rounded()))%"
      backJump.isEnabled = !history.isEmpty
      nextJump.isEnabled = !future.isEmpty
    } else {
      stats.stringValue =
        "\(editor.string.split(whereSeparator:{$0.isWhitespace}).count) words   ·   \(editor.string.count) characters"
    }
  }
  func configureSidebar() {
    sidebar.wantsLayer = true
    sidebar.layer?.cornerRadius = 13
    sidebar.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.06).cgColor
    sideListWidth = sidebar.widthAnchor.constraint(equalToConstant: 252)
    sideListWidth.priority = .init(999)
    sideListWidth.isActive = true
    sections.selectedSegment = 0
    sections.target = self
    sections.action = #selector(sectionChanged)
    sections.segmentStyle = .rounded
    sections.controlSize = .small
    sections.segmentDistribution = .fillProportionally
    sections.setAccessibilityLabel("Document navigation")
    sideTitle.textColor = .secondaryLabelColor
    sideTitle.lineBreakMode = .byTruncatingTail
    sideEmpty.textColor = .secondaryLabelColor
    sideEmpty.alignment = .center
    let col = NSTableColumn(identifier: .init("result"))
    col.resizingMask = .autoresizingMask
    rows.addTableColumn(col)
    rows.headerView = nil
    rows.backgroundColor = .clear
    rows.rowHeight = 67
    rows.style = .plain
    rows.selectionHighlightStyle = .regular
    rows.dataSource = self
    rows.delegate = self
    rows.target = self
    rows.action = #selector(rowChosen)
    rows.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    results.documentView = rows
    results.drawsBackground = false
    results.hasVerticalScroller = true
    let export = pill("Export notes", "square.and.arrow.up") { self.exportNotes() }
    erase = icon("trash", "Remove selected markup") { self.removeMarkup() }
    sideActions = stack([export, NSView(), erase])
    let layout = stack([sections, sideTitle, sideBody, sideActions], true, 10)
    layout.alignment = .leading
    fill(layout, sidebar, 10)
    for v in [sections, sideBody, sideActions] {
      v.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true
    }
    sideTitle.widthAnchor.constraint(lessThanOrEqualTo: layout.widthAnchor).isActive = true
    fill(thumbs, sideBody)
    fill(results, sideBody)
    sideBody.addSubview(sideEmpty)
    sideEmpty.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      sideEmpty.centerXAnchor.constraint(equalTo: sideBody.centerXAnchor),
      sideEmpty.centerYAnchor.constraint(equalTo: sideBody.centerYAnchor),
      sideEmpty.widthAnchor.constraint(equalTo: sideBody.widthAnchor, constant: -18),
    ])
  }
  // MARK: - Reading position and navigation
  // Reading state is kept on this Mac. Bookmarks are local to a file path.
  func keyFor(_ url: URL) -> String {
    "reading."
      + SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)).map {
        String(format: "%02x", $0)
      }.joined()
  }
  func location() -> Place {
    let point = pdf.currentDestination?.point ?? .zero
    return Place(page: index, point: point, zoom: pdf.scaleFactor, auto: pdf.autoScales)
  }
  func apply(_ place: Place) {
    guard let d = doc, place.page >= 0, place.page < d.pageCount, let page = d.page(at: place.page)
    else { return }
    pdf.autoScales = place.auto
    if !place.auto && place.zoom > 0 { pdf.scaleFactor = place.zoom }
    let pt = place.point
    if pt.x.isFinite && pt.y.isFinite && abs(pt.x) < 1e6 && abs(pt.y) < 1e6 {
      pdf.go(to: PDFDestination(page: page, at: pt))
    } else {
      pdf.go(to: page)
    }
    updateCount()
  }
  func remember() {
    rememberJob?.cancel()
    guard !transition, doc != nil, let url = file, activePage != nil, structure == savedStructure
    else { return }
    let a = location()
    UserDefaults.standard.set(
      [
        "page": a.page, "x": a.point.x, "y": a.point.y, "zoom": a.zoom, "automatic": a.auto,
        "pins": pins.sorted(),
      ] as [String: Any], forKey: keyFor(url))
  }
  func resume() {
    guard let u = file, let d = doc, let state = UserDefaults.standard.dictionary(forKey: keyFor(u))
    else { return }
    pins = Set((state["pins"] as? [Int] ?? []).filter { (0..<d.pageCount).contains($0) })
    guard let n = state["page"] as? Int, n >= 0, n < d.pageCount, let x = state["x"] as? Double,
      let y = state["y"] as? Double
    else { return }
    let destination = Place(
      page: n, point: NSPoint(x: x, y: y), zoom: state["zoom"] as? Double ?? 1,
      auto: state["automatic"] as? Bool ?? true)
    apply(destination)
    if n > 0 { hint.stringValue = "Resumed on page \(n+1)" }
  }
  func record() {
    guard doc != nil, !transition else { return }
    let a = location()
    if let last = history.last, last.page == a.page, abs(last.point.y - a.point.y) < 2 { return }
    history.append(a)
    if history.count > 100 { history.removeFirst() }
    future = []
    updateUI()
  }
  @objc func travelBack() {
    guard commit(), let prior = history.popLast() else { return }
    future.append(location())
    apply(prior)
    pdf.clearSelection()
    w.makeFirstResponder(pdf)
  }
  @objc func travelForward() {
    guard commit(), let next = future.popLast() else { return }
    history.append(location())
    apply(next)
    pdf.clearSelection()
    w.makeFirstResponder(pdf)
  }
  func turn(_ delta: Int) {
    guard let d = doc, (0..<d.pageCount).contains(index + delta), commit() else { return }
    record()
    go(index + delta)
    w.makeFirstResponder(pdf)
  }
  @objc func focusPage() {
    guard doc != nil, commit() else { return }
    w.makeFirstResponder(pageField)
    pageField.selectText(nil)
  }
  @objc func jumpField() {
    guard let d = doc, commit() else { return }
    let n = Int(pageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    w.makeFirstResponder(pdf)
    guard let n = n, n >= 1, n <= d.pageCount else {
      pageField.stringValue = String(index + 1)
      hint.stringValue = "Choose a page from 1 to \(d.pageCount)."
      return
    }
    record()
    go(n - 1)
    hint.stringValue = "Page \(n) of \(d.pageCount)"
  }
  @objc func togglePin() {
    guard doc != nil, commit() else { return }
    let i = index
    if pins.contains(i) {
      pins.remove(i)
      hint.stringValue = "Bookmark removed"
    } else {
      pins.insert(i)
      hint.stringValue = "Bookmarked page \(i+1) • See Notes"
    }
    remember()
    updateUI()
    if panelMode == 2 { showPanel(2, reveal: false) }
  }
  @objc func toggleSidebar() {
    guard doc != nil, commit() else { return }
    if focusMode {
      toggleFocus()
      sidebar.isHidden = false
    } else {
      sidebar.isHidden.toggle()
    }
    if !sidebar.isHidden { showPanel(panelMode, reveal: false) }
    w.contentView?.layoutSubtreeIfNeeded()
    scheduleRefresh()
  }
  @objc func toggleFocus() {
    if drawing { setDrawing(false) }
    guard doc != nil, commit() else { return }
    if !focusMode {
      closeReference()
      preFocusSidebar = !sidebar.isHidden
    }
    focusMode.toggle()
    sidebar.isHidden = focusMode || !preFocusSidebar
    updateUI()
    w.contentView?.layoutSubtreeIfNeeded()
    w.makeFirstResponder(pdf)
    scheduleRefresh()
    hint.stringValue = focusMode ? "Focus mode • Esc to return" : ""
  }
  @objc func setZoom() {
    guard doc != nil, commit() else { return }
    switch zoomPopup.indexOfSelectedItem {
    case 1: fitPage()
    case 2: fitWidth()
    case 3:
      pdf.autoScales = false
      pdf.scaleFactor = 1
    default:
      if let n = Double(
        (zoomPopup.titleOfSelectedItem ?? "").replacingOccurrences(of: "%", with: ""))
      {
        pdf.autoScales = false
        pdf.scaleFactor = n / 100
      }
    }
    updateCount()
  }
  @objc func fitWidth() {
    guard let p = activePage, commit() else { return }
    let frame = pdf.convert(p.bounds(for: pdf.displayBox), from: p)
    if frame.width > 0 {
      pdf.autoScales = false
      pdf.scaleFactor = pdf.scaleFactor * max(100, pdf.bounds.width - 18) / frame.width
    }
    updateCount()
  }
  @objc func zoomIn() { zoom(true) }
  @objc func zoomOut() { zoom(false) }
  func zoom(_ up: Bool) {
    guard doc != nil, commit() else { return }
    pdf.autoScales = false
    if up { pdf.zoomIn(nil) } else { pdf.zoomOut(nil) }
    updateCount()
  }
  @objc func sectionChanged() {
    if commit() {
      showPanel(sections.selectedSegment)
    } else {
      sections.selectedSegment = panelMode
    }
  }
  // MARK: - Sidebar, bookmarks and annotations
  func showPanel(_ mode: Int, reveal: Bool = true) {
    guard let d = doc else { return }
    if reveal {
      if focusMode { toggleFocus() }
      sidebar.isHidden = false
    }
    panelMode = mode
    sections.selectedSegment = mode
    thumbs.isHidden = mode != 0
    sideActions.isHidden = mode != 2
    erase.isEnabled = false
    scanGeneration += 1
    let token = scanGeneration
    entries = []
    switch mode {
    case 0:
      sideTitle.stringValue = d.pageCount == 1 ? "1 PAGE" : "\(d.pageCount) PAGES"
    case 1:
      sideTitle.stringValue = "TABLE OF CONTENTS"
      func visit(_ parent: PDFOutline, _ depth: Int) {
        guard depth < 15 else { return }
        for j in 0..<parent.numberOfChildren {
          guard entries.count < 5000, let child = parent.child(at: j) else { break }
          if let dest = child.destination ?? (child.action as? PDFActionGoTo)?.destination,
            let p = dest.page
          {
            let i = d.index(for: p)
            if i < d.pageCount {
              entries.append(
                Entry(
                  page: i, title: "Page \(i+1)",
                  detail: String(repeating: "  ", count: min(3, depth))
                    + (child.label ?? "Section"),
                  icon: depth == 0 ? "list.bullet" : "arrow.turn.down.right", destination: dest))
            }
          }
          visit(child, depth + 1)
        }
      }
      if let outline = d.outlineRoot { visit(outline, 0) }
      sideEmpty.stringValue = "This PDF has no outline.\nBookmark a page with ⌘D or use Find."
    case 2:
      sideTitle.stringValue = "BOOKMARKS & NOTES"
      sideEmpty.stringValue =
        "No notes yet.\nBookmark a page with ⌘D, highlight text or add a text box."
      for i in pins.sorted() where i < d.pageCount {
        entries.append(
          Entry(
            page: i, title: "Bookmark   ·   \(i+1)",
            detail: preview(d.page(at: i)?.string ?? "", fallback: "Page \(i+1)"),
            icon: "bookmark.fill"))
      }
      scanNotes(0, token)
      return
    default:
      entries = matches
      sideTitle.stringValue =
        searchRunning
        ? "SEARCHING…"
        : (activeQuery.isEmpty
          ? "SEARCH" : matches.count == 1 ? "1 MATCH" : "\(matches.count) MATCHES")
      sideEmpty.stringValue =
        searchRunning
        ? "Searching pages…"
        : (activeQuery.isEmpty
          ? "Type in Search or press ⌘F." : "No matches. For a scanned page, try Text Lens.")
      if reveal && activeQuery.isEmpty { w.makeFirstResponder(search) }
    }
    reloadRows()
    if mode == 3 { selectRow(selectedMatch) }
  }
  func preview(_ value: String, fallback: String) -> String {
    let s = value.prefix(250).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    return s.isEmpty ? fallback : (s.count <= 130 ? s : String(s.prefix(127)) + "…")
  }
  func marks(_ p: PDFPage, _ i: Int) -> [Entry] {
    p.annotations.compactMap { a in
      guard let type = a.type,
        ["Highlight", "Underline", "StrikeOut", "FreeText", "Text"].contains(type)
      else { return nil }
      let note = type == "FreeText" || type == "Text"
      let excerpt =
        note
        ? a.contents
        : (a.userName == "Paperdesk" && a.contents?.isEmpty == false
          ? a.contents : p.selection(for: a.bounds)?.string ?? a.contents)
      let text = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return Entry(
        page: i, title: "\(note ? "Note":type)   ·   \(i+1)",
        detail: text.isEmpty ? "Page \(i+1)" : text, icon: note ? "note.text" : "highlighter",
        annotation: a)
    }
  }
  func scanNotes(_ start: Int, _ token: Int) {
    guard let d = doc, token == scanGeneration, panelMode == 2 else { return }
    let end = min(d.pageCount, start + 20)
    for i in start..<end { if let p = d.page(at: i) { entries += marks(p, i) } }
    if end < d.pageCount {
      sideTitle.stringValue = "READING NOTES…"
      sideEmpty.stringValue = "Reading annotations…"
      DispatchQueue.main.async { [weak self] in self?.scanNotes(end, token) }
    } else {
      sideTitle.stringValue = "BOOKMARKS & NOTES  ·  \(entries.count)"
      sideEmpty.stringValue = "Bookmark a page with ⌘D, highlight text or add a text box."
    }
    sideActions.isHidden = entries.isEmpty || end < d.pageCount
    reloadRows()
  }
  func reloadRows() {
    rows.deselectAll(nil)
    rows.reloadData()
    sideEmpty.isHidden = panelMode == 0 || !entries.isEmpty
    results.isHidden = panelMode == 0 || entries.isEmpty
  }
  func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard entries.indices.contains(row) else { return nil }
    let id = NSUserInterfaceItemIdentifier("entry")
    let cell =
      tableView.makeView(withIdentifier: id, owner: self) as? ResultCell ?? ResultCell(frame: .zero)
    cell.identifier = id
    let e = entries[row]
    cell.top.stringValue = e.title
    let snippet = preview(e.detail, fallback: "Page \(e.page+1)")
    let formatted = NSMutableAttributedString(
      string: snippet, attributes: [.font: NSFont.systemFont(ofSize: 12)])
    if panelMode == 3 && !activeQuery.isEmpty {
      let match = (snippet as NSString).range(
        of: activeQuery, options: [.diacriticInsensitive, .caseInsensitive])
      if match.location != NSNotFound {
        formatted.addAttributes(
          [
            .font: NSFont.boldSystemFont(ofSize: 12),
            .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.32),
          ], range: match)
      }
    }
    cell.line.attributedStringValue = formatted
    cell.badge.image = symbol(e.icon, 13)
    cell.toolTip = String(e.detail.prefix(400))
    return cell
  }
  func selectRow(_ i: Int) {
    if entries.indices.contains(i) {
      rows.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
      rows.scrollRowToVisible(i)
    }
  }
  @objc func rowChosen() {
    let i = rows.clickedRow >= 0 ? rows.clickedRow : rows.selectedRow
    guard entries.indices.contains(i) else { return }
    let e = entries[i]
    guard commit(), let p = doc?.page(at: e.page) else { return }
    if panelMode == 3 {
      displayHit(i)
      return
    }
    record()
    pdf.clearSelection()
    pdf.source = nil
    if let dest = e.destination {
      pdf.go(to: dest)
    } else if let a = e.annotation {
      pdf.go(to: a.bounds.insetBy(dx: -12, dy: -30), on: p)
    } else {
      go(e.page)
    }
    erase.isEnabled = panelMode == 2
    erase.toolTip = e.annotation == nil ? "Remove this bookmark" : "Delete this annotation"
    hint.stringValue = "\(e.title)  •  ⌘[ to return"
    updateUI()
  }
  @objc func removeMarkup() {
    let i = rows.selectedRow
    guard panelMode == 2, entries.indices.contains(i) else { return }
    let entry = entries[i]
    if let a = entry.annotation, let p = a.page {
      guard
        alert("Remove this annotation?", "You can restore it with Undo.", ["Cancel", "Remove"])
          == 1, checkpoint(comment: true)
      else { return }
      p.removeAnnotation(a)
      refresh()
    } else {
      pins.remove(entry.page)
      remember()
    }
    showPanel(2)
    updateUI()
  }
  func notesMarkdown() -> String {
    var text = "# " + w.title + "\n\n"
    for e in entries.sorted(by: { $0.page < $1.page }) {
      let kind = e.title.components(separatedBy: "·")[0].trimmingCharacters(in: .whitespaces)
      text += "## " + kind + " — Page " + String(e.page + 1) + "\n\n" + e.detail + "\n\n"
    }
    return text
  }
  func exportNotes() {
    guard panelMode == 2, !entries.isEmpty else { return }
    guard doc?.allowsCopying == true else {
      hint.stringValue = "This PDF restricts copying."
      return
    }
    let p = NSSavePanel()
    p.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
    p.nameFieldStringValue = documentName + " Notes.md"
    guard p.runModal() == .OK, let u = p.url else { return }
    do {
      try notesMarkdown().write(to: u, atomically: true, encoding: .utf8)
      hint.stringValue = "Exported " + u.lastPathComponent
    } catch { _ = alert("Couldn’t export notes", error.localizedDescription) }
  }
  // MARK: - Search
  func controlTextDidEndEditing(_ n: Notification) {
    if n.object as? NSTextField === pageField {
      DispatchQueue.main.async { [weak self] in self?.updateUI() }
    }
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector)
    -> Bool
  {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
      if control === search {
        search.stringValue = ""
        resetFind()
        hint.stringValue = ""
        if panelMode == 3 { showPanel(0, reveal: false) }
      } else if control === pageField {
        pageField.integerValue = index + 1
      }
      w.makeFirstResponder(doc == nil ? editor : pdf)
      return true
    }
    return false
  }
  func controlTextDidChange(_ n: Notification) {
    guard n.object as? NSSearchField === search else { return }
    searchJob?.cancel()
    searchGeneration += 1
    let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if q.isEmpty {
      resetFind()
      hint.stringValue = ""
      return
    }
    if searchRunning { resetFind() }
    let job = DispatchWorkItem { [weak self] in
      guard let self = self, self.doc != nil, self.commit() else { return }
      self.runSearch(q, reverse: false)
    }
    searchJob = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: job)
    if doc == nil { findStrip.isHidden = false }
  }
  func resetFind() {
    searchGeneration += 1
    searchRunning = false
    searchJob?.cancel()
    if selectedMatch >= 0 && pdf.source == nil { pdf.clearSelection() }
    activeQuery = ""
    matches = []
    selectedMatch = -1
    findCount.stringValue = ""
    findStrip.isHidden = true
    if panelMode == 3 { showPanel(3, reveal: false) }
  }
  @objc func focusFind() {
    guard commit(), !footer.isHidden else { return }
    if focusMode { toggleFocus() }
    w.makeFirstResponder(search)
    search.selectText(nil)
  }
  @objc func findNext() { find(1) }
  @objc func findPrevious() { find(-1) }
  func find(_ delta: Int) {
    guard commit() else { return }
    searchJob?.cancel()
    let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else {
      resetFind()
      return
    }
    if doc == nil {
      let str = editor.string as NSString
      let cursor = delta < 0 ? editor.selectedRange().location : NSMaxRange(editor.selectedRange())
      let options: NSString.CompareOptions =
        delta < 0 ? [.caseInsensitive, .backwards] : .caseInsensitive
      let range =
        delta < 0
        ? NSRange(location: 0, length: cursor)
        : NSRange(location: cursor, length: str.length - cursor)
      var r = str.range(of: q, options: options, range: range)
      if r.location == NSNotFound { r = str.range(of: q, options: options) }
      if r.location != NSNotFound {
        w.makeFirstResponder(editor)
        editor.setSelectedRange(r)
        editor.scrollRangeToVisible(r)
        hint.stringValue = "Found “" + q + "”"
      } else {
        hint.stringValue = "No matches"
      }
      return
    }
    if q != activeQuery {
      runSearch(q, reverse: delta < 0)
      return
    }
    if matches.isEmpty || searchRunning {
      showPanel(3)
      return
    }
    if selectedMatch < 0 {
      displayHit(delta < 0 ? matches.count - 1 : 0)
      return
    }
    displayHit((selectedMatch + delta + matches.count) % matches.count)
  }
  func runSearch(_ query: String, reverse: Bool) {
    guard !query.isEmpty, doc != nil else { return }
    searchGeneration += 1
    searchJob?.cancel()
    let token = searchGeneration
    pdf.source = nil
    pdf.clearSelection()
    matches = []
    activeQuery = query
    selectedMatch = -1
    searchRunning = true
    findCount.stringValue = "…"
    findStrip.isHidden = false
    showPanel(3)
    let start = index
    func batch(_ from: Int) {
      guard token == self.searchGeneration, let d = self.doc else { return }
      let deadline = Date().addingTimeInterval(0.012)
      var i = from
      while i < d.pageCount && matches.count < 5000 {
        if let p = d.page(at: i) {
          let str = (p.string ?? "") as NSString
          var cursor = 0
          while cursor < str.length && matches.count < 5000 {
            let r = str.range(
              of: query, options: [.caseInsensitive, .diacriticInsensitive],
              range: NSRange(location: cursor, length: str.length - cursor))
            if r.location == NSNotFound || r.length == 0 { break }
            var left = max(0, r.location - 23)
            let right = min(str.length, NSMaxRange(r) + 46)
            if left > 0 {
              let space = str.rangeOfCharacter(
                from: .whitespacesAndNewlines, options: [],
                range: NSRange(location: left, length: r.location - left))
              if space.location != NSNotFound { left = NSMaxRange(space) }
            }
            let clip = str.substring(with: NSRange(location: left, length: right - left))
            matches.append(
              Entry(
                page: i, title: "Page \(i+1)", detail: (left > 0 ? "…" : "") + clip,
                icon: "magnifyingglass", range: r))
            cursor = NSMaxRange(r)
          }
          for a in p.annotations where a.type == "FreeText" || a.type == "Text" {
            if matches.count >= 5000 { break }
            if let s = a.contents, s.localizedStandardContains(query) {
              matches.append(
                Entry(
                  page: i, title: "Note   ·   \(i+1)", detail: s, icon: "note.text", annotation: a))
            }
          }
        }
        i += 1
        if Date() > deadline { break }
      }
      if i < d.pageCount && matches.count < 5000 {
        if panelMode == 3 { sideTitle.stringValue = "SEARCHING  ·  \(i) / \(d.pageCount)" }
        let next = i
        DispatchQueue.main.async { batch(next) }
      } else {
        searchRunning = false
        if panelMode != 3 {
          findCount.stringValue = String(matches.count)
          return
        }
        showPanel(3, reveal: false)
        if matches.isEmpty {
          findCount.stringValue = "0"
          hint.stringValue = "No matches • Try Text Lens for scans"
          return
        }
        let first =
          reverse
          ? (matches.lastIndex { $0.page <= start } ?? matches.count - 1)
          : (matches.firstIndex { $0.page >= start } ?? 0)
        displayHit(first)
      }
    }
    batch(0)
  }
  func displayHit(_ i: Int) {
    guard matches.indices.contains(i) else { return }
    if panelMode != 3 || sidebar.isHidden { showPanel(3) }
    let e = matches[i]
    guard let p = doc?.page(at: e.page) else { return }
    if selectedMatch < 0 || matches[selectedMatch].page != e.page { record() }
    selectedMatch = i
    selectRow(i)
    findCount.stringValue = "\(i+1)/\(matches.count)" + (matches.count >= 5000 ? "+" : "")
    pdf.source = nil
    if let range = e.range, let s = p.selection(for: range) {
      pdf.setCurrentSelection(s, animate: false)
      let area = s.bounds(for: p).insetBy(dx: -12, dy: -60).intersection(
        p.bounds(for: pdf.displayBox))
      if area.isEmpty { pdf.go(to: s) } else { pdf.go(to: area, on: p) }
    } else if let a = e.annotation {
      pdf.clearSelection()
      pdf.go(to: a.bounds.insetBy(dx: -8, dy: -30), on: p)
    }
    hint.stringValue = "\(e.title)   •   ⌘G next   •   ⌘[ back"
    updateUI()
  }
  func invalidateLists(keepSearch: Bool = false) {
    if !keepSearch && !activeQuery.isEmpty {
      resetFind()
      search.stringValue = ""
    }
    if panelMode == 2 || panelMode == 1 {
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.doc != nil else { return }
        self.showPanel(self.panelMode, reveal: false)
      }
    }
  }
  // MARK: - Markup, speech and export
  func popup(_ groups: [[(String, String, () -> Void)]]) {
    let menu = NSMenu()
    var fns = [() -> Void]()
    for group in groups where !group.isEmpty {
      if menu.items.count > 0 { menu.addItem(.separator()) }
      for (title, image, f) in group {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = symbol(image, 14)
        item.tag = fns.count
        fns.append(f)
        item.target = self
        item.action = #selector(pickMenu(_:))
        menu.addItem(item)
      }
    }
    menuActions = fns
    let point = w.contentView!.convert(w.mouseLocationOutsideOfEventStream, from: nil)
    menu.popUp(positioning: nil, at: point, in: w.contentView!)
    menuActions = []
  }
  var menuActions = [() -> Void]()
  @objc func pickMenu(_ i: NSMenuItem) {
    if menuActions.indices.contains(i.tag) { menuActions[i.tag]() }
  }
  func markupMenu() {
    let shades: [(String, NSColor)] = [
      ("Yellow", .yellow), ("Mint", .systemMint), ("Blue", .systemCyan), ("Pink", .systemPink),
      ("Orange", .systemOrange),
    ]
    popup([
      shades.map { name, color in
        (
          name, "highlighter",
          {
            self.highlightKind = .highlight
            self.highlightColor = color
            self.highlightButton.title = "Highlight"
            self.highlightButton.image = symbol("highlighter", 13)
            self.highlightButton.contentTintColor = name == "Yellow" ? .systemOrange : color
            self.applyIfSelected()
          }
        )
      },
      [
        ("Underline", "underline", { self.lineTool(false) }),
        ("Strike through", "strikethrough", { self.lineTool(true) }),
      ],
    ])
  }
  func lineTool(_ strike: Bool) {
    highlightKind = strike ? .strikeOut : .underline
    highlightColor = strike ? .systemRed : .systemBlue
    highlightButton.title = strike ? "Strike" : "Underline"
    highlightButton.image = symbol(strike ? "strikethrough" : "underline", 13)
    highlightButton.contentTintColor = highlightColor
    applyIfSelected()
  }
  func applyIfSelected() {
    if let s = pdf.currentSelection?.string, !s.isEmpty {
      highlight()
    } else {
      hint.stringValue = "Select text, then click " + highlightButton.title + "."
    }
  }
  func moreMenu() {
    let fileTools: [(String, String, () -> Void)] = [
      ("New Note", "square.and.pencil", { self.newNote() }),
      ("Save Copy…", "doc.on.doc", { self.copyFile() }), ("Print…", "printer", { self.printDoc() }),
    ]
    if doc == nil {
      popup([fileTools, [("Read Aloud / Stop", "speaker.wave.2", { self.speak() })]])
      return
    }
    popup([
      [
        ("Rotate Right", "rotate.right", { self.rotate() }),
        ("Insert PDF or Image…", "doc.badge.plus", { self.insert() }),
        ("Move Page…", "arrow.up.arrow.down", { self.movePage() }),
        ("Extract Pages…", "square.and.arrow.up", { self.extract() }),
        ("Delete Page…", "trash", { self.removePage() }),
      ],
      [
        ("Review Notes", "note.text", { self.showPanel(2) }),
        (
          speech.isSpeaking ? "Stop Reading" : "Read Selection or Page", "speaker.wave.2",
          { self.speak() }
        ),
        (
          pdf.precise ? "Use Standard Selection" : "Use Precise Selection", "cursorarrow.rays",
          {
            self.pdf.precise.toggle()
            self.pdf.source = nil
            self.hint.stringValue =
              self.pdf.precise ? "Precise selection on" : "Standard selection on"
          }
        ),
      ], fileTools,
    ])
  }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance)
  {
    DispatchQueue.main.async { [weak self] in
      if self?.hint.stringValue.hasPrefix("Reading aloud") == true && !synthesizer.isSpeaking {
        self?.hint.stringValue = "Finished reading"
      }
    }
  }
  @objc func speak() {
    if speech.isSpeaking {
      speech.stopSpeaking(at: .immediate)
      hint.stringValue = "Reading stopped"
      return
    }
    guard commit(), !footer.isHidden else { return }
    let text: String
    if let d = doc {
      guard d.allowsCopying else {
        hint.stringValue = "This PDF restricts text access."
        return
      }
      text = pdf.currentSelection?.string ?? activePage?.string ?? ""
    } else {
      text =
        editor.selectedRange().length == 0
        ? editor.string : (editor.string as NSString).substring(with: editor.selectedRange())
    }
    if !text.isEmpty {
      speech.speak(AVSpeechUtterance(string: text))
      hint.stringValue = "Reading aloud • ⌘⇧R to stop"
    } else {
      hint.stringValue = "No readable text. Try Text Lens."
    }
  }
  @objc func printDoc() {
    guard commit(), !footer.isHidden else { return }
    if let d = doc {
      guard d.allowsPrinting, let data = serialized(d), let printable = PDFDocument(data: data),
        let op = printable.printOperation(
          for: nil, scalingMode: .pageScaleDownToFit, autoRotate: true)
      else {
        _ = alert("Printing unavailable")
        return
      }
      op.run()
    } else {
      editor.printView(nil)
    }
  }
  func pageNumbers(_ value: String, _ total: Int) -> [Int]? {
    var pages = [Int]()
    var seen = Set<Int>()
    for part in value.components(separatedBy: ",") {
      let pieces = part.replacingOccurrences(of: "–", with: "-").components(separatedBy: "-").map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard pieces.count <= 2, let lo = Int(pieces[0]), let hi = Int(pieces.last!), lo > 0,
        hi >= lo, hi <= total
      else { return nil }
      for n in lo...hi where seen.insert(n).inserted { pages.append(n - 1) }
    }
    return pages.isEmpty ? nil : pages
  }
  func extracted(_ pages: [Int]) -> Data? {
    guard let d = doc, !d.isEncrypted, d.allowsCopying, d.allowsDocumentChanges,
      let data = serialized(d), let src = PDFDocument(data: data)
    else { return nil }
    let result = PDFDocument()
    for i in pages {
      guard i >= 0, i < src.pageCount, let page = src.page(at: i)?.copy() as? PDFPage else {
        return nil
      }
      result.insert(page, at: result.pageCount)
    }
    return result.dataRepresentation().map(completeFontLengths)
  }
  @objc func extract() {
    guard commit(), let d = doc else { return }
    let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
    f.stringValue = String(index + 1)
    while alert(
      "Extract pages", "Enter pages or ranges, such as 1–3, 5. The original stays open.",
      ["Continue", "Cancel"], f) == 0
    {
      guard let list = pageNumbers(f.stringValue, d.pageCount) else {
        _ = alert("Invalid page range", "Use page numbers from 1 to \(d.pageCount).")
        continue
      }
      let panel = NSSavePanel()
      panel.allowedContentTypes = [.pdf]
      panel.nameFieldStringValue = documentName + " Pages.pdf"
      guard panel.runModal() == .OK, let u = panel.url else { return }
      if u.standardizedFileURL == file?.standardizedFileURL {
        _ = alert("Choose a different name")
        return
      }
      guard let data = extracted(list) else {
        _ = alert("Couldn’t extract pages", "This PDF may restrict copying or editing.")
        return
      }
      do {
        try data.write(to: u, options: .atomic)
        hint.stringValue = "Exported \(list.count) pages"
      } catch { _ = alert("Couldn’t export", error.localizedDescription) }
      return
    }
  }
  // MARK: - Text Lens
  weak var lensText: NSTextView?
  var lensSize: CGFloat = 18
  @objc func changeLensSize(_ sender: NSButton) {
    lensSize = min(42, max(13, lensSize + CGFloat(sender.tag)))
    lensText?.font = .systemFont(ofSize: lensSize)
  }
  @objc func copyLens() {
    guard let view = lensText else { return }
    let text =
      view.selectedRange().length == 0
      ? view.string : (view.string as NSString).substring(with: view.selectedRange())
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    hint.stringValue = "Copied from Text Lens"
  }
  @objc func closeLens() {
    if let panel = lensWindow {
      w.endSheet(panel)
      lensWindow = nil
    }
  }
  func lens() {
    guard commit(), let p = activePage else { return }
    guard doc?.allowsCopying == true else {
      hint.stringValue = "This PDF restricts copying."
      return
    }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 710, height: 460), styleMask: [.titled],
      backing: .buffered, defer: false)
    panel.title = "Text Lens • Page \(index+1)"
    panel.isReleasedWhenClosed = false
    let view = NSTextView()
    view.isEditable = false
    view.isSelectable = true
    lensText = view
    view.font = .systemFont(ofSize: lensSize)
    view.textContainerInset = NSSize(width: 16, height: 16)
    view.autoresizingMask = [.width]
    view.isVerticallyResizable = true
    view.textContainer?.widthTracksTextView = true
    let sc = NSScrollView()
    sc.hasVerticalScroller = true
    sc.documentView = view
    let done = NSButton(title: "Done", target: self, action: #selector(closeLens))
    done.keyEquivalent = "\u{1b}"
    let info = label("Text Lens   ·   Select part or copy all", 13, true)
    let minus = NSButton(title: "A−", target: self, action: #selector(changeLensSize(_:)))
    minus.tag = -2
    let plus = NSButton(title: "A+", target: self, action: #selector(changeLensSize(_:)))
    plus.tag = 2
    let copy = NSButton(title: "Copy", target: self, action: #selector(copyLens))
    let row = stack([info, NSView(), minus, plus, copy, done])
    let layout = stack([row, sc], true, 10)
    fill(layout, panel.contentView!, 14)
    for v in [row, sc] { v.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true }
    panel.contentView?.layoutSubtreeIfNeeded()
    view.frame = NSRect(origin: .zero, size: sc.contentSize)
    lensWindow = panel
    w.beginSheet(panel)
    panel.makeFirstResponder(view)
    let text = pdf.currentSelection?.string ?? p.string ?? ""
    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      view.string = text
      return
    }
    copy.isEnabled = false
    view.string = "Reading page on this Mac…"
    let b = p.bounds(for: .cropBox)
    let image = p.thumbnail(
      of: b.size.applying(
        .init(scaleX: 2200 / max(b.width, b.height), y: 2200 / max(b.width, b.height))),
      for: .cropBox)
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      view.string = "Unable to read this page."
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      try? VNImageRequestHandler(cgImage: cg).perform([request])
      let result =
        request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        ?? ""
      DispatchQueue.main.async {
        copy.isEnabled = !result.isEmpty
        view.string = result.isEmpty ? "No readable text found." : result
        info.stringValue = "Text Lens    •    Check recognized text before copying"
      }
    }
  }
}
let app = NSApplication.shared
let desk = Desk()
app.delegate = desk
app.setActivationPolicy(.regular)
app.run()
