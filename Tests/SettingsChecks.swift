import Foundation

/// Exercise changes to the unified form without reading or writing Keychain.
func checkSettingsDraft()throws {
    let personal=ProviderKeys(ark:"primary",jev:"voice",secondArk:"parallel",doubao:"speech")
    let code=String(repeating:"A",count:32)
    let invited=ProviderKeys(ark:"",jev:"",invite:code,secondArk:"parallel",doubao:"speech")
    func draft(_ saved:ProviderKeys?) -> AccessDraft {
        AccessDraft(saved:saved,hasPack:true,enhanced:true,headings:false,recovery:true)
    }
    for saved in [personal,invited] {
        var changes=draft(saved)
        guard changes.edits.isEmpty,try changes.resolve(saved)==saved,
              changes.enhanced && !changes.headings else{throw Problem("Existing access or consent lost")}
        changes.setEnhanced(false)
        changes.setEnhanced(true)
        guard changes.headings else{throw Problem("Enhanced context")}
        changes.edits[.speech]=""
        changes.edits[.second]="other"
        let updated=try changes.resolve(saved)
        guard updated.doubao==nil,updated.secondArk=="other",updated.ark==saved.ark,
              updated.jev==saved.jev,updated.invite==saved.invite else{throw Problem("Optional key change")}
        changes.edits.removeAll()
        guard try changes.resolve(saved)==saved else{throw Problem("Cancel")}
        changes.edits[.speech]="parallel"
        guard (try? changes.resolve(saved))==nil else{throw Problem("Speech key collision")}
    }
    var swap=draft(personal)
    swap.inviteMode=true
    guard (try? swap.resolve(personal))==nil else{throw Problem("Missing invite")}
    swap.edits[.invite]=code
    guard try swap.resolve(personal)==invited else{throw Problem("Activation dropped optional keys")}
    swap=draft(invited)
    swap.inviteMode=false
    guard (try? swap.resolve(invited))==nil else{throw Problem("Missing primary")}
    swap.edits[.ark]="primary"
    swap.edits[.jev]="voice"
    guard try swap.resolve(invited)==personal else{throw Problem("Personal access")}
    swap.edits[.second]="primary"
    guard (try? swap.resolve(invited))==nil else{throw Problem("Duplicate key")}
    let plain=AccessDraft(saved:nil,hasPack:false,enhanced:false,headings:false,recovery:false)
    guard !plain.inviteMode,(try? plain.resolve(nil))==nil else{throw Problem("Source install")}
    print("SETTINGS PASS · optional keys, cancellation, consent, invite / personal, source install")
}
