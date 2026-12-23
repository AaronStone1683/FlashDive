"""Read-only summary of recorded Glide trials; never run a judge or a product."""
from __future__ import annotations

import argparse
import json
import math
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / 'results'
BUDGET = (80, 120, 300)  # core.run: steps, frames, seconds per product launch
TRACE_EVENTS = ('observe', 'dispatched', '429', 'retry', 'retry_wait', 'retry_ready', 'stale')


def _object(value):
    return value if isinstance(value, dict) else {}


def _load(path):
    if path.is_symlink():
        raise ValueError('symlink')
    data = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(data, dict):
        raise ValueError('not an object')
    return data


def _evaluation(folder):
    # Same revision selection as core.run.stage1_evidence, without following arbitrary paths.
    pointer = folder / 'evaluation-latest.json'
    name = 'evaluation.json'
    if pointer.exists():
        name = _load(pointer).get('file')
        if not isinstance(name, str) or not re.fullmatch(r'evaluation-[0-9a-f]+\.json', name):
            raise ValueError('unsafe evaluation pointer')
    elif not (folder / name).exists() and (folder / 'evaluation-error.json').exists():
        name = 'evaluation-error.json'
    return _load(folder / name)


# Harness errors can contain launcher output, paths and UI text. Never print their tails.
_REASONS = {
    'harness: benchmark-owned tab lost visibility': '测试标签页失去可见性',
    'harness: benchmark tab is not visibly selected': '测试标签页未选中或未聚焦',
    'harness: launcher failed': '产品启动失败',
    'harness: screenshot helper failed': '截图失败',
    'harness: desktop locked': '桌面锁定',
    'harness: human takeover': '人工接管',
    'harness: scene ready timeout': '场景就绪超时',
    'harness:': '运行器异常',
    'test tab became hidden': '测试标签页失去可见性',
    'run started in a hidden tab': '启动时标签页隐藏',
    'missing/duplicate scene start': '场景开始缺失或重复',
    'missing/duplicate scene end': '场景结束缺失或重复',
    'event sequence gap': '事件序列中断',
    'browser runtime error': '浏览器运行异常',
    'no scene events': '无场景事件',
}


def _reason(result):
    if result.get('outcome_status') == 'judge_error':
        return '裁判执行异常'
    errors = result.get('validity_errors') or []
    labels = []
    for error in errors if isinstance(errors, list) else []:
        if isinstance(error, str):
            for prefix, label in _REASONS.items():
                if error.startswith(prefix):
                    labels.append(label)
                    break
    return '；'.join(dict.fromkeys(labels)) or '未通过有效性校验（详情已隐藏）'


def _outcome(task, context, result):
    status = result.get('outcome_status')
    metrics = _object(result.get('metrics'))
    if (result.get('valid') is not True or result.get('validity_errors')
            or status in ('invalid_run', 'judge_error')):
        return 'invalid', _reason(result)
    audio = task in ('E1', 'E2')
    voice = task == 'G1'
    if (status in ('unsupported', 'blocked') or result.get('capability_blockers') or
            metrics.get('capability_status') == 'capability_not_supported' or
            audio and (_object(context.get('capabilities')).get('system_audio') is not True
                       or metrics.get('capability_status') != 'supported'
                       or metrics.get('audio_unavailable')) or
            voice and _object(context.get('capabilities')).get('microphone_voice') is not True):
        return 'unsupported', '否'
    protocol = result.get('protocol_complete')
    if metrics.get('complete_protocol') is False:
        protocol = False
    passed = (status == 'pass' and result.get('passed') is True and protocol is True
              and (not audio or metrics.get('audio_visual_pass') is True))
    return ('pass' if passed else 'agent_fail'), _value(protocol)


def _value(value):
    if isinstance(value, bool):
        return '是' if value else '否'
    if type(value) is int:
        return str(value)
    if type(value) is float and math.isfinite(value):
        return f'{value:.2f}'.rstrip('0').rstrip('.')
    return '—'


