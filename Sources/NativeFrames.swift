import Foundation
import Darwin

// Both ends use a local, owner-only Unix socket. Name and UID alone are
// insufficient: the peer must be the companion executable in this same bundle.
enum NativeFrames {
    static let directory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlashDive/Bridge")
    static let path=directory.appendingPathComponent("chrome.sock").path
    static func socketAddress(_ fd:Int32,server:Bool)->Bool {
        var addr=sockaddr_un()
        let bytes=path.utf8CString
        guard bytes.count<=MemoryLayout.size(ofValue:addr.sun_path) else{return false}
        addr.sun_family=sa_family_t(AF_UNIX)
        addr.sun_len=UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path){$0.copyBytes(from:bytes.map{UInt8(bitPattern:$0)})}
        let len=socklen_t(addr.sun_len)
        return withUnsafePointer(to:&addr){ptr in ptr.withMemoryRebound(to:sockaddr.self,capacity:1){
            (server ? bind(fd,$0,len):connect(fd,$0,len))==0
        }}
    }
    static func validPeer(_ fd:Int32,_ name:String)->Bool {
        var pid=pid_t(),size=socklen_t(MemoryLayout<pid_t>.size)
        var buf=[CChar](repeating:0,count:4096)
        guard getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&pid,&size)==0,
              proc_pidpath(pid,&buf,4096)>0,let here=Bundle.main.executableURL else{return false}
        return URL(fileURLWithPath:String(cString:buf)).resolvingSymlinksInPath().path==here.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent(name).path
    }
    static func send(_ fd:Int32,_ data:Data)->Bool {
        guard data.count<=196608 else{return false}
        var n=UInt32(data.count).littleEndian
        var frame=Data(bytes:&n,count:4);frame.append(data)
        return frame.withUnsafeBytes { raw in
            var pos=0
            while pos<raw.count {
                let wrote=Darwin.write(fd,raw.baseAddress!+pos,raw.count-pos)
                if wrote<=0 {return false}
                pos+=wrote
            }
            return true
        }
    }
    static func readFrame(_ fd:Int32,timeout:Double)->Data? {
        let end=ProcessInfo.processInfo.systemUptime+timeout
        func exact(_ count:Int)->Data? {
            var bytes=Data(count:count)
            let ok=bytes.withUnsafeMutableBytes{raw ->Bool in
                var pos=0
                while pos<count {
                    let left=end-ProcessInfo.processInfo.systemUptime
                    var event=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
                    guard left>0,poll(&event,1,Int32(left*1000))>0 else{return false}
                    let got=Darwin.read(fd,raw.baseAddress!+pos,count-pos)
                    guard got>0 else{return false}
                    pos+=got
                }
                return true
            }
            return ok ? bytes:nil
        }
        guard let h=exact(4) else{return nil}
        let n=Int(h.withUnsafeBytes{$0.loadUnaligned(as:UInt32.self)}.littleEndian)
        return (1...196608).contains(n) ? exact(n):nil
    }
    static func request()->Data? {
        let fd=socket(AF_UNIX,SOCK_STREAM,0)
        guard fd>=0 else{return nil}
        defer{close(fd)}
        guard socketAddress(fd,server:false),validPeer(fd,"FlashDiveChrome") else{return nil}
        return readFrame(fd,timeout:0.18)
    }
}
