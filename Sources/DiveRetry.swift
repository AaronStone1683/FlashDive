import Foundation

/// Proposals with no committed action can be corrected within the task budget.
/// A 429 is transient: wait, discard the old observation, then ask again. Never
/// resend a GUI action or retry an authentication/authorization failure.
struct DiveRetry {
    enum Cause:String {case `protocol`,transport,rateLimit}
    struct Plan {
        let cause:Cause
        let delay:TimeInterval
        let attempt:Int
        let serverDelay:TimeInterval?
    }
    static let rateLimitDelays:[TimeInterval]=[5,10,20,40,60]
    private var transportFailures=0
    private(set) var rateLimitFailures=0
    mutating func reset(){transportFailures=0;rateLimitFailures=0}
    mutating func recover(_ error:Error,actionCommitted:Bool,jitter:Double=Double.random(in:0...1))->Plan? {
        guard !actionCommitted,!(error is CancellationError) else{return nil}
        if (error as? URLError)?.code == .cancelled {return nil}
        // Only an actual HTTP status grants a rate-limit retry, never a model
        // response containing the string “HTTP 429”. Header contents aren't logged.
        if let http=error as? ArkHTTPFailure {
            if http.status==429 {
                guard rateLimitFailures<Self.rateLimitDelays.count else{return nil}
                let backoff=Self.rateLimitDelays[rateLimitFailures]
                rateLimitFailures+=1
                let spread=jitter.isFinite ? min(1,max(0,jitter)):0
                return Plan(cause:.rateLimit,delay:max(backoff,http.retryAfter ?? 0)+spread,
                            attempt:rateLimitFailures,serverDelay:http.retryAfter)
            }
            guard (500...599).contains(http.status) else{return nil}
        }
        let text=error.localizedDescription
        if text.contains("协议") {return Plan(cause:.protocol,delay:0.45,attempt:0,serverDelay:nil)}
        guard error is URLError || (error as? ArkHTTPFailure).map({(500...599).contains($0.status)})==true || text.contains("HTTP 5"),
              transportFailures<1 else{return nil}
        transportFailures+=1
        return Plan(cause:.transport,delay:0.45,attempt:transportFailures,serverDelay:nil)
    }

    /// Kept by the runner, not by one segment. A time-budget pause must not
    /// forget Retry-After and send too early after the user chooses Continue.
    struct Cooldown {
        private var deadline:Double?
        var pending:Bool {deadline != nil}
        mutating func schedule(_ delay:TimeInterval,now:Double=timeNow()) {
            let until=now+max(0,delay)
            deadline=until.isFinite ? until:Double.greatestFiniteMagnitude
        }
        func remaining(now:Double=timeNow())->TimeInterval {max(0,(deadline ?? now)-now)}
        mutating func clear(){deadline=nil}
    }

    static func verify()throws {
        let bad=Problem("可恢复错误预算检查失败")
        func http(_ status:Int,_ delay:String?=nil)->ArkHTTPFailure {
            ArkHTTPFailure(HTTPURLResponse(url:URL(string:"https://example.org/")!,statusCode:status,
                                          httpVersion:"HTTP/1.1",headerFields:delay.map{["Retry-After":$0]})!)
        }
        var retries=Self()
        for _ in 0..<40 {
            guard retries.recover(Problem("动作不符合协议"),actionCommitted:false)?.cause == .protocol else{throw bad}
        }
        guard retries.recover(Problem("HTTP 429"),actionCommitted:false)==nil,
              retries.recover(CancellationError(),actionCommitted:false)==nil,
              retries.recover(URLError(.cancelled),actionCommitted:false)==nil,
              retries.recover(Problem("协议错误"),actionCommitted:true)==nil,
              retries.recover(Problem("失去焦点"),actionCommitted:false)==nil,
              retries.recover(URLError(.timedOut),actionCommitted:false)?.cause == .transport,
              retries.recover(http(503),actionCommitted:false)==nil else{throw bad}
        retries.reset()
        guard retries.recover(http(503),actionCommitted:false)?.cause == .transport else{throw bad}
        for (index,delay) in Self.rateLimitDelays.enumerated() {
            let plan=retries.recover(http(429),actionCommitted:false,jitter:0)
            guard plan?.cause == .rateLimit,plan?.delay==delay,plan?.attempt==index+1 else{throw bad}
        }
        guard retries.recover(http(429),actionCommitted:false)==nil else{throw bad}
        retries.reset()
        guard retries.recover(http(429,"90"),actionCommitted:false,jitter:0)?.delay==90 else{throw bad}
        retries.reset()
        guard retries.recover(http(429,"0"),actionCommitted:false,jitter:0)?.delay==5 else{throw bad}
        retries.reset()
        guard retries.recover(http(429),actionCommitted:false,jitter:1)?.delay==6 else{throw bad}
        for status in [400,401,403,404,408] {
            guard retries.recover(http(status),actionCommitted:false)==nil else{throw bad}
        }
        let attempts=retries.rateLimitFailures
        guard retries.recover(http(429),actionCommitted:true)==nil,retries.rateLimitFailures==attempts else{throw bad}
        var cooldown=Cooldown()
        cooldown.schedule(90,now:100)
        guard cooldown.pending,cooldown.remaining(now:120)==70,cooldown.remaining(now:180)==10,
              cooldown.remaining(now:191)==0,cooldown.pending else{throw bad}
        cooldown.clear()
        guard !cooldown.pending,cooldown.remaining(now:200)==0 else{throw bad}
        print("RECOVERY PASS · 429 backoff / Retry-After minimum / 5 retries / fresh observation / budget-pause deadline / no replay after dispatch")
    }
}
