import Foundation
import CryptoKit

/// Only ciphertext is distributed. Each random invite is a reusable bearer
/// secret. Offline activation cannot prevent extraction or individual reuse.
struct InvitePack:Codable {
    struct Keys:Codable,Equatable {
        let ark:String
        let jev:String
    }
    let version:Int
    let salt:Data
    let boxes:[Data]
    static let alphabet=Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static var resource:URL? {Bundle.main.url(forResource:"Invites",withExtension:"glidepack")}
    static func normalize(_ value:String)->String? {
        guard value.utf8.count<=128,value.utf8.allSatisfy({$0<128}) else{return nil}
        let raw=value.uppercased().filter{!$0.isWhitespace && $0 != "-"}
        guard raw.count==32,raw.allSatisfy(alphabet.contains) else{return nil}
        return raw
    }
    static func key(_ code:String,salt:Data)->SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:Data(code.utf8)),salt:salt,
                               info:Data("Glide offline invite v1".utf8),outputByteCount:32)
    }
    func unlock(_ value:String)->Keys? {
        guard version==1,salt.count==32,(1...1000).contains(boxes.count),
              let code=Self.normalize(value) else{return nil}
        let secret=Self.key(code,salt:salt)
        for data in boxes {
            if let box=try? AES.GCM.SealedBox(combined:data),
               let raw=try? AES.GCM.open(box,using:secret),
               let keys=try? JSONDecoder().decode(Keys.self,from:raw),
               !keys.ark.isEmpty,!keys.jev.isEmpty {return keys}
        }
        return nil
    }
    static func read(_ url:URL)throws->Self {
        try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
    }
}