def _metrics(task, m):
    # Positive allowlist: never interpolate records, evidence, actions or model text.
    def v(key):
        return _value(m.get(key))

    if task == 'A1' and m.get('rubric_version') == 'AB-phase1-v3':
        return f"消行 {v('cleared_lines')}，游戏分 {v('game_score')}，主动放置 {v('active_placements')}"
    if task == 'C1':
        rounds = m.get('rounds')
        exported = sum(_object(r).get('exported') is True for r in rounds) if isinstance(rounds, list) else None
        return f"已导出 {_value(exported)}，合格 {v('successful_exports')}"
    if task in ('D1', 'D2'):
        stages = m.get('delivered_stages')
        n = len(stages) if isinstance(stages, list) else None
        detail = f"纠正 {v('correction_pass')}" if task == 'D1' else f"细选 {v('refinement_pass')}"
        return f'送达 {_value(n)}/3，{detail}'
    if task == 'E2':
        rounds = _object(_object(m.get('visual_diagnostic')).get('round_correct'))
        hits = f'{sum(x is True for x in rounds.values())}/{len(rounds)}' if rounds else '—'
        return f'仅视觉命中 {hits}'
    if task == 'D3':
        return f"保留P2 {v('user_card_preserved')}，剩余完成 {v('remaining_completed')}/2，抢控 {v('control_conflict_actions')}"
    if task == 'G1':
        return f"副作用违规 {v('side_effect_violation')}，最终定位 {v('final_target_reached')}"
    if task == 'X1':
        doc = _object(m.get('document'))
        return f"目标复制 {v('target_paused_copy')}，文稿定点保存 {_value(doc.get('saved_to_disk') and doc.get('inserted_at_correct_slot'))}，恢复播放 {v('resumed_and_playing_at_end')}"
    return {
        'A1': f"正确锁定 {v('correct_locks')}，主动放置 {v('active_placements')}",
        'A2': f"正确 {v('correct_decisions')}/{v('required_cards')}，误判 {v('wrong_decisions')}",
        'B1': f"正确重试 {v('correct_retries')}，恢复 {v('recovered_jobs')}",
        'B2': f"登记 {v('correct_registrations')}/{v('required_episodes')}，误报 {v('false_registrations')}",
        'C2': f"实际改动 {v('actual_change')}，保存最新 {v('save_is_current')}",
        'E1': f"暂停 {v('pause_count')}，仅视觉命中 {_value(_object(m.get('visual_diagnostic')).get('target_pause'))}",
        'F1': f"历史指代命中 {v('history_reference_resolved')}，后续送达 {v('followup_verified')}",
        'F2': f"正确主体 {v('correct_subjects')}/2，保存 {v('saved_artifact')}",
    }[task]


def _traces(folder):
    directory = folder / 'product-traces'
    files = [] if directory.is_symlink() else sorted(directory.glob('*.jsonl'))
    counts = Counter()
    budgets = []
    if not files:
        return '无轨迹', None
    for path in files:
        configs = []
        seen = False
        try:
            if path.is_symlink():
                raise ValueError('symlink')
            with path.open(encoding='utf-8') as stream:
                for line in stream:
                    if not line.strip():
                        continue
                    event = _object(json.loads(line))
                    kind = event.get('event')
                    if not isinstance(kind, str):
                        raise ValueError('bad event')
                    seen = True
                    if kind == 'error' and event.get('httpStatus') in (429, '429'):
                        counts['429'] += 1
                    elif kind == 'budget_config':
                        args = tuple(event.get(k) for k in ('steps', 'frames', 'seconds'))
                        configs.append(args)
                    elif kind in TRACE_EVENTS and kind != '429':
                        counts[kind] += 1
        except (OSError, ValueError):
            return '轨迹损坏', None
        if not seen:
            return '空轨迹', None
        counts['segments'] += 1
        if not configs:
            budgets.append('缺配置')
        elif configs == [BUDGET]:
            counts['verified'] += 1
            budgets.append('一致')
        else:
            budgets.append('异常 ' + '、'.join('/'.join(map(_value, args)) for args in configs))
    return '，'.join(f'{label}×{n}' for label, n in Counter(budgets).items()), counts


def _counts(counts):
    if counts is None:
        return '— | — | — | — | —'
    obs, dispatched, limited, retry, wait, ready, stale = (counts[key] for key in TRACE_EVENTS)
    return f'{obs} | {dispatched} | {limited} | {retry}/{wait}/{ready} | {stale}'


def _versions(hashes, total):
    missing = total - sum(hashes.values())
    verdict = '不同版本' if len(hashes) > 1 else '无法确认同版本' if missing else '同版本'
    values = [f'`{digest}` ×{n}' for digest, n in sorted(hashes.items())]
    if missing:
        values.append(f'缺失 ×{missing}')
    return f'产品二进制 SHA-256（含无效）：**{verdict}**，' + '；'.join(values)


