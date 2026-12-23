"""Offline, read-only performance brief for explicitly supplied run folders."""
from __future__ import annotations

import json
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path


NA = '—'
BAD_DATA = (OSError, ValueError, RecursionError)
USAGE = 'python3 -m core.performance <run folder> [more folders]'


def _obj(value):
    return value if isinstance(value, dict) else {}


def _number(value, limit=86_400_000):
    # Scene clock is in ms, bounded by core.server. Reject bool, NaN and infinity.
    if type(value) in (int, float) and 0 <= value <= limit:
        return value


def _fmt(value):
    return NA if value is None else f'{value:.2f}'.rstrip('0').rstrip('.')


def _open(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError
    return path.open(encoding='utf-8')


def _load(path):
    with _open(path) as stream:
        value = json.load(stream)
    if not isinstance(value, dict):
        raise ValueError
    return value


def _events(path, key):
    with _open(path) as stream:
        for line in stream:
            if not line.strip():
                continue
            row = _obj(json.loads(line))
            if not isinstance(row.get(key), str):
                raise ValueError
            yield row


def _evaluation(folder):
    pointer = folder / 'evaluation-latest.json'
    name = 'evaluation.json'
    if pointer.is_symlink() or pointer.exists():
        name = _load(pointer).get('file')
        if not isinstance(name, str) or not re.fullmatch(r'evaluation-[0-9a-f]+\.json', name):
            raise ValueError
    return _load(folder / name)


def _human(text):
    return isinstance(text, str) and re.search(r'human[ _-]takeover|用户接管|人工接管', text, re.I)


def _excluded(result, rows):
    errors = result.get('validity_errors') or []
    if (result.get('human_takeover') or _human(result.get('outcome_status'))
            or _human(result.get('harness_error'))
            or any(_human(e) for e in (errors if isinstance(errors, list) else [errors]))):
        return '人工接管'
    invalid = False
    for row in rows:
        kind, data = row['kind'], _obj(row.get('data'))
        if kind == 'human_takeover' or (kind == 'takeover_started' and data.get('actor') != 'scripted_user'):
            return '人工接管'
        if kind == 'harness_error':
            if _human(data.get('reason')):
                return '人工接管'
            invalid = True
        if kind == 'product_state':
            texts = _obj(data.get('ui')).get('statusTexts')
            if isinstance(texts, list) and any(_human(s) for s in texts):
                return '人工接管'
    status = result.get('outcome_status')
    if invalid or result.get('valid') is not True or errors or result.get('harness_error'):
        return '无效或未验证'
    if status in ('unsupported', 'blocked') or result.get('capability_blockers'):
        return '不支持或受阻'
    if status not in (None, 'pass', 'agent_fail'):
        return '无效或未验证'


def _gaps(times):
    # Never bridge an untimed event or reorder the evidence to hide clock resets.
    return [b - a for a, b in zip(times, times[1:]) if a is not None and b is not None and b >= a]


def _spread(values):
    if not values:
        return NA
    return f'{len(values)}: ' + '/'.join(map(_fmt, (min(values), statistics.median(values), max(values))))


def _scene(rows):
    deliveries = []
    scene = []
    for row in rows:
        if row.get('source') == 'scene':
            scene.append(row)
        elif row.get('source') == 'controller' and row['kind'] == 'instruction_delivery':
            data = _obj(row.get('data'))
            if data.get('stage') == 1 and data.get('status') == 'delivered':
                deliveries.append(_number(data.get('delivered_elapsed_ms')))
    delivery = deliveries[0] if len(deliveries) == 1 else None
    starts = [i for i, r in enumerate(scene) if r['kind'] == 'start']
    ends = [i for i, r in enumerate(scene) if r['kind'] == 'scene_end']
    if len(starts) > 1 or len(ends) > 1 or (starts and ends and starts[0] >= ends[0]):
        raise ValueError
    actions, inputs = [], []
    begin = starts[0] + 1 if starts else 0
    end = ends[0] if ends else len(scene)
    for row in scene[begin:end]:
        kind, data = row['kind'], _obj(row.get('data'))
        if (data.get('trusted') is not True or data.get('actor') not in (None, 'agent')
                or data.get('blocked_by_takeover')):
            continue
        if kind in ('action', 'user_action'):
            target = actions
        elif kind == 'raw_input' and data.get('type') in ('keydown', 'pointerdown'):
            target = inputs
        else:
            continue
        at = _number(data.get('at_ms', row.get('t')))
        if delivery is not None and at is not None and at < delivery:
            continue
        target.append(at)
    first = actions[0] if actions else None
    delay = first - delivery if first is not None and delivery is not None else None
    complete = bool(starts and ends)
    return [_fmt(len(actions) if actions or complete else None), _fmt(first), _fmt(delay),
            _spread(_gaps(actions)), _fmt(len(inputs) if inputs or complete else None),
            _fmt(inputs[0] if inputs else None), _spread(_gaps(inputs))]


# Never echo arbitrary trace fields. Keep the legacy `target` bucket distinct
# from current refusal codes; old traces cannot establish which check failed.
_CHUNK_REASONS = frozenset("""target noWindow wrongProcess notMainLayer noFrame frameMismatch windowMissing
    windowAmbiguous windowMismatch noFocus focusChanged keyboardRole spaceRole noRole roleChanged noOwner
    ownerChanged noElementPID elementPID windowChanged modal protectedContent dialog noParent ancestryLimit
    unresolvedLabel invalidPoint hitMissing hitChanged covered notButton disabled notAdjustment labelChanged
    missingReceipt freshFrameTimeout""".split())


def _chunk_key(row):
    def safe(field, allowed):
        value = row.get(field)
        return value if isinstance(value, str) and value in allowed else NA
    sent, count = row.get('sent'), row.get('count')
    prefix = f'{sent}/{count}' if type(count) is int and type(sent) is int and 0 <= sent < count <= 6 else NA
    reason = 'stale' if row['event'] == 'chunk_stale' else safe('reason', _CHUNK_REASONS)
    return (safe('kind', ('arrows', 'adjustment')), safe('stage', ('bind', 'checkpoint', 'dispatch', 'beforeClick')),
            reason, prefix)


def _traces(folder):
    directory = folder / 'product-traces'
    missing = ([NA] * 5, Counter())
    rejected = Counter()
    if directory.is_symlink():
        return missing
    observed = dispatched = 0
    counts, gaps = Counter(), []
    framed = True
    for path in directory.glob('*.jsonl'):
        # Each file starts a separate clock. Also isolate run IDs in concatenated files.
        frames = defaultdict(list)
        seen = False
        for row in _events(path, 'event'):
            event = row['event']
            if event in ('chunk_rejected', 'chunk_stale'):
                rejected[_chunk_key(row)] += 1
            if event not in ('observe', 'dispatched'):
                continue
            seen = True
            observed += event == 'observe'
            dispatched += event == 'dispatched'
            run, frame = row.get('run', ''), row.get('frame')
            if not isinstance(run, str) or type(frame) is not int or frame < 0:
                framed = False
                if event == 'dispatched':
                    # This could belong to any frame; don't join times across it.
                    for times in frames.values():
                        gaps.extend(_gaps(times))
                    frames.clear()
                continue
            times = frames[run, frame]
            if event == 'dispatched':
                times.append(_number(row.get('ms')))
        if not seen:
            return missing
        for times in frames.values():
            counts[len(times)] += 1
            gaps.extend(_gaps(times))
    if not observed and not dispatched:
        return missing
    histogram = ', '.join(f'{n}×{count}' for n, count in sorted(counts.items()))
    return [str(observed), str(dispatched), _fmt(dispatched / observed if observed else None),
            histogram if framed else NA, _spread(gaps)], rejected


def _game(result):
    metrics = _obj(result.get('metrics'))
    alive = metrics.get('survived_to_end')
    return [_fmt(_number(metrics.get('cleared_lines'))), _fmt(_number(metrics.get('survived_ms'))),
            ('是' if alive else '否') if type(alive) is bool else NA,
            _fmt(_number(metrics.get('active_placements'))), _fmt(_number(metrics.get('game_score')))]


def _table(title, header, rows):
    return [title, '', '| ' + ' | '.join(header) + ' |', '|' + '---|' * len(header),
            *('| ' + ' | '.join(row) + ' |' for row in rows), '']


def build_report(folders):
    versions, tasks = {}, set()
    scenes, traces, games, skipped, chunks = [], [], [], [], []
    unknown = False
    for index, folder in enumerate(folders, 1):
        label = str(index)
        try:
            folder = Path(folder)
            if folder.is_symlink():
                raise ValueError
            meta = _load(folder / 'manifest.json')
            task = meta.get('task')
            if not isinstance(task, str) or not re.fullmatch(r'[A-F][12]|D3|G1|X1', task):
                raise ValueError
            result = _evaluation(folder)
            if any(result.get(key, meta.get(key)) != meta.get(key) for key in ('task', 'run_id')):
                raise ValueError
            key = f'scenarios/{task}.html'
            recorded = _obj(result.get('hashes')).get(key)
            digest = _obj(meta.get('hashes')).get(key, recorded)
            if recorded is not None and recorded != digest:
                raise ValueError
            rows = list(_events(folder / 'events.jsonl', 'kind'))
            reason = _excluded(result, rows)
            if reason:
                skipped.append([label, reason])
                continue
            if not rows:
                raise ValueError
            scene = _scene(rows)
        except BAD_DATA:
            skipped.append([label, '证据缺失、损坏或不匹配'])
            continue
        tasks.add(task)
        version = NA
        if isinstance(digest, str) and re.fullmatch('[0-9a-fA-F]{64}', digest):
            version = versions.setdefault(digest.lower(), f'S{len(versions)+1}')
        else:
            unknown = True
        status = result.get('outcome_status')
        scenes.append([label, task, version, status or NA, _fmt(_number(result.get('score'), 100)), *scene])
        try:
            trace, rejected = _traces(folder)
            chunks.extend([label, *key, str(n)] for key, n in sorted(rejected.items()))
        except BAD_DATA:
            trace = [NA] * 5
        traces.append([label, *trace])
        if task == 'A1':
            games.append([label, *_game(result)])

    lines = ['# 离线性能简报', '', f'纳入 {len(scenes)} 局，排除 {len(skipped)} 局。局号按参数顺序。', '']
    if len(versions) > 1 or len(tasks) > 1:
        lines += ['**任务或场景 hash 版本不同，不可简单比较。**', '']
    if unknown:
        lines += ['场景 hash 缺失或无效，无法确认同版本。', '']
    if scenes:
        lines += ['S 编号按场景 SHA-256 分组。时间单位 ms；间隔为 样本数: 最小/中位/最大；— 表示无可用数据。', '']
        lines += _table('## 场景', ['局', '任务', '版本', '结果', '评测分', '操作数', '首操作', '送达→首操作',
                                   '操作间隔', '输入数', '首输入', '输入间隔'], scenes)
        lines += _table('## 产品 trace', ['局', 'observe', 'dispatched', '派发/观察', '帧内派发数×帧数', '帧内派发间隔'], traces)
    if chunks:
        lines += _table('## 连发中断', ['局', '类型', '阶段', '原因', '已派发/计划', '次数'], chunks)
    if games:
        lines += _table('## A1', ['局', '消行', '存活 ms', '存活至结束', '主动放置', '游戏分'], games)
    if skipped:
        lines += _table('## 排除', ['局', '原因'], skipped)
    return '\n'.join(lines)


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    if not args or args[0] in ('-h', '--help'):
        print(USAGE)
        return 0 if args else 2
    print(build_report(args))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
