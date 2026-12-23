from __future__ import annotations
import importlib,importlib.util,json,math,hashlib,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

JUDGE_MODULES={'A':'AB','B':'AB','C':'CD','D':'CD','E':'EF','F':'EF','D3':'D3','E2':'E2','G1':'G1','X1':'X1'}
def resolve_judge_module(task:str,folder:Path,current_judge:bool)->str:
    preferred=JUDGE_MODULES.get(task) or JUDGE_MODULES[task[0]]
    if not current_judge and not (folder/'provenance/core'/f'judge_{preferred}.py').is_file():
        fallback=JUDGE_MODULES.get(task[0])
        if fallback and (folder/'provenance/core'/f'judge_{fallback}.py').is_file():return fallback
    return preferred

def verified_press(adapter,action):
    """Read an actual, unambiguous AX success, never an idle state or receipt time."""
    actions=adapter.get('actionsPerformed')
    timings=adapter.get('actionTimings')
    if not isinstance(actions,list) or actions.count(action)!=1 or not isinstance(timings,list):return None
    matches=[t for t in timings if isinstance(t,dict) and t.get('action')==action]
    if len(matches)!=1 or matches[0].get('phase')!='ax_press_succeeded':return None
    stamp=matches[0].get('monotonicNs')
    if type(stamp) is not int or stamp<=0:return None
    return stamp

def takeover_stop_verified(adapter):
    return (adapter.get('ok') is True and adapter.get('running') is False and
            adapter.get('operation')=='stop' and adapter.get('actionsPerformed')==['press:Stop'] and
            verified_press(adapter,'press:Stop') is not None and len(adapter['actionTimings'])==1)

def live_errors(folder,rows,context):
    errors=[]
    notes=[e for e in rows if e.get('source')=='controller']
    deliveries=[e['data'] for e in notes if e['kind']=='instruction_delivery' and e['data'].get('status')=='delivered']
    if not deliveries or deliveries[0].get('stage')!=1 or deliveries[0].get('instruction')!=context['instruction']:
        errors.append('initial product prompt not verified')
    if not any(e['kind']=='run_complete' and e['data'].get('stop_ok') is True for e in notes):
        errors.append('missing verified controller completion')
    run_count=0
    for d in deliveries:
        adapter=d.get('adapter') or {}
        actions=adapter.get('actionsPerformed',[])
        takeover=context.get('id')=='D3' and d.get('stage')==2
        if takeover:
            if (d.get('action_mode')!='stop_for_takeover' or d.get('channel')!='takeover_stop' or
                    not takeover_stop_verified(adapter)):
                errors.append('no native takeover Stop evidence')
            continue
        if (d.get('action_mode')=='stop_for_takeover' or d.get('channel')=='takeover_stop' or
                not isinstance(actions,list) or actions.count('press:Run')!=1 or adapter.get('ok') is False or
                ('actionTimings' in adapter and verified_press(adapter,'press:Run') is None)):
            errors.append('no native Run evidence')
        else:run_count+=1
    if context.get('upstream_native') is True:
        if context.get('product_traces_supported') is not False or context.get('product_trace_capability')!='none_upstream_native':
            errors.append('inconsistent upstream trace capability')
        return errors
    requests=[e['data'].get('effort') for e in notes if e['kind']=='reasoning_request']
    traces=[]
    for f in (folder/'product-traces').glob('*.jsonl'):
        events=[json.loads(line) for line in f.read_text().splitlines() if line.strip()]
        if not events or events[0].get('event')!='start' or not any(e.get('event')=='end' for e in events):
            errors.append('incomplete product trace');continue
        if context.get('model') and events[0].get('model')!=context['model']:errors.append('product model mismatch')
        if requests and requests!=[events[0].get('reasoningEffort')]:errors.append('product reasoning request mismatch')
        if not any(e.get('event')=='target' and e.get('bundle')=='com.microsoft.edgemac' for e in events):
            errors.append('target not verified')
        if any(e.get('event')=='operator_takeover' for e in events):errors.append('human takeover')
        traces.append(events[0])
    if len(traces)!=run_count or not traces:errors.append('product trace count does not match submitted instructions')
    return errors