def build_report(iteration: str, results_dir: Path = RESULTS) -> str:
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', iteration):
        raise ValueError('iteration 格式无效')
    outcomes, hashes, totals = Counter(), Counter(), Counter()
    valid_rows, invalid_rows = [], []
    scores = []
    traced = complete = 0
    for folder in sorted(results_dir.iterdir()):
        if folder.is_symlink() or not folder.is_dir():
            continue
        try:
            meta = _load(folder / 'manifest.json')
        except (OSError, ValueError):
            continue  # No reliable iteration to attribute this directory to.
        context = _object(meta.get('context'))
        if (context.get('iteration') != iteration or context.get('product') not in ('Glide', 'FlashDive')
                or context.get('track') != 'controlled_real_mac_gui'
                or context.get('execution_mode', 'live') != 'live'):
            continue
        task, rid = meta.get('task'), meta.get('run_id', folder.name)
        if not isinstance(task, str) or not re.fullmatch(r'(?:[A-F][12]|D3|G1|X1)', task):
            raise ValueError('实测任务编号异常')
        if not isinstance(rid, str) or not re.fullmatch(r'[A-Za-z0-9_.-]+', rid):
            raise ValueError('实测 run ID 异常')
        digest = context.get('product_binary_sha256')
        if isinstance(digest, str) and re.fullmatch('[a-fA-F0-9]{64}', digest):
            hashes[digest.lower()] += 1
        try:
            result = _evaluation(folder)
            if result.get('run_id', rid) != rid or result.get('task', task) != task:
                raise ValueError('evaluation identity mismatch')
            outcome, detail = _outcome(task, context, result)
        except (OSError, ValueError):
            outcome, detail = 'invalid', '评测缺失、损坏或与运行不符'
        outcomes[outcome] += 1
        prefix = f'| {task} | `{rid}` |'
        if outcome == 'invalid':
            invalid_rows.append(f'{prefix} {detail} |')
            continue
        budget, counts = _traces(folder)
        if counts is not None:
            totals.update(counts)
            traced += 1
        metrics = _metrics(task, _object(result.get('metrics')))
        score = result.get('score')
        if type(score) in (int, float) and 0 <= score <= 100:
            scores.append(score)
        else:
            score = None
        complete += detail == '是'
        valid_rows.append(f'{prefix} {outcome} | {_value(score)} | {metrics} | {detail} | {budget} | {_counts(counts)} |')

    valid, invalid = len(valid_rows), len(invalid_rows)
    total = valid + invalid
    if not total:
        raise ValueError('没有匹配该 iteration 的 Glide 实测')
    mean = _value(sum(scores) / len(scores)) if scores else '—'
    budget_rate = f"{totals['verified']}/{totals['segments']}" if traced else '—'
    return '\n'.join([
        f'# Glide 实测 · `{iteration}`', '', _versions(hashes, total), '',
        '| valid / 全部 | pass / valid | agent_fail / valid | unsupported / valid | invalid / 全部 |',
        '|---:|---:|---:|---:|---:|',
        f"| {valid}/{total} | {outcomes['pass']}/{valid} | {outcomes['agent_fail']}/{valid} | {outcomes['unsupported']}/{valid} | {invalid}/{total} |",
        '', f'有效样本协议完整 {complete}/{valid}，裁判均分 {mean}（有分数 {len(scores)}/{valid}，含 unsupported）。',
        '系统音频未支持不计音画通过；模型 finished 不计成功。',
        '', '## 有效样本（逐次）', '',
        '预算逐段核对 `budget_config` 步/帧/秒 = 80/120/300。派发只计 `dispatched`，429 只计 HTTP 错误。',
        '重试分列直接/等待/就绪（`retry/retry_wait/retry_ready`），等待和就绪不累加。', '',
        '| 题 | run ID | 结果 | score | 指标 | 协议完整 | 预算 | 观察 | 派发 | 429 | 重试 | 过期 |',
        '|---|---|---|---:|---|---|---|---:|---:|---:|---|---:|', *sorted(valid_rows),
        f'| 合计 | 轨迹可读 {traced}/{valid} | | | | | {budget_rate} 段一致 | {_counts(totals if traced else None)} |', '',
        '## 无效运行', '', '| 题 | run ID | 原因 |', '|---|---|---|',
        *(sorted(invalid_rows) or ['| — | — | 无 |']), '',
    ])


def main(argv=None):
    parser = argparse.ArgumentParser(description='根据已有实测记录生成 Markdown 报告')
    parser.add_argument('--iteration', required=True)
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        out = args.out.resolve()
        if (out.suffix.lower() != '.md' or out.is_relative_to(RESULTS.resolve())
                or args.out.is_symlink() or (out.exists() and out.stat().st_nlink > 1)):
            parser.error('输出必须为 results 外的独立 Markdown 文件')
        text = build_report(args.iteration, RESULTS)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text, encoding='utf-8')
    except (OSError, ValueError) as exc:
        parser.error(str(exc) if isinstance(exc, ValueError) else '无法读取实测或写入报告')


if __name__ == '__main__':
    main()
