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

extension Session {
    func saveDoubao(_ key:String)->Bool {
        guard !busy,!liveSpeech.enabled,var entry=storedKeys else{return false}
        let value=key.clean
        guard value.isEmpty || (ProviderKeys.validKey(value) && ![activeArk,activeJev,secondaryArk].contains(value)) else{
            keychainError="Use a separate Volcengine Speech API key."
            return false
        }
        entry.doubao=value.isEmpty ? nil:value
        do {
            try entry.save(replace:true)
            storedKeys=entry;keychainError=nil
            UserDefaults.standard.set(!value.isEmpty,forKey:DoubaoASR.preferenceKey)
            return true
        }catch{keychainError=error.localizedDescription;return false}
    }
    var secondaryArk:String {storedKeys?.secondArk ?? ""}
    func saveSecondary(_ key:String)->Bool {
        guard !busy,!liveSpeech.enabled,var entry=storedKeys else{return false}
        let value=key.clean
        guard ProviderKeys.validKey(value),value != activeArk else{
            keychainError="Use a different Ark key for the second lane."
            return false
        }
        entry.secondArk=value.isEmpty ? nil:value
        do {
            try entry.save(replace:true)
            storedKeys=entry;keychainError=nil
            if value.isEmpty {dualPlanning=false;UserDefaults.standard.set(false,forKey:"dualPlanning")}
            return true
        }catch{keychainError=error.localizedDescription;return false}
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
            dualPlanning=entry.secondArk != nil && defaults.bool(forKey:"dualPlanning")
        }catch{keychainError=error.localizedDescription}
    }
    func activateInvite(_ input:String)->Bool {
        guard !busy,!liveSpeech.enabled else{return false}
        do {
            guard let code=InvitePack.normalize(input) else{throw Problem("Enter the full 32-character invite code.")}
            try applyAccess(ProviderKeys(ark:"",jev:"",invite:code,secondArk:storedKeys?.secondArk,doubao:storedKeys?.doubao),save:true)
            voiceGate = .jev
            return true
        }catch{keychainError=error.localizedDescription;return false}
    }
    func useDeveloperKeys(ark:String,jev:String)->Bool {
        guard !busy,!liveSpeech.enabled else{return false}
        do {
            let entry=ProviderKeys(ark:ark.clean,jev:jev.clean,secondArk:storedKeys?.secondArk,doubao:storedKeys?.doubao)
            guard !entry.ark.isEmpty,ProviderKeys.validKey(entry.ark),ProviderKeys.validKey(entry.jev) else{
                throw Problem("Enter an Ark key using printable ASCII characters without spaces.")
            }
            try applyAccess(entry,save:true)
            voiceGate = entry.jev.isEmpty ? .ark:.jev
            return true
        }catch{keychainError=error.localizedDescription;return false}
    }
    func forgetProviderKeys(){
        guard !busy,!liveSpeech.enabled else{return}
        do {
            try ProviderKeys.forget()
            dualPlanning=false;UserDefaults.standard.set(false,forKey:"dualPlanning")
            storedKeys=nil;invitedKeys=nil;key="";jevKey="";keychainError=nil
        }catch{keychainError=error.localizedDescription}
    }
}
