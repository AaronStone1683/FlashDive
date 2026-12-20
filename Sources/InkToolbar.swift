import SwiftUI

private struct InkButtonStyle:ButtonStyle {
    let selected:Bool
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration c:Configuration)->some View{
        c.label.font(.system(size:15,weight:.medium))
            .frame(width:31,height:32)
            .contentShape(Rectangle())
            .foregroundStyle(.white.opacity(enabled ? 1:0.32))
            .background(.white.opacity(c.isPressed ? 0.25:selected ? 0.16:0),in:RoundedRectangle(cornerRadius:9))
    }
}

struct InkToolbar:View {
    @ObservedObject var ink:ScreenInk
    private var separator:some View {Capsule().fill(.white.opacity(0.18)).frame(width:1,height:22).padding(.horizontal,4)}
    private var tools:some View {
        HStack(spacing:2){
            ForEach(InkTool.allCases,id:\.self){ tool in
                Button{ink.tool=tool}label:{Image(systemName:tool.symbol)}
                    .buttonStyle(InkButtonStyle(selected:ink.tool==tool))
                    .help(tool.rawValue.capitalized).accessibilityLabel(tool.rawValue.capitalized)
            }
        }
    }
    private func swatch(_ tone:InkColor)->some View {
        let label=tone.rawValue.capitalized
        let fill=Color(nsColor:tone.color)
        let edge:Color=ink.color==tone ? Color.white:Color.clear
        return Button {
            ink.color=tone
            if ink.tool == .eraser {ink.tool = .pen}
        }label:{
            ZStack {
                Circle().stroke(edge,lineWidth:1.5).frame(width:21,height:21)
                Circle().fill(fill).frame(width:15,height:15)
            }.frame(width:24,height:32).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    private var colors:some View {
        HStack(spacing:1) {
            ForEach(InkColor.allCases,id:\.self){ tone in swatch(tone) }
        }
    }
    private var actions:some View {
        HStack(spacing:2){
            Button{ink.undo()}label:{Image(systemName:"arrow.uturn.backward")}
                .disabled(!ink.canUndo).help("Undo · ⌘Z").accessibilityLabel("Undo")
            Button{ink.redo()}label:{Image(systemName:"arrow.uturn.forward")}
                .disabled(!ink.canRedo).help("Redo · ⇧⌘Z").accessibilityLabel("Redo")
            Button{ink.clear()}label:{Image(systemName:"trash")}
                .disabled(!ink.hasInk).help("Clear ink").accessibilityLabel("Clear ink")
            Button{ink.finish()}label:{
                HStack(spacing:4){Image(systemName:"checkmark");Text("Done")}
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                    .padding(.horizontal,12).frame(height:32)
                    .background(LinearGradient(colors:[Color(rgb:0xff8c20),Color(rgb:0xff5121),Color(rgb:0xea2643)],
                                               startPoint:.topLeading,endPoint:.bottomTrailing),in:Capsule())
            }.buttonStyle(.plain).padding(.leading,5).help("Keep ink and resume clicking · Esc to clear and exit")
        }
    }
    var body:some View {
        HStack(spacing:2){
            Grip().frame(width:16,height:31)
                .overlay(Image(systemName:"ellipsis").rotationEffect(.degrees(90)).foregroundStyle(.white.opacity(0.53)).allowsHitTesting(false))
                .help("Drag toolbar")
            tools
            separator
            colors
            separator
            Button {
                ink.width = ink.width==4 ? 8:ink.width==8 ? 2:4
            } label:{
                Circle().frame(width:ink.width+2,height:ink.width+2)
            }.buttonStyle(InkButtonStyle(selected:false)).help("Change brush size").accessibilityLabel("Brush size")
            separator
            actions
        }
        .buttonStyle(InkButtonStyle(selected:false))
        .fixedSize().padding(.vertical,8).padding(.leading,6).padding(.trailing,8)
        .background(Color(rgb:0x162133).opacity(0.97),in:Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16),lineWidth:1))
    }
}

struct InkBarButton:View {
    @ObservedObject var ink:ScreenInk
    let tint:Color
    let perform:()->Void
    var body:some View {
        Button(action:perform) {
            Image(systemName:ink.hasInk ? "paintbrush.pointed.fill":"paintbrush.pointed")
                .font(.system(size:15,weight:.medium))
                .foregroundStyle(ink.hasInk ? Color(rgb:0xff5829):tint)
        }.buttonStyle(CircleButton())
            .accessibilityLabel("Draw on screen").help("Draw on screen · ⌥D")
            .contextMenu {
                Button("Draw on screen",action:perform)
                Button("Clear ink"){ink.reset()}.disabled(!ink.hasInk)
            }
    }
}
