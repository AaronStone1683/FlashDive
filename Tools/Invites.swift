import Foundation
import CryptoKit

// Usage: compile with Sources/InvitePack.swift and pass the private list
// path and output pack path. Supply Ark and Jev keys on two lines of stdin.
// The private list is retained for repackaging. Never put it under version control.
@main struct Invites {
    static func main()throws {
        umask(0o077)
        guard CommandLine.arguments.count==3,let ark=readLine(),let jev=readLine(),
              [ark,jev].allSatisfy({(12...2048).contains($0.utf8.count) && !$0.contains(where:\.isWhitespace)})
        else{throw Failure.invalid}
        let list=URL(fileURLWithPath:CommandLine.arguments[1])
        let destination=URL(fileURLWithPath:CommandLine.arguments[2])
        let fm=FileManager.default
        guard list.standardizedFileURL != destination.standardizedFileURL,!fm.fileExists(atPath:destination.path) else{throw Failure.invalid}
        let codes:[String]
        if fm.fileExists(atPath:list.path) {
            codes=try String(contentsOf:list,encoding:.utf8).split(whereSeparator:\.isNewline).map(String.init)
        }else{
            codes=(0..<100).map{_ in
                (0..<4).map{_ in String((0..<8).map{_ in InvitePack.alphabet.randomElement()!})}.joined(separator:"-")
            }
            try Data((codes.joined(separator:"\n")+"\n").utf8).write(to:list,options:.withoutOverwriting)
        }
        let normalized=codes.compactMap(InvitePack.normalize)
        guard codes.count==100,Set(normalized).count==100 else{throw Failure.invalid}
        let credentials=InvitePack.Keys(ark:ark,jev:jev)
        let plain=try JSONEncoder().encode(credentials)
        let salt=SymmetricKey(size:.bits256).withUnsafeBytes{Data($0)}
        let boxes=try normalized.shuffled().map{code -> Data in
            let box=try AES.GCM.seal(plain,using:InvitePack.key(code,salt:salt))
            guard let data=box.combined else{throw Failure.invalid}
            return data
        }
        let pack=InvitePack(version:1,salt:salt,boxes:boxes)
        let data=try JSONEncoder().encode(pack)
        let check=try JSONDecoder().decode(InvitePack.self,from:data)
        guard codes.allSatisfy({check.unlock($0.lowercased())==credentials}),
              check.unlock(String(repeating:"Z",count:32))==nil else{throw Failure.invalid}
        try data.write(to:destination,options:.withoutOverwriting)
        print("Verified all 100 distinct invites.")
    }
    enum Failure:Error {case invalid}
}
