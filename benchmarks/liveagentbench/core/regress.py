"""Read-only live trial export and regression gate: pass 0, regression 1, incomparable 2."""
from __future__ import annotations

import argparse
from decimal import Decimal
import hashlib
import json
from pathlib import Path
import re

from core import report as rep

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = 'liveagentbench.baseline.v2'
TASK = re.compile(r'(?:[A-F][12]|D3|G1|X1)')
LABEL = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,95}')
SHA256 = re.compile(r'[0-9a-f]{64}')
# A product upgrade may change the binary, not the experiment or its scoring rule.
CONDITIONS = ('model', 'actual_seed', 'scenario_sha256', 'task_sha256',
              'shared_sha256', 'fixtures_sha256', 'rubric_version', 'judge_sha256')


EFFORTS = ('disabled','omit','none','minimal','low','medium','high','xhigh')


class Incomparable(ValueError):
    """Only use fixed messages and validated task IDs, never artifact text."""


def _matches(pattern, value):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _validate(snapshot):
    if not isinstance(snapshot, dict) or snapshot.get('schema') != SCHEMA:
        raise Incomparable('unknown schema; re-export with comparison metadata')
    iteration = snapshot.get('iteration')
    if not _matches(LABEL, iteration):
        raise Incomparable('invalid iteration')
    tasks = snapshot.get('tasks')
    if not isinstance(tasks, dict) or not tasks:
        raise Incomparable('empty snapshot')
    if type(snapshot.get('task_count')) is not int or snapshot['task_count'] != len(tasks):
        raise Incomparable('missing tasks or inconsistent task_count')
    if 'valid_count' in snapshot and (type(snapshot['valid_count']) is not int or snapshot['valid_count'] != len(tasks)):
        raise Incomparable('invalid samples or inconsistent valid_count')
    binaries = set()
    for task, row in tasks.items():
        if not _matches(TASK, task) or not isinstance(row, dict):
            raise Incomparable('invalid task record')
        if row.get('iteration') != iteration:
            raise Incomparable(f'{task}: mixed iterations')
        if not re.fullmatch(rf'[0-9]{{8}}-[0-9]{{6}}-{task}-[0-9a-f]{{8}}', str(row.get('run_id'))):
            raise Incomparable(f'{task}: invalid run identity')
        if row.get('valid') is not True or row.get('outcome') not in ('pass', 'agent_fail', 'unsupported'):
            raise Incomparable(f'{task}: invalid sample')
        passed = row['outcome'] == 'pass'
        if (row.get('passed') is not passed or row.get('protocol_complete') not in ('是', '否')
                or passed and row['protocol_complete'] != '是'):
            raise Incomparable(f'{task}: inconsistent outcome')
        score = row.get('score')
        if type(score) not in (float, int) or not 0 <= score <= 100:
            raise Incomparable(f'{task}: invalid score')
        if type(row.get('actual_seed')) is not int:
            raise Incomparable(f'{task}: invalid actual_seed')
        for key in ('model', 'rubric_version'):
            if not _matches(LABEL, row.get(key)):
                raise Incomparable(f'{task}: invalid {key}')
        for key in (*CONDITIONS, 'binary_sha256', 'wrapper_sha256'):
            if key.endswith('_sha256') and not _matches(SHA256, row.get(key)):
                raise Incomparable(f'{task}: invalid {key}')
        if 'reasoning_effort' in row and row['reasoning_effort'] not in EFFORTS:
            raise Incomparable(f'{task}: invalid reasoning_effort')
        binaries.add(row['binary_sha256'])
    if len(binaries) != 1:
        raise Incomparable('mixed product binaries')


