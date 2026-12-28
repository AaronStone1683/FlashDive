import Foundation
import Security

// Use the login keychain's default access control for the creating signed app.
// Keep both providers in one item so a failed write cannot split an update.
// Data Protection Keychain (and kSecAttrAccessible) is intentionally not enabled
// because local self-signed installs lack Apple-provisioned entitlements (-34018).
struct ProviderKeys:Codable,Equatable {
    let ark:String
    let jev:String
    var invite:String?=nil
    var secondArk:String?=nil
    var doubao:String?=nil
    var empty:Bool {ark.isEmpty && jev.isEmpty && invite==nil}
    static var local:Bool {Bundle.main.bundleIdentifier=="dev.glide.macos.local"}

    static var supported:Bool {local || Bundle.main.bundleIdentifier=="dev.glide.macos"}
    static func validKey(_ value:String)->Bool {
        value.utf8.count<=2048 && value.utf8.allSatisfy{(33...126).contains($0)}
    }
    var valid:Bool {
        guard Self.validKey(ark),Self.validKey(jev) else{return false}
        if let doubao {guard Self.validKey(doubao),!doubao.isEmpty,doubao != ark,doubao != jev,doubao != secondArk else{return false}}
        if let secondArk {guard Self.validKey(secondArk),!secondArk.isEmpty,secondArk != ark else{return false}}
        if let invite {return ark.isEmpty && jev.isEmpty && InvitePack.normalize(invite)==invite}
        return !ark.isEmpty
    }
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:local ? "dev.glide.macos.local.providers":"dev.glide.macos.providers",
         kSecAttrAccount as String:"Glide",
         kSecAttrSynchronizable as String:kCFBooleanFalse as Any]
    }
    private static func checked(_ status:OSStatus)throws {
        guard status==errSecSuccess else{throw Problem("Keychain unavailable (\(status)).")}
    }
    static func read()throws->Self? {
        guard supported else{throw Problem("Open FlashDive from Applications to use Keychain.")}
        var request=query
        request[kSecReturnData as String]=true
        request[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?
        let status=SecItemCopyMatching(request as CFDictionary,&result)
        if status==errSecItemNotFound {return nil}
        try checked(status)
        guard let data=result as? Data,let saved=try? JSONDecoder().decode(Self.self,from:data),saved.valid else{
            throw Problem("Cannot read saved FlashDive keys.")
        }
        return saved
    }
    func save(replace:Bool)throws {
        guard Self.supported,!empty,valid else{throw Problem("Cannot save keys in this session.")}
        let data=try JSONEncoder().encode(self)
        var item=Self.query
        item[kSecAttrLabel as String]="FlashDive – Access"
        item[kSecValueData as String]=data
        let status=SecItemAdd(item as CFDictionary,nil)
        if status==errSecDuplicateItem && replace {
            let update:[String:Any]=[
                kSecValueData as String:data
            ]
            try Self.checked(SecItemUpdate(Self.query as CFDictionary,update as CFDictionary))
        }else{try Self.checked(status)}
    }
    static func forget()throws {
        guard supported else{throw Problem("Open FlashDive from Applications to use Keychain.")}
        let status=SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound {try checked(status)}
    }
}

/// Nil keeps a Keychain value. An explicit empty edit removes an optional
/// value. Never seed a SecureField from an existing credential.
struct AccessDraft:Equatable {
    enum Field:CaseIterable { case invite,ark,jev,second,speech }
    var inviteMode:Bool
    var edits=[Field:String]()
    var enhanced:Bool
    var headings:Bool
    var recovery:Bool

    init(saved:ProviderKeys?,hasPack:Bool,enhanced:Bool,headings:Bool,recovery:Bool) {
        inviteMode=saved.map{$0.invite != nil} ?? hasPack
        self.enhanced=enhanced
        self.headings=headings
        self.recovery=recovery
    }

    mutating func setEnhanced(_ enabled:Bool) {
        enhanced=enabled
        headings=enabled
    }

    func value(_ field:Field,_ saved:ProviderKeys?)->String {
        if let edit=edits[field] {return edit.clean}
        switch field {
        case .invite:return saved?.invite ?? ""
        case .ark:return saved?.ark ?? ""
        case .jev:return saved?.jev ?? ""
        case .second:return saved?.secondArk ?? ""
        case .speech:return saved?.doubao ?? ""
        }
    }

