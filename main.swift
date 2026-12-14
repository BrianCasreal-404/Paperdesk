import QuartzCore
import Vision
import Cocoa
import PDFKit
import UniformTypeIdentifiers

let types = ["pdf","txt","md","rtf","docx","png","jpg","jpeg","tiff","heic"]
func stack(_ views:[NSView], _ vertical:Bool=false, _ gap:CGFloat=8)->NSStackView {
 let s=NSStackView(views:views)
 s.orientation=vertical ? .vertical : .horizontal
 s.alignment=vertical ? .centerX : .centerY
 s.spacing=gap
 return s
}
func label(_ value:String,_ size:CGFloat=13,_ bold:Bool=false)->NSTextField {
 let l=NSTextField(labelWithString:value)
 l.font = .systemFont(ofSize:size,weight:bold ? .semibold : .regular)
 return l
}
func fill(_ child:NSView,_ parent:NSView,_ inset:CGFloat=0){
 parent.addSubview(child)
 child.translatesAutoresizingMaskIntoConstraints=false
 NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo:parent.leadingAnchor,constant:inset),child.trailingAnchor.constraint(equalTo:parent.trailingAnchor,constant:-inset),child.topAnchor.constraint(equalTo:parent.topAnchor,constant:inset),child.bottomAnchor.constraint(equalTo:parent.bottomAnchor,constant:-inset)])
}
class Reader:PDFView {
 var place:((PDFPage,NSPoint)->Void)?
 var edit:((PDFPage,PDFAnnotation)->Void)?
 var finish:(()->Bool)?
 var report:((String)->Void)?
 var precise=true
 weak var source:PDFPage?
 var anchor=0, edge=0
 var trackingText=false
 func select(_ page:PDFPage,_ start:Int,_ end:Int){
 source=page;anchor=start;edge=end
 let range=NSRange(location:min(start,end),length:abs(end-start))
 guard range.length>0,let selection=page.selection(for:range) else{clearSelection();report?("");return}
 setCurrentSelection(selection,animate:false)
 report?(selection.string ?? "")
 }
 // PDFKit glyph indices can diverge from selection offsets in structured tables.
 weak var indexedPage:PDFPage?
 var hits=[(Int,NSRect)]()
 func hit(_ pg:PDFPage,_ pt:NSPoint)->(Int,NSRect)?{
 if indexedPage !== pg {
 indexedPage=pg;hits.removeAll(keepingCapacity:true)
 let n=(pg.string as NSString?)?.length ?? 0
 if n<16000{
 for i in 0..<n{
 if let b=pg.selection(for:NSRange(location:i,length:1))?.bounds(for:pg),b.width>0,b.height>0{hits.append((i,b))}
 }
 }
 }
 if hits.isEmpty{
 let i=pg.characterIndex(at:pt)
 guard i>=0,i<pg.numberOfCharacters else{return nil}
 return (i,pg.characterBounds(at:i))
 }
 var best:(Int,NSRect)?
 var distance:CGFloat=5
 for (i,b) in hits where pt.y>=b.minY-1 && pt.y<=b.maxY+1{
 let d=max(0,abs(pt.x-b.midX)-b.width/2)+abs(pt.y-b.midY)*0.12
 if d<distance{best=(i,b);distance=d}
 }
 return best
 }
 override func mouseDown(with e:NSEvent){
 trackingText=false
 guard finish?() != false else{return}
 let p=convert(e.locationInWindow,from:nil)
 guard let pg=page(for:p,nearest:false) else{super.mouseDown(with:e);return}
 let pt=convert(p,to:pg)
 if let f=place{f(pg,pt);return}
 if let a=pg.annotations.last(where:{$0.type=="FreeText" && $0.bounds.contains(pt)}) ?? pg.annotation(at:pt){
 if a.type=="FreeText"{edit?(pg,a);return}
 if a.type=="Link" || a.type=="Widget"{super.mouseDown(with:e);return}
 }
 if precise,!e.modifierFlags.contains(.option),let (pos,b)=hit(pg,pt),let str=pg.string as NSString?,pos<str.length {
 let i=pos+(pt.x>b.midX ? 1:0)
 window?.makeFirstResponder(self)
 if e.clickCount>=2 {

 let range=e.clickCount==2 ? NSAttributedString(string:str as String).doubleClick(at:pos) : str.lineRange(for:NSRange(location:pos,length:0))
 select(pg,range.location,NSMaxRange(range))
 }else{select(pg,e.modifierFlags.contains(.shift) && source===pg ? anchor:i,i)}
 trackingText=true
 return
 }
 source=nil;super.mouseDown(with:e)
 }
 override func mouseDragged(with e:NSEvent){
 guard trackingText,let pg=source else{super.mouseDragged(with:e);return}
 let pt=convert(convert(e.locationInWindow,from:nil),to:pg)
 if let (pos,b)=hit(pg,pt){select(pg,anchor,pos+(pt.x>b.midX ? 1:0))}
 }
 override func mouseUp(with e:NSEvent){
 if trackingText{trackingText=false;return}
 super.mouseUp(with:e)
 }
 override func keyDown(with e:NSEvent){
 if e.keyCode==53{place=nil;source=nil;clearSelection();report?("");return}
 if let pg=source,pg.document===document,let str=pg.string as NSString?,[123,124].contains(e.keyCode),!e.modifierFlags.contains(.command){
 let right=e.keyCode==124
 var i=edge
 if e.modifierFlags.contains(.option){i=NSAttributedString(string:str as String).nextWord(from:i,forward:right)}
 else if right && i<str.length{i=NSMaxRange(str.rangeOfComposedCharacterSequence(at:i))}
 else if !right && i>0{i=str.rangeOfComposedCharacterSequence(at:i-1).location}
 select(pg,e.modifierFlags.contains(.shift) ? anchor:i,i)
 return
 }
 super.keyDown(with:e)
 }
}
class Draft:NSTextView{
 var note:PDFAnnotation?
 var dragBox:((NSEvent)->Void)?
 override func resetCursorRects(){
 if note != nil{addCursorRect(bounds,cursor:.openHand)}
 else{super.resetCursorRects();addCursorRect(NSRect(x:0,y:0,width:bounds.width,height:5),cursor:.openHand)}
 }
 override func mouseDown(with event:NSEvent){
 let p=convert(event.locationInWindow,from:nil)
 if note != nil || event.modifierFlags.contains(.option) || p.y<5 || p.x<3 || p.x>bounds.width-5 || p.y>bounds.height-5{
 dragBox?(event);return
 }
 super.mouseDown(with:event)
 }