def _trial(folder, meta, context, task):
    try:
        ev = rep._evaluation(folder)
    except (OSError, ValueError):
        raise Incomparable(f'{task}: missing or damaged evaluation') from None
    spec = rep._object(meta.get('manifest'))
    hashes = rep._object(meta.get('hashes'))
    grader = rep._object(ev.get('grader'))
    metrics = rep._object(ev.get('metrics'))
    if (context.get('execution_mode') != 'live' or context.get('track') != 'controlled_real_mac_gui'
            or context.get('product') not in ('Glide', 'FlashDive')
            or meta.get('run_id') != folder.name or ev.get('run_id') != folder.name
            or spec.get('id') != task or ev.get('task') != task or ev.get('hashes') != hashes):
        raise Incomparable(f'{task}: live run identity mismatch')
    rubric = spec.get('rubric_version')
    if (ev.get('rubric_version') != rubric or metrics.get('rubric_version', rubric) != rubric
            or grader.get('mode') != 'frozen_run_judge'
            or grader.get('judge_sha256') not in [v for k, v in hashes.items() if k.startswith('core/judge_')]):
        raise Incomparable(f'{task}: rubric or frozen judge mismatch')
    outcome, protocol = rep._outcome(task, context, ev)
    if (outcome == 'invalid' or ev.get('outcome_status') not in ('pass', 'agent_fail', 'unsupported', 'blocked')
            or ev.get('passed') is not (ev['outcome_status'] == 'pass')):
        raise Incomparable(f'{task}: invalid evaluation')
    if context.get('protocol_supported') is False:
        outcome, protocol = 'unsupported', '否'
    fixtures = {k: v for k, v in hashes.items() if k.startswith('fixtures/')}
    if (task in ('E1', 'E2', 'G1') and not fixtures) or not all(_matches(SHA256, v) for v in fixtures.values()):
        raise Incomparable(f'{task}: missing or invalid fixtures')
    experiment = {}
    configs = []
    efforts = []
    for path in (folder/'product-traces').glob('*.jsonl'):
        if path.is_symlink():raise Incomparable(f'{task}: unsafe trace')
        with path.open() as f:
            for line in f:
                if not line.strip():continue
                item=json.loads(line)
                if item.get('event')=='start':efforts.append(item.get('reasoningEffort'))
                if item.get('event')=='operator_takeover':raise Incomparable(f'{task}: human takeover')
                if item.get('event')=='budget_config' and 'promptRevision' in item:
                    configs.append((item['promptRevision'],item.get('actionChunks')))
    if configs:
        if any(not _matches(SHA256,h) or type(c) is not bool for h,c in configs):
            raise Incomparable(f'{task}: malformed experiment metadata')
        if len({h for h,c in configs})!=1:raise Incomparable(f'{task}: mixed prompt revisions')
        experiment={'prompt_sha256':configs[0][0],'action_chunks_enabled':any(c for h,c in configs)}
    if any(e is not None for e in efforts):
        if any(e not in EFFORTS or e != efforts[0] for e in efforts):
            raise Incomparable(f'{task}: invalid or mixed reasoning efforts')
        experiment['reasoning_effort']=efforts[0]
    return {
        **experiment,
        'iteration': context['iteration'], 'run_id': folder.name,
        'model': context.get('model'), 'actual_seed': context.get('actual_seed'),
        'rubric_version': rubric, 'scenario_sha256': hashes.get(f'scenarios/{task}.html'),
        'task_sha256': hashes.get(f'tasks/{task}.json'), 'shared_sha256': hashes.get('core/shared.js'),
        'fixtures_sha256': hashlib.sha256(json.dumps(fixtures, sort_keys=True).encode()).hexdigest(),
        'judge_sha256': grader.get('judge_sha256'), 'wrapper_sha256': grader.get('wrapper_sha256'),
        'binary_sha256': context.get('product_binary_sha256'),
        'valid': ev.get('valid'), 'passed': outcome == 'pass', 'outcome': outcome,
        'protocol_complete': protocol, 'score': ev.get('score'), 'metrics_summary': rep._metrics(task, metrics),
    }


def summarize_iteration(iteration: str, tasks: list[str] | None = None, results_dir: Path | None = None) -> dict:
    if not _matches(LABEL, iteration):
        raise Incomparable('invalid iteration')
    if tasks is not None and (not tasks or len(set(tasks)) != len(tasks)):
        raise Incomparable('empty or duplicate task selection')
    trials = {}
    for folder in sorted((results_dir or ROOT / 'results').iterdir()):
        if folder.is_symlink() or not folder.is_dir():
            continue
        try:
            meta = rep._load(folder / 'manifest.json')
        except (OSError, ValueError):
            continue  # No attributable iteration. A missing required task still fails the gate.
        context = rep._object(meta.get('context'))
        if context.get('iteration') != iteration:
            continue
        task = meta.get('task')
        if not _matches(TASK, task):
            raise Incomparable('invalid task ID')
        if task in trials:
            raise Incomparable(f'{task}: duplicate attempts; use separate iterations')
        trials[task] = (folder, meta, context)
    # Validate the entire source before any subset selection; never prefer a valid/later attempt.
    rows = {t: _trial(*trials[t], t) for t in sorted(trials)}
    snap = {'schema': SCHEMA, 'iteration': iteration, 'task_count': len(rows), 'tasks': rows}
    _validate(snap)
    if tasks is not None:
        if not set(tasks) <= rows.keys():
            raise Incomparable('missing requested tasks')
        rows = {t: rows[t] for t in sorted(tasks)}
        snap.update(tasks=rows, task_count=len(rows))
    scores = [v['score'] for v in rows.values()]
    executable = [v['score'] for v in rows.values() if v['outcome'] != 'unsupported']
    snap.update(valid_count=len(rows), pass_count=sum(v['passed'] for v in rows.values()),
                unsupported_count=len(scores) - len(executable),
                mean_score_all=round(sum(scores) / len(scores), 2),
                mean_score_executable=round(sum(executable) / len(executable), 2) if executable else 0.0)
    return snap


def _incomparable(reasons):
    return {'ok': False, 'comparable': False, 'status': 'incomparable', 'incomparable': reasons,
            'regressions': [], 'improvements': [], 'rows': []}


