import SwiftUI

struct DiveOptions: View {
    @AppStorage("diveTaskMode") private var mode="auto"
    @AppStorage("diveActionChunks") private var chunks=true
    @AppStorage("diveSteps") private var steps=20
    @AppStorage("diveFrames") private var frames=28
    @AppStorage("diveSeconds") private var seconds=240
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Picker("文字任务",selection:$mode){
                Text("自动").tag("auto")
                Text("调研与回答").tag("answer")
                Text("仅操作").tag("actions")
            }.pickerStyle(.segmented)
            Text("调研模式支持核验后的搜索、页内查找和自主纠错；纠错共用总预算。回答和来源在 Activity 中显示。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Toggle("允许短连发 · 最多六步",isOn:$chunks)
                .help("仅方向键序列和已核实的同一微调按钮。关闭后每次决策只执行一步。")
            DisclosureGroup("每段预算 · \(steps) 步 / \(frames) 帧 / \(seconds) 秒") {
                Stepper("最多 \(steps) 个动作",value:$steps,in:5...80,step:5)
                Stepper("最多 \(frames) 次观察",value:$frames,in:8...120,step:4)
                Stepper("最长 \(seconds) 秒",value:$seconds,in:30...900,step:30)
                Text("达到任一上限暂停，手动继续后增加一段。语音和文件任务到限停止。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }.controlSize(.small)
    }
}

struct DiveAnswerView: View {
    let answer:DiveAnswer
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("回答").font(.headline)
                Spacer()
                Button("复制回答和来源") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer.display,forType:.string)
                }.controlSize(.small)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    Text(verbatim:answer.text).textSelection(.enabled)
                    Divider()
                    Text(answer.sources.isEmpty ? "没有可核对的页面链接。" : "来源 · 本次观察过的页面（去除查询参数）")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(answer.sources,id:\.self){line in Text(verbatim:line).font(.caption).textSelection(.enabled)}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxHeight:235)
        }
    }
}
