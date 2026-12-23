"""Browser setup/read-only evidence via the existing Kimi WebBridge session."""
import json,urllib.request,subprocess
from pathlib import Path
OPENER=urllib.request.build_opener(urllib.request.ProxyHandler({}))
SESSION='liveagentbench-owned'
def call(action,args=None,timeout=25):
    req=urllib.request.Request('http://127.0.0.1:10086/command',json.dumps({'session':SESSION,'action':action,'args':args or {}}).encode(),{'Content-Type':'application/json'})
    with OPENER.open(req,timeout=timeout) as r:obj=json.load(r)
    # Daemon may wrap result, preserve errors for explicit harness handling.
    if obj.get('error'):raise RuntimeError(str(obj['error'])[:250])
    return obj

def compact(obj):
    if isinstance(obj,dict) and 'result' in obj:return obj['result']
    return obj

def navigate(url):return call('navigate',{'url':url,'newTab':True,'group_title':'LiveAgentBench'})

def capture(path):
    helper=Path(__file__).resolve().parents[1]/'tools/screenshot.sh'
    result=subprocess.run(['bash',str(helper),'-s',SESSION,'-f','jpeg','-q','65','-o',str(path)],capture_output=True,text=True,timeout=30)
    if result.returncode or not Path(path).is_file():raise RuntimeError('screenshot helper failed: '+result.stderr[-180:])
    return {'path':str(path),'bytes':Path(path).stat().st_size}
