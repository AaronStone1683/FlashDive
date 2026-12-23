"""Offline adapter regression tests. Safe while the desktop is locked.

The production helper is run ONLY with help / --help. Mutation/parameter/goal
cases run an extracted Foundation-only probe with NO AppKit, AX, process lookup,
permission check or product code. Synthetic journal fixtures are not run evidence.
Node tests use only pure exports / --dry-run (no auth, helper, GUI or network).
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SWIFT = ROOT / "adapters/glide_control.swift"
HELPER = ROOT / "tools/glide_control"
LAUNCHER = ROOT / "adapters/launch_glide.mjs"


def section(source: str, begin: str, end: str) -> str:
    return source.split(begin, 1)[1].split(end, 1)[0]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "needs macOS Swift")
class OfflineSwiftTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        (ROOT / "tmp").mkdir(exist_ok=True)
        cls.temp = tempfile.TemporaryDirectory(prefix="adapter-offline-", dir=ROOT / "tmp")
        cls.addClassCleanup(cls.temp.cleanup)
        cls.directory = Path(cls.temp.name)
        source = SWIFT.read_text()
        journal = section(source, "// BEGIN OFFLINE_TIMING_MODEL", "// END OFFLINE_TIMING_MODEL")
        parsing = "struct Options {" + section(source, "struct Options {", "func validApp(")
        # Fail before compiling if this probe could ever access a running app.
        for forbidden in ("AXUIElement", "NSRunningApplication", "NSWorkspace", "AppKit", "Process("):
            if forbidden in journal + parsing:
                raise AssertionError("non-pure code in offline probe: " + forbidden)
        probe = cls.directory / "probe.swift"
        probe.write_text('''import Foundation
import Dispatch
struct Failure:Error {let code:String;init(_ code:String){self.code=code}}
func fail(_ code:String)throws -> Never {throw Failure(code)}
let taskRoot=URL(fileURLWithPath:ProcessInfo.processInfo.environment["ADAPTER_TEST_TASK_ROOT"]!)
let defaultAppURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Glide.app").resolvingSymlinksInPath()
func emit(_ object:[String:Any]) {
    let data=try! JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
    print(String(data:data,encoding:.utf8)!)
}
''' + journal + parsing + '''
// Offline-only probe entry point; not linked into Glide or the production helper.
if CommandLine.arguments.dropFirst().first=="__journal_fixture__" {
    var replacement=ActionJournal(requestStartedMonotonicNs:100)
    replacement.recordSet(at:200)
    replacement.recordCommandReadback(at:300,phase:"draft_after_set")
    replacement.recordPress("Stop",at:400)
    replacement.recordCommandReadback(at:450,phase:"submit_preflight")
    replacement.recordPress("Run",at:500)
    var existing=ActionJournal(requestStartedMonotonicNs:100)
    existing.recordCommandReadback(at:200,phase:"draft_existing")
    var setOnly=ActionJournal(requestStartedMonotonicNs:100)
    setOnly.recordSet(at:200) // Simulated readback timeout; no verified/readback event.
    var failedAfterRun=replacement.fields(finishedAt:900)
    failedAfterRun["ok"]=false;failedAfterRun["error"]="synthetic_observation_failure"
    let large:UInt64=9_007_199_254_740_993
    var precise=ActionJournal(requestStartedMonotonicNs:large)
    precise.recordPress("Run",at:large+1)
    emit(["fixtureOnly":true,"replacement":replacement.fields(finishedAt:800),
          "existing":existing.fields(finishedAt:300),"setOnly":setOnly.fields(finishedAt:300),
          "failedAfterRun":failedAfterRun,"precise":precise.fields(finishedAt:large+2),
          "empty":ActionJournal(requestStartedMonotonicNs:100).fields(finishedAt:200)])
} else {
    do {
        let options=try Options()
        var result:[String:Any]=["ok":true,"offlineProbe":true,"command":options.command,
                                 "overwrite":options.overwrite,"pid":options.pid.map{Int($0) as Any} ?? NSNull()]
        if let path=options.goalFile {
            let goal=try readGoal(path)
            result["goal"]=goal;result["characters"]=goal.count
        }
        emit(result)
    } catch {
        emit(["ok":false,"offlineProbe":true,"error":(error as? Failure)?.code ?? "probe_failed"])
        exit(1)
    }
}
''')
        cls.probe = cls.directory / "probe"
        build = subprocess.run(
            [shutil.which("swiftc"), "-warnings-as-errors", "-module-cache-path",
             str(cls.directory / "module-cache"), str(probe), "-o", str(cls.probe)],
            capture_output=True, text=True, timeout=120, cwd=ROOT,
        )
        if build.returncode:
            raise AssertionError(build.stderr)
        cls.env = {**os.environ, "ADAPTER_TEST_TASK_ROOT": str(ROOT)}

    def run_probe(self, args, data=b"", expected=0, cwd=None):
        result = subprocess.run([str(self.probe), *args], input=data, capture_output=True,
                                env=self.env, cwd=cwd or ROOT, timeout=10)
        self.assertEqual(result.returncode, expected, result.stderr.decode() + result.stdout.decode(errors="replace"))
        return json.loads(result.stdout)

    def fixtures(self):
        fixtures = self.run_probe(["__journal_fixture__"])
        self.assertTrue(fixtures["fixtureOnly"])
        return fixtures

    def test_actual_action_phases_not_request_or_receipt_end(self):
        obj = self.fixtures()["replacement"]
        self.assertEqual(obj["actionsPerformed"], ["set:Command", "press:Stop", "press:Run"])
        self.assertEqual(obj["actionTimings"], [
            {"action": "set:Command", "monotonicNs": 200, "phase": "ax_set_succeeded"},
            {"action": "set:Command", "monotonicNs": 300, "phase": "readback_verified"},
            {"action": "press:Stop", "monotonicNs": 400, "phase": "ax_press_succeeded"},
            {"action": "press:Run", "monotonicNs": 500, "phase": "ax_press_succeeded"},
        ])
        self.assertEqual(obj["requestStartedMonotonicNs"], 100)
        self.assertEqual(obj["requestFinishedMonotonicNs"], 800)
        self.assertEqual(obj["commandReadbacks"], [
            {"monotonicNs": 300, "phase": "draft_after_set"},
            {"monotonicNs": 450, "phase": "submit_preflight"},
        ])
        self.assertIsNone(obj["modelAccepted"])
        self.assertEqual(obj["timingClock"], "DispatchTime.uptimeNanoseconds")

    def test_identical_draft_does_not_fabricate_set(self):
        obj = self.fixtures()["existing"]
        self.assertEqual(obj["actionsPerformed"], [])
        self.assertEqual(obj["actionTimings"], [])
        self.assertEqual(obj["commandReadbacks"], [{"monotonicNs": 200, "phase": "draft_existing"}])

    def test_partial_failures_retain_only_reached_phases(self):
        fixtures = self.fixtures()
        partial = fixtures["setOnly"]
        self.assertEqual(partial["actionsPerformed"], ["set:Command"])
        self.assertEqual([e["phase"] for e in partial["actionTimings"]], ["ax_set_succeeded"])
        self.assertEqual(partial["commandReadbacks"], [])
        failed = fixtures["failedAfterRun"]
        self.assertFalse(failed["ok"])
        self.assertEqual(failed["actionTimings"], fixtures["replacement"]["actionTimings"])
        self.assertIsNone(failed["modelAccepted"])
        # Submission remains observable after a later failure; never use receipt end as delivery.
        presses = [e for e in failed["actionTimings"]
                   if e["action"] == "press:Run" and e["phase"] == "ax_press_succeeded"]
        scene_start_ns = 100
        self.assertEqual((presses[0]["monotonicNs"] - scene_start_ns) / 1e6, 0.0004)
        for name in ("actionsPerformed", "actionTimings", "commandReadbacks"):
            self.assertEqual(fixtures["empty"][name], [])

    def test_nanoseconds_preserve_uint64_precision(self):
        obj = self.fixtures()["precise"]
        self.assertEqual(obj["requestStartedMonotonicNs"], 2**53 + 1)
        self.assertEqual(obj["actionTimings"][0]["monotonicNs"], 2**53 + 2)
        self.assertEqual(obj["requestFinishedMonotonicNs"], 2**53 + 3)

    def test_parser_and_pid_validation_without_process_lookup(self):
        valid = self.run_probe(["replace", "--pid", "1234", "--goal-file", "-", "--overwrite-draft"], b"follow up")
        self.assertEqual((valid["command"], valid["pid"], valid["overwrite"]), ("replace", 1234, True))
        cases = [
            (["quit-owned", "--pid", "1234"], "ownership_required"),
            (["state", "--launch-id", "bad"], "invalid_launch_id"),
            (["private-submit"], "invalid_command"),
            (["replace"], "goal_file_required"),
            (["submit", "--pid", "1", "--goal-file", "-"], "invalid_pid"),
            (["submit", "--pid", "2147483648", "--goal-file", "-"], "invalid_pid"),
            (["state", "--pid", "1234", "--pid", "5678"], "duplicate_option"),
            (["state", "--goal-file", "-"], "unexpected_goal_file"),
            (["submit", "--goal-file", "-", "--overwrite-draft"], "unexpected_overwrite"),
            (["state", "--target-bundle", "com.example.target"], "unexpected_target_bundle"),
        ]
        for args, error in cases:
            with self.subTest(args=args):
                self.assertEqual(self.run_probe(args, expected=1)["error"], error)

    def test_goal_validation_in_pure_probe_not_production_helper(self):
        args = ["draft", "--goal-file", "-"]
        for goal in ("界" * 1000, "👩‍💻" * 1000, "e\u0301" * 1000):
            with self.subTest(prefix=goal[:5]):
                result = self.run_probe(args, goal.encode())
                self.assertEqual(result["characters"], 1000)
                self.assertEqual(result["goal"], goal)
        cases = [(b"", "goal_empty"), (b" \n", "goal_empty"),
                 (("界" * 1001).encode(), "goal_over_1000_characters"),
                 (b"line\nother", "goal_must_be_one_line"),
                 (b"nul\0other", "goal_must_be_one_line"),
                 (b"\xff", "goal_invalid_utf8_or_too_large"),
                 (b"x" * 65537, "goal_invalid_utf8_or_too_large")]
        for data, error in cases:
            with self.subTest(error=error, size=len(data)):
                self.assertEqual(self.run_probe(args, data, expected=1)["error"], error)

    def test_goal_paths_and_crlf_preserve_text(self):
        goal = self.directory / "goal.txt"
        goal.write_bytes(" 保留空格 👩‍💻 \r\n".encode())
        expected = " 保留空格 👩‍💻 "
        for path in (str(goal), str(goal.relative_to(ROOT))):
            with self.subTest(path=path):
                obj = self.run_probe(["draft", "--goal-file", path], cwd=self.directory)
                self.assertEqual(obj["goal"], expected)
        self.assertEqual(self.run_probe(["draft", "--goal-file", "-"], b"x\r\n")["goal"], "x")


class SourceBoundaryTests(unittest.TestCase):
    def test_clocks_are_captured_at_real_ax_boundaries(self):
        source = SWIFT.read_text()
        for call, error, record in (
            ("AXUIElementPerformAction(matches[0].element,kAXPressAction as CFString)", "ax_press_failed", "journal.recordPress(name,at:returnedAt)"),
            ("AXUIElementSetAttributeValue(field.element,kAXValueAttribute as CFString,goal as CFString)", "ax_set_failed", "journal.recordSet(at:returnedAt)"),
        ):
            start = source.index("let result=" + call)
            capture = source.index("let returnedAt=DispatchTime.now().uptimeNanoseconds", start)
            success = source.index('guard result == .success else{try fail("' + error + '")}', capture)
            append = source.index(record, success)
            self.assertLess(start, capture)
            self.assertLess(capture, success)
            self.assertLess(success, append)
        self.assertIn('let valueReadAt=isCommand && readValue != nil ? DispatchTime.now().uptimeNanoseconds:nil', source)
        self.assertIn('journal.recordCommandReadback(at:readAt,phase:phase)', source)
        self.assertIn('journal.fields(finishedAt:DispatchTime.now().uptimeNanoseconds)', source)
        self.assertIn('emit(result)\n    exit(1)', source)  # Errors share the live journal.

    def test_only_owned_ax_and_no_activation_or_permission_prompt(self):
        source = SWIFT.read_text()
        self.assertEqual(source.count("AXUIElementPerformAction("), 1)
        self.assertEqual(source.count("AXUIElementSetAttributeValue("), 1)
        self.assertIn('guard owned(matches[0].element,pid)', source)
        self.assertIn('guard owned(field.element,pid)', source)
        self.assertIn('SecCodeCheckValidity(code,[],requirement)', source)
        self.assertIn('app.bundleIdentifier==glideBundle', source)
        self.assertIn('let pid:pid_t', source)
        for forbidden in (".activate(", "makeKeyAndOrderFront", "AXUIElementCreateSystemWide",
                          "AXIsProcessTrustedWithOptions", "CGRequestScreenCaptureAccess",
                          "CGEvent(", "NSEvent.", "NSPasteboard", "AXConfirmAction"):
            self.assertNotIn(forbidden, source)
        for begin, end in [('case "state":', 'case "draft":'), ('case "replace":', 'case "stop":')]:
            self.assertNotIn('press("继续"', section(source, begin, end))
        self.assertLess(source.index('if options.command=="help"'), source.index('let control=try Control(pid'))

    def test_launcher_fifo_and_volatile_arguments_static_review(self):
        source = LAUNCHER.read_text()
        for required in ("process.env.LIVEAGENTBENCH_CREDENTIAL_HELPER", "resolve(TASK_ROOT, path)",
                         "'-diveTaskMode', options.mode", "'-diveSteps', String(options.steps)",
                         "'-diveFrames', String(options.frames)", "'-diveSeconds', String(options.seconds)",
                         "['-m', '600', fifo]", "constants.O_NOFOLLOW", "fstatSync(fd)",
                         "opened.ino !== info.ino", "writeSync(fd, payload", "payload.fill(0)",
                         "'--stdin', fifo", "'--stdout', '/dev/null', '--stderr', '/dev/null'",
                         "unlinkSync(fifo)", "rmdirSync(directory)", "if (options.dryRun)"):
            self.assertIn(required, source)
        self.assertNotIn("defaults write", source)
        self.assertNotIn('import(', source)
        for line in source.splitlines():
            if " from '" in line:
                self.assertIn(" from 'node:", line)
        self.assertIn('validateRoute(config, credential)', source)
        self.assertIn("plan.appArguments[plan.appArguments.indexOf('--provider-config') + 1] = path", source)
        self.assertNotIn('CREDENTIAL_HELPER',section(source,'function childEnv()', 'function helper('))
        credential=section(source,'function credentialFromHelper()', 'function readCredential(')
        for check in ('isAbsolute(path)', 'lstatSync(path)', 'st.isFile()', 'st.mode & 0o022',
                      'spawnSync(path, []', 'shell: false', "stdio: ['ignore', 'pipe', 'ignore']",
                      'result.status !== 0','result?.stdout?.fill(0)'):
            self.assertIn(check,credential)
        for forbidden in ('console.', 'output(', 'writeFileSync(', 'process.stdout', 'process.stderr'):
            self.assertNotIn(forbidden,credential)
        self.assertIn('verifyLaunch(pid,id)',SWIFT.read_text())
        self.assertIn('app.terminate()', SWIFT.read_text())
        self.assertIn('guard expectedLaunchID != nil,sample.running==false',SWIFT.read_text())
        self.assertNotRegex(source, r"writeFileSync\([^\n]*(?:auth\.apiKey|secret\.key|payload)")
        self.assertLess(source.index("if (options.dryRun)"), source.index("phase = 'identity'; checkIdentity("))
        self.assertIn("effectiveSettingsVerified: false", source)


@unittest.skipUnless(sys.platform == "darwin" and HELPER.is_file(), "compile tools/glide_control first")
class HelperHelpTests(unittest.TestCase):
    def test_help_only_no_ax_and_monotonic_clock_alignment(self):
        # These are the ONLY production helper invocations in this test file.
        for flag in ("--help", "help"):
            with self.subTest(flag=flag):
                before = time.monotonic_ns()
                result = subprocess.run([str(HELPER), flag], capture_output=True, text=True, timeout=10, cwd=ROOT)
                after = time.monotonic_ns()
                self.assertEqual(result.returncode, 0, result.stderr)
                receipt = json.loads(result.stdout)
                self.assertTrue(receipt["ok"])
                self.assertEqual(receipt["timingSchema"], "glide-control.ax-timings.v1")
                self.assertLessEqual(before, receipt["requestStartedMonotonicNs"])
                self.assertLessEqual(receipt["requestStartedMonotonicNs"], receipt["requestFinishedMonotonicNs"])
                self.assertLessEqual(receipt["requestFinishedMonotonicNs"], after)
                for key in ("actionsPerformed", "actionTimings", "commandReadbacks"):
                    self.assertEqual(receipt[key], [])
                self.assertIsNone(receipt["modelAccepted"])
                self.assertNotIn("pid", receipt)


@unittest.skipUnless(shutil.which("node"), "needs Node")
class LauncherOfflineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        (ROOT / 'tmp').mkdir(exist_ok=True, mode=0o700)

    def test_candidate_slot_is_local_and_not_per_model(self):
        script=r"""
