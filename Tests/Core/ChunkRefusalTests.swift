import Foundation

extension CoreChecks {
    @MainActor static func verifyTargets(_ plan:ActionChunk)async throws {
        let fail=Problem("Chunk target diagnostics regression")
        func rejects(_ expected:ChunkRefusal.Code,_ call:()throws->Void)throws {
            do {try call();throw fail}
            catch let refusal as ChunkRefusal {guard refusal.code==expected else{throw fail}}
        }
        for role in ["AXCanvas","AXWebArea"] {try ChunkRefusal.checkKeyboard(role:role,space:true)}
        for role in ["AXList","AXTable","AXOutline","AXSlider"] {
            try ChunkRefusal.checkKeyboard(role:role,space:false)
            try rejects(.spaceRole){try ChunkRefusal.checkKeyboard(role:role,space:true)}
        }
        for role in ["AXButton","AXTextField","AXGroup","AXLink","AXSecureTextField",""] {
            try rejects(.keyboardRole){try ChunkRefusal.checkKeyboard(role:role,space:false)}
        }
        try ChunkRefusal.checkAdjustment(role:"AXButton",enabled:true,name:"zoom in")
        try rejects(.notButton){try ChunkRefusal.checkAdjustment(role:"AXLink",enabled:true,name:"zoom in")}
        try rejects(.disabled){try ChunkRefusal.checkAdjustment(role:"AXButton",enabled:false,name:"zoom in")}
        try rejects(.notAdjustment){try ChunkRefusal.checkAdjustment(role:"AXButton",enabled:true,name:"send")}
        let click=try parse("click,@sensitive-name\nclick,@sensitive-name")
        var refusal=ChunkRefusal(.hitChanged,role:"sensitive-role",axStatus:-25204)
        refusal.stageOverride = .beforeClick
        let fields=refusal.metadata(click,frame:7,stage:.dispatch,sent:1)
        let json=String(decoding:try JSONSerialization.data(withJSONObject:fields),as:UTF8.self)
        guard !json.contains("sensitive"),fields["role"] as? String=="other",
              fields["reason"] as? String=="hitChanged",fields["stage"] as? String=="beforeClick",
              fields["axStatus"] as? Int == -25204,fields["kind"] as? String=="adjustment",
              fields["sent"] as? Int==1,fields["finalSpace"] as? Bool==false else{throw fail}
        var sent=0
        do {
            try await plan.execute(interval:.zero) { i,_ in
                guard i<2 else{throw ChunkRefusal(.focusChanged,role:"AXWebArea")}
                sent+=1;return true
            }
            throw fail
        }catch let refusal as ChunkRefusal {
            let row=refusal.metadata(plan,frame:1,stage:.dispatch,sent:sent)
            guard sent==2, row["finalSpace"] as? Bool==true,row["sent"] as? Int==2,
                  refusal.feedback(sent:sent).contains("前 2 步"),!refusal.feedback(sent:sent).contains("本组未派发"),
                  refusal.feedback(sent:0).contains("本组未派发") else{throw fail}
        }
        print("CHUNK TARGET PASS · roles, space, adjustments, private metadata, partial dispatch")
    }
}
