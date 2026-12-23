import Foundation
import CoreGraphics
import ApplicationServices
let session=CGSessionCopyCurrentDictionary() as? [String:Any]
let locked=(session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
let console=(session?["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue ?? false
let login=(session?["kCGSessionLoginDoneKey"] as? NSNumber)?.boolValue ?? false
let result:[String:Any] = ["known":session != nil,"locked":locked,"onConsole":console,"loginDone":login,"guiAvailable":session != nil && !locked && console && login,"observerCaptureGranted":CGPreflightScreenCaptureAccess(),"observerAccessibilityGranted":AXIsProcessTrusted(),"monotonicNs":DispatchTime.now().uptimeNanoseconds]
let data=try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]);print(String(data:data,encoding:.utf8)!)
