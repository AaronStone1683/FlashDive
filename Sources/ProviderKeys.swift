import Foundation
import Security
import CryptoKit

// Use the login keychain's default access control for the creating signed app.
// Keep both providers in one item so a failed write cannot split an update.
struct ProviderKeys:Codable,Equatable {
    let ark:String
    let jev:String
    let invite:String?
    // Synthesized Decodable leaves this nil for existing Keychain records.
    // Bind the full destination, including tenant path/port, not the display name.
    private let arkEndpointID:Data?
    private static func endpointID(_ config:ProviderConfig)->Data {
        Data(SHA256.hash(data:Data(config.endpoint.utf8)))
    }
    init(ark:String,jev:String,invite:String?=nil,config:ProviderConfig = .active) {
        self.ark=ark;self.jev=jev;self.invite=invite
        arkEndpointID=invite == nil ? Self.endpointID(config):nil
    }
    func matches(_ config:ProviderConfig)->Bool {
        guard ProviderConfig.isValidEndpoint(config.endpoint) else{return false}
        guard invite==nil,let arkEndpointID else{return config.usesArkEndpoint}
        return arkEndpointID==Self.endpointID(config)
    }
    fileprivate func checkDestination()throws {
        if let error=ProviderConfig.lastWarning {throw Problem(error)}
        guard matches(.active) else{
            throw Problem("Access belongs to another endpoint. Restore its config or enter a key for this endpoint in Developer.")
        }
    }
    var empty:Bool {ark.isEmpty && jev.isEmpty && invite==nil}
    static var local:Bool {Bundle.main.bundleIdentifier=="dev.glide.macos.local"}

    static var supported:Bool {local || Bundle.main.bundleIdentifier=="dev.glide.macos"}
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:local ? "dev.glide.macos.local.providers":"dev.glide.macos.providers",
         kSecAttrAccount as String:"Glide"] // Stable lookup for existing installs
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
        guard let data=result as? Data,let saved=try? JSONDecoder().decode(Self.self,from:data) else{
            throw Problem("Cannot read saved FlashDive keys.")
        }
        return saved
    }
    func save(replace:Bool)throws {
        try checkDestination()
        guard Self.supported,!empty else{throw Problem("Cannot save keys in this session.")}
        let data=try JSONEncoder().encode(self)
        var item=Self.query
        item[kSecAttrLabel as String]="FlashDive – Access"
        item[kSecValueData as String]=data
        let status=SecItemAdd(item as CFDictionary,nil)
        if status==errSecDuplicateItem && replace {
            try Self.checked(SecItemUpdate(Self.query as CFDictionary,[kSecValueData as String:data] as CFDictionary))
        }else{try Self.checked(status)}
    }
    static func forget()throws {
        guard supported else{throw Problem("Open FlashDive from Applications to use Keychain.")}
        let status=SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound {try checked(status)}
    }
}

extension Session {
    var activeArk:String {
        guard ProviderConfig.lastWarning==nil,ark else{return ""}
        if let invitedKeys {return ProviderConfig.active.usesArkEndpoint ? invitedKeys.ark:""}
        return key // includes explicitly supplied --ark-key-stdin
    }
    var activeJev:String {invitedKeys?.jev ?? jevKey}

    // Keep the reusable code in Keychain. Never populate a developer field
    // or persist a decrypted provider credential from the invite pack.
    private func applyAccess(_ entry:ProviderKeys,save:Bool)throws {
        try entry.checkDestination()
        var unlocked:InvitePack.Keys?
        if let code=entry.invite {
            guard let url=InvitePack.resource else{throw Problem("Install the release DMG to use an invite.")}
            guard let pack=try? InvitePack.read(url),let credentials=pack.unlock(code) else{
                throw Problem("Check your code and the FlashDive release it came with.")
            }
            unlocked=credentials
        }
        if save {try entry.save(replace:true)}
        // The advanced planner shares Session.key but may still point at another service.
        key="";url=Ark.endpoint;model=Ark.model
        invitedKeys=unlocked
        key=entry.ark;jevKey=entry.jev;storedKeys=entry;keychainError=nil
    }
    func restoreProviderKeys(){
        if let error=ProviderConfig.lastWarning {keychainError=error;return}
        guard ProviderKeys.supported else{return}
        let defaults=UserDefaults.standard
        voiceGate=defaults.string(forKey:"voiceGate").flatMap(VoiceGate.init(rawValue:)) ?? .ark
        do {
            guard let entry=try ProviderKeys.read() else{return}
            // Keep a mismatched item available for explicit Forget, never for prefill.
            storedKeys=entry
            try applyAccess(entry,save:false)
        }catch{
            key="";jevKey="";invitedKeys=nil
            keychainError=error.localizedDescription
        }
    }
    func activateInvite(_ input:String)->Bool {
        guard !busy,!liveSpeech.enabled else{return false}
        do {
            guard let code=InvitePack.normalize(input) else{throw Problem("Enter the full 32-character invite code.")}
            try applyAccess(ProviderKeys(ark:"",jev:"",invite:code),save:true)
            voiceGate = .jev
            return true
        }catch{keychainError=error.localizedDescription;return false}
    }
    func useDeveloperKeys(ark:String,jev:String)->Bool {
        guard !busy,!liveSpeech.enabled else{return false}
        do {
            let entry=ProviderKeys(ark:ark.clean,jev:jev.clean)
            guard !entry.ark.isEmpty,[entry.ark,entry.jev].allSatisfy({$0.count<=2048 && !$0.contains(where:\.isWhitespace)}) else{
                throw Problem("Enter a provider key and remove any spaces inside the keys.")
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
            storedKeys=nil;invitedKeys=nil;key="";jevKey="";keychainError=nil
        }catch{keychainError=error.localizedDescription}
    }
}
