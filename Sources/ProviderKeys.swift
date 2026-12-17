import Foundation
import Security

// Use the login keychain's default access control for the creating signed app.
// Keep both providers in one item so a failed write cannot split an update.
struct ProviderKeys:Codable,Equatable {
    let ark:String
    let jev:String
    var empty:Bool {ark.isEmpty && jev.isEmpty}
    static var supported:Bool {Bundle.main.bundleIdentifier=="dev.glide.macos.local"}

    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"dev.glide.macos.local.providers",
         kSecAttrAccount as String:"Glide"]
    }
    private static func checked(_ status:OSStatus)throws {
        guard status==errSecSuccess else{throw Problem("Keychain unavailable (\(status)).")}
    }
    static func read()throws->Self? {
        guard supported else{throw Problem("Local signing required.")}
        var request=query
        request[kSecReturnData as String]=true
        request[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?
        let status=SecItemCopyMatching(request as CFDictionary,&result)
        if status==errSecItemNotFound {return nil}
        try checked(status)
        guard let data=result as? Data,let saved=try? JSONDecoder().decode(Self.self,from:data) else{
            throw Problem("Cannot read saved Glide keys.")
        }
        return saved
    }
    func save(replace:Bool)throws {
        guard Self.supported,!empty else{throw Problem("Cannot save keys in this session.")}
        let data=try JSONEncoder().encode(self)
        var item=Self.query
        item[kSecAttrLabel as String]="Glide – API keys"
        item[kSecValueData as String]=data
        let status=SecItemAdd(item as CFDictionary,nil)
        if status==errSecDuplicateItem && replace {
            try Self.checked(SecItemUpdate(Self.query as CFDictionary,[kSecValueData as String:data] as CFDictionary))
        }else{try Self.checked(status)}
    }
    static func forget()throws {
        guard supported else{throw Problem("Local signing required.")}
        let status=SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound {try checked(status)}
    }
}

extension Session {
    var providerKeys:ProviderKeys {ProviderKeys(ark:key.clean,jev:jevKey.clean)}

    func restoreProviderKeys(){
        guard ProviderKeys.supported else{return}
        let defaults=UserDefaults.standard
        liveMode=defaults.bool(forKey:"liveMode")
        voiceGate=defaults.string(forKey:"voiceGate").flatMap(VoiceGate.init(rawValue:)) ?? .jev
        do {
            guard let keys=try ProviderKeys.read() else{return}
            key=keys.ark;jevKey=keys.jev;storedKeys=keys
        }catch{keychainError=error.localizedDescription}
    }
    func saveProviderKeys(){
        do {
            let keys=providerKeys
            try keys.save(replace:true)
            storedKeys=keys;keychainError=nil
        }catch{keychainError=error.localizedDescription}
    }
    func forgetProviderKeys(){
        do {
            try ProviderKeys.forget()
            storedKeys=nil;key="";jevKey="";keychainError=nil
        }catch{keychainError=error.localizedDescription}
    }
}