 var done:(()->Void)?
 var cancel:(()->Void)?
 let history=UndoManager()
 override var undoManager:UndoManager?{history}
 override func keyDown(with e:NSEvent){
 if e.keyCode==53{cancel?();return}
 if e.keyCode==36 && e.modifierFlags.contains(.command){done?();return}
 super.keyDown(with:e)
 }
}
func loadPDF(_ u:URL)->PDFDocument? {
 if u.pathExtension.lowercased()=="pdf" {return PDFDocument(url:u)}
 guard let image=NSImage(contentsOf:u),let page=PDFPage(image:image) else{return nil}
 let d=PDFDocument()
 d.insert(page,at:0)
 return d
}
class Desk:NSObject,NSApplicationDelegate,NSWindowDelegate,NSTextViewDelegate {
 let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1120,height:780),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
 let pdf=Reader(), thumbs=PDFThumbnailView(), editor=NSTextView(), scroll=NSScrollView()
 let area=NSView(), hint=label(""), count=label("",13,true), search=NSSearchField()
 var pdfbar=NSStackView(),textbar=NSStackView(),bar=NSStackView()
 var file:URL?, format="pdf";var dirty=false {didSet{w.isDocumentEdited=dirty}}
 var undoList=[(Data,Int)](),redoList=[(Data,Int)]()
 var actions=[()->Void]()
 var doc:PDFDocument? {pdf.document}
 var index:Int {guard let p=pdf.currentPage,let d=doc else{return 0};return min(d.index(for:p),max(0,d.pageCount-1))}
 func button(_ name:String,_ icon:String="",_ f:@escaping ()->Void)->NSButton{
 let b=NSButton(title:name,target:self,action:#selector(runButton))
 b.tag=actions.count;actions.append(f)
 b.bezelStyle = .rounded
 if !icon.isEmpty {b.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil);b.imagePosition = .imageLeading}
 return b
 }
 @objc func runButton(_ b:NSButton){ if draft != nil && !["Undo","Redo","Done","Cancel","Delete","Duplicate"].contains(b.title) && !commit(){return}
 actions[b.tag]() }
 func menus(){
 let m=NSMenu()
 for (name,items) in [("Paperdesk",[("Quit Paperdesk","q","terminate:")]),("File",[("New Note","n","newNote"),("Open…","o","choose"),("Save","s","saveFile"),("Save Copy…","S","copyFile"),("Close","w","performClose:")]),("Edit",[("Undo","z","back"),("Redo","Z","forwardEdit"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:"),("Find","f","focusFind")])] {
 let sub=NSMenu(title:name);m.addItem(withTitle:name,action:nil,keyEquivalent:"").submenu=sub
 for (title,key,sel) in items{
 let item=sub.addItem(withTitle:title,action:NSSelectorFromString(sel),keyEquivalent:key.lowercased())
 item.keyEquivalentModifierMask = key==key.uppercased() ? [.command,.shift] : [.command]
 if !sel.contains(":"){item.target=self}
 }
 }
 NSApp.mainMenu=m
 }
 func applicationWillFinishLaunching(_ n:Notification){
 menus()
 w.delegate=self;w.isReleasedWhenClosed=false;w.minSize=NSSize(width:970,height:550);w.center()
 search.placeholderString="Find in document";search.widthAnchor.constraint(equalToConstant:185).isActive=true
 search.target=self;search.action=#selector(findNext);search.sendsWholeSearchString=true
 bar=stack([button("Open","folder"){self.choose()},button("New Note","square.and.pencil"){self.newNote()},button("Save","square.and.arrow.down"){self.saveFile()},button("Save Copy"){self.copyFile()},NSView(),button("Undo","arrow.uturn.backward"){self.back()},button("Redo","arrow.uturn.forward"){self.forwardEdit()},search,button("Next"){self.findNext()}])
 pdfbar=stack([button("Pages","sidebar.left"){self.thumbs.isHidden.toggle()},button("","chevron.left"){self.pdf.goToPreviousPage(nil)},count,button("","chevron.right"){self.pdf.goToNextPage(nil)},button("−"){self.pdf.zoomOut(nil)},button("+"){self.pdf.zoomIn(nil)},button("Fit"){self.fitPage()},NSView(),button("Highlight","highlighter"){self.highlight()},button("Add Text","textformat"){self.arm()},button("Rotate","rotate.right"){self.rotate()},button("Insert","doc.badge.plus"){self.insert()},button("Move"){self.movePage()},button("Delete Page"){self.removePage()}],false,5)
 textbar=stack([button("Bold","bold"){self.style(.boldFontMask)},button("Italic","italic"){self.style(.italicFontMask)},button("Underline","underline"){self.editor.underline(nil)},button("Fonts"){self.w.makeFirstResponder(self.editor);NSFontManager.shared.orderFrontFontPanel(nil)},NSView()])
 hint.textColor = .secondaryLabelColor;hint.lineBreakMode = .byTruncatingTail;hint.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
 tools=makeTools()
 pdf.edit={ [weak self] p,a in self?.begin(p,.zero,a) }
 pdf.finish={ [weak self] in self?.commit() ?? true }
 pdf.report={ [weak self] text in self?.hint.stringValue=text.isEmpty ? "Drag to select • Shift + arrows for letters • Option + Shift + arrows for words" : "\(text.count) \(text.count==1 ? "character":"characters")   •   "+text.replacingOccurrences(of:"\n",with:" ") }
 let root=stack([bar,pdfbar,tools,textbar,area,hint],true,10)
 fill(root,w.contentView!,14)
 for v in [bar,pdfbar,tools,textbar,area]{v.widthAnchor.constraint(equalTo:root.widthAnchor).isActive=true}
 pdf.autoScales=true;pdf.displayMode = .singlePageContinuous;pdf.backgroundColor = .underPageBackgroundColor
 thumbs.pdfView=pdf;thumbs.thumbnailSize=NSSize(width:108,height:140);thumbs.widthAnchor.constraint(equalToConstant:155).isActive=true
 NotificationCenter.default.addObserver(self,selector:#selector(updateCount),name:.PDFViewPageChanged,object:pdf)
 for name in [Notification.Name.PDFViewScaleChanged,.PDFViewVisiblePagesChanged,.PDFViewDocumentChanged]{
 NotificationCenter.default.addObserver(self,selector:#selector(scheduleRefresh),name:name,object:pdf)
 }
 editor.isRichText=true;editor.allowsUndo=true;editor.textContainerInset=NSSize(width:36,height:28)
 editor.isVerticallyResizable=true;editor.isHorizontallyResizable=false;editor.autoresizingMask=[.width];editor.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
 editor.textContainer?.widthTracksTextView=true;editor.delegate=self
 scroll.hasVerticalScroller=true;scroll.documentView=editor;scroll.borderType = .bezelBorder
 home()
 }
 func applicationDidFinishLaunching(_ n:Notification){w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
 func home(){
 tools.isHidden=true;w.title="Paperdesk";bar.isHidden=true;pdfbar.isHidden=true;textbar.isHidden=true
 let logo=NSImageView(image:NSImage(systemSymbolName:"doc.on.doc.fill",accessibilityDescription:nil)!.withSymbolConfiguration(.init(pointSize:52,weight:.medium))!)
 logo.contentTintColor = .systemTeal
 let open=button("Open Document","folder"){self.choose()};open.controlSize = .large;open.keyEquivalent="\r"
 let welcome=stack([logo,label("Paperdesk",36,true),label("Read, mark up and rearrange PDFs, or start a new note.",16),stack([open,button("New Note"){self.newNote()}])],true,20)
 area.addSubview(welcome);welcome.translatesAutoresizingMaskIntoConstraints=false
 NSLayoutConstraint.activate([welcome.centerXAnchor.constraint(equalTo:area.centerXAnchor),welcome.centerYAnchor.constraint(equalTo:area.centerYAnchor)])
 hint.stringValue="PDF   •   Word import   •   Rich text   •   Plain text   •   Markdown   •   Images"
 }
 func alert(_ title:String,_ info:String="",_ buttons:[String]=["OK"],_ view:NSView?=nil)->Int{
 let a=NSAlert();a.messageText=title;a.informativeText=info;a.accessoryView=view
 for b in buttons{a.addButton(withTitle:b)}
 if let v=view {a.window.initialFirstResponder=v}
 return a.runModal().rawValue-1000
 }
 func confirm()->Bool{
 guard commit() else{return false};if !dirty{return true}
 switch alert("Save your changes?",w.title,["Save","Cancel","Discard Changes"]){case 0:return save(false);case 2:return true;default:return false}
 }
 func windowShouldClose(_ sender:NSWindow)->Bool{confirm()}
 func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
 func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{!w.isVisible || confirm() ? .terminateNow : .terminateCancel}
 func application(_ sender:NSApplication,openFile filename:String)->Bool{open(URL(fileURLWithPath:filename))}
 func pick(_ exts:[String])->URL?{
 let p=NSOpenPanel();p.allowedContentTypes=exts.compactMap{UTType(filenameExtension:$0)}
 return p.runModal() == .OK ? p.url : nil
 }
 @objc func choose(){if let u=pick(types){_=open(u)}}
 @objc func newNote(){if confirm(){show(nil,nil,"rtf",NSAttributedString(string:""))}}
 func open(_ u:URL)->Bool{
 guard confirm() else{return false}
 let ext=u.pathExtension.lowercased()
 do{
 if ["txt","md","rtf","docx"].contains(ext){
 let t:NSAttributedString
 if ["txt","md"].contains(ext){t=NSAttributedString(string:try String(contentsOf:u,encoding:.utf8),attributes:[.font:NSFont.systemFont(ofSize:16)])}
 else{t=try NSAttributedString(url:u,options:[.documentType:ext=="docx" ? NSAttributedString.DocumentType.officeOpenXML : .rtf],documentAttributes:nil)}
 show(nil,ext=="docx" ? nil:u,ext=="docx" ? "rtf":ext,t)
 if ext=="docx"{hint.stringValue="Word import • Check formatting before saving as RTF. Complex layouts and images may change."}
 }else{
 guard let d=loadPDF(u), !d.isLocked,d.pageCount>0 else{throw CocoaError(.fileReadCorruptFile)}
 show(d,ext=="pdf" ? u:nil,"pdf",nil)
 }
 return true
 }catch{_=alert("Couldn’t open this document","Check the file format and whether the document is password protected.");return false}
 }
 func show(_ d:PDFDocument?,_ url:URL?,_ ext:String,_ t:NSAttributedString?){
 clearOverlays();thumbs.pdfView=nil;area.subviews.forEach{$0.removeFromSuperview()};pdf.place=nil;pdf.document=d;thumbs.pdfView=pdf
 undoList=[];redoList=[];file=url;format=ext;search.stringValue=""
 lensWindow?.close();pdf.source=nil;tools.isHidden=d==nil;bar.isHidden=false;pdfbar.isHidden=d==nil;textbar.isHidden=d != nil || ext != "rtf"
 w.title=url?.lastPathComponent ?? "Untitled."+ext
 if let t=t{
 fill(scroll,area);area.layoutSubtreeIfNeeded()
 editor.frame=NSRect(origin:.zero,size:scroll.contentSize)
 editor.isRichText=ext=="rtf";editor.textStorage?.setAttributedString(t);editor.setSelectedRange(NSRange(location:0,length:0))
 if t.length==0{editor.font = .systemFont(ofSize:16)}
 w.makeFirstResponder(editor);editor.undoManager?.removeAllActions()
 hint.stringValue=ext=="rtf" ? "Rich text • Select text to change its style." : "Plain text • UTF-8"
 }else{
 let split=stack([thumbs,pdf],false,8);fill(split,area)
 for v in [thumbs,pdf]{v.heightAnchor.constraint(equalTo:split.heightAnchor).isActive=true}
 area.layoutSubtreeIfNeeded();pdf.autoScales=true;updateCount();w.makeFirstResponder(pdf)
 hint.stringValue="Drag to select letters • Double-click a word • Text Lens reads scans"
 }
 dirty=false
 }
 func textDidChange(_ notification:Notification){if let t=notification.object as? Draft,t===draft{layoutDraft();return};dirty=true;hint.stringValue="Unsaved changes"}
 func style(_ mask:NSFontTraitMask){
 w.makeFirstResponder(editor)
 let r=editor.selectedRange()
 let f=(r.length>0 ? editor.textStorage?.attribute(.font,at:r.location,effectiveRange:nil) : editor.typingAttributes[.font]) as? NSFont ?? .systemFont(ofSize:16)
 let fm=NSFontManager.shared
 let remove=fm.traits(of:f).contains(mask)
 func change(_ font:NSFont)->NSFont{remove ? fm.convert(font,toNotHaveTrait:mask) : fm.convert(font,toHaveTrait:mask)}
 if r.length==0{editor.typingAttributes[.font]=change(f);return}
 let value=NSMutableAttributedString(attributedString:editor.attributedString().attributedSubstring(from:r))
 value.enumerateAttribute(.font,in:NSRange(location:0,length:value.length)){v,range,_ in
 value.addAttribute(.font,value:change(v as? NSFont ?? f),range:range)
 }
 editor.insertText(value,replacementRange:r);editor.setSelectedRange(r);dirty=true
 }
 @objc func saveFile(){_=save(false)}
 @objc func copyFile(){_=save(true)}
 func save(_ copy:Bool)->Bool{
 guard commit() else{return false};if bar.isHidden{return false}
 var target=copy ? nil:file
 if target==nil{
 let p=NSSavePanel();p.allowedContentTypes=[UTType(filenameExtension:format)!]
 p.nameFieldStringValue=(file?.deletingPathExtension().lastPathComponent ?? "Untitled")+(copy ? " Copy":"")+"."+format
 guard p.runModal() == .OK else{return false};target=p.url
 }
 guard let u=target else{return false}
 if copy,let original=file,u.standardizedFileURL==original.standardizedFileURL{_=alert("Choose a different name for the copy");return false}
 do{
 let data:Data
 if let d=doc{guard let bytes=serialized(d) else{throw CocoaError(.fileWriteUnknown)};data=bytes}
 else if format=="rtf"{data=try editor.attributedString().data(from:NSRange(location:0,length:editor.attributedString().length),documentAttributes:[.documentType:NSAttributedString.DocumentType.rtf])}
 else{data=Data(editor.string.utf8)}
 try data.write(to:u,options:.atomic)
 if !copy{file=u;dirty=false;w.title=u.lastPathComponent}
 hint.stringValue="Saved "+u.lastPathComponent;return true
 }catch{_=alert("Couldn’t save",error.localizedDescription);return false}
 }
 @objc func updateCount(){scheduleRefresh();count.stringValue="\(index+1) / \(doc?.pageCount ?? 0)"}
 @objc func focusFind(){w.makeFirstResponder(search)}
 @objc func findNext(){
 guard commit() else{return};pdf.source=nil;let q=search.stringValue
 guard !q.isEmpty else{return}
 if let d=doc{
 if let s=d.findString(q,fromSelection:pdf.currentSelection,withOptions:.caseInsensitive) ?? d.findString(q,fromSelection:nil,withOptions:.caseInsensitive){
 pdf.setCurrentSelection(s,animate:false);pdf.go(to:s);hint.stringValue="Found “"+q+"”";return
 }
 }else{
 hint.stringValue="Found “"+q+"”";let str=editor.string as NSString,start=NSMaxRange(editor.selectedRange())
 var r=str.range(of:q,options:.caseInsensitive,range:NSRange(location:start,length:str.length-start))
 if r.location==NSNotFound{r=str.range(of:q,options:.caseInsensitive)}
 if r.location != NSNotFound{w.makeFirstResponder(editor);editor.setSelectedRange(r);editor.scrollRangeToVisible(r);return}
 }
 hint.stringValue="No matches for “"+q+"”"
 }
 func checkpoint(comment:Bool=false)->Bool{
 guard let d=doc,(comment ? d.allowsCommenting : d.allowsDocumentChanges),let data=serialized(d) else{_=alert("Editing unavailable");return false}
 undoList.append((data,index));while undoList.count>1 && (undoList.count>15 || undoList.reduce(0,{$0+$1.0.count})>128*1024*1024){undoList.removeFirst()}
 redoList=[];dirty=true;pdf.place=nil;return true
 }
 func restore(_ redo:Bool){
 if let t=draft{if redo{t.history.redo()}else{t.history.undo()};return}
 if let field=search.currentEditor(),w.firstResponder === field {
 if redo{field.undoManager?.redo()}else{field.undoManager?.undo()}
 return
 }
 guard let d=doc else{if redo{editor.undoManager?.redo()}else{editor.undoManager?.undo()};return}
 guard let item=redo ? redoList.last:undoList.last,let old=PDFDocument(data:item.0),let data=serialized(d) else{return}
 if redo{undoList.append((data,index));redoList.removeLast()}else{redoList.append((data,index));undoList.removeLast()}
 pdf.source=nil;pdf.place=nil;clearOverlays();thumbs.pdfView=nil;pdf.document=old;thumbs.pdfView=pdf;go(item.1);dirty=true;hint.stringValue=redo ? "Edit restored":"Edit undone"
 }
 @objc func back(){restore(false)}
 @objc func forwardEdit(){restore(true)}
 func go(_ i:Int){if let p=doc?.page(at:i){pdf.go(to:p)};updateCount()}
 func fitPage(){
 guard let p=pdf.currentPage else{return}
 pdf.layoutSubtreeIfNeeded()
 let page=pdf.convert(p.bounds(for:pdf.displayBox),from:p)
 guard page.width>0,page.height>0 else{return}
 let factor=pdf.scaleFactor*min((pdf.bounds.width-32)/page.width,(pdf.bounds.height-32)/page.height)
 pdf.autoScales=false
 pdf.scaleFactor=factor
 pdf.go(to:p)
 }
 func rotate(){guard let p=pdf.currentPage,checkpoint() else{return};let i=index;p.rotation=(p.rotation+90)%360;pdf.layoutDocumentView();go(i);fitPage();hint.stringValue="Page rotated"}
 func movePage(){
 guard let d=doc,let p=pdf.currentPage else{return}
 let field=NSTextField(frame:NSRect(x:0,y:0,width:150,height:26))
 field.integerValue=index+1
 guard alert("Move page to position","Enter a number from 1 to "+String(d.pageCount),["Move","Cancel"],field)==0 else{return}
 guard let dest=Int(field.stringValue), (1...d.pageCount).contains(dest) else{hint.stringValue="Enter a valid page number.";return}
 guard dest != index+1,checkpoint() else{return}
 d.removePage(at:index);d.insert(p,at:dest-1);pdf.layoutDocumentView();go(dest-1);hint.stringValue="Page moved"
 }
 func removePage(){
 guard let d=doc,d.pageCount>1 else{_=alert("Keep at least one page");return}
 let i=index
 guard alert("Delete page \(i+1)?","You can undo this change.",["Cancel","Delete"])==1,checkpoint() else{return}
 d.removePage(at:i);pdf.layoutDocumentView();go(min(i,d.pageCount-1));hint.stringValue="Page deleted"
 }
 func insert(){
 guard let d=doc,let u=pick(["pdf","png","jpg","jpeg","heic","tiff"]) else{return}
 guard let other=loadPDF(u),!other.isLocked,other.pageCount>0 else{_=alert("Couldn’t insert this file");return}
 guard checkpoint() else{return}
 let i=index+1
 for j in (0..<other.pageCount).reversed(){if let p=other.page(at:j)?.copy() as? PDFPage{d.insert(p,at:i)}}
 pdf.layoutDocumentView();go(i);hint.stringValue="Inserted "+u.lastPathComponent
 }
 func highlight(){
 guard let s=pdf.currentSelection,!(s.string ?? "").isEmpty else{hint.stringValue="Drag across PDF text first, then click Highlight.";return}
 guard checkpoint(comment:true) else{return}
 for line in s.selectionsByLine(){for p in line.pages{
 let a=PDFAnnotation(bounds:line.bounds(for:p),forType:.highlight,withProperties:nil)
 a.color = .yellow;p.addAnnotation(a)
 }}
 pdf.clearSelection();hint.stringValue="Highlighted selection"
 }
 let swatch=NSColorWell()
 var live=[ObjectIdentifier:Draft]()
 var refreshPending=false
 var moving=false
 var lastAdded:PDFAnnotation?
 func noteFont(_ a:PDFAnnotation)->NSFont{
 if let settings=a.value(forAnnotationKey:PDFAnnotationKey(rawValue:"/PaperdeskFont")) as? [NSNumber],settings.count==2,(1...512).contains(settings[0].doubleValue),
 let f=NSFont(name:settings[1].boolValue ? "Helvetica-Bold":"Helvetica",size:settings[0].doubleValue){return f}
 return a.font ?? NSFont.systemFont(ofSize:15)
 }
 func noteColor(_ a:PDFAnnotation)->NSColor{
 if let rgb=a.value(forAnnotationKey:PDFAnnotationKey(rawValue:"/PaperdeskRGB")) as? [NSNumber],rgb.count==3{
 return NSColor(srgbRed:rgb[0].doubleValue,green:rgb[1].doubleValue,blue:rgb[2].doubleValue,alpha:1)
 }
 return a.fontColor ?? .black
 }
 func scale(_ p:PDFPage)->CGFloat{
 let b=p.bounds(for:pdf.displayBox)
 let r=pdf.convert(b,from:p)
 return (pdf.documentView?.convert(r,from:pdf).width ?? r.width)/max(1,p.rotation%180==0 ? b.width:b.height)
 }
 func serialized(_ d:PDFDocument)->Data?{
 let notes=live.values.compactMap{$0.note}.filter{!$0.shouldDisplay}
 for a in notes{a.shouldDisplay=true}
 defer{for a in notes{a.shouldDisplay=false}}
 return d.dataRepresentation()
 }
 func clearOverlays(){
 for v in live.values{v.note?.shouldDisplay=true;v.removeFromSuperview()}
 live.removeAll()
 }
 @objc func scheduleRefresh(){
 guard !refreshPending else{return}
 refreshPending=true
 DispatchQueue.main.async{[weak self] in
 guard let self=self else{return}
 self.refreshPending=false;self.refresh()
 }
 }
 func windowDidResize(_ notification:Notification){scheduleRefresh()}
 func refresh(){
 guard let host=pdf.documentView,doc != nil,!moving else{return}
 var keep=Set<ObjectIdentifier>()
 var pages=pdf.visiblePages
 if let current=pdf.currentPage,!pages.contains(where:{$0===current}){pages.append(current)}
 for p in pages{
 for a in p.annotations where a.type=="FreeText" && (a.userName=="Paperdesk" || (a.font?.familyName=="Helvetica" && a.alignment == .left && a.shouldDisplay && a.shouldPrint) || a===original || live[ObjectIdentifier(a)] != nil){
 let id=ObjectIdentifier(a)
 if !a.shouldDisplay && live[id]==nil{continue}
 keep.insert(id)
 let v=live[id] ?? Draft(frame:.zero)
 if live[id]==nil{
 v.note=a;v.isEditable=false;v.isSelectable=false;v.drawsBackground=false
 v.isVerticallyResizable=false;v.isHorizontallyResizable=false
 v.wantsLayer=true
 v.toolTip="Drag to move • Click to edit"
 v.dragBox={ [weak self,weak v] event in if let v=v{self?.moveBox(v,event)} }
 live[id]=v
 }
 if v.superview !== host{host.addSubview(v)}
 if a.shouldDisplay{a.shouldDisplay=false}
 v.isHidden=a===original
 let rect=host.convert(pdf.convert(a.bounds,from:p),from:pdf)
 if v.frame != rect{v.frame=rect}
 let font=noteFont(a)
 let f=NSFontManager.shared.convert(font,toSize:font.pointSize*scale(p))
 if v.string != a.contents{v.string=a.contents ?? ""}
 if v.font != f{v.font=f}
 v.textColor=noteColor(a)
 v.textContainerInset = .zero;v.textContainer?.lineFragmentPadding=0
 v.textContainer?.widthTracksTextView=true
 if a===lastAdded{animate(v);lastAdded=nil}
 }
 }
 for id in Array(live.keys) where !keep.contains(id){
 if let v=live.removeValue(forKey:id){v.note?.shouldDisplay=true;v.removeFromSuperview()}
 }
 if let t=draft{
 if t.superview !== host{host.addSubview(t)}
 layoutDraft()
 }
 }
 func animate(_ view:NSView){
 guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else{return}
 let flash=CABasicAnimation(keyPath:"opacity")
 flash.fromValue=0.45;flash.toValue=1;flash.duration=0.18
 view.layer?.add(flash,forKey:"appear")
 let glow=CAKeyframeAnimation(keyPath:"borderWidth")
 glow.values=[1.5,1.5,0];glow.duration=0.45
 view.layer?.borderColor=NSColor.systemTeal.cgColor
 if view !== draft{view.layer?.add(glow,forKey:"confirm")}
 }
 func moveBox(_ v:Draft,_ event:NSEvent){
 guard let host=v.superview,let p=v.note?.page ?? draftPage else{return}
 if v !== draft && !commit(){return}
 if v.note != nil && p.document?.allowsCommenting != true{return}
 let area=host.convert(pdf.convert(p.bounds(for:pdf.displayBox),from:p),from:pdf)
 let start=host.convert(event.locationInWindow,from:nil),initial=v.frame
 moving=true
 var changed=false
 NSCursor.closedHand.push()
 while let e=w.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]){
 let pt=host.convert(e.locationInWindow,from:nil)
 var dx=pt.x-start.x,dy=pt.y-start.y
 if !changed && hypot(dx,dy)<2{if e.type == .leftMouseUp{break};continue}
 if e.modifierFlags.contains(.shift){if abs(dx)>abs(dy){dy=0}else{dx=0}}
 changed=true
 v.setFrameOrigin(NSPoint(x:max(area.minX,min(area.maxX-initial.width,initial.minX+dx)),y:max(area.minY,min(area.maxY-initial.height,initial.minY+dy))))
 if e.type == .leftMouseUp{break}
 }
 NSCursor.pop();moving=false
 if let a=v.note{
 if !changed{begin(p,.zero,a);return}
 guard checkpoint(comment:true) else{v.frame=initial;return}
 a.bounds=pdf.convert(host.convert(v.frame,to:pdf),to:p)
 animate(v);hint.stringValue="Text moved • ⌘Z to undo"
 }else{
 let rect=host.convert(v.frame,to:pdf)
 origin=pdf.convert(NSPoint(x:rect.minX,y:pdf.isFlipped ? rect.minY:rect.maxY),to:p)
 w.makeFirstResponder(v)
 }
 refresh()
 }
 func duplicate(){
 guard let t=draft,let p=draftPage,!t.string.isEmpty else{hint.stringValue="Click a text box first to duplicate it.";return}
 let text=t.string,pt=pdf.convert(origin,from:p),step=pdf.convert(t.bounds,from:t).height+6
 guard commit() else{return}
 begin(p,pdf.convert(NSPoint(x:pt.x+16,y:pt.y+(pdf.isFlipped ? step:-step)),to:p),nil)
 draft?.string=text;layoutDraft();draft?.selectAll(nil)
 }
 let size=NSPopUpButton(),ink=NSPopUpButton(),weight=NSButton(checkboxWithTitle:"Bold",target:nil,action:nil)
 let colors:[NSColor]=[.black,.darkGray,.gray,.white,.systemRed,.systemOrange,.systemYellow,.systemGreen,.systemMint,.systemTeal,.systemCyan,.systemBlue,.systemIndigo,.systemPurple,.systemPink,.brown]
 var draft:Draft?,original:PDFAnnotation?,draftPage:PDFPage?
 var origin=NSPoint.zero
 var tools=NSView(),lensWindow:NSPanel?
 var selectedColor:NSColor?
 var currentFont:NSFont {
 let pts=CGFloat(Int(size.titleOfSelectedItem ?? "") ?? 15)
 return NSFont(name:weight.state == .on ? "Helvetica-Bold":"Helvetica",size:pts) ?? .systemFont(ofSize:pts)
 }
 var currentInk:NSColor {selectedColor ?? colors[min(colors.count-1,max(0,ink.indexOfSelectedItem))]}
 func makeTools()->NSView{
 size.addItems(withTitles:["9","11","12","14","15","16","18","20","24","28","32","40","48","64"])
 size.selectItem(withTitle:"15")
 ink.addItems(withTitles:["Black","Graphite","Gray","White","Red","Orange","Yellow","Green","Mint","Teal","Cyan","Blue","Indigo","Purple","Pink","Brown","Custom"])
 swatch.color = .black;swatch.target=self;swatch.action=#selector(restyle(_:));swatch.toolTip="Choose a custom text color"
 swatch.widthAnchor.constraint(equalToConstant:44).isActive=true
 for c in [size,ink,weight] as [NSControl]{c.target=self;c.action=#selector(restyle(_:))}
 let precise=NSButton(checkboxWithTitle:"Precise selection",target:self,action:#selector(setPrecision(_:)))
 precise.state = .on
 let row=stack([precise,button("Text Lens","text.viewfinder"){self.lens()},NSView(),size,ink,swatch,weight,button("Duplicate","plus.square.on.square"){self.duplicate()},button("Delete"){self.deleteNote()},button("Cancel"){self.cancelNote()},button("Done","checkmark"){_=self.commit()}],false,6)
 let shell=NSView()
 if #available(macOS 26.0,*) {
 let glass=NSGlassEffectView()
 glass.cornerRadius=20;glass.contentView=shell
 fill(row,shell,9)
 glass.heightAnchor.constraint(equalToConstant:46).isActive=true
 return glass
 }
 fill(row,shell,9);return shell
 }
 @objc func setPrecision(_ b:NSButton){pdf.precise=b.state == .on;pdf.source=nil;pdf.clearSelection();w.makeFirstResponder(pdf)}
 @objc func restyle(_ c:NSControl){if c===ink{
 if ink.indexOfSelectedItem==colors.count{selectedColor=swatch.color;swatch.activate(true)}
 else{selectedColor=nil;swatch.color=currentInk}
 }else if c===swatch{selectedColor=swatch.color.usingColorSpace(.sRGB) ?? swatch.color;ink.selectItem(at:colors.count)}
 layoutDraft();if let t=draft{w.makeFirstResponder(t)}}
 func arm(){
 if pdf.place != nil{cancelNote();return}
 guard commit() else{return}
 pdf.source=nil;pdf.clearSelection();w.makeFirstResponder(pdf)
 hint.stringValue="Click a page to type. Press Escape to cancel."
 pdf.place={ [weak self] p,pt in self?.begin(p,pt,nil) }
 }
 func begin(_ p:PDFPage,_ pt:NSPoint,_ a:PDFAnnotation?){
 guard let host=pdf.documentView,doc?.allowsCommenting==true else{hint.stringValue="This page does not allow comments.";return}
 pdf.place=nil;pdf.clearSelection();pdf.source=nil
 draftPage=p;original=a;origin=pt
 if let a=a{
 let rect=pdf.convert(a.bounds,from:p)
 origin=pdf.convert(NSPoint(x:rect.minX,y:pdf.isFlipped ? rect.minY:rect.maxY),to:p)
 do{let f=noteFont(a)
 let n=String(Int(f.pointSize.rounded()))
 if size.item(withTitle:n)==nil{size.addItem(withTitle:n)}
 size.selectItem(withTitle:n)
 weight.state=NSFontManager.shared.traits(of:f).contains(.boldFontMask) ? .on:.off
 }
 selectedColor=noteColor(a)
 swatch.color=noteColor(a);ink.selectItem(at:colors.firstIndex(where:{$0==noteColor(a)}) ?? colors.count)
 }
 let t=Draft(frame:NSRect(x:0,y:0,width:260,height:60))
 t.isRichText=false;t.allowsUndo=true;t.textContainerInset = .zero;t.textContainer?.lineFragmentPadding=0
 t.dragBox={ [weak self,weak t] e in if let t=t{self?.moveBox(t,e)} }
 t.isVerticallyResizable=false;t.isHorizontallyResizable=false;t.textContainer?.widthTracksTextView=true
 t.wantsLayer=true;t.layer?.borderWidth=1;t.layer?.borderColor=NSColor.systemTeal.cgColor
 t.done={ [weak self] in _=self?.commit() };t.cancel={ [weak self] in self?.cancelNote() };t.string=a?.contents ?? "";t.delegate=self;draft=t
 refresh();host.addSubview(t);layoutDraft();animate(t);w.makeFirstResponder(t)
 t.setSelectedRange(NSRange(location:(t.string as NSString).length,length:0))
 hint.stringValue="Drag the border or Option-drag to move • ⌘Return applies • Esc cancels"
 }
 func layoutDraft(){
 guard let t=draft,let p=draftPage,let host=t.superview else{return}
 let s=scale(p)
 let font=NSFontManager.shared.convert(currentFont,toSize:currentFont.pointSize*s)
 t.font=font;t.textColor=currentInk;t.backgroundColor=(currentInk.usingColorSpace(.deviceGray)?.whiteComponent ?? 0)>0.75 ? .darkGray:.white
 let page=host.convert(pdf.convert(p.bounds(for:pdf.displayBox),from:p),from:pdf)
 let pt=host.convert(pdf.convert(origin,from:p),from:pdf)
 let natural=(t.string as NSString).size(withAttributes:[.font:currentFont])
 let width=min(page.width,max(t.string.isEmpty ? 140:42,(ceil(natural.width)+14)*s))
 let h=(t.string+" ").boundingRect(with:NSSize(width:max(1,width-4),height:100000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:font]).height
 let height=min(page.height,max(22,(ceil(natural.height*1.12)+6)*s,ceil(h)+5))
 t.frame=NSRect(x:max(page.minX,min(pt.x,page.maxX-width)),y:max(page.minY,min(host.isFlipped ? pt.y:pt.y-height,page.maxY-height)),width:width,height:height)
 }
 func cancelNote(){
 pdf.place=nil;draft?.removeFromSuperview();draft=nil;draftPage=nil;original=nil;refresh()
 w.makeFirstResponder(pdf);hint.stringValue="Drag across letters • Double-click a word • Click added text to edit"
 }
 func deleteNote(){
 guard let a=original,let p=draftPage else{cancelNote();return}
 guard checkpoint(comment:true) else{return}
 p.removeAnnotation(a);cancelNote();hint.stringValue="Text deleted • Undo to restore"
 }
 @discardableResult func commit()->Bool{
 guard let t=draft,let p=draftPage,let host=t.superview else{return true}
 let value=t.string
 if value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{cancelNote();return true}
 
 let s=scale(p)
 let visible=host.convert(t.frame,to:pdf)
 let rect=pdf.convert(visible,to:p)
 if let a=original,a.userName=="Paperdesk",a.contents==value,noteFont(a)==currentFont,noteColor(a)==currentInk,abs(a.bounds.minX-rect.minX)<0.01,abs(a.bounds.minY-rect.minY)<0.01{cancelNote();return true}
 let page=host.convert(pdf.convert(p.bounds(for:pdf.displayBox),from:p),from:pdf)
 let width=min(page.width/s,max(1,t.frame.width/s))
 let textHeight=(value as NSString).boundingRect(with:NSSize(width:max(1,width-12),height:100000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:currentFont]).height
 if textHeight*1.1+8>page.height/s{_=alert("Text exceeds the page","Reduce the font size or split the note.");return false}
 guard checkpoint(comment:true) else{return false}
 let a=PDFAnnotation(bounds:rect,forType:.freeText,withProperties:nil)
 a.userName="Paperdesk";a.font=currentFont;a.fontColor=currentInk.usingColorSpace(.sRGB) ?? currentInk;a.color = .clear;a.contents=value
 a.setValue([currentFont.pointSize,weight.state == .on ? CGFloat(1):CGFloat(0)],forAnnotationKey:PDFAnnotationKey(rawValue:"/PaperdeskFont"))
 if let c=currentInk.usingColorSpace(.sRGB){
 a.setValue([c.redComponent,c.greenComponent,c.blueComponent],forAnnotationKey:PDFAnnotationKey(rawValue:"/PaperdeskRGB"))
 }
 if let old=original{p.removeAnnotation(old)}
 p.addAnnotation(a);lastAdded=a;cancelNote()
 hint.stringValue="Drag text to move • Click to edit • Hold Shift to move straight"
 return true
 }
 @objc func closeLens(){if let panel=lensWindow{w.endSheet(panel);lensWindow=nil}}
 func lens(){
 guard commit(),let p=pdf.currentPage else{return}
 let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:650,height:460),styleMask:[.titled],backing:.buffered,defer:false)
 panel.title="Text Lens • Page \(index+1)";panel.isReleasedWhenClosed=false
 let view=NSTextView();view.isEditable=false;view.isSelectable=true;view.font = .systemFont(ofSize:18)
 view.textContainerInset=NSSize(width:16,height:16);view.autoresizingMask=[.width];view.isVerticallyResizable=true
 view.textContainer?.widthTracksTextView=true
 let sc=NSScrollView();sc.hasVerticalScroller=true;sc.documentView=view
 let done=NSButton(title:"Done",target:self,action:#selector(closeLens))
 done.keyEquivalent="\u{1b}"
 let info=label("Text Lens    •    Select text and press ⌘C to copy",13,true)
 let row=stack([info,NSView(),done])
 let layout=stack([row,sc],true,10)
 fill(layout,panel.contentView!,14)
 for v in [row,sc]{v.widthAnchor.constraint(equalTo:layout.widthAnchor).isActive=true}
 panel.contentView?.layoutSubtreeIfNeeded()
 view.frame=NSRect(origin:.zero,size:sc.contentSize)
 lensWindow=panel;w.beginSheet(panel);panel.makeFirstResponder(view)
 let text=pdf.currentSelection?.string ?? p.string ?? ""
 if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{view.string=text;return}
 view.string="Reading page on this Mac…"
 let b=p.bounds(for:.cropBox)
 let image=p.thumbnail(of:b.size.applying(.init(scaleX:2200/max(b.width,b.height),y:2200/max(b.width,b.height))),for:.cropBox)
 guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else{view.string="Unable to read this page.";return}
 DispatchQueue.global(qos:.userInitiated).async {
 let request=VNRecognizeTextRequest()
 request.recognitionLevel = .accurate
 try? VNImageRequestHandler(cgImage:cg).perform([request])
 let result=request.results?.compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n") ?? ""
 DispatchQueue.main.async{view.string=result.isEmpty ? "No readable text found.":result;info.stringValue="Text Lens    •    Check recognized text before copying"}
 }
 }
}
let app=NSApplication.shared
let desk=Desk()
app.delegate=desk
app.setActivationPolicy(.regular)
app.run()