    func resolve(_ saved:ProviderKeys?)throws->ProviderKeys {
        let second=value(.second,saved),speech=value(.speech,saved)
        var entry=ProviderKeys(ark:inviteMode ? "":value(.ark,saved),jev:inviteMode ? "":value(.jev,saved),
                               secondArk:second.isEmpty ? nil:second,doubao:speech.isEmpty ? nil:speech)
        if inviteMode {
            guard let code=InvitePack.normalize(value(.invite,saved)) else{throw Problem("Enter the full 32-character invite code.")}
            entry.invite=code
        } else if entry.ark.isEmpty {throw Problem("Enter a primary Ark key.")}
        guard entry.secondArk != entry.ark else{throw Problem("Use a different Ark key for parallel planning.")}
        guard entry.valid else{throw Problem("Check the API keys. Use separate keys without spaces.")}
        return entry
    }
}

extension Session {
    var secondaryArk:String {storedKeys?.secondArk ?? ""}
    var accessDraft:AccessDraft {
        AccessDraft(saved:storedKeys,hasPack:InvitePack.resource != nil,enhanced:dualPlanning,headings:structureContext,recovery:jevGrounding)
    }
    var activeArk:String {invitedKeys?.ark ?? key}
    var activeJev:String {invitedKeys?.jev ?? jevKey}

    // Keep the reusable code in Keychain. Never populate a developer field
    // or persist a decrypted provider credential from the invite pack.
    private func applyAccess(_ entry:ProviderKeys,save:Bool)throws {
        var unlocked:InvitePack.Keys?
        if let code=entry.invite {
            guard let url=InvitePack.resource else{throw Problem("Install the release DMG to use an invite.")}
            guard let pack=try? InvitePack.read(url),let credentials=pack.unlock(code) else{
                throw Problem("Check your code and the FlashDive release it came with.")
            }
            unlocked=credentials
        }
        guard entry.secondArk != (unlocked?.ark ?? entry.ark) else{throw Problem("Choose a different second Ark key.")}
        if let speech=entry.doubao,let unlocked,[unlocked.ark,unlocked.jev].contains(speech) {
            throw Problem("Use a separate speech key.")
        }
        if save {try entry.save(replace:true)}
        invitedKeys=unlocked
        key=entry.ark;jevKey=entry.jev;storedKeys=entry;keychainError=nil
    }
    func restoreProviderKeys(){
        guard ProviderKeys.supported else{return}
        let defaults=UserDefaults.standard
        jevGrounding=defaults.bool(forKey:"jevGrounding")
        voiceGate=defaults.string(forKey:"voiceGate").flatMap(VoiceGate.init(rawValue:)) ?? .jev
        do {
            guard let entry=try ProviderKeys.read() else{return}
            storedKeys=entry
            try applyAccess(entry,save:false)
            if activeJev.isEmpty {voiceGate = .ark;jevGrounding=false}
            dualPlanning=entry.secondArk != nil && defaults.bool(forKey:"dualPlanning")
        }catch{keychainError=error.localizedDescription}
    }
    func saveAccess(_ draft:AccessDraft)throws {
        guard !busy,!liveSpeech.enabled else{throw Problem("Stop Live Voice and the current task first.")}
        let previous=storedKeys
        let entry=try draft.resolve(previous)
        // Validate the full replacement and unlock an invite before updating
        // the single Keychain item. Feature preferences change only on success.
        if entry != previous || (entry.invite != nil && invitedKeys==nil) {
            try applyAccess(entry,save:true)
        }
        let defaults=UserDefaults.standard
        if previous?.invite != entry.invite || previous?.jev != entry.jev || activeJev.isEmpty {
            voiceGate=activeJev.isEmpty ? .ark:.jev
            defaults.set(voiceGate.rawValue,forKey:"voiceGate")
        }
        dualPlanning=entry.secondArk != nil && draft.enhanced
        structureContext=dualPlanning && draft.headings
        jevGrounding = !activeJev.isEmpty && draft.recovery
        defaults.set(dualPlanning,forKey:"dualPlanning")
        defaults.set(structureContext,forKey:"structureContext")
        defaults.set(jevGrounding,forKey:"jevGrounding")
        if previous?.doubao==nil || entry.doubao==nil {
            defaults.set(false,forKey:DoubaoASR.preferenceKey)
        }
        keychainError=nil
    }
    func forgetProviderKeys(){
        guard !busy,!liveSpeech.enabled else{return}
        do {
            try ProviderKeys.forget()
            dualPlanning=false;structureContext=false;jevGrounding=false
            for preference in ["dualPlanning","structureContext","jevGrounding","voiceGate",DoubaoASR.preferenceKey] {
                UserDefaults.standard.removeObject(forKey:preference)
            }
            storedKeys=nil;invitedKeys=nil;key="";jevKey="";keychainError=nil
        }catch{keychainError=error.localizedDescription}
    }
}