import assert from 'node:assert/strict';
import {candidatePath,resolveAppPath,TASK_ROOT} from './adapters/launch_glide.mjs';
import {writeFileSync,chmodSync} from 'node:fs';
const root=process.argv[1], file=root+'/tmp/candidate-slot';
assert.throws(()=>candidatePath(root));
for(const bad of ['../other','a/b','','.','a\nb','a\n\n']) {
  writeFileSync(file,bad,{mode:0o600});
  assert.throws(()=>candidatePath(root));
}
writeFileSync(file,'fixed-1\n');
assert.equal(candidatePath(root),root+'/tmp/fixed-1/Glide.app');
chmodSync(file,0o666);assert.throws(()=>candidatePath(root));
assert.throws(()=>resolveAppPath(TASK_ROOT+'/tmp/per-run/fresh.app'));
"""
        with tempfile.TemporaryDirectory(dir=ROOT/'tmp') as root:
            (Path(root)/'tmp').mkdir()
            subprocess.run(['node','--input-type=module','-e',script,root],cwd=ROOT,check=True,timeout=10)

    def test_pure_configuration_exports(self):
        # No filesystem layout, app, certificate, gateway or credentials needed.
        script = '''
import assert from 'node:assert/strict';
import {parseArgs,validateGoal,buildPlan,TASK_ROOT} from './adapters/launch_glide.mjs';
const base=['--stdin','--target-bundle','com.microsoft.edgemac'];
delete process.env.LIVEAGENTBENCH_CHUNKS;
const expectedConfig = null;
for(const mode of ['actions','auto','answer']) {
 const opts=parseArgs([...base,'--mode',mode]);
 const plan=buildPlan(opts,validateGoal(Buffer.from('hello')));
 assert.equal(plan.model,'deepseek-v4-flash');
 assert.equal(plan.mode,mode);
 assert.equal(plan.providerConfig, expectedConfig);
 const expectedArgs = ['--ark-key-stdin','--vision-draft','com.microsoft.edgemac'];
 if (expectedConfig) expectedArgs.push('--provider-config', expectedConfig);
 expectedArgs.push('-diveTaskMode',mode,'-diveSteps','80','-diveFrames','120','-diveSeconds','300');
 assert.deepEqual(plan.appArguments, expectedArgs);
 assert.ok(!plan.appArguments.includes('-arkEndpoint'));
 assert.ok(!plan.appArguments.includes('-arkModel'));
 assert.equal(plan.effectiveSettingsVerified,false);
 assert.equal(plan.automaticBudgetContinuation,false);
}
const other=parseArgs([...base,'--model','fixture-flash-flex','--provider-config','tasks/A1.json']);
assert.equal(buildPlan(other,validateGoal(Buffer.from('hello'))).model,'fixture-flash-flex');
assert.throws(()=>parseArgs([...base,'--model','bad/name','--provider-config','tasks/A1.json']));
assert.equal(parseArgs(base).mode,'actions');
assert.equal(parseArgs(base).submit,false);
assert.equal(parseArgs([...base,'--model','DeepSeek']).model,'deepseek-v4-flash');
assert.throws(()=>buildPlan(parseArgs([...base,'--provider-config','tmp/does-not-exist.json']),validateGoal(Buffer.from('hello'))));
for(const bad of [['--model','other'],['--mode','research'],['--steps','81'],['--steps','4'],['--frames','7'],['--frames','121'],['--seconds','29'],['--seconds','901'],['--steps','1.5'],['--goal-file','other'],['--provider-config','']]) {
 assert.throws(()=>parseArgs([...base,...bad]));
}
assert.equal(validateGoal(Buffer.from('x\\r\\n')).text,'x');
assert.equal(validateGoal(Buffer.from('👩‍💻'.repeat(1000))).characters,1000);
assert.throws(()=>validateGoal(Buffer.from('x'.repeat(1001))));
assert.throws(()=>validateGoal(Buffer.from('a\\nb')));
assert.throws(()=>validateGoal(Buffer.from([0xff])));
assert.equal(buildPlan(parseArgs(base),validateGoal(Buffer.from('test'))).providerConfig,null);
console.log(JSON.stringify({ok:true,taskRoot:TASK_ROOT}));
'''
        result = subprocess.run([shutil.which("node"), "--input-type=module", "-e", script],
                                capture_output=True, text=True, timeout=20, cwd=ROOT)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["taskRoot"], str(ROOT))

    def test_only_trusted_exact_static_routes_and_signature_pins(self):
        script = r'''
import assert from 'node:assert/strict';
import {identityRequirement,validateRoute,MODEL} from './adapters/launch_glide.mjs';
const cert='b'.repeat(40);
assert.ok(identityRequirement(cert).includes('certificate leaf = H"'+cert+'"'));
for (const pin of [undefined, '', 'b'.repeat(39), 'x'.repeat(40), cert+'" or true',cert+'\n'])
 assert.throws(()=>identityRequirement(pin));
const provider={provider:'Fixture',endpoint:'https://adapter.example/v1/chat/completions',model:MODEL};
const auth={...provider,key:'synthetic-test-only'};
const snapshot=validateRoute({...provider,acceptModels:[MODEL]},auth);
assert.deepEqual(snapshot,provider);
assert.equal(snapshot.key,undefined);
for (const reasoningEffort of ['disabled','omit','none','minimal','low','medium','high','xhigh'])
 assert.deepEqual(validateRoute({...provider,reasoningEffort},auth),{...provider,reasoningEffort});
for (const extras of [{reasoningEffort:42},{reasoningEffort:null},{reasoningEffort:'unknown'},
 {reasoning_effort:'minimal'},{reasoningEffort:'low',thinking:{type:'disabled'}}])
 assert.throws(()=>validateRoute({...provider,...extras},auth));
const selected={...provider,model:'fixture-flash-flex'};
assert.deepEqual(validateRoute({...selected,acceptModels:[selected.model]},{...selected,key:auth.key}),selected);
assert.throws(()=>validateRoute({...selected,acceptModels:[MODEL]},{...selected,key:auth.key}));
assert.throws(()=>validateRoute(selected,auth));
for (const mismatch of [{provider:'Elsewhere'}, {model:'another'}, {endpoint:'https://evil.example/v1/chat/completions'},
 {endpoint:'https://adapter.example/v2/chat/completions'}]) {
 assert.throws(()=>validateRoute({...provider,...mismatch},auth));
 assert.throws(()=>validateRoute(provider,{...auth,...mismatch}));
}
for (const extras of [{key:auth.key},{apiKey:auth.key},{headers:{}},{acceptModels:[]},{acceptModels:[MODEL,'x']}, {endpoint:null}])
 assert.throws(()=>validateRoute({...provider,...extras},auth));
for (const endpoint of ['http://adapter.example/v1/chat/completions','https://user@adapter.example/v1/chat/completions',
 'https://localhost/v1/chat/completions','https://127.0.0.1/v1/chat/completions','https://adapter.example/v1/../chat/completions',
 provider.endpoint+'?x=1',provider.endpoint+'#frag',provider.endpoint+'\n','https://adapter.example:123/v1/chat/completions'])
 assert.throws(()=>validateRoute({...provider,endpoint},{...auth,endpoint}));
for (const key of [null, undefined,'','!command','${REFERENCE}',' key','key\nother','key\u0000','a'.repeat(16385)])
 assert.throws(()=>validateRoute(provider,{...auth,key}));
assert.throws(()=>validateRoute(provider,{...auth,type:'oauth'}));
'''
        result=subprocess.run([shutil.which('node'),'--input-type=module','-e',script],
                              capture_output=True,text=True,timeout=20,cwd=ROOT)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(result.stdout,'')

    def test_helper_pipe_with_in_memory_stubs_only(self):
        # Extract just the adapter boundary. No real helper, files, or process environment.
        script=r'''
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {dirname,isAbsolute} from 'node:path';
const source=readFileSync('adapters/launch_glide.mjs','utf8');
const body=source.slice(source.indexOf('function credentialFromHelper()'),source.indexOf('function readCredential('));
class AdapterError extends Error {}
const env={LIVEAGENTBENCH_CREDENTIAL_HELPER:'/private/fixture'};
let calls=0,mode=0o700,status=0,output,raw='{}';
function spawn(path,args,opts) {
 calls++;
 assert.equal(path,env.LIVEAGENTBENCH_CREDENTIAL_HELPER);
 assert.deepEqual(args,[]);
 assert.equal(opts.shell,false);
 assert.deepEqual(opts.stdio,['ignore','pipe','ignore']);
 output=Buffer.from(raw);
 return {status,stdout:output};
}
const factory=new Function('process','spawnSync','lstatSync','childEnv','isAbsolute','dirname','AdapterError','fail',body+';return credentialFromHelper;');
const test=factory({env,getuid:()=>123},spawn,path=>({isDirectory:()=>true,isFile:()=>true,mode,uid:123}),
 ()=>({}),isAbsolute,dirname,AdapterError,msg=>{throw new AdapterError(msg)});
assert.deepEqual(test(),{});
assert.ok(output.every(v=>v===0));
for (mode of [0o600,0o720,0o702]) assert.throws(test,/unsafe_credential_helper/);
assert.equal(calls,1);
mode=0o700;
raw='synthetic-private-output';
for (status of [0,1]) {
 assert.throws(test,e=>e.message==='credential_helper_failed');
 assert.ok(output.every(v=>v===0));
}
env.LIVEAGENTBENCH_CREDENTIAL_HELPER='relative';
assert.throws(test,/credential_helper_required/);
assert.equal(calls,3);
'''
        result=subprocess.run([shutil.which('node'),'--input-type=module','-e',script],
                              capture_output=True,text=True,timeout=10,cwd=ROOT)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(result.stdout+result.stderr,'')

    def test_chunks_opt_in_volatile_override(self):
        for chunks,expected in [(None,None),('on','YES'),('off','NO'),('yes',None),('',None)]:
            with self.subTest(chunks=chunks):
                env=dict(os.environ);env.pop('LIVEAGENTBENCH_CHUNKS',None)
                if chunks is not None:env['LIVEAGENTBENCH_CHUNKS']=chunks
                p=subprocess.run([shutil.which('node'),str(LAUNCHER),'--dry-run','--stdin',
                                  '--target-bundle','com.microsoft.edgemac'],input=b'test',capture_output=True,
                                  cwd=ROOT,env=env,timeout=10)
                obj=json.loads(p.stdout)
                if chunks not in (None,'on','off'):
                    self.assertNotEqual(p.returncode,0)
                    self.assertEqual(obj['error'],'invalid_chunks')
                    continue
                self.assertEqual(p.returncode,0)
                self.assertEqual(obj['actionChunks'],chunks)
                args=obj['appArguments']
                if expected is None:self.assertNotIn('-diveActionChunks',args)
                else:self.assertEqual(args[args.index('-diveActionChunks')+1],expected)

    def test_dry_run_ignores_all_live_configuration(self):
        env={**os.environ,**{'LIVEAGENTBENCH_'+k:'DO_NOT_USE_THIS_VALUE' for k in
                            ('CREDENTIAL_HELPER','PROVIDER_CONFIG','CERT_SHA1','APP_SHA256')}}
        result=subprocess.run([shutil.which('node'),str(LAUNCHER),'--dry-run','--stdin',
                               '--target-bundle','com.microsoft.edgemac','--app-path','tmp/Candidate.app'],
                              input=b'test',capture_output=True,cwd=ROOT,env=env,timeout=15)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertNotIn(b'DO_NOT_USE_THIS_VALUE',result.stdout+result.stderr)
        self.assertIsNone(json.loads(result.stdout)['providerConfig'])

    def test_explicit_provider_config_override_in_dry_run(self):
        with tempfile.TemporaryDirectory(prefix="adapter-provider-cfg-", dir=ROOT / "tmp") as temp:
            cfg = Path(temp) / "custom-provider.json"
            cfg.write_text('{"provider":"Test","endpoint":"https://api.example.com/v1/chat/completions","model":"m"}\n')
            result = subprocess.run(
                [shutil.which("node"), str(LAUNCHER), "--dry-run", "--stdin",
                 "--target-bundle", "com.microsoft.edgemac", "--provider-config", str(cfg)],
                input=b"hello\n", capture_output=True, cwd=ROOT, timeout=20,
            )
            self.assertEqual(result.returncode, 0, result.stderr.decode())
            receipt = json.loads(result.stdout)
            resolved = str(cfg.resolve())
            self.assertEqual(receipt["providerConfig"], resolved)
            self.assertIn("--provider-config", receipt["appArguments"])
            idx = receipt["appArguments"].index("--provider-config")
            self.assertEqual(receipt["appArguments"][idx + 1], resolved)
            self.assertNotIn("-arkEndpoint", receipt["appArguments"])
            self.assertNotIn("-arkModel", receipt["appArguments"])

    def test_dry_run_relative_absolute_and_stdin_without_cwd_dependence(self):
        with tempfile.TemporaryDirectory(prefix="adapter-node-offline-", dir=ROOT / "tmp") as temp:
            goal = Path(temp) / "goal.txt"
            goal.write_bytes(" 一条原样指令 \r\n".encode())
            for path in (str(goal), str(goal.relative_to(ROOT)), "-"):
                with self.subTest(path=path):
                    result = subprocess.run(
                        [shutil.which("node"), str(LAUNCHER), "--dry-run", "--goal-file", path,
                         "--target-bundle", "com.microsoft.edgemac", "--mode", "actions"],
                        input=goal.read_bytes(), capture_output=True, cwd=temp, timeout=20,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr.decode())
                    receipt = json.loads(result.stdout)
                    self.assertFalse(receipt["executed"])
                    self.assertEqual(receipt["event"], "dry_run")
                    self.assertEqual(receipt["mode"], "actions")
                    self.assertEqual(receipt["goal"]["characters"], len(" 一条原样指令 "))
                    self.assertNotIn("pid", receipt)
                    self.assertNotIn("gatewayRevision", receipt)
                    self.assertNotIn("signatureVerified", receipt)


if __name__ == "__main__":
    unittest.main()
