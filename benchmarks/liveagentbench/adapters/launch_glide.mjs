#!/usr/bin/env node
// Safe to import / --dry-run: no GUI, credentials, helper execution, or network.
// Actual launch reuses Glide's existing draft route; --submit presses the normal AX Run button.
import { spawn, spawnSync } from 'node:child_process';
import {
  closeSync, constants, existsSync, fstatSync, lstatSync, mkdirSync, mkdtempSync, openSync,
  readSync, readFileSync, realpathSync, rmdirSync, unlinkSync, writeSync, writeFileSync,
} from 'node:fs';
import { createHash, randomUUID } from 'node:crypto';
import { homedir } from 'node:os';
import { dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const TASK_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
export const APP = join(homedir(), 'Applications/Glide.app');
export const HELPER = join(TASK_ROOT, 'tools/glide_control');
export const MODEL = 'deepseek-v4-flash';
export function identityRequirement(pin) {
  if (typeof pin !== 'string' || !/^[a-fA-F0-9]{40}$/.test(pin)) fail('certificate_pin_required');
  return `identifier "dev.glide.macos.local" and certificate leaf = H"${pin}"`;
}
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
class AdapterError extends Error { constructor(code) { super(code); this.code = code; } }
const fail = code => { throw new AdapterError(code); };
const safeCode = error => error instanceof AdapterError ? error.code : 'adapter_failed';
const output = value => process.stdout.write(JSON.stringify(value) + '\n');

export function parseArgs(args) {
  const options = { mode: 'actions', steps: 80, frames: 120, seconds: 300, model: MODEL, submit: false, dryRun: false };
  const seen = new Set();
  const flags = new Map([
    ['--goal-file', 'goalFile'], ['--target-bundle', 'targetBundle'], ['--mode', 'mode'],
    ['--steps', 'steps'], ['--frames', 'frames'], ['--seconds', 'seconds'], ['--model', 'model'],
    ['--metadata', 'metadata'], ['--app-path', 'appPath'], ['--provider-config', 'providerConfig'],
  ]);
  for (let i = 0; i < args.length; i++) {
    const flag = args[i];
    if (seen.has(flag)) fail('duplicate_option');
    seen.add(flag);
    if (flag === '--help') { options.help = true; continue; }
    if (flag === '--submit') { options.submit = true; continue; }
    if (flag === '--dry-run') { options.dryRun = true; continue; }
    if (flag === '--stdin') {
      if (options.goalFile !== undefined) fail('conflicting_goal_input');
      options.goalFile = '-'; continue;
    }
    const name = flags.get(flag);
    if (!name || ++i >= args.length || args[i].startsWith('--')) fail('invalid_option');
    if (name === 'goalFile' && options.goalFile !== undefined) fail('conflicting_goal_input');
    options[name] = args[i];
  }
  if (options.help) return options;
  if (!options.goalFile) fail('goal_file_required');
  if (!/^[A-Za-z0-9][A-Za-z0-9.-]{1,199}$/.test(options.targetBundle ?? '') || options.targetBundle === 'dev.glide.macos.local') fail('target_bundle_required_or_invalid');
  if (!['actions', 'auto', 'answer'].includes(options.mode)) fail('invalid_mode');
  if (options.appPath !== undefined && (!options.appPath.endsWith('.app') || !options.appPath.trim())) fail('invalid_app_path');
  if (options.providerConfig !== undefined && !options.providerConfig.trim()) fail('invalid_provider_config');
  if (options.model === 'DeepSeek') options.model = MODEL;
  // Non-default models require a pinned config and independent credential binding.
  if (options.model !== MODEL && (!options.providerConfig || !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,95}$/.test(options.model))) fail('unsupported_model');
  for (const [name, min, max] of [['steps', 5, 80], ['frames', 8, 120], ['seconds', 30, 900]]) {
    if (!/^\d+$/.test(String(options[name]))) fail('invalid_budget');
    options[name] = Number(options[name]);
    if (!Number.isSafeInteger(options[name]) || options[name] < min || options[name] > max) fail('invalid_budget');
  }
  return options;
}
export function validateGoal(bytes) {
  if (bytes.length > 65536) fail('goal_too_many_bytes');
  let goal;
  try { goal = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes); }
  catch { fail('goal_invalid_utf8'); }
  if (goal.endsWith('\r\n')) goal = goal.slice(0, -2);
  else if (goal.endsWith('\n')) goal = goal.slice(0, -1);
  if (!goal.trim()) fail('goal_empty');
  if (/[\p{Cc}\p{Zl}\p{Zp}]/u.test(goal)) fail('goal_must_be_one_line');
  const characters = [...new Intl.Segmenter('und', { granularity: 'grapheme' }).segment(goal)].length;
  if (characters > 1000) fail('goal_over_1000_characters');
  return { text: goal, characters, bytes: Buffer.byteLength(goal), sha256: createHash('sha256').update(goal).digest('hex') };
}
export function readGoal(path) {
  let fd, owned = false;
  try {
    if (path === '-') fd = 0;
    else { fd = openSync(resolve(TASK_ROOT, path), constants.O_RDONLY); owned = true; }
    const chunks = []; let total = 0;
    while (total <= 65536) {
      const buffer = Buffer.alloc(Math.min(4096, 65537 - total));
      const n = readSync(fd, buffer, 0, buffer.length, null);
      if (!n) break;
      chunks.push(buffer.subarray(0, n)); total += n;
    }
    return validateGoal(Buffer.concat(chunks));
  } catch (error) {
    if (error instanceof AdapterError) throw error;
    fail('goal_unreadable');
  } finally { if (owned) closeSync(fd); }
}
// Deliberate, per-checkout slot. Changing models must never launch a new
// bundle path. The slot narrows scope; signature and build pins still apply.
export function candidatePath(root = TASK_ROOT) {
  const file = join(root, 'tmp/candidate-slot');
  const st = lstatSync(file, {throwIfNoEntry:false});
  if (!st?.isFile() || st.uid !== process.getuid() || (st.mode & 0o022) || st.size > 65 || realpathSync(file) !== file) fail('candidate_slot_required');
  const slot = readFileSync(file, 'utf8').replace(/\n$/, '');
  if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(slot)) fail('invalid_candidate_slot');
  return join(root, 'tmp', slot, 'Glide.app');
}
export function resolveAppPath(raw) {
  const full = resolve(TASK_ROOT, raw || APP);
  if (full !== APP && full !== candidatePath()) fail('candidate_path_not_pinned');
  if (realpathSync(full) !== full || !lstatSync(full).isDirectory()) fail('invalid_app_path');
  return full;
}
export function resolveProviderConfigPath(raw) {
  if (raw !== undefined) {
    const full = resolve(TASK_ROOT, raw);
    if (!existsSync(full)) fail('provider_config_not_found');
    return realpathSync(full);
  }
  return null;
}
export function buildPlan(options, goal, chunks = process.env.LIVEAGENTBENCH_CHUNKS) {
  if (chunks !== undefined && !['on', 'off'].includes(chunks)) fail('invalid_chunks');
  const providerConfigPath = resolveProviderConfigPath(options.providerConfig);
  const args = ['--ark-key-stdin', '--vision-draft', options.targetBundle];
  if (providerConfigPath) args.push('--provider-config', providerConfigPath);
  args.push('-diveTaskMode', options.mode, '-diveSteps', String(options.steps),
    '-diveFrames', String(options.frames), '-diveSeconds', String(options.seconds));
  const promptDir = process.env.LIVEAGENTBENCH_PROMPT_DIR;
  if (promptDir !== undefined) {
    if (!isAbsolute(promptDir) || !lstatSync(promptDir).isDirectory()) fail('invalid_prompt_dir');
    args.push('--prompt-dir', realpathSync(promptDir));
  }
  if (chunks !== undefined) args.push('-diveActionChunks', chunks === 'on' ? 'YES' : 'NO');
  const resolvedApp = options.dryRun ? resolve(TASK_ROOT, options.appPath || APP) : resolveAppPath(options.appPath);
  return {
    schema: 'liveagentbench.glide-launch.v1', runId: randomUUID(), createdAt: new Date().toISOString(),
    app: resolvedApp, bundle: 'dev.glide.macos.local',
    model: options.model, providerConfig: providerConfigPath,
    targetBundle: options.targetBundle, mode: options.mode, actionChunks: chunks ?? null,
    budget: { steps: options.steps, frames: options.frames, seconds: options.seconds, unit: 'per-segment', meaning: 'supplied_arguments_NOT_verified_effective_limits' },
    sourcePredictedBudget: null,
    budgetApplication: 'volatile_arguments_require_runtime_budget_config_evidence',
    warnings: ['Supplied process arguments are not proof of effective runtime limits. Use the installed product budget_config trace when available.'],
    defaultsDomain: 'NSArgumentDomain (volatile)', appArguments: args,
    effectiveSettingsVerified: false, automaticBudgetContinuation: false,
    goal: { sha256: goal.sha256, characters: goal.characters, bytes: goal.bytes, source: options.goalFile === '-' ? 'stdin' : 'file' },
    submission: options.submit ? 'normal_home_ax_run' : 'draft_only',
  };
}
function childEnv() {
  // Do not forward unrelated credential environment variables to open / Glide / helper.
  const env = {};
  for (const key of ['HOME', 'USER', 'LOGNAME', 'TMPDIR', 'LANG', 'LC_ALL', '__CF_USER_TEXT_ENCODING']) {
    if (process.env[key] !== undefined) env[key] = process.env[key];
  }
  env.PATH = '/usr/bin:/bin:/usr/sbin:/sbin';
  return env;
}
function helper(args, input) {
  const result = spawnSync(HELPER, args, {
    cwd: TASK_ROOT, env: { ...childEnv(), LIVEAGENTBENCH_CERT_SHA1: process.env.LIVEAGENTBENCH_CERT_SHA1 }, input, encoding: 'utf8', timeout: 20000,
    maxBuffer: 1024 * 1024, stdio: ['pipe', 'pipe', 'pipe'],
  });
  let object;
  try { object = JSON.parse(result.stdout ?? ''); } catch { fail('helper_unavailable_or_invalid_output'); }
  if (result.status !== 0 || object.ok !== true) fail('helper_rejected_' + (
    typeof object.error === 'string' && /^[a-z_]+$/.test(object.error) ? object.error : 'operation'));
  return object;
}
function checkIdentity(appPath) {
  const requirement = identityRequirement(process.env.LIVEAGENTBENCH_CERT_SHA1);
  const result = spawnSync('/usr/bin/codesign', ['--verify', '--deep', '--strict', '-R=' + requirement, appPath], {
    env: childEnv(), stdio: 'ignore', timeout: 20000,
  });
  if (result.status !== 0) fail('signature_mismatch');
  // An ad-hoc or build-specific designated requirement is not a stable identity.
  const dr = spawnSync('/usr/bin/codesign', ['-dr-', appPath], {
    env: childEnv(), encoding: 'utf8', timeout: 5000,
  });
  const expected = `designated => ${requirement}`.toLowerCase();
  if (dr.status !== 0 || !`${dr.stdout}\n${dr.stderr}`.split('\n').some(line => line.toLowerCase() === expected)) fail('unstable_designated_requirement');
  // The signer alone may also sign legacy builds that ignore --provider-config.
  const executable = spawnSync('/usr/bin/plutil', ['-extract', 'CFBundleExecutable', 'raw', '-o', '-', join(appPath, 'Contents/Info.plist')], {
    env: childEnv(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 5000,
  });
  if (executable.status !== 0 || executable.stdout.trimEnd() !== 'Glide') fail('unexpected_executable');
  const binary = join(appPath, 'Contents/MacOS/Glide');
  const pin = process.env.LIVEAGENTBENCH_APP_SHA256;
  if (!/^[a-f0-9]{64}$/.test(pin ?? '') || realpathSync(binary) !== binary ||
      createHash('sha256').update(readFileSync(binary)).digest('hex') !== pin) fail('provider_capable_build_pin_required');
}
function readProviderFile(path) {
  let fd;
  try {
    if (!path || !isAbsolute(path)) fail('configuration_path_required');
    fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    const st = fstatSync(fd);
    if (!st.isFile() || st.size > 16384 || st.uid !== process.getuid() || (st.mode & 0o022)) fail('unsafe_configuration_file');
    return JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(readFileSync(fd)));
  } catch (err) {
    if (err instanceof AdapterError) throw err;
    fail('configuration_unreadable');
  } finally { if (fd !== undefined) closeSync(fd); }
}
// The private record, not the CLI / public provider file, authorizes exactly one route.
// Validate before constructing a *new* config; never pass mutable source JSON to Glide.
export function validateRoute(config, credential) {
  const fields = ['provider', 'model', 'endpoint'];
  const only = (obj, ...extra) => obj && typeof obj === 'object' && !Array.isArray(obj) &&
    Object.keys(obj).every(k => fields.includes(k) || extra.includes(k));
  if (!only(config, 'acceptModels', 'reasoningEffort') || !only(credential, 'key') ||
      (config.reasoningEffort !== undefined && !['disabled','omit','none','minimal','low','medium','high','xhigh'].includes(config.reasoningEffort)) ||
      fields.some(k => typeof config[k] !== 'string' || config[k] !== credential[k]) ||
      !/^[A-Za-z0-9][A-Za-z0-9 ._-]{0,127}$/.test(config.provider) || config.provider.trim() !== config.provider ||
      !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,95}$/.test(config.model) || (config.acceptModels !== undefined &&
      (!Array.isArray(config.acceptModels) || config.acceptModels.length !== 1 || config.acceptModels[0] !== config.model))) fail('provider_route_mismatch');
  const {provider, model, endpoint} = config;
  let url;
  try { url = new URL(endpoint); } catch { fail('invalid_provider_endpoint'); }
  if (endpoint.length > 2048 || url.href !== endpoint || url.protocol !== 'https:' || url.port ||
      !/^https:\/\/[a-z0-9.-]+(?:\/[A-Za-z0-9_-]+)*\/chat\/completions$/.test(endpoint) ||
      !/^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}$/.test(url.hostname) || url.hostname.endsWith('.localhost')) fail('invalid_provider_endpoint');
  const key = credential.key;
  if (typeof key !== 'string' || !/^[A-Za-z0-9._~+/=-]{1,16384}$/.test(key)) fail('static_key_required');
  const route = {provider, model, endpoint};
  if (config.reasoningEffort !== undefined) route.reasoningEffort = config.reasoningEffort;
  return route;
}
function credentialFromHelper() {
  const path = process.env.LIVEAGENTBENCH_CREDENTIAL_HELPER;
  if (!path || !isAbsolute(path)) fail('credential_helper_required');
  let result;
  try {
    const parent = lstatSync(dirname(path));
    const st = lstatSync(path);
    if (!parent.isDirectory() || ![0, process.getuid()].includes(parent.uid) || (parent.mode & 0o022) ||
        !st.isFile() || ![0, process.getuid()].includes(st.uid) || (st.mode & 0o022) || !(st.mode & 0o111))
      fail('unsafe_credential_helper');
    // No route arguments: this trusted helper must independently authorize its fixed destination.
    result = spawnSync(path, [], {
      shell: false, cwd: dirname(path), env: childEnv(), stdio: ['ignore', 'pipe', 'ignore'],
      timeout: 10000, killSignal: 'SIGKILL', maxBuffer: 32768,
    });
    if (result.error || result.status !== 0 || !result.stdout?.length) fail('credential_helper_failed');
    return JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(result.stdout));
  } catch (err) {
    if (err instanceof AdapterError) throw err;
    fail('credential_helper_failed');
  } finally { result?.stdout?.fill(0); }
}
function readCredential(plan) {
  if (!plan.providerConfig) fail('provider_config_required');
  const config = readProviderFile(plan.providerConfig);
  if (config.model !== plan.model) fail('provider_route_mismatch');
  const credential = credentialFromHelper();
  const route = validateRoute(config, credential);
  plan.reasoningEffort = route.reasoningEffort ?? null;
  // Keep this non-secret snapshot for the lifetime of the app, even after this launcher exits.
  const path = join(privateTemp(), 'provider.json');
  writeFileSync(path, JSON.stringify(route), {flag:'wx', mode:0o400});
  plan.providerConfig = path;
  plan.appArguments[plan.appArguments.indexOf('--provider-config') + 1] = path;
  return {key: credential.key};
}
function taskLocalOutput(path) {
  const full = resolve(TASK_ROOT, path);
  const parent = realpathSync(dirname(full));
  const root = realpathSync(TASK_ROOT);
  if (parent !== root && !parent.startsWith(root + '/')) fail('metadata_must_be_task_local');
  return full;
}
function privateTemp() {
  const base = join(TASK_ROOT, 'tmp');
  mkdirSync(base, { recursive: true, mode: 0o700 });
  const st = lstatSync(base);
  if (!st.isDirectory() || st.isSymbolicLink() || st.uid !== process.getuid() || (st.mode & 0o022)) fail('unsafe_tmp_directory');
  return mkdtempSync(join(base, 'glide-launch-')); // mkdtemp creates mode 0700.
}
async function deliver(plan, goal, secret, checkAbort) {
  const directory = privateTemp(), fifo = join(directory, 'stdin');
  let fd, child, openFailed = false, delivered = false;
  // One temporary in-memory buffer; it is never written to a regular file or stdio.
  const payload = Buffer.from(secret.key + '\n' + goal.text + '\n');
  secret.key = '';
  try {
    const made = spawnSync('/usr/bin/mkfifo', ['-m', '600', fifo], { env: childEnv(), stdio: 'ignore', timeout: 5000 });
    const info = made.status === 0 ? lstatSync(fifo) : null;
    if (!info?.isFIFO() || info.uid !== process.getuid() || (info.mode & 0o777) !== 0o600) fail('private_fifo_creation_failed');
    checkAbort();
    checkIdentity(plan.app);
    child = spawn('/usr/bin/open', ['-n', '--stdin', fifo, '--stdout', '/dev/null', '--stderr', '/dev/null', plan.app, '--args', ...plan.appArguments], {
      env: childEnv(), cwd: TASK_ROOT, stdio: 'ignore',
    });
    child.on('error', () => { openFailed = true; });
    child.on('exit', code => { if (code !== 0) openFailed = true; });
    const deadline = Date.now() + 20000;
    while (fd === undefined) {
      checkAbort();
      if (openFailed || Date.now() >= deadline) fail('app_did_not_connect_to_fifo');
      try { fd = openSync(fifo, constants.O_WRONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW); }
      catch (error) { if (error.code !== 'ENXIO') fail('fifo_open_failed'); }
      if (fd === undefined) await sleep(50);
    }
    const opened = fstatSync(fd);
    if (!opened.isFIFO() || opened.ino !== info.ino || opened.dev !== info.dev || opened.uid !== info.uid || (opened.mode & 0o777) !== 0o600) fail('fifo_identity_changed');
    // Nonblocking writes can be partial (PIPE_BUF is small on macOS). Never assume a single write.
    let offset = 0;
    while (offset < payload.length) {
      checkAbort();
      if (Date.now() >= deadline) fail('fifo_write_timeout');
      try { offset += writeSync(fd, payload, offset, payload.length - offset); }
      catch (error) {
        if (error.code !== 'EAGAIN' && error.code !== 'EWOULDBLOCK') fail('fifo_write_failed');
        await sleep(25);
      }
    }
    delivered = true;
  } finally {
    payload.fill(0); secret.key = '';
    if (fd !== undefined) closeSync(fd);
    try { unlinkSync(fifo); } catch {}
    try { rmdirSync(directory); } catch {}
    // Kill only our still-waiting `open` wrapper on failure, NEVER Glide or any task app.
    if (child && !delivered && child.exitCode === null) child.kill('SIGTERM');
    if (child && delivered) child.unref();
  }
}
async function awaitDraft(plan, goal, checkAbort) {
  const deadline = Date.now() + 15000;
  const appArgs = ['--app-path', plan.app, '--launch-id', plan.runId];
  while (Date.now() < deadline) {
    checkAbort();
    // LaunchServices can publish a PID before executableURL is populated.
    // Retry discovery only; never resubmit a task or ignore signature failures.
    try {
      const location = helper(['locate', '--target-bundle', plan.targetBundle, ...appArgs]);
      if (location.glidePids.length > 1) fail('multiple_glide_instances');
      if (location.targetPids.length !== 1 || location.targetPids[0] !== plan.targetPid) fail('target_changed_during_launch');
      if (location.pid) {
        if (plan.pid && plan.pid !== location.pid) fail('glide_pid_changed');
        plan.pid = location.pid; // Retain PID even when later AX permission/readback fails.
        const sample = helper(['state', '--pid', String(location.pid), ...appArgs]);
        if (sample.sampleComplete && sample.running === false && sample.command === goal.text && sample.buttons.some(b => b.label === 'Run' && b.enabled === true)) return sample;
        if (sample.running === true || sample.liveVoice) fail('unexpected_active_session');
      }
    } catch (error) {
      if (error.code !== 'helper_rejected_wrong_glide_process') throw error;
      plan.discoveryRetries = (plan.discoveryRetries ?? 0) + 1;
      if (plan.discoveryRetries > 5) throw error;
    }
    await sleep(150);
  }
  fail('draft_readback_timeout');
}
const HELP = `Usage (run from the benchmark task; relative goal paths are task-root-relative):
  node adapters/launch_glide.mjs --goal-file tasks/goal.txt --target-bundle com.microsoft.edgemac
  node adapters/launch_glide.mjs --stdin --target-bundle com.microsoft.edgemac --mode actions --submit
Options:
  --mode actions|auto|answer       default actions; volatile -diveTaskMode
  --steps N --frames N --seconds N supplied args default 80/120/300; see BUDGET WARNING below
  --model ID                       default deepseek-v4-flash; custom ID requires --provider-config
  --provider-config path.json      required for live launch (or LIVEAGENTBENCH_PROVIDER_CONFIG)
  --submit                        press normal AX Run after exact draft readback; default draft-only
  LIVEAGENTBENCH_CHUNKS=on|off    optional -diveActionChunks YES|NO; unset preserves product setting
  --metadata results/run.json      exclusive-create non-secret receipt; parent must already exist
  --dry-run                       validate input and print plan; NO GUI/helper/auth/network
  --goal-file - / --stdin          goal on stdin, NOT a key
Needs a uniquely running target, no existing Glide, and pre-granted helper/Glide permissions.
Never grants permissions, writes defaults/Keychain, or automatically retries Run/Continue.
Live runs require private route-bound credentials and pinned build/signature; see adapters/CAPABILITIES.md.
BUDGET WARNING: supplied arguments are not evidence of effective runtime limits.
`;
export async function main(args = process.argv.slice(2)) {
  let options, plan, receiptFD, secret, phase = 'parse';
  let interrupted = false;
  const onSignal = () => { interrupted = true; };
  const checkAbort = () => {
    if (interrupted) fail('interrupted');
    try { if (lstatSync(join(TASK_ROOT, 'tmp/STOP'), {throwIfNoEntry:false})) fail('operator_stop'); }
    catch { fail('operator_stop'); }
  };
  try {
    options = parseArgs(args);
    if (options.help) { process.stdout.write(HELP); return 0; }
    const goal = readGoal(options.goalFile);
    if (!options.dryRun) options.providerConfig ??= process.env.LIVEAGENTBENCH_PROVIDER_CONFIG;
    plan = buildPlan(options, goal);
    if (options.dryRun) { output({ ...plan, ok: true, event: 'dry_run', executed: false }); return 0; }
    checkAbort();
    phase = 'identity'; checkIdentity(plan.app); plan.signatureVerified = true;
    phase = 'process_preflight';
    const appArgs = plan.app !== APP ? ['--app-path', plan.app] : [];
    const location = helper(['locate', '--target-bundle', options.targetBundle, ...appArgs]);
    if (location.glidePids.length !== 0) fail('glide_already_running');
    if (location.targetPids.length !== 1) fail('target_not_uniquely_running');
    plan.targetPid = location.targetPids[0];
    // Reserve an immutable receipt before any GUI launch. No credentials ever enter this fd.
    if (options.metadata) receiptFD = openSync(taskLocalOutput(options.metadata), 'wx', 0o600);
    phase = 'auth'; secret = readCredential(plan);
    plan.appArguments.push('-liveAgentBenchLaunchID', plan.runId);
    output({ ...plan, ok: true, event: 'launch_planned' });
    process.on('SIGINT', onSignal); process.on('SIGTERM', onSignal);
    phase = 'fifo_launch'; await deliver(plan, goal, secret, checkAbort);
    phase = 'ax_readback'; const sample = await awaitDraft(plan, goal, checkAbort);
    plan.pid = sample.pid;
    let result = sample;
    if (options.submit) {
      checkAbort(); phase = 'normal_ui_submit';
      // The key is no longer present. Only the public goal goes to helper stdin.
      result = helper(['submit', '--pid', String(sample.pid), '--launch-id', plan.runId, '--goal-file', '-', ...appArgs], goal.text);
    }
    const receipt = { ...plan, ok: true, event: options.submit ? 'run_button_pressed' : 'draft_ready',
      observedState: result.state, observedRunning: result.running, taskSuccess: null,
      actionsPerformed: result.actionsPerformed ?? [], finishedAt: new Date().toISOString() };
    if (receiptFD !== undefined) writeFileSync(receiptFD, JSON.stringify(receipt, null, 2) + '\n');
    output(receipt); return 0;
  } catch (error) {
    // Never stringify raw provider, filesystem or subprocess exceptions: they may quote secrets.
    const receipt = { ...(plan ?? {}), ok: false, event: 'launch_failed', phase, error: safeCode(error),
      taskSuccess: null, appMayRemainRunning: ['fifo_launch', 'ax_readback', 'normal_ui_submit'].includes(phase),
      finishedAt: new Date().toISOString() };
    if (receiptFD !== undefined) { try { writeFileSync(receiptFD, JSON.stringify(receipt, null, 2) + '\n'); } catch {} }
    output(receipt); return 1;
  } finally {
    if (secret) secret.key = '';
    if (receiptFD !== undefined) closeSync(receiptFD);
    process.removeListener('SIGINT', onSignal); process.removeListener('SIGTERM', onSignal);
  }
}
if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  // No top-level unhandled rejection / error stack with credential-bearing objects.
  main().then(code => { process.exitCode = code; }, () => { output({ ok: false, error: 'adapter_failed' }); process.exitCode = 1; });
}
