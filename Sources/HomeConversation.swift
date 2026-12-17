import AppKit

// Keep only text and outcomes. Each turn gets a new window observation and action history.
struct HomeConversation {
    var app:NSRunningApplication?
    var turns=[[String:String]]()
}
extension Session {
    var followUpApp:NSRunningApplication? {
        guard simpleHome,let app=conversation.app,!app.isTerminated,
              selected==0 || selected==app.processIdentifier else{return nil}
        return app
    }

    func contextFor(_ app:NSRunningApplication)->[[String:String]] {
        followUpApp==app ? conversation.turns:[]
    }

    func rememberTurn(_ outcome:String) {
        guard simpleHome,let app=boundTarget,!app.isTerminated else{return}
        let entry=["goal":String(text.clean.prefix(320)),"outcome":outcome]
        conversation=HomeConversation(app:app,turns:Array(contextFor(app).suffix(2))+[entry])
    }

    func resetConversation() {
        guard !running else{return}
        conversation=HomeConversation()
        pendingRequest=nil
        selected=0
        text=""
        status(Session.prompt)
    }
}
