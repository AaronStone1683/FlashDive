import Foundation

enum TaskClock {
    static func formatter(zone:TimeZone)->DateFormatter {
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.calendar=Calendar(identifier:.gregorian)
        f.timeZone=zone
        f.dateFormat="yyyy-MM-dd HH:mm"
        f.isLenient=false
        return f
    }
    static func snapshot(_ now:Date=Date(),zone:TimeZone = .current)->[String:String] {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=zone
        let f=formatter(zone:zone)
        var result=["now":f.string(from:now),"zone":zone.identifier]
        f.dateFormat="yyyy-MM-dd EEE"
        for (i,key) in ["today","tomorrow","dayAfterTomorrow"].enumerated(){
            if let date=calendar.date(byAdding:.day,value:i,to:now) {result[key]=f.string(from:date)}
        }
        return result
    }
}

struct TaskDate {
    let source:String
    let day:String
    let time:String?
    var fields:[String:String] {
        var result=["source":source,"date":day]
        result["time"]=time
        return result
    }
    static func resolve(_ goal:String,zone:TimeZone = .current)->[Self] {
        guard let detector=try? NSDataDetector(types:NSTextCheckingResult.CheckingType.date.rawValue) else{return []}
        let f=TaskClock.formatter(zone:zone)
        return detector.matches(in:goal,range:NSRange(goal.startIndex...,in:goal)).prefix(6).compactMap { m in
            guard let date=m.date,let range=Range(m.range,in:goal) else{return nil}
            let source=String(goal[range])
            let hasTime=source.range(of:#"(?:[0-9一二三四五六七八九十两零〇]\s*(?:点|時|时|[:：]\d)|\d\s*[ap]\.?m\.?)"#,options:[.regularExpression,.caseInsensitive]) != nil
            let stamp=f.string(from:date)
            return Self(source:source,day:String(stamp.prefix(10)),time:hasTime ? String(stamp.suffix(5)):nil)
        }
    }
}