def compare_snapshots(baseline: dict, candidate: dict, score_drop_threshold: float = 15.0) -> dict:
    if type(score_drop_threshold) not in (int, float) or not 0 < score_drop_threshold <= 100:
        return _incomparable(['invalid threshold'])
    threshold = Decimal(str(score_drop_threshold))
    for side, snapshot in [('baseline', baseline), ('candidate', candidate)]:
        try:
            _validate(snapshot)
        except Incomparable as exc:
            return _incomparable([f'{side}: {exc}'])
    base, cand = baseline['tasks'], candidate['tasks']
    reasons = [f'{t}: missing candidate' for t in sorted(base.keys() - cand.keys())]
    reasons += [f'{t}: missing baseline' for t in sorted(cand.keys() - base.keys())]
    for t in sorted(base.keys() & cand.keys()):
        for key in (*CONDITIONS, 'reasoning_effort'):
            if base[t].get(key) != cand[t].get(key):
                reasons.append(f'{t}: different {key}')
    if reasons:
        return _incomparable(reasons)

    regressions, improvements, rows = [], [], []
    for t in sorted(base):
        b, c = base[t], cand[t]
        before, after = b['outcome'], c['outcome']
        # Use recorded decimal scores so an exact threshold drop cannot round below it.
        delta = Decimal(str(c['score'])) - Decimal(str(b['score']))
        status = 'same'
        if before != 'unsupported' and after == 'unsupported':
            status = 'REGRESSION_SUPPORT_LOST'
        elif before == 'pass' and after != 'pass':
            status = 'REGRESSION_PASS_LOST'
        elif before != 'unsupported' and delta <= -threshold:
            status = 'REGRESSION_SCORE_DROP'
        elif before != 'pass' and after == 'pass':
            status = 'IMPROVED_PASS'
        elif before == 'unsupported' and after != 'unsupported':
            status = 'IMPROVED_SUPPORT'
        elif before != 'unsupported' and delta >= threshold:
            status = 'IMPROVED_SCORE'
        detail = f"{t}: {before} -> {after} ({b['score']} -> {c['score']})"
        if status.startswith('REGRESSION_'):
            regressions.append(detail)
        elif status.startswith('IMPROVED_'):
            improvements.append(detail)
        rows.append({'task': t, 'baseline_outcome': before, 'baseline_score': b['score'],
                     'candidate_outcome': after, 'candidate_score': c['score'],
                     'delta': float(round(delta, 2)), 'status': status})
    return {
        'ok': not regressions, 'comparable': True, 'status': 'regression' if regressions else 'pass',
        'incomparable': [], 'baseline_iteration': baseline['iteration'],
        'candidate_iteration': candidate['iteration'], 'score_drop_threshold': score_drop_threshold,
        'regressions': regressions, 'improvements': improvements, 'rows': rows,
    }


def _unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise Incomparable('duplicate JSON key')
    return obj


def _load_snapshot(path):
    return json.loads(path.read_text(encoding='utf-8'), object_pairs_hook=_unique)


def _write(path, data, results_dir):
    if (path.resolve().is_relative_to(results_dir.resolve()) or path.is_symlink()
            or path.exists() and path.stat().st_nlink > 1):
        raise Incomparable('output must be an independent file outside results')
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest='cmd', required=True)
    exp = sub.add_parser('export')
    exp.add_argument('--iteration', required=True)
    exp.add_argument('--out', type=Path, required=True)
    exp.add_argument('--tasks', nargs='+')
    chk = sub.add_parser('check')
    chk.add_argument('--baseline', type=Path, required=True)
    candidate = chk.add_mutually_exclusive_group(required=True)
    candidate.add_argument('--candidate-json', type=Path)
    candidate.add_argument('--candidate-iteration')
    chk.add_argument('--threshold', type=float, default=15.0)
    chk.add_argument('--json-out', type=Path)
    for cmd in (exp, chk):
        cmd.add_argument('--results-dir', type=Path, default=ROOT / 'results')
    args = p.parse_args(argv)
    try:
        if args.cmd == 'export':
            snap = summarize_iteration(args.iteration, args.tasks, args.results_dir)
            _write(args.out, snap, args.results_dir)
            print(json.dumps({k: v for k, v in snap.items() if k != 'tasks'}))
            return
        baseline = _load_snapshot(args.baseline)
        candidate = (_load_snapshot(args.candidate_json) if args.candidate_json else
                     summarize_iteration(args.candidate_iteration, results_dir=args.results_dir))
        result = compare_snapshots(baseline, candidate, args.threshold)
    except Incomparable as exc:
        result = _incomparable([str(exc)])
    except (OSError, ValueError):
        result = _incomparable(['unreadable input or output'])
    if args.cmd == 'check' and args.json_out:
        try:
            if args.json_out.resolve() in {p.resolve() for p in (args.baseline, args.candidate_json) if p}:
                raise Incomparable('output overlaps input')
            _write(args.json_out, result, args.results_dir)
        except (OSError, ValueError):
            result = _incomparable(['unsafe or unwritable report'])
    print(json.dumps(result, ensure_ascii=False, indent=2))
    if not result['ok']:
        raise SystemExit(1 if result['comparable'] else 2)


if __name__ == '__main__':
    main()
