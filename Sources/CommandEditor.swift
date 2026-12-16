import AppKit
import SwiftUI

// Composition lives in AppKit before a SwiftUI binding sees any text.
final class CommandTextView:NSTextView {
    var prompt="" {didSet{if prompt != oldValue {needsDisplay=true}}}
    var promptVisible:Bool {string.isEmpty && !hasMarkedText()}
    var changed:((CommandTextView)->Void)?
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        (window as? DiveWindow)?.editor=self
    }
    override func draw(_ dirtyRect:NSRect){
        if promptVisible {
            let style=NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let attributes:[NSAttributedString.Key:Any]=[
                .font:CommandEditor.font,.foregroundColor:(textColor ?? .labelColor).withAlphaComponent(0.54),
                .paragraphStyle:style
            ]
            (prompt as NSString).draw(in:visibleRect,withAttributes:attributes)
        }
        super.draw(dirtyRect)
    }
    private func signalChange(){
        needsDisplay=true
        changed?(self)
    }
    override func setMarkedText(_ value:Any,selectedRange:NSRange,replacementRange:NSRange){
        super.setMarkedText(value,selectedRange:selectedRange,replacementRange:replacementRange)
        signalChange()
    }
    override func unmarkText(){
        super.unmarkText()
        signalChange()
    }
    override func didChangeText(){
        super.didChangeText()
        signalChange()
    }
}

// A field editor shared by NSTextField can keep its old wrapping width when
// the borderless window grows. This text view always tracks its own viewport.
struct CommandEditor:NSViewRepresentable {
    @Binding var draft:String
    let color:Color
    let prompt:String
    let locked:Bool
    let resize:(String)->Void
    let submit:()->Void
    static let font=NSFont.systemFont(ofSize:16)
    static var paragraph:NSParagraphStyle {
        let style=NSMutableParagraphStyle()
        style.minimumLineHeight=20
        return style
    }
    static func height(_ draft:String,width:CGFloat)->CGFloat {
        let storage=NSTextStorage(string:draft+"\u{200b}",attributes:[.font:font,.paragraphStyle:paragraph])
        let layout=NSLayoutManager()
        let container=NSTextContainer(size:NSSize(width:max(1,width),height:.greatestFiniteMagnitude))
        container.lineFragmentPadding=0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for:container)
        var index=0,lines=0,bottom:CGFloat=0
        while index<layout.numberOfGlyphs && lines<5 {
            var range=NSRange()
            let line=layout.lineFragmentRect(forGlyphAt:index,effectiveRange:&range)
            bottom=line.maxY
            index=NSMaxRange(range)
            lines+=1
        }
        return max(21,ceil(bottom))
    }
    final class Coordinator:NSObject,NSTextViewDelegate {
        var parent:CommandEditor
        init(_ parent:CommandEditor){self.parent=parent}
        func changed(_ view:CommandTextView){
            if !view.hasMarkedText(),view.string != parent.draft {parent.draft=view.string}
            parent.resize(view.string)
        }
        func textView(_ textView:NSTextView,doCommandBy selector:Selector)->Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)),!textView.hasMarkedText() else{return false}
            if let e=NSApp.currentEvent,e.type == .keyDown,e.isARepeat {return true}
            parent.submit()
            return true
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:100,height:21))
        scroll.drawsBackground=false
        scroll.borderType = .noBorder
        let view=CommandTextView(frame:scroll.contentView.bounds)
        view.changed={ [weak coordinator=context.coordinator] view in coordinator?.changed(view) }
        view.isRichText=false
        view.drawsBackground=false
        view.focusRingType = .none
        view.allowsUndo=true
        view.isAutomaticQuoteSubstitutionEnabled=false
        view.isAutomaticDashSubstitutionEnabled=false
        view.isAutomaticTextReplacementEnabled=false
        view.isAutomaticSpellingCorrectionEnabled=false
        view.isHorizontallyResizable=false
        view.isVerticallyResizable=true
        view.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask=[.width]
        _=view.layoutManager
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding=0
        view.textContainer?.widthTracksTextView=true
        view.setAccessibilityLabel("Command")
        view.defaultParagraphStyle=Self.paragraph
        view.font=Self.font
        view.delegate=context.coordinator
        scroll.documentView=view
        DispatchQueue.main.async {view.window?.makeFirstResponder(view)}
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.parent=self
        guard let view=scroll.documentView as? CommandTextView else{return}
        view.prompt=prompt
        if view.isEditable==locked {view.isEditable = !locked}
        if view.textColor != NSColor(color) {view.textColor=NSColor(color)}
        view.insertionPointColor = .systemBlue
        if view.string != draft && !view.hasMarkedText() {
            view.string=draft
            view.needsDisplay=true
            view.textStorage?.addAttribute(.paragraphStyle,value:Self.paragraph,range:NSRange(location:0,length:draft.utf16.count))
            view.setSelectedRange(NSRange(location:draft.utf16.count,length:0))
            DispatchQueue.main.async {view.scrollRangeToVisible(view.selectedRange())}
        }
    }
}
