"""Local, dependency-free scene host. Nothing served from results/oracles/source."""
from __future__ import annotations
import argparse, hashlib, json, mimetypes, os, re, threading, time, uuid
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlsplit, parse_qs
ROOT=Path(__file__).resolve().parents[1]
LOCK=threading.RLock()
RUNS={}
MAX_BODY=262144

def read_json(p):return json.loads(p.read_text())
def atomic_json(p,obj):
    tmp=p.with_suffix('.new');tmp.write_text(json.dumps(obj,ensure_ascii=False,indent=2));tmp.replace(p)
VALID_TASK_RE=re.compile(r'(?:[A-F][12]|D3|G1|X1)')
JUDGE_MODULES={'A':'AB','B':'AB','C':'CD','D':'CD','E':'EF','F':'EF','D3':'D3','E2':'E2','G1':'G1','X1':'X1'}
def judge_module_name(task:str)->str:
    if task in JUDGE_MODULES:return JUDGE_MODULES[task]
    return JUDGE_MODULES[task[0]]

def create_run(task,context):
    if not VALID_TASK_RE.fullmatch(task):raise ValueError('invalid task')
    manifest=read_json(ROOT/'tasks'/f'{task}.json')
    rid=time.strftime('%Y%m%d-%H%M%S')+'-'+task+'-'+uuid.uuid4().hex[:8]
    folder=ROOT/'results'/rid;folder.mkdir()
    inputs=[ROOT/'scenarios'/f'{task}.html',ROOT/'core'/'shared.js',ROOT/'tasks'/f'{task}.json',ROOT/'core'/'server.py',ROOT/'core'/'evaluate.py']
    group=judge_module_name(task)
    judge=ROOT/'core'/f'judge_{group}.py'
    if judge.is_file():inputs.append(judge)
    for name in ('core/run.py','adapters/launch_glide.mjs','adapters/glide_control.swift','tools/focus_bench.swift','adapters/browser.py'):
        if (ROOT/name).is_file():inputs.append(ROOT/name)
    for clip in manifest.get('audio_script',[]):
        audio=ROOT/'fixtures/audio'/Path(clip['url']).name
        if not audio.is_file():raise ValueError('audio fixture missing')
        inputs.append(audio)
    for p in inputs:
        frozen=folder/'provenance'/p.relative_to(ROOT);frozen.parent.mkdir(parents=True,exist_ok=True);frozen.write_bytes(p.read_bytes())
    meta={'run_id':rid,'task':task,'created_ns':time.monotonic_ns(),'created_at':time.time(),'manifest':manifest,'context':context,'hashes':{str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in inputs}}
    atomic_json(folder/'manifest.json',meta)
    run={'meta':meta,'events':[],'commands':[],'last_seq':0,'folder':folder,'start_sent':False}
    RUNS[rid]=run
    return meta

def append_event(run,event,source='scene'):
    if not isinstance(event,dict) or not isinstance(event.get('kind'),str) or len(event['kind'])>80:raise ValueError('bad event')
    event=dict(event);event['server_ns']=time.monotonic_ns();event['source']=source
    if source=='scene':
        seq=event.get('seq')
        if not isinstance(seq,int) or seq<1:raise ValueError('bad seq')
        if seq<=run['last_seq']:return False
        if seq!=run['last_seq']+1:raise ValueError('sequence gap')
        t=event.get('t');
        if not isinstance(t,(int,float)) or not 0<=t<86400000:raise ValueError('bad timestamp')
        if not isinstance(event.get('data',{}),dict):raise ValueError('bad data')
        run['last_seq']=seq
    run['events'].append(event)
    with (run['folder']/'events.jsonl').open('a') as f:f.write(json.dumps(event,ensure_ascii=False,allow_nan=False)+'\n')
    return True

