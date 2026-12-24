import Foundation
import Darwin

guard CommandLine.arguments.dropFirst().first=="chrome-extension://edmjininanhaajhfkkicifbmljhahcki/" else{exit(2)}
signal(SIGPIPE,SIG_IGN)
umask(0o077)
try FileManager.default.createDirectory(at:NativeFrames.directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
let lock=open(NativeFrames.path+".lock",O_CREAT|O_RDWR,0o600)
guard lock>=0,flock(lock,LOCK_EX|LOCK_NB)==0 else{exit(0)}
unlink(NativeFrames.path)
let server=socket(AF_UNIX,SOCK_STREAM,0)
guard server>=0,NativeFrames.socketAddress(server,server:true),listen(server,4)==0 else{exit(3)}
defer{unlink(NativeFrames.path);close(server);close(lock)}
while true {
    var events=[pollfd(fd:server,events:Int16(POLLIN),revents:0),pollfd(fd:0,events:Int16(POLLIN),revents:0)]
    guard poll(&events,2,-1)>0 else{break}
    if events[1].revents != 0 { // disconnect or late response
        if NativeFrames.readFrame(0,timeout:0.25)==nil {break}
        continue
    }
    let fd=accept(server,nil,nil)
    guard fd>=0 else{continue}
    defer{close(fd)}
    guard NativeFrames.validPeer(fd,"FlashDive") else{continue}
    let id=UUID().uuidString
    guard NativeFrames.send(1,try JSONEncoder().encode(["id":id])) else{break}
    guard let data=NativeFrames.readFrame(0,timeout:0.22),
          let response=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
          response["id"] as? String==id else{continue}
    _=NativeFrames.send(fd,data)
}
