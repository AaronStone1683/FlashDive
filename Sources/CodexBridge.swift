import Darwin
import Foundation

enum CodexBridge {
    static let model="codex-local"
    static let base="http://127.0.0.1:8317/v1"
    static let chat=base+"/chat/completions"
    static let missing="未读到有效的 CodexBridge/key（需当前用户 0600 权限），请检查本机桥接服务的密钥文件。"
    static let keyFile=FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/CodexBridge/key")

    static func readKey()->String {readKey(at:keyFile)}
    static func readKey(at url:URL)->String {
        let fd=open(url.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd>=0 else{return ""}
        defer{close(fd)}
        var st=stat()
        guard fstat(fd,&st)==0,
              (st.st_mode & S_IFMT)==S_IFREG,
              st.st_uid==getuid(),
              (st.st_mode & 0o077)==0,
              st.st_size>=0,st.st_size<=2048 else{return ""}
        var data=Data()
        var buf=[UInt8](repeating:0,count:2049)
        while data.count<=2048 {
            let n=read(fd,&buf,buf.count-data.count)
            if n<0 {
                if errno==EINTR {continue}
                return ""
            }
            if n==0 {break}
            data.append(buf,count:n)
        }
        guard data.count<=2048,
              let key=String(data:data,encoding:.utf8)?.clean,
              !key.isEmpty,key.utf8.allSatisfy({(33...126).contains($0)}) else{return ""}
        return key
    }

    static let transport:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.connectionProxyDictionary=["HTTPEnable":0,"HTTPSEnable":0,"SOCKSEnable":0]
        config.timeoutIntervalForResource=240
        return URLSession(configuration:config,delegate:ArkNoRedirect(),delegateQueue:nil)
    }()

    static func failure(_ code:Int)->Problem {
        switch code {
        case 401,403:return Problem("CodexBridge 鉴权失败，请检查本机密钥后重试。")
        case 429:return Problem("CodexBridge 正忙，请稍后重试。")
        case 502:return Problem("CodexBridge 生成中断，请检查 Codex 登录状态及额度。")
        default:return Problem("CodexBridge 返回 HTTP \(code)，请检查本机服务。")
        }
    }
    static func connection(_ error:Error)->Error {
        guard let e=error as? URLError,e.code != .cancelled else{return error}
        if e.code == .timedOut{return Problem("CodexBridge 响应超时，请稍后重试。")}
        return Problem("无法连接 CodexBridge，请检查本机 127.0.0.1:8317 服务。")
    }

    static let maxCheckBytes=64*1024

    // Model discovery sends no prompts or screenshots and runs no inference.
    static func check()async throws {
        let key=readKey()
        guard !key.isEmpty else{throw Problem(missing)}
        var req=URLRequest(url:URL(string:base+"/models")!,timeoutInterval:5)
        req.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        let bytes:URLSession.AsyncBytes,response:URLResponse
        do{(bytes,response)=try await transport.bytes(for:req)}catch{throw connection(error)}
        defer{bytes.task.cancel()}
        let code=(response as? HTTPURLResponse)?.statusCode ?? 0
        guard code==200 else{throw failure(code)}
        if response.expectedContentLength>Int64(maxCheckBytes) {
            throw Problem("本机接口响应过大。")
        }
        var data=Data()
        do {
            for try await byte in bytes {
                if data.count>=maxCheckBytes {throw Problem("本机接口响应过大。")}
                data.append(byte)
            }
        } catch let p as Problem {
            throw p
        } catch {
            throw connection(error)
        }
        guard let result=try? JSONSerialization.jsonObject(with:data) as? Ark.Object,
              let models=result["data"] as? [Ark.Object],
              models.contains(where:{$0["id"] as? String==model}) else{
            throw Problem("本机接口未提供 codex-local 模型。")
        }
    }
}