class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def answer(self,obj,status=200):
        data=json.dumps(obj,ensure_ascii=False,allow_nan=False).encode();self.send_response(status);self.send_header('Content-Type','application/json; charset=utf-8');self.send_header('Cache-Control','no-store');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
    def body(self):
        n=int(self.headers.get('Content-Length','0'))
        if n<1 or n>MAX_BODY:raise ValueError('body length')
        origin=self.headers.get('Origin')
        if origin and origin!=f'http://{self.headers.get("Host")}':raise ValueError('foreign origin')
        return json.loads(self.rfile.read(n))
    def do_POST(self):
        try:
            obj=self.body();path=urlsplit(self.path).path
            with LOCK:
                if path=='/api/create':return self.answer(create_run(obj['task'],obj.get('context',{})))
                run=RUNS.get(obj.get('run'))
                if run is None:return self.answer({'error':'unknown run'},404)
                if path=='/api/event':
                    events=obj.get('events',[obj.get('event')])
                    if not isinstance(events,list) or len(events)>80:raise ValueError('batch size')
                    for e in events:append_event(run,e)
                    return self.answer({'ack':run['last_seq']})
                if path=='/api/control':
                    command=obj['command']
                    if not isinstance(command,dict):raise ValueError('bad command')
                    if command.get('type')=='start':
                        if run['start_sent']:raise ValueError('already started')
                        run['start_sent']=True
                    command={**command,'index':len(run['commands'])+1,'server_ns':time.monotonic_ns()}
                    run['commands'].append(command)
                    append_event(run,{'kind':'controller_command','data':command},'controller')
                    return self.answer(command)
                if path=='/api/note':
                    append_event(run,{'kind':obj['kind'],'data':obj.get('data',{})},'controller')
                    return self.answer({'ok':True})
                return self.answer({'error':'not found'},404)
        except (KeyError,ValueError,TypeError,OSError) as e:self.answer({'error':str(e)[:180]},400)
    def do_GET(self):
        parsed=urlsplit(self.path);path=parsed.path;q=parse_qs(parsed.query)
        try:
            if path=='/health':return self.answer({'ok':True,'runs':len(RUNS)})
            if path=='/api/clock':return self.answer({'monotonic_ns':time.monotonic_ns()})
            if path in ('/api/poll','/api/state'):
                with LOCK:
                    run=RUNS.get(q.get('run',[''])[0])
                    if run is None:return self.answer({'error':'unknown run'},404)
                    if path=='/api/poll':
                        after=int(q.get('after',['0'])[0]);return self.answer({'commands':[c for c in run['commands'] if c['index']>after]})
                    after=int(q.get('after',['0'])[0]);return self.answer({'meta':run['meta'],'events':run['events'][after:],'count':len(run['events'])})
            if path=='/':
                return self.answer({'name':'LiveAgentBench','tasks':sorted(p.stem for p in (ROOT/'tasks').glob('*.json'))})
            if path=='/shared.js':p=ROOT/'core'/'shared.js'
            elif re.fullmatch(r'/scene/(?:[A-F][12]|D3|G1|X1)',path):p=ROOT/'scenarios'/(path.rsplit('/',1)[-1]+'.html')
            elif re.fullmatch(r'/audio/(?:[A-F][12]|D3|G1|X1)-[A-Za-z0-9_-]+\.(wav|aiff|mp3)',path):p=ROOT/'fixtures'/path.lstrip('/')
            else:return self.answer({'error':'not found'},404)
            if not p.is_file():return self.answer({'error':'asset unavailable'},404)
            data=p.read_bytes();self.send_response(200);self.send_header('Content-Type',mimetypes.guess_type(p.name)[0] or 'application/octet-stream');self.send_header('Cache-Control','no-store');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
        except (ValueError,KeyError) as e:self.answer({'error':str(e)[:180]},400)
        except (BrokenPipeError,ConnectionResetError):pass

def main():
    p=argparse.ArgumentParser();p.add_argument('--port',type=int,default=31487);args=p.parse_args()
    server=ThreadingHTTPServer(('127.0.0.1',args.port),Handler)
    print(json.dumps({'ready':True,'port':args.port,'pid':os.getpid()}),flush=True)
    server.serve_forever()
if __name__=='__main__':main()
