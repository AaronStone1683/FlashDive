import Foundation

/// Header-only failure metadata. Never retain the response, URL, headers or body.
/// Scheduling belongs to DiveLoop: a retry must capture a new frame/request.
struct ArkHTTPFailure: LocalizedError {
    let status:Int
    let retryAfter:TimeInterval?

    init(_ response:HTTPURLResponse,now:Date=Date()) {
        status=response.statusCode
        retryAfter=Self.retryDelay(response.value(forHTTPHeaderField:"Retry-After"),
                                  serverDate:response.value(forHTTPHeaderField:"Date"),now:now)
    }

    var errorDescription:String? {
        if status==429 {return "模型接口限流（HTTP 429）"}
        return "模型规划失败（HTTP \(status)），请检查权限、额度或请求参数。"
    }

    /// Bounded work on untrusted input; do not truncate and accidentally parse a
    /// shorter delay. OWS is SP/HTAB, not arbitrary whitespace or line breaks.
    private static func header(_ raw:String?)->String? {
        guard let raw,raw.utf8.prefix(129).count<=128 else{return nil}
        let value=raw.trimmingCharacters(in:CharacterSet(charactersIn:" \t"))
        return value.isEmpty ? nil:value
    }

    private static func retryDelay(_ raw:String?,serverDate:String?,now:Date)->TimeInterval? {
        guard let value=header(raw) else{return nil}
        if value.utf8.allSatisfy({(48...57).contains($0)}) {
            guard var seconds=Double(value),seconds.isFinite,seconds>=0 else{return nil}
            // Double's nearest rounding can shorten integers above 2^53. Compare
            // its exact integer rendering and round UP only when necessary.
            let digits=String(value.drop(while:{$0=="0"}))
            // nil uses printf's exact digits, not locale number formatting
            // (which can replace low significant digits with zeroes).
            let rendered=String(format:"%.0f",locale:nil,seconds)
            if rendered.count<digits.count || (rendered.count==digits.count && rendered<digits) {
                seconds=seconds.nextUp
            }
            return seconds.isFinite ? seconds:nil
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              let deadline=httpDate(value,now:now) else{return nil}
        var delay=deadline.timeIntervalSince(now)
        guard delay.isFinite else{return nil}
        if let value=header(serverDate),let server=httpDate(value,now:now) {
            // A fast client clock must not turn a future server deadline into
            // zero. A slow clock may over-wait; never subtract transit time or
            // shorten the local estimate using an untrusted Date header.
            delay=max(delay,deadline.timeIntervalSince(server))
        }
        guard delay.isFinite else{return nil}
        return max(0,delay)
    }

    private static func httpDate(_ value:String,now:Date)->Date? {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.calendar=calendar
        formatter.timeZone=calendar.timeZone
        formatter.isLenient=false
        // Parse legacy yy in a fixed leap-capable century, then resolve its
        // century explicitly. A sliding DateFormatter window excludes the
        // exact +50-year boundary, whereas RFC 9110 includes that instant.
        formatter.twoDigitStartDate=Date(timeIntervalSince1970:946684800) // 2000-01-01
        let formats:[(String,String,Bool)]=[
            (#"^[A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT$"#,
             "EEE, dd MMM yyyy HH:mm:ss 'GMT'",false),
            (#"^[A-Z][a-z]+, [0-9]{2}-[A-Z][a-z]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} GMT$"#,
             "EEEE, dd-MMM-yy HH:mm:ss 'GMT'",true),
            (#"^[A-Z][a-z]{2} [A-Z][a-z]{2}  [0-9] [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$"#,
             "EEE MMM  d HH:mm:ss yyyy",false),
            (#"^[A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$"#,
             "EEE MMM dd HH:mm:ss yyyy",false)
        ]
        for (pattern,format,legacy) in formats where value.range(of:pattern,options:.regularExpression) != nil {
            formatter.dateFormat=format
            guard var date=formatter.date(from:value) else{continue}
            if legacy {
                guard let upper=calendar.date(byAdding:.year,value:50,to:now) else{continue}
                var parts=calendar.dateComponents([.year,.month,.day,.hour,.minute,.second],from:date)
                let year=calendar.component(.year,from:upper)/100*100+(parts.year!%100)
                parts.year=year
                guard var candidate=calendar.date(from:parts) else{continue}
                if candidate>upper {
                    parts.year=year-100
                    guard let previous=calendar.date(from:parts) else{continue}
                    candidate=previous
                }
                date=candidate
            }
            // Full canonical round-trip rejects partial parses, impossible
            // dates, incorrect weekdays and Foundation's silent normalization.
            if formatter.string(from:date)==value,
               (1...9999).contains(calendar.component(.year,from:date)),
               calendar.component(.era,from:date)==1 {
                return date
            }
        }
        return nil
    }

    /// Pure, deterministic fixtures. Constructs only URL/HTTPURLResponse values;
    /// no URLSession, app, credentials, filesystem, clock reads or network I/O.
    static func verify()throws {
        enum FixtureFailure:Error {case failed(String)}
        func require(_ ok:Bool,_ name:String)throws {
            if !ok {throw FixtureFailure.failed(name)}
        }
        let instant=Date(timeIntervalSince1970:784111777) // Sun, 06 Nov 1994 08:49:37 GMT
        let now=instant.addingTimeInterval(-60)
        let deadline="Sun, 06 Nov 1994 08:49:37 GMT"
        let server="Sun, 06 Nov 1994 08:48:37 GMT"
        func failure(_ retry:String?,date:String?=nil,at:Date?=nil,status:Int=429,
                     extra:[String:String]=[:],url:String="https://fixture.invalid/")throws->Self {
            var headers=extra
            if let retry {headers["Retry-After"]=retry}
            if let date {headers["Date"]=date}
            guard let url=URL(string:url),
                  let response=HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers) else {
                throw FixtureFailure.failed("response construction")
            }
            return Self(response,now:at ?? now)
        }
        for (text,expected) in [("0",0.0),("000",0),("1",1),("60",60),("\t 120 \t",120),
                                ("86400",86400),("604800",604800),("3153600000",3153600000),
                                ("9007199254740991",9007199254740991),
                                ("9007199254740992",9007199254740992),
                                ("9007199254740993",9007199254740994),
                                ("18446744073709551615",18446744073709551616),
                                ("18446744073709551617",Double(18446744073709551616).nextUp)] {
            try require(try failure(text).retryAfter==expected,"delta seconds")
        }
        let long=String(repeating:"9",count:128)
        let longDelay=try failure(long).retryAfter
        try require(longDelay?.isFinite==true && longDelay!>=Double(long)!,"long finite delay is not capped")
        try require(try failure(String(repeating:"0",count:127)+"1").retryAfter==1,"bounded leading zeroes")
        try require(try failure("60",date:deadline,at:instant.addingTimeInterval(99999)).retryAfter==60,
                    "delta seconds ignore clock skew")
        for text:String? in [nil,""," ","\t","-1","-0","+1","1.5",".5","1e3","NaN","nan","Inf",
                            "Infinity","-Infinity","1 2","1\t2","1\n","1\r\n","１２","١٢","1, 2","0x10",
                            "1;secret","\u{00a0}1",String(repeating:"9",count:129),
                            String(repeating:"9",count:309),String(repeating:" ",count:129)+"1"] {
            try require(try failure(text).retryAfter==nil,"invalid delta/oversized input")
        }
        for text in [deadline,"Sunday, 06-Nov-94 08:49:37 GMT","Sun Nov  6 08:49:37 1994"] {
            try require(try failure(text).retryAfter==60,"HTTP date formats")
            try require(try failure(text,at:instant).retryAfter==0,"date equal to now")
            try require(try failure(text,at:instant.addingTimeInterval(60)).retryAfter==0,"past date")
            try require(try failure(text,at:now.addingTimeInterval(0.5)).retryAfter==59.5,"fractional local clock")
        }
        try require(try failure("Sun Nov 06 08:49:37 1994").retryAfter==60,"asctime zero-padded day")
        try require(try failure("Wed Nov 16 08:49:37 1994").retryAfter==864060,"asctime two-digit day")
        let boundaryClock=Date(timeIntervalSince1970:1784462400) // 2026-07-19 12:00:00 GMT
        for (text,expected) in [("Sunday, 19-Jul-76 11:59:59 GMT",1577923199.0),
                                ("Sunday, 19-Jul-76 12:00:00 GMT",1577923200),
                                ("Monday, 19-Jul-76 12:00:01 GMT",0)] {
            try require(try failure(text,at:boundaryClock).retryAfter==expected,"RFC 850 inclusive 50-year boundary")
        }
        try require(try failure("Friday, 31-Dec-99 23:59:59 GMT",at:Date(timeIntervalSince1970:1767225600)).retryAfter==0,
                    "RFC 850 century rollover")
        try require(try failure("Fri, 31 Dec 9999 23:59:59 GMT").retryAfter==253402300799-now.timeIntervalSince1970,
                    "long date delay is not capped")
        let leap=Date(timeIntervalSince1970:1709164800)
        try require(try failure("Thu, 29 Feb 2024 00:00:00 GMT",at:leap.addingTimeInterval(-1)).retryAfter==1,
                    "valid leap day")
        for text in ["Sun, 06 Nov 1994 08:49:37 GMT junk",deadline+", "+deadline,deadline+"\n",
                     "Mon, 06 Nov 1994 08:49:37 GMT","Sun, 32 Nov 1994 08:49:37 GMT",
                     "Thu, 29 Feb 2025 00:00:00 GMT","Sun, 06 Nov 1994 24:49:37 GMT",
                     "Sun, 06 Nov 1994 08:60:37 GMT","Sun, 06 Nov 1994 08:49:60 GMT",
                     "Sun, 06 Nov 1994 08:49:37 UTC","Sun, 06 Nov 1994 08:49:37 +0000",
                     "Sun, 06 Nov 1994 08:49:37","1994-11-06T08:49:37Z",
                     "Sun, 06 Nov 10000 08:49:37 GMT","Sun, 06 Nov 0000 08:49:37 GMT"] {
            try require(try failure(text).retryAfter==nil,"invalid date")
        }
        for date in [server,"Sunday, 06-Nov-94 08:48:37 GMT","Sun Nov  6 08:48:37 1994"] {
            try require(try failure(deadline,date:date,at:instant.addingTimeInterval(3600)).retryAfter==60,
                        "fast client uses server delay")
            try require(try failure(deadline,date:date,at:now.addingTimeInterval(-60)).retryAfter==120,
                        "slow client keeps conservative delay")
        }
        try require(try failure(deadline,date:deadline,at:instant.addingTimeInterval(1)).retryAfter==0,
                    "both clocks past deadline")
        for date:String? in [nil,"invalid",String(repeating:"9",count:129)] {
            try require(try failure(deadline,date:date).retryAfter==60,"invalid server date ignored")
        }
        for invalid in [Double.nan,Double.infinity,-Double.infinity] {
            try require(try failure(deadline,at:Date(timeIntervalSinceReferenceDate:invalid)).retryAfter==nil,
                        "invalid local clock")
        }
        for code in [200,301,400,401,403,408,429,500,502,503,599] {
            let error=try failure("120",status:code)
            try require(error.status==code && error.retryAfter==120,"status preserved")
            try require(error.localizedDescription.contains("HTTP \(code)"),"HTTP status semantics")
            if code==429 {try require(error.errorDescription=="模型接口限流（HTTP 429）","429 Chinese message")}
        }
        let lower=HTTPURLResponse(url:URL(string:"https://fixture.invalid/")!,statusCode:429,httpVersion:nil,
                                  headerFields:["rEtRy-AfTeR":"12","dAtE":server])!
        try require(Self(lower,now:now).retryAfter==12,"case-insensitive header lookup")
        let secret="fixture-sensitive-never-echo"
        for retry in [secret,"12",deadline] {
            let error=try failure(retry,date:secret,extra:["Authorization":"Bearer "+secret,
                "X-API-Key":secret,"Set-Cookie":secret,"X-Request-ID":secret],
                url:"https://fixture.invalid/\(secret)?key=\(secret)")
            let outputs=[error.localizedDescription,String(describing:error),String(reflecting:error),
                         String(describing:(error as NSError).userInfo)]
            try require(outputs.allSatisfy{!$0.contains(secret) && !$0.contains("fixture.invalid")},"privacy")
            try require(Mirror(reflecting:error).children.compactMap(\.label)==["status","retryAfter"],
                        "only whitelisted scalar metadata retained")
        }
    }
}