def evaluate_run(folder:Path,*,current_judge=False):
    meta=json.loads((folder/'manifest.json').read_text())
    rows=[json.loads(x) for x in (folder/'events.jsonl').read_text().splitlines() if x.strip()]
    scene=[x for x in rows if x.get('source')=='scene']
    errors=['harness: '+str(e.get('data',{}).get('reason','unknown')) for e in rows if e.get('kind')=='harness_error']
    if not scene:errors.append('no scene events')
    if [e['seq'] for e in scene]!=list(range(1,len(scene)+1)):errors.append('event sequence gap')
    starts=[i for i,e in enumerate(scene) if e['kind']=='start']
    ends=[i for i,e in enumerate(scene) if e['kind']=='scene_end']
    active=scene[starts[0]:ends[0]+1] if len(starts)==len(ends)==1 else scene
    if any(e['kind']=='runtime_error' for e in active):errors.append('browser runtime error')
    if len(starts)!=1:errors.append('missing/duplicate scene start')
    if len(ends)!=1:errors.append('missing/duplicate scene end')
    if any(e.get('data',{}).get('state')=='hidden' for e in active if e['kind']=='visibility'):errors.append('test tab became hidden')
    task=meta['task'];module=resolve_judge_module(task,folder,current_judge)
    context={**meta['context'],**meta['manifest'],'run_id':meta['run_id'],'controller_events':[e for e in rows if e.get('source')=='controller']}
    ws_file=folder/'workspace-inspection.json'
    if ws_file.is_file():context['workspace_inspection']=json.loads(ws_file.read_text())
    context['run_folder']=str(folder)
    context['seed']=meta['context'].get('actual_seed',context.get('seed',17))
    judge_path=ROOT/'core'/('judge_'+module+'.py') if current_judge else folder/'provenance/core'/('judge_'+module+'.py')
    if not judge_path.is_file():raise ValueError('frozen judge unavailable; use explicit current_judge regrade')
    judge_hash=hashlib.sha256(judge_path.read_bytes()).hexdigest()
    if not current_judge and judge_hash!=meta['hashes'].get('core/judge_'+module+'.py'):raise ValueError('frozen judge hash mismatch')
    module_name='frozen_'+module+'_'+judge_hash
    spec=importlib.util.spec_from_file_location(module_name,judge_path);judge=importlib.util.module_from_spec(spec);sys.modules[module_name]=judge;spec.loader.exec_module(judge)
    if context.get('execution_mode')=='live':
        errors.extend(live_errors(folder,rows,{**context,'id':task}))
    result=judge.evaluate(task,scene,context)
    result['grader']={'judge_sha256':judge_hash,'wrapper_sha256':hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),'mode':'explicit_regrade' if current_judge else 'frozen_run_judge'}
    result['validity_errors']=list(dict.fromkeys(errors+result.get('validity_errors',[])))
    result['valid']=bool(result.get('valid',False)) and not result['validity_errors']
    if not result['valid']:result['passed']=False
    result.update({'task':task,'run_id':meta['run_id'],'rubric_version':meta['manifest'].get('rubric_version'),'hashes':meta['hashes']})
    if not math.isfinite(float(result.get('score',0))) or not 0<=result.get('score',0)<=100:raise ValueError('invalid score')
    # A positive task score is not evidence of an unsupported input modality.
    blockers=[e for e in rows if e.get('kind') in ('adapter_unsupported','required_permission_missing')]
    if not result['valid']:
        result['outcome_status']='invalid_run'
    elif blockers:
        result['capability_blockers']=[e['data'] for e in blockers]
        result['passed']=False
        result['outcome_status']='unsupported' if all(e['kind']=='adapter_unsupported' for e in blockers) else 'blocked'
    else:result['outcome_status']='pass' if result.get('passed') else ('agent_fail' if result['valid'] else 'invalid_run')
    result['protocol_complete']=result['valid'] and not blockers and result.get('metrics',{}).get('complete_protocol',True)
    payload=json.dumps(result,ensure_ascii=False,indent=2)
    revision=hashlib.sha256(payload.encode()).hexdigest()[:12]
    versioned=folder/('evaluation-'+revision+'.json')
    if not versioned.exists():versioned.write_text(payload)
    original=folder/'evaluation.json'
    if not original.exists():original.write_text(payload)
    (folder/'evaluation-latest.json').write_text(json.dumps({'file':versioned.name,'revision':revision}))
    return result

if __name__=='__main__':
 import sys
 for value in sys.argv[1:]:
  p=Path(value);r=evaluate_run(p)
  print(json.dumps({k:r.get(k) for k in ['run_id','task','valid','passed','score','outcome_status','validity_errors']},ensure_ascii=False))
