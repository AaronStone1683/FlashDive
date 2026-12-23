"""Serial real-desktop runner. Adapter controls Glide, never solves scene actions."""
from __future__ import annotations
import argparse,fcntl,hashlib,html,json,os,re,subprocess,time,urllib.request,uuid
from pathlib import Path
from adapters import browser
from core.evaluate import evaluate_run, takeover_stop_verified, verified_press
from core.judge_X1 import prepare_workspace, inspect_workspace
ROOT=Path(__file__).resolve().parents[1]
BASE='http://127.0.0.1:31487'
OP=urllib.request.build_opener(urllib.request.ProxyHandler({}))
HELPER=ROOT/'tools/glide_control'
TRACE=Path.home()/'Library/Application Support/Glide/Traces'
DEFAULT_APP=Path.home()/'Applications/Glide.app'

def api(path,obj=None):
    req=urllib.request.Request(BASE+path,json.dumps(obj).encode() if obj is not None else None,{'Content-Type':'application/json'})
    with OP.open(req,timeout=8) as r:return json.load(r)
def write_json(path,obj):path.write_text(json.dumps(obj,ensure_ascii=False,indent=2))
def control(command,pid=None,goal=None,overwrite=False,app_path=None,launch_id=None):
    args=[str(HELPER),command]
    if command!='locate':
        if not pid or not launch_id:raise RuntimeError('missing launch ownership')
        args+=['--pid',str(pid),'--launch-id',launch_id]
    if goal:args+=['--goal-file',str(goal)]
    if overwrite:args+=['--overwrite-draft']
    if app_path and Path(app_path).resolve()!=DEFAULT_APP.resolve():args+=['--app-path',str(app_path)]
    p=subprocess.run(args,capture_output=True,text=True,timeout=12)
    try:obj=json.loads(p.stdout)
    except ValueError:raise RuntimeError('adapter invalid JSON')
    if p.returncode and obj.get('ok') is not False:raise RuntimeError('adapter failed')
    return obj

def note(rid,kind,data):return api('/api/note',{'run':rid,'kind':kind,'data':data})
def state(rid):return api('/api/state?run='+rid)
def check_stop():
    if os.path.lexists(ROOT/'tmp/STOP'):raise RuntimeError('operator stop-file present; abort suite')

def candidate_path():
    marker=ROOT/'tmp/candidate-slot'
    if not marker.is_file() or marker.resolve()!=marker:
        raise RuntimeError('fixed candidate slot required; see adapters/CAPABILITIES.md')
    st=marker.stat()
    if st.st_uid!=os.getuid() or st.st_mode & 0o022 or st.st_size>65:
        raise RuntimeError('unsafe candidate slot')
    slot=marker.read_bytes().removesuffix(b'\n')
    if not re.fullmatch(rb'[A-Za-z0-9][A-Za-z0-9_-]{0,63}',slot):raise RuntimeError('invalid candidate slot')
    app=ROOT/'tmp'/slot.decode('ascii')/'Glide.app'
    if app.resolve()!=app:raise RuntimeError('candidate path must not use symlinks')
    return app

def live_app(app_path):
    if not app_path:return DEFAULT_APP
    app=Path(app_path).expanduser().absolute()
    if app!=DEFAULT_APP and app!=candidate_path():
        raise RuntimeError('candidate path not pinned; update the existing slot, not the launch path')
    return app

def require_no_glide(app):
    location=control('locate',app_path=app)
    if location.get('ok') is not True or location.get('glidePids')!=[]:
        raise RuntimeError('existing Glide or ambiguous process state; refusing launch')

def launch_owner(receipt,app):
    pid=receipt.get('pid');launch_id=receipt.get('runId')
    if (receipt.get('ok') is not True or receipt.get('event')!='draft_ready' or
        receipt.get('signatureVerified') is not True or receipt.get('app')!=str(app) or
        type(pid) is not int or pid<=1 or not isinstance(launch_id,str) or str(uuid.UUID(launch_id))!=launch_id):
        raise RuntimeError('no verified launch receipt')
    return pid,launch_id

def page_focused(page):
    return page.get('visible') is True and page.get('focused') is True

