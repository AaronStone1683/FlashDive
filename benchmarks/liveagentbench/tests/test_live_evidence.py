"""Contract checks only; no product, network or desktop access."""
import json
import tempfile
import unittest
from unittest.mock import patch
from core import run
from pathlib import Path
from core.evaluate import live_errors, ROOT


class LiveEvidenceTests(unittest.TestCase):
    def setUp(self):
        (ROOT/'tmp').mkdir(exist_ok=True,mode=0o700)
        tmp=tempfile.TemporaryDirectory(dir=ROOT/'tmp');self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name); (self.root/'product-traces').mkdir()
        self.file=self.root/'product-traces/fixture.jsonl'
        self.trace=[{'event':'start'},{'event':'target','bundle':'com.microsoft.edgemac'},{'event':'end','result':'cancelled'}]
        self.delivery={'stage':1,'instruction':'fixture','status':'delivered','adapter':{'actionsPerformed':['press:Run']}}
        self.rows=[{'source':'controller','kind':'instruction_delivery','data':self.delivery},
                   {'source':'controller','kind':'run_complete','data':{'stop_ok':True}}]

    def errors(self,**context):
        self.file.write_text('\n'.join(map(json.dumps,self.trace)))
        return live_errors(self.root,self.rows,{'instruction':'fixture',**context})

    def test_controller_stop_is_not_a_model_failure(self):
        self.assertEqual(self.errors(),[])

    def test_no_ui_receipt(self):
        self.delivery['adapter']={}
        self.assertIn('no native Run evidence',self.errors())

    def test_wrong_task(self):
        self.delivery['instruction']='unexpected'
        self.assertIn('initial product prompt not verified',self.errors())

    def test_scene_cannot_claim_native_delivery(self):
        self.rows[0]['source']='scene'
        self.assertIn('initial product prompt not verified',self.errors())

    def test_explicit_reasoning_binding(self):
        self.rows.insert(0,{'source':'controller','kind':'reasoning_request','data':{'effort':'minimal'}})
        self.assertIn('product reasoning request mismatch',self.errors())
        self.trace[0]['reasoningEffort']='disabled'
        self.assertIn('product reasoning request mismatch',self.errors())
        self.trace[0]['reasoningEffort']='minimal'
        self.assertEqual(self.errors(),[])

    def test_model_binding(self):
        self.assertIn('product model mismatch',self.errors(model='fixture'))
        self.trace[0]['model']='other'
        self.assertIn('product model mismatch',self.errors(model='fixture'))
        self.trace[0]['model']='fixture'
        self.assertEqual(self.errors(model='fixture'),[])

    def test_wrong_target(self):
        self.trace[1]['bundle']='other'
        self.assertIn('target not verified',self.errors())

    def test_missing_end(self):
        self.trace.pop()
        self.assertIn('incomplete product trace',self.errors())

    def test_missing_followup_trace(self):
        self.rows.append({'source':'controller','kind':'instruction_delivery','data':{**self.delivery,'stage':2}})
        self.assertIn('product trace count does not match submitted instructions',self.errors())

    def add_stop(self):
        adapter={'operation':'stop','ok':True,'running':False,'actionsPerformed':['press:Stop'],
                 'actionTimings':[{'action':'press:Stop','phase':'ax_press_succeeded','monotonicNs':100}]}
        self.rows.insert(1,{'source':'controller','kind':'instruction_delivery','data':{
            'stage':2,'channel':'takeover_stop','status':'delivered','action_mode':'stop_for_takeover','adapter':adapter}})
        return adapter

    def test_d3_real_stop_no_run_or_extra_trace(self):
        self.add_stop()
        self.assertEqual(self.errors(id='D3'),[])
        self.rows.insert(2,{'source':'controller','kind':'instruction_delivery','data':{**self.delivery,'stage':3}})
        self.assertIn('product trace count does not match submitted instructions',self.errors(id='D3'))
        (self.file.parent/'resumed.jsonl').write_bytes(self.file.read_bytes())
        self.assertEqual(self.errors(id='D3'),[])
        self.assertIn('no native Run evidence',self.errors(id='D1'))

    def test_takeover_rejects_idle_fabricated_or_ambiguous_stop(self):
        adapter=self.add_stop()
        for change in [{'actionsPerformed':[]},{'actionsPerformed':['press:Stop','press:Run']},
                       {'actionsPerformed':['press:Run']},{'actionTimings':[]},{'ok':False},
                       {'running':True},{'operation':'replace'}, {'actionTimings':adapter['actionTimings']*2},
                       {'actionTimings':[{'action':'press:Stop','phase':'requested','monotonicNs':100}]},
                       {'actionTimings':[{'action':'press:Stop','phase':'ax_press_succeeded','monotonicNs':False}]}]:
            with self.subTest(change=change):
                self.rows[1]['data']['adapter']={**adapter,**change}
                self.assertIn('no native takeover Stop evidence',self.errors(id='D3'))
        self.rows[1]['data'].update(adapter=adapter,channel='text')
        self.assertIn('no native takeover Stop evidence',self.errors(id='D3'))

    def test_only_single_run_for_normal_delivery(self):
        for actions in [['press:Stop'],['press:Run','press:Run'],'press:Run']:
            self.delivery['adapter']['actionsPerformed']=actions
            self.assertIn('no native Run evidence',self.errors(id='D3'))
        self.delivery['adapter']['actionsPerformed']=['set:Command','press:Stop','press:Run']
        self.assertEqual(self.errors(id='F1'),[])

    def test_no_trace_exception_is_explicit_and_keeps_ui_checks(self):
        context={'product_traces_supported':False,'product_trace_capability':'none_upstream_native'}
        self.assertTrue(live_errors(self.root,self.rows,{'instruction':'fixture',**context}))
        context.update(instruction='fixture',upstream_native=True)
        self.assertEqual(live_errors(self.root,self.rows,context),[])
        self.delivery['adapter']['actionsPerformed']=['press:Stop']
        self.assertIn('no native Run evidence',live_errors(self.root,self.rows,context))

    def test_chunk_context_override_is_explicit(self):
        for setting in (None,'on','off','true'):
            env={} if setting is None else {'LIVEAGENTBENCH_CHUNKS':setting}
            with patch.dict(run.os.environ,env,clear=True):
                if setting=='true':
                    with self.assertRaises(RuntimeError):run.action_chunks()
                else:self.assertEqual(run.action_chunks(),setting)

    def test_candidate_path_does_not_imply_no_trace(self):
        for extra,expected in [([],False),(['--upstream-native'],True)]:
            (self.root/'tmp').mkdir(exist_ok=True)
            argv=['runner','D1','--app-path','tmp/Candidate.app',*extra]
            with patch.object(run,'ROOT',self.root),patch('sys.argv',argv),patch.object(run,'wait_for_desktop'), \
                 patch.object(run,'run',return_value={'valid':True}) as launch:
                run.main()
                self.assertEqual(launch.call_args.kwargs,{'app_path':'tmp/Candidate.app','upstream_native':expected})

    def test_unfocused_or_hidden_cannot_start(self):
        for visible,focused in [(False,True),(True,False),(True,None),(True,'true'),(True,True)]:
            self.assertEqual(run.page_focused({'visible':visible,'focused':focused,'frontIsEdge':True}),
                             visible is True and focused is True)

    def test_stop_marker_and_existing_instance_are_respected(self):
        (self.root/'tmp').mkdir();marker=self.root/'tmp/STOP';marker.write_text('operator')
        with patch.object(run,'ROOT',self.root),patch.object(run,'gui_status') as gui:
            with self.assertRaises(RuntimeError):run.run('A1','fixture')
            gui.assert_not_called()
            self.assertEqual(marker.read_text(),'operator')
        with patch.object(run,'control',return_value={'ok':True,'glidePids':[123]}) as control:
            with self.assertRaises(RuntimeError):run.require_no_glide('fixture.app')
            control.assert_called_once_with('locate',app_path='fixture.app')
        with self.assertRaises(RuntimeError):run.control('stop',123)
        with self.assertRaises(RuntimeError):run.launch_owner({'pid':123},'fixture.app')

    def test_only_metadata_traces_are_collected(self):
        trace=self.root/'source/run-fixture';trace.mkdir(parents=True)
        src=trace/'events.jsonl'
        for row in [{'detailed':True},{'detailed':False,'text':'private'},{'detailed':False,'jpeg':'frame.jpg'}]:
            src.write_text(json.dumps({'event':'start',**row}))
            with self.assertRaises(RuntimeError):run.collect_traces(self.root,trace.parent,set())
            self.assertEqual(list(self.file.parent.iterdir()),[])
        src.write_text(json.dumps({'event':'start','detailed':False}))
        run.collect_traces(self.root,trace.parent,set())
        self.assertEqual((self.file.parent/'run-fixture.jsonl').read_bytes(),src.read_bytes())

    def test_operator_takeover_is_not_a_controller_stop(self):
        self.trace.insert(-1,{'event':'operator_takeover'})
        self.assertIn('human takeover',self.errors())
        path=self.root/'source/run-fixture';path.mkdir(parents=True)
        f=path/'events.jsonl';f.write_text('{"event":"cancel"}\n')
        run.check_product(path.parent,set())
        f.write_text('{"event":"operator_takeover"}\n')
        with self.assertRaisesRegex(RuntimeError,'human takeover'):run.check_product(path.parent,set())
        run.check_product(path.parent,{path})

    def test_stop_on_preflight_or_unproductive_first_frame_only(self):
        folder=self.root/'run-fixture';folder.mkdir();path=folder/'events.jsonl'
        events=[{'event':'start'},{'event':'observe','frame':1,'steps':0},
                {'event':'received','bytes':0,'frame':1},
                {'event':'error','reason':'失去焦点','frame':1},{'event':'end','result':'failed'}]
        path.write_text('\n'.join(map(json.dumps,events)))
        run.check_product(self.root,set()) # partial final record
        with path.open('a') as f:f.write('\n')
        with self.assertRaisesRegex(RuntimeError,'startup interrupted'):run.check_product(self.root,set())
        run.check_product(self.root,{folder})
        for extra in [{'event':'received','bytes':1},{'event':'proposal'},{'event':'dispatch_start'},
                      {'event':'observe','frame':2,'steps':0}]:
            self.assertIsNone(run.startup_interruption(events[:2]+[extra]+events[2:]))
        events[-2]['reason']='HTTP'
        self.assertIsNone(run.startup_interruption(events))
        self.assertIsNotNone(run.startup_interruption([{'event':'preflight','reason':'permissions'},
                                                       {'event':'end','result':'blocked'}]))

    def test_one_candidate_path_per_checkout(self):
        tmp=self.root/'tmp';tmp.mkdir();pin=tmp/'candidate-slot'
        with patch.object(run,'ROOT',self.root):
            self.assertEqual(run.live_app(None),run.DEFAULT_APP)
            with self.assertRaises(RuntimeError):run.candidate_path()
            pin.write_text('fixed-1\n');pin.chmod(0o600)
            app=tmp/'fixed-1/Glide.app';app.mkdir(parents=True)
            self.assertEqual(run.live_app(app),app)
            with self.assertRaises(RuntimeError):run.live_app(tmp/'next/Glide.app')
            for slot in ['../elsewhere','x/y','','.','x\ny']:
                pin.write_text(slot)
                with self.assertRaises(RuntimeError):run.candidate_path()
            pin.write_text('alias');(tmp/'alias').symlink_to(app.parent)
            with self.assertRaises(RuntimeError):run.candidate_path()
            pin.write_text('fixed-1');pin.chmod(0o666)
            with self.assertRaises(RuntimeError):run.candidate_path()

    def test_missing_stop_verification(self):
        self.rows[-1]['data']['stop_ok']=False
        self.assertIn('missing verified controller completion',self.errors())
