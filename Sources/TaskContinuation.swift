import AppKit

/// Held only in the initiating Session. Never store frames, model output,
/// credentials or executable commands here. OCR excerpts are transfer data.
struct TaskCheckpoint {
    let goal:String
    let app:NSRunningApplication
    let surface:DiveSurface
    let created:Double
    let document:DocumentProgress
    let fileURL:URL?
    let delivery:TaskMemory.Transfer?
    let written:Int
    let pending:String?
    let verbs:[String]
    let steps:Int
    let lastLiteral:String?
    let day:Date
    var pageOnly=false
    var progress:TaskProgress?
    var valid:Bool {
        timeNow()-created<TaskMemory.lifetime && Calendar.current.isDateInToday(day) &&
        !app.isTerminated && app.processIdentifier==surface.pid
    }
    static func eligible(_ goal:String,appID:String)->Bool {
        !TaskMemory.protectedApp(appID) && !TaskMemory.sensitive(goal) &&
        goal.range(of:#"发送|发布|付款|提交|删除|转账|清空|授权|购买|覆盖|\b(send|submit|delete|pay|publish|purchase|authorize|overwrite)\b"#,options:[.regularExpression,.caseInsensitive])==nil
    }
}

@MainActor extension Session {
    func saveCheckpoint(_ value:TaskCheckpoint?) {
        checkpointExpiry?.cancel()
        checkpoint=value
        guard let value else{return}
        let stamp=value.created
        checkpointExpiry=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(TaskMemory.lifetime))} catch {return}
            if self?.checkpoint?.created==stamp {self?.checkpoint=nil}
        }
    }

    func continueTask(voice:SpokenCommand?=nil) {
        guard !busy,simpleHome,voice?.provisional != true else{return}
        guard let saved=checkpoint,saved.valid else{
            saveCheckpoint(nil)
            recordIssue("No recent task to resume.",source:"Resume");return
        }
        guard areaSelection==nil,!inkPad.drawing,secondPID==0,
              selected==0 || selected==saved.surface.pid,
              DiveSurface.visible(saved.app).first==saved.surface else{
            recordIssue("Return to the original window and try Resume again.",source:"Resume");return
        }
        guard CGPreflightPostEventAccess(),CGPreflightScreenCaptureAccess(),hasDiveKey else{
            recordIssue("Check permissions and model access before resuming.",source:"Resume");return
        }
        let manual=selected
        text=saved.goal;selected=manual
        startDive(voice:voice,resume:saved)
    }
}