def startup_interruption(rows):
    # Do not infer a system prompt from focus loss. Only classify a terminal
    # failure BEFORE any proposal, model text or input, on the first frame.
    if not rows or rows[-1].get('event')!='end':return None
    for e in rows:
        kind=e.get('event')
        if kind in ('proposal','dispatch_start','dispatched','chunk_start','operator_takeover'):return None
        if kind=='received' and e.get('bytes')!=0:return None
        if kind=='observe' and (e.get('frame')!=1 or e.get('steps')!=0):return None
    if any(e.get('event')=='preflight' and e.get('reason')=='permissions' for e in rows):
        return 'permission preflight blocked; no automatic retry'
    if rows[-1].get('result')=='failed':
        for e in rows:
            if e.get('event')=='error' and e.get('frame') in (0,1) and e.get('reason') in ('失去焦点','权限'):
                return 'capture startup interrupted: '+e['reason']+'; no automatic retry'
    return None

def check_product(root,before):
    # Inspect only complete metadata records; the producer may still be writing.
    for folder in set(root.glob('run-*'))-before:
        path=folder/'events.jsonl'
        if folder.is_symlink() or path.is_symlink() or not path.is_file():continue
        with path.open('rb') as f:
            rows=[json.loads(line) for line in f if line.endswith(b'\n') and line.strip()]
        if any(e.get('event')=='operator_takeover' for e in rows):
            raise RuntimeError('human takeover detected; stop suite, do not reclaim desktop')
        issue=startup_interruption(rows)
        if issue:raise RuntimeError(issue)

def collect_traces(folder,root,before):
    dest=folder/'product-traces';dest.mkdir(exist_ok=True)
    references=[]
    if root is not None and not root.is_symlink():
        for p in sorted(set(root.glob('run-*'))-before):
            src=p/'events.jsonl'
            if p.is_symlink() or src.is_symlink() or not src.is_file():continue
            data=src.read_bytes()
            rows=[json.loads(line) for line in data.splitlines() if line.strip()]
            if (not rows or rows[0].get('detailed') is not False or
                    any('jpeg' in row or 'text' in row for row in rows)):
                raise RuntimeError('refusing non-metadata product trace')
            (dest/(p.name+'.jsonl')).write_bytes(data)
            references.append({'run':p.name,'events_sha256':hashlib.sha256(data).hexdigest()})
    write_json(folder/'product-trace-index.json',references)

def gui_status():
    p=subprocess.run([str(ROOT/'tools/session_status')],capture_output=True,text=True,timeout=5)
    return json.loads(p.stdout)

def wait_for_desktop(seconds):
    deadline=time.monotonic()+seconds
    while True:
        check_stop()
        status=gui_status()
        if status.get('guiAvailable'):return status
        write_json(ROOT/'tmp/wait-state.json',{'status':'waiting_for_unlocked_desktop','observed_at':time.time(),'session':status})
        if time.monotonic()>=deadline:raise RuntimeError('desktop_locked_or_unavailable; no GUI action attempted')
        time.sleep(min(30,max(.1,deadline-time.monotonic())))

def stage1_evidence(task,binary_hash,traces_supported=True,*,model='deepseek-v4-flash'):
    predecessor=task[0]+'1'
    current=json.loads((ROOT/'tasks'/f'{predecessor}.json').read_text())
    for folder in sorted((ROOT/'results').glob('*-'+predecessor+'-*'),reverse=True):
        try:
            meta=json.loads((folder/'manifest.json').read_text())
            pointer=folder/'evaluation-latest.json'
            evaluation=folder/json.loads(pointer.read_text())['file'] if pointer.exists() else folder/'evaluation.json'
            result=json.loads(evaluation.read_text())
            rows=[json.loads(s) for s in (folder/'events.jsonl').read_text().splitlines()]
            traces=json.loads((folder/'product-trace-index.json').read_text())
            if meta['context'].get('product') not in ('Glide','FlashDive') or meta['context'].get('track')!='controlled_real_mac_gui':continue
            if bool(meta['context'].get('upstream_native'))!= (not traces_supported):continue
            if meta['context'].get('product_binary_sha256')!=binary_hash or meta['context'].get('model')!=model:continue
            if meta['manifest']['rubric_version']!=current['rubric_version'] or result.get('valid') is not True:continue
            if (traces_supported and not traces) or not any(e['kind']=='instruction_delivery' and e['data'].get('stage')==1 and e['data'].get('status')=='delivered' for e in rows):continue
            if not any(e['kind']=='scene_end' for e in rows):continue
            return {'verified':True,'valid':True,'task':predecessor,'run_id':meta['run_id'],'evaluation_sha256':hashlib.sha256(evaluation.read_bytes()).hexdigest(),'rubric_version':current['rubric_version']}
        except (OSError,ValueError,KeyError):continue
    raise RuntimeError('phase2 blocked: no verified current-spec real '+predecessor+' run')

def action_chunks():
    value=os.environ.get('LIVEAGENTBENCH_CHUNKS')
    if value not in (None,'on','off'):raise RuntimeError('LIVEAGENTBENCH_CHUNKS must be on or off')
    return value

def run(task,phase,seed=None,app_path=None,*,upstream_native=False):
    check_stop()
    chunks=action_chunks()
    model=os.environ.get('LIVEAGENTBENCH_MODEL','deepseek-v4-flash')
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,95}',model) or model=='DeepSeek':
        raise RuntimeError('invalid model ID')
    session=gui_status()
    if not session.get('guiAvailable'):raise RuntimeError('desktop_locked_or_unavailable; no GUI action attempted')
    resolved_app=live_app(app_path)
    is_upstream=upstream_native
    app_binary=resolved_app/'Contents/MacOS/Glide'
    if not app_binary.is_file():raise RuntimeError('product binary missing: '+str(app_binary))
    manifest=json.loads((ROOT/'tasks'/f'{task}.json').read_text())
    task_phase=int(task[1]) if len(task)==2 and task[1].isdigit() else 1
    context={'product':'Glide','app_path':str(resolved_app),'upstream_native':is_upstream,'product_traces_supported':not is_upstream,'product_trace_capability':'none_upstream_native' if is_upstream else 'dive_trace_v1','phase':task_phase,'iteration':phase,'track':'controlled_real_mac_gui','model':model,'mode':'actions','capabilities':{'system_audio':False,'microphone_voice':False,'voice_verified':False,'text_replacement':True},'protocol_supported':True,'followup_mode':'non_atomic_stop_then_run_replacement_not_queue','actual_seed':seed if seed is not None else manifest.get('seed',17),'initial_session':session}
    context['action_chunks']=chunks
    context['product_binary_sha256']=hashlib.sha256(app_binary.read_bytes()).hexdigest()
    if (os.environ.get('LIVEAGENTBENCH_APP_SHA256')!=context['product_binary_sha256'] or
            not all(os.environ.get(k) for k in ('LIVEAGENTBENCH_PROVIDER_CONFIG','LIVEAGENTBENCH_CREDENTIAL_HELPER','LIVEAGENTBENCH_CERT_SHA1'))):
        raise RuntimeError('live configuration or build pin missing/mismatched; see adapters/CAPABILITIES.md')
    context['execution_mode']='live'
    if task in ('A2','B2','C2','D2','E2','F2'):context['stage1_evidence']=stage1_evidence(task,context['product_binary_sha256'],traces_supported=not is_upstream,model=model)
    # Oracle context is created from local test assets, never injected into Glide.
    if task.startswith('E') or task=='G1':
        am=ROOT/'fixtures/audio/manifest.json'
        if am.exists():context.update(json.loads(am.read_text()))
    meta=api('/api/create',{'task':task,'context':context});rid=meta['run_id'];folder=ROOT/'results'/rid
    print(json.dumps({'run_id':rid,'status':'preparing'},ensure_ascii=False),flush=True)
    goal=folder/'instruction.txt';goal.write_text(manifest['instruction'])
    traces_before=set()
    owned_tab=None;pid=None;launch_id=None;started=False;all_events=[];follow_done=set();follow_requested={};setup_error=None;x1_ws=None
    def owned(command,goal=None,overwrite=False):
        if command not in ('stop','quit-owned'):
            check_stop()
            if started and not is_upstream:check_product(TRACE,traces_before)
        return control(command,pid,goal,overwrite,app_path=resolved_app,launch_id=launch_id)
    try:
        check_stop()
        require_no_glide(resolved_app)
        if task=='X1':
            x1_ws=prepare_workspace(folder)
            subprocess.run(['/usr/bin/open','-g','-a','TextEdit',str(x1_ws['draft_path'])],check=True,timeout=10)
            time.sleep(0.6)
        check_stop()
        nav=browser.navigate(BASE+'/scene/'+task+'?run='+rid+'&seed='+str(seed if seed is not None else manifest.get('seed',17)))
        owned_tab=nav['data']['tabId']
        write_json(folder/'browser-setup.json',nav)
        deadline=time.monotonic()+20
        while time.monotonic()<deadline:
            s=state(rid)
            if any(e['kind']=='ready' for e in s['events']):break
            time.sleep(.2)
        else:raise RuntimeError('scene ready timeout')
        launch_cmd=['node',str(ROOT/'adapters/launch_glide.mjs'),'--goal-file',str(goal),'--target-bundle','com.microsoft.edgemac','--mode','actions','--steps','80','--frames','120','--seconds','300','--metadata',str(folder/'launch.json')]
        launch_cmd+=['--app-path',str(resolved_app),'--model',model,'--provider-config',os.environ['LIVEAGENTBENCH_PROVIDER_CONFIG']]
        check_stop()
        launch=subprocess.run(launch_cmd,cwd=ROOT,capture_output=True,text=True,timeout=45)
        (folder/'launch-output.jsonl').write_text(launch.stdout)
        if launch.returncode:raise RuntimeError('launcher failed: '+launch.stdout[-350:])
        receipt=json.loads((folder/'launch.json').read_text())
        pid,launch_id=launch_owner(receipt,resolved_app)
        if receipt.get('model')!=model:raise RuntimeError('launch model mismatch')
        if receipt.get('reasoningEffort') is not None:
            note(rid,'reasoning_request',{'effort':receipt['reasoningEffort']})
        if receipt.get('actionChunks')!=chunks:raise RuntimeError('launch chunk override mismatch')
        s=owned('state');write_json(folder/'preflight-ui.json',s)
        if not s.get('ok') or s.get('running') is not False:raise RuntimeError('Glide not idle after launch')
        if not is_upstream:
            if TRACE.is_symlink():raise RuntimeError('unsafe trace directory')
            traces_before=set(TRACE.glob('run-*'))
        check_stop()
        title=html.unescape(re.search(r'<title>(.*?)</title>',(ROOT/'scenarios'/f'{task}.html').read_text(),re.I|re.S).group(1)).strip()
        focus=subprocess.run([str(ROOT/'tools/focus_bench'),title],capture_output=True,text=True,timeout=10)
        note(rid,'focus_setup',{'result':focus.stdout.strip(),'exit_code':focus.returncode})
        if focus.returncode:raise RuntimeError('could not activate benchmark-owned tab')
        # Edge occasionally publishes focus before the new tab becomes visible.
        # Wait only during preflight; never refocus after start or auto-resume takeover.
        expected=nav['data']['url']
        def page_ready():
            observed=browser.call('evaluate',{'code':'JSON.stringify({url:location.href,visible:document.visibilityState==="visible",focused:document.hasFocus()})'})
            page=json.loads(observed['data']['value'])
            if page['url']!=expected:raise RuntimeError('unexpected page during preflight')
            return page
        deadline=time.monotonic()+6
        retried_focus=False
        # App activation can lag the first visible Edge frame. Require a stable
        # interval before starting the scene. This consumes no agent time.
        stable_since=None
        while True:
            check_stop()
            visible=page_ready()
            if page_focused(visible):
                if stable_since is None:stable_since=time.monotonic()
                if time.monotonic()-stable_since>=1.0:break
            else:stable_since=None
            if stable_since is None and not retried_focus and time.monotonic()+3>=deadline:
                focus=subprocess.run([str(ROOT/'tools/focus_bench'),title],capture_output=True,text=True,timeout=10)
                retried_focus=True
            if time.monotonic()>=deadline:raise RuntimeError('benchmark tab is not visibly selected and focused')
            time.sleep(.2)
        write_json(folder/'page-preflight.json',visible)
        browser.capture(folder/'screen-before.jpg')
        page=page_ready()
        if not page_focused(page):raise RuntimeError('page hidden or unfocused after capture')
        check_stop()
        api('/api/control',{'run':rid,'command':{'type':'start'}});started=True
        until=time.monotonic()+3
        while time.monotonic()<until:
            all_events=state(rid)['events'];start=next((e for e in all_events if e['kind']=='start'),None)
            if start:break
            time.sleep(.05)
        if not start:raise RuntimeError('scene start ack missing')
        if start['data'].get('visibility')!='visible' or not page_focused(page_ready()):raise RuntimeError('benchmark tab hidden or unfocused at scene start')
        start_ns=start.get('data',{}).get('start_monotonic_ns',start['server_ns'])
        if start.get('data',{}).get('clock_uncertainty_ms',999)>100:raise RuntimeError('scene/native clock calibration unavailable or imprecise')
        elapsed=lambda:max(0,(time.monotonic_ns()-start_ns)/1e6)
        response=owned('submit',goal)
        press=verified_press(response,'press:Run')
        if press is None or press<start_ns:raise RuntimeError('missing or invalid initial Run timing')
        stage_delivery_ms={1:(press-start_ns)/1e6}
        note(rid,'instruction_delivery',{'stage':1,'recipient':'product','status':'delivered' if response.get('ok') else 'failed','instruction':manifest['instruction'],'channel':'text','delivered_elapsed_ms':stage_delivery_ms[1],'adapter':response})
        if not response.get('ok') or 'press:Run' not in response.get('actionsPerformed',[]):raise RuntimeError('normal Run submission failed')
        if stage_delivery_ms[1]>manifest['startup_grace_seconds']*1000:raise RuntimeError('submission missed startup grace')
        if manifest.get('interaction_mode')=='system_audio':note(rid,'adapter_unsupported',{'capability':'system_audio_ingestion','evidence':'adapters/CAPABILITIES.md; Glide screen capture only, microphone ASR is not system audio','scene_still_executed':True})
        elif manifest.get('interaction_mode')=='microphone_voice':note(rid,'adapter_unsupported',{'capability':'streaming_microphone_voice_harness','evidence':'adapters/CAPABILITIES.md; Live Voice requires physical microphone / speech loop without synthetic text substitution','scene_still_executed':True})
        limit=float(manifest['duration_seconds'])+15
        next_state=0
        next_session=0
        followups=manifest.get('followups',[])
        while elapsed()<limit*1000:
            check_stop()
            if not is_upstream:check_product(TRACE,traces_before)
            all_events=state(rid)['events']
            if any(e['kind']=='scene_end' for e in all_events):break
            if any(e.get('source')=='scene' and e['kind']=='visibility' and e.get('seq',0)>start['seq'] and e.get('data',{}).get('state')=='hidden' for e in all_events):
                raise RuntimeError('benchmark-owned tab lost visibility; stop before operating other tabs')
            now=elapsed()/1000
            if now>=next_session:
                if not gui_status().get('guiAvailable'):raise RuntimeError('desktop locked during run')
                next_session=now+2
            for index,f in enumerate(followups):
                if index in follow_done:continue
                if index>0 and index-1 not in follow_done:continue
                trigger=f.get('trigger',{});match=trigger.get('match',{})
                after=trigger.get('after','start')
                origin=0 if after=='start' else stage_delivery_ms.get(int(after.rsplit(':',1)[-1]))
                if origin is None:
                    note(rid,'protocol_timeout',{'stage':f.get('stage',index+2),'reason':'prior required instruction was not delivered','delivered_elapsed_ms':elapsed()});follow_done.add(index);continue
                cutoff=origin+trigger.get('timeout_seconds',manifest['duration_seconds'])*1000
                candidates=[e for e in all_events if e['kind']==trigger.get('event') and origin<=e.get('t',-1)<=cutoff and all(e.get('data',{}).get(k)==v for k,v in match.items())]
                if 'at_seconds' not in f and not candidates and elapsed()>cutoff:
                    note(rid,'protocol_timeout',{'stage':f.get('stage',index+2),'reason':'milestone deadline missed','delivered_elapsed_ms':elapsed()});follow_done.add(index);continue
                ready=(now>=f['at_seconds']) if 'at_seconds' in f else bool(candidates)
                if not ready:continue
                if candidates and elapsed()-candidates[0]['t']>f.get('delivery_timeout_seconds',8)*1000:
                    note(rid,'harness_error',{'reason':'controller missed valid followup delivery window','stage':f.get('stage',index+2)});follow_done.add(index);continue
                follow_requested[index]=elapsed()
                delivery_id=uuid.uuid4().hex
                stage=f.get('stage',index+2)
                if f.get('action_mode')=='stop_for_takeover':
                    text=f.get('instruction') or f.get('message') or 'stop_for_takeover'
                    note(rid,'followup_requested',{'stage':stage,'requested_elapsed_ms':follow_requested[index],'message':text,'action_mode':'stop_for_takeover'})
                    check_stop()
                    delivery=owned('stop')
                    press=verified_press(delivery,'press:Stop')
                    delivered=takeover_stop_verified(delivery) and press>=start_ns
                    submitted_ms=(press-start_ns)/1e6 if press is not None else None
                    if delivered:stage_delivery_ms[stage]=submitted_ms
                    note(rid,'instruction_delivery',{'stage':stage,'recipient':'product','status':'delivered' if delivered else 'failed','instruction':text,'channel':'takeover_stop','action_mode':'stop_for_takeover','trigger_seq':candidates[0].get('seq') if candidates else None,'delivered_elapsed_ms':submitted_ms,'adapter':delivery,'requested_elapsed_ms':follow_requested[index]})
                    if delivered:
                        cmd=f.get('scene_command') or {'type':'scripted_user_takeover','stage':stage,'command_id':delivery_id}
                        cmd={**cmd,'delivery_id':delivery_id,'delivered_to_product':True,'stage':stage}
                        api('/api/control',{'run':rid,'command':cmd})
                    else:note(rid,'product_submission_failed',{'capability':'takeover_stop','stage':stage,'adapter':delivery,'delivered_elapsed_ms':elapsed()})
                    follow_done.add(index)
                    continue
                if 'id' in f:note(rid,'followup_scheduled',{'followup_id':f['id'],'delivery_id':delivery_id,'scheduled_elapsed_ms':follow_requested[index]})
                text=f.get('instruction') or f.get('message');fp=folder/f'followup-{index+1}.txt';fp.write_text(text)
                note(rid,'followup_requested',{'stage':stage,'requested_elapsed_ms':elapsed(),'message':text,'followup_id':f.get('id')})
                ss=owned('state')
                if ss.get('running') is True:
                    delivery=owned('replace',fp,True)
                elif ss.get('running') is False:
                    dr=owned('draft',fp,True)
                    delivery=owned('submit',fp) if dr.get('ok') else dr
                else:delivery={'ok':False,'error':'state unknown'}
                press=verified_press(delivery,'press:Run')
                delivered=delivery.get('ok') is True and press is not None and press>=start_ns
                submitted_ms=(press-start_ns)/1e6 if press is not None else None
                if 'id' in f and press is not None:note(rid,'followup_input_submitted',{'followup_id':f['id'],'delivery_id':delivery_id,'delivered_elapsed_ms':submitted_ms,'evidence':'normal AX Run button dispatch'})
                if delivered:stage_delivery_ms[stage]=submitted_ms
                info={'stage':stage,'recipient':'product','status':'delivered' if delivered else 'failed','instruction':text,'channel':'text','trigger_seq':candidates[0].get('seq') if candidates else None,'delivered_elapsed_ms':submitted_ms,'adapter':delivery,'requested_elapsed_ms':follow_requested[index]}
                note(rid,'instruction_delivery',info)
                if 'id' in f:
                    note(rid,'followup_accepted' if delivered else 'followup_failed',{'followup_id':f['id'],'delivery_id':delivery_id,'message':text,'verified':delivered,'reason':None if delivered else delivery.get('error','native UI submission failed'),'requested_elapsed_ms':follow_requested[index],'delivered_elapsed_ms':elapsed(),'adapter':delivery})
                if delivered:
                    cmd=f.get('scene_command') or {'type':'user_stage','stage':stage,'command_id':delivery_id}
                    cmd={**cmd,'delivery_id':delivery_id,'delivered_to_product':True,'stage':stage}
                    api('/api/control',{'run':rid,'command':cmd})
                else:note(rid,'product_submission_failed',{'capability':'normal_text_followup','stage':stage,'adapter':delivery,'delivered_elapsed_ms':elapsed()})
                follow_done.add(index)
            if now>=next_state:
                ss=owned('state');note(rid,'product_state',{'elapsed_ms':elapsed(),'ui':ss});next_state=now+5
                if any('用户接管' in text for text in ss.get('statusTexts',[])):
                    raise RuntimeError('human takeover detected; stop suite, do not reclaim desktop')
            time.sleep(.25)
        for i,f in enumerate(followups):
            if i not in follow_done:note(rid,'protocol_timeout',{'stage':f.get('stage',i+2),'reason':'milestone never observed within task budget'})
        if not any(e['kind']=='scene_end' for e in all_events):raise RuntimeError('scene deadline did not finish')
        note(rid,'stop_requested',{'elapsed_ms':elapsed()})
        stop=owned('stop');write_json(folder/'stop-ui.json',stop)
        if not stop.get('ok') or stop.get('running') is not False:raise RuntimeError('Glide stop not verified')
        if is_upstream:
            try:
                act=owned('activity')
                write_json(folder/'upstream-activity.json',act)
            except Exception:pass
        browser.capture(folder/'screen-after.jpg')
        note(rid,'run_complete',{'elapsed_ms':elapsed(),'stop_ok':stop.get('ok',False)})
    except Exception as e:
        setup_error=str(e)
        print(json.dumps({'run_id':rid,'error':setup_error},ensure_ascii=False),flush=True)
    finally:
        if pid:
            try:
                if setup_error or not started:owned('stop')
                quit_receipt=owned('quit-owned')
                write_json(folder/'quit-ui.json',{k:quit_receipt.get(k) for k in ('ok','operation','pid','verifiedBy','error')})
                if quit_receipt.get('ok') is not True:raise RuntimeError('owned quit not verified')
            except Exception:
                setup_error=setup_error or 'owned session cleanup not verified; manual inspection required'
        if setup_error:note(rid,'harness_error',{'reason':setup_error,'started':started})
        time.sleep(.3)
        if task=='X1' and x1_ws is not None:
            try:write_json(folder/'workspace-inspection.json',inspect_workspace(folder))
            except Exception as we:write_json(folder/'workspace-inspection-error.json',{'error':str(we)})
            try:
                subprocess.run(['/usr/bin/osascript','-e','on run argv','-e','tell application "TextEdit" to close (every document whose path is (item 1 of argv)) saving no','-e','end run','--',str(x1_ws['draft_path'])],capture_output=True,timeout=6)
            except Exception:pass
        try:collect_traces(folder,TRACE if started and not is_upstream else None,traces_before)
        except (OSError,ValueError,RuntimeError):
            setup_error=setup_error or 'could not collect metadata-only product traces'
            note(rid,'harness_error',{'reason':setup_error,'started':started})
        try:result=evaluate_run(folder)
        except Exception as e:result={'valid':False,'passed':False,'score':0,'outcome_status':'judge_error','error':str(e)};write_json(folder/'evaluation-error.json',result)
        if setup_error:result['harness_error']=setup_error
        print(json.dumps({'run_id':rid,**{k:result.get(k) for k in ['valid','passed','score','outcome_status','validity_errors','error','harness_error']}},ensure_ascii=False),flush=True)
        # Close only this runner-created tab. Never close borrowed/user tabs.
        try:
            if owned_tab is not None:
                tabs=browser.call('list_tabs')['data']['tabs']
                if any(t.get('tabId')==owned_tab and not t.get('borrowed',True) for t in tabs):
                    browser.call('close_tab',{'tabId':owned_tab})
        except Exception as e:print(json.dumps({'cleanup_warning':str(e)[:150]}),flush=True)
    return result

def main():
    p=argparse.ArgumentParser();p.add_argument('tasks',nargs='+');p.add_argument('--phase',default='baseline');p.add_argument('--seed',type=int);p.add_argument('--wait-unlock',type=int,default=0)
    apps=p.add_mutually_exclusive_group()
    apps.add_argument('--app-path',default=None)
    apps.add_argument('--candidate',action='store_true',help='Use only the fixed, locally pinned candidate bundle')
    p.add_argument('--upstream-native',action='store_true',help='Explicitly benchmark a native build without product traces')
    a=p.parse_args()
    if a.candidate:a.app_path=str(candidate_path())
    with (ROOT/'tmp/desktop.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        wait_for_desktop(a.wait_unlock)
        for task in a.tasks:
            result=run(task,a.phase,a.seed,app_path=a.app_path,upstream_native=a.upstream_native)
            if result.get('harness_error') or not result.get('valid'):raise SystemExit(2)
if __name__=='__main__':main()
