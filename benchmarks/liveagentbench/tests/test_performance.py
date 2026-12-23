"""Offline fixtures: even the synthetic run files stay in memory."""
import io
import json
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

from core import performance as perf


SECRET = 'private-content@example.invalid'
ROOT = Path(SECRET)


def event(kind, t=0, source='scene', **data):
    return dict(kind=kind, source=source, t=t, data=data)


def trace(kind, frame, ms, **fields):
    return dict(event=kind, frame=frame, ms=ms, action=SECRET, **fields)


class PerformanceTests(unittest.TestCase):
    def setUp(self):
        self.files = {}
        self.links = set()
        self.opened = []

        def read(path, mode='r', encoding=None):
            self.assertEqual(mode, 'r')
            self.assertNotIn(path, self.links)
            self.opened.append(path)
            return io.StringIO(self.files[path])

        def glob(path, pattern):
            return [p for p in self.files if p.parent == path and p.match(pattern)]

        for name, mock in [('open', read), ('glob', glob), ('is_file', lambda p: p in self.files),
                           ('exists', lambda p: p in self.files), ('is_symlink', lambda p: p in self.links)]:
            patcher = patch.object(Path, name, mock)
            patcher.start()
            self.addCleanup(patcher.stop)

    def lines(self, path, *rows):
        self.files[path] = ''.join(json.dumps(row) + '\n' for row in rows)

    def trial(self, name='case', task='A1', digest='a' * 64, **result):
        folder = ROOT / name
        self.lines(folder / 'manifest.json', {'task': task, 'run_id': SECRET,
                   'manifest': {'instruction': SECRET}, 'hashes': {f'scenarios/{task}.html': digest}})
        self.lines(folder / 'evaluation.json', {'valid': True, 'outcome_status': 'agent_fail',
                   'score': 5, 'task': task, 'run_id': SECRET, **result})
        self.lines(folder / 'events.jsonl', event('start'), event('scene_end', 30000))
        return folder

    def report(self, *folders):
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(perf.main(list(map(str, folders))), 0)
        self.assertNotIn(SECRET, out.getvalue())
        return out.getvalue()

    def test_real_actions_and_inputs_are_distinct(self):
        folder = self.trial()
        self.lines(folder / 'events.jsonl',
                   event('action', 0, trusted=True), event('start'),
                   event('raw_input', 1, type='keydown', trusted=True),
                   event('instruction_delivery', source='controller', stage=1,
                         status='delivered', delivered_elapsed_ms=10),
                   event('action', 20, trusted=True, source='controller'),
                   event('user_action', 21, trusted=False), event('action_result', 23, trusted=True),
                   event('raw_input', 25, type='pointerdown', trusted=True),
                   event('raw_input', 26, type='pointerup', trusted=True),
                   event('action', 31, at_ms=30, trusted=True, action=SECRET),
                   event('raw_input', 40, type='keydown', trusted=False),
                   event('raw_input', 45, type='keydown', trusted=True, key=SECRET),
                   event('user_action', 50, trusted=True),
                   event('raw_input', 75, type='keydown', trusted=True),
                   event('user_action', 90, trusted=True), event('scene_end', 100),
                   event('raw_input', 110, type='keydown', trusted=True))
        self.assertIn('| 3 | 30 | 20 | 2: 20/30/40 | 3 | 25 | 2: 20/25/30 |', self.report(folder))

    def test_frame_identity_includes_file_and_run_and_uses_only_dispatched(self):
        folder = self.trial()
        base = folder / 'product-traces'
        self.lines(base / 'a.jsonl', trace('observe', 1, 0), trace('observe', 2, 1),
                   trace('dispatch_start', 1, 2), trace('dispatched', 1, 5),
                   trace('received', 1, 6), trace('dispatched', 1, 12),
                   trace('dispatched', 1, 25), trace('observe', 1, 26, run='other'),
                   trace('dispatched', 1, 30, run='other'))
        self.lines(base / 'b.jsonl', trace('observe', 1, 0), trace('dispatched', 1, 100))
        self.assertIn('| 1 | 4 | 5 | 1.25 | 0×1, 1×2, 3×1 | 2: 7/10/13 |', self.report(folder))

    def test_no_crossing_missing_time_no_fabricated_observation(self):
        folder = self.trial()
        path = folder / 'product-traces' / 'one.jsonl'
        self.lines(path, *(trace('dispatched', 1, ms) for ms in (1, None, 3, 2)))
        self.assertIn('| 1 | 0 | 4 | — | 4×1 | — |', self.report(folder))
        self.lines(path, trace('observe', 1, 1))
        self.assertIn('| 1 | 1 | 0 | 0 | 0×1 | — |', self.report(folder))
        self.lines(path, trace('dispatched', None, 2))
        self.assertIn('| 1 | 0 | 1 | — | — | — |', self.report(folder))

    def test_chunk_refusals_are_not_dispatches_or_free_text(self):
        folder = self.trial()
        path = folder / 'product-traces' / 'one.jsonl'
        stop = dict(event='chunk_rejected', kind='arrows', stage='dispatch', reason='focusChanged', sent=2, count=6)
        self.lines(path, trace('observe', 1, 0), stop, stop, dict(event='chunk_rejected', reason='target'),
                   dict(event='chunk_rejected', kind=SECRET, reason=SECRET, stage=[SECRET], sent=True, count=2),
                   dict(event='chunk_stale', kind='adjustment', stage='checkpoint', reason=SECRET, sent=1, count=2))
        report = self.report(folder)
        self.assertIn('| 1 | 1 | 0 | 0 |', report)
        self.assertIn('| arrows | dispatch | focusChanged | 2/6 | 2 |', report)
        self.assertIn('| adjustment | checkpoint | stale | 1/2 | 1 |', report)
        self.assertIn('| — | — | target | — | 1 |', report)
        self.assertIn('| — | — | — | — | 1 |', report)

    def test_latest_a1_game_metrics_not_judge_score_and_no_inference(self):
        folder = self.trial()
        self.lines(folder / 'evaluation-latest.json', {'file': 'evaluation-abc.json'})
        self.lines(folder / 'evaluation-abc.json', {'valid': True, 'score': 40.25, 'metrics': {
            'cleared_lines': 0, 'survived_ms': 20500, 'survived_to_end': False,
            'active_placements': 8, 'game_score': 211, 'evidence': SECRET}})
        other = self.trial('other', metrics={'correct_locks': 9, 'duration_ms': 30000,
                           'game_score': SECRET, 'active_placements': True, 'survived_ms': float('nan')})
        text = self.report(folder, other)
        self.assertIn('| 1 | A1 | S1 | — | 40.25 | 0 | — |', text)
        self.assertIn('| 1 | 0 | 20500 | 否 | 8 | 211 |', text)
        self.assertIn('## A1', text)
        self.assertIn('| 2 | — | — | — | — | — |', text.split('## A1')[1])
        self.assertIn('| 1 | — | — | — | — | — |', text.split('## A1')[0])

    def test_invalid_unsupported_and_human_takeover_are_not_scored(self):
        bad = self.trial('bad', valid=False, score=99)
        errors = self.trial('errors', validity_errors=[SECRET])
        unsupported = self.trial('unsupported', outcome_status='unsupported')
        manual = self.trial('manual', validity_errors=['harness: human takeover ' + SECRET])
        ui = self.trial('ui')
        self.lines(ui / 'events.jsonl', event('product_state', ui={'statusTexts': ['检测到用户接管' + SECRET]}))
        harness = self.trial('harness')
        self.lines(harness / 'events.jsonl', event('harness_error', reason='human takeover ' + SECRET))
        text = self.report(bad, errors, unsupported, manual, ui, harness)
        self.assertIn('纳入 0 局，排除 6 局', text)
        self.assertEqual(text.count('人工接管'), 3)
        self.assertNotIn('99', text)
        self.assertNotIn('## A1', text)

    def test_scripted_takeover_is_not_an_external_human(self):
        folder = self.trial(task='D3')
        self.lines(folder / 'events.jsonl', event('start'), event('user_action', 20, trusted=True),
                   event('takeover_started', 25, actor='scripted_user'),
                   event('scripted_user_action', 30, trusted=True),
                   event('user_action', 50, trusted=True, blocked_by_takeover=True), event('scene_end', 60))
        text = self.report(folder)
        self.assertIn('| D3 | S1 | agent_fail | 5 | 1 | 20 | — | — |', text)
        self.assertNotIn('## A1', text)

    def test_full_hash_not_prefix_and_missing_hash(self):
        a = self.trial('a')
        b = self.trial('b', digest='A' * 64)
        c = self.trial('c', digest='a' * 63 + 'b')
        d = self.trial('d', digest=SECRET)
        self.assertNotIn('不可简单比较', self.report(a, b))
        text = self.report(a, b, c, d)
        self.assertIn('| 3 | A1 | S2 |', text)
        self.assertIn('不可简单比较', text)
        self.assertIn('无法确认同版本', text)

    def test_bad_files_and_unsafe_pointer_fail_closed_without_echo(self):
        a, b, c, d, e = (self.trial(x) for x in 'abcde')
        self.lines(a / 'evaluation-latest.json', {'file': '../' + SECRET})
        self.links.add(b / 'evaluation.json')
        self.files[c / 'events.jsonl'] = SECRET
        self.lines(d / 'evaluation.json', {'valid': True, 'run_id': 'another'})
        trace_path = e / 'product-traces' / 'bad.jsonl'
        self.files[trace_path] = SECRET
        text = self.report(a, b, c, d, e, ROOT / 'absent')
        self.assertIn('纳入 1 局，排除 5 局', text)
        self.assertIn('| 5 | — | — | — | — | — |', text.split('## A1')[0])
        self.assertNotIn(a / 'evaluation.json', self.opened)
        self.links.add(trace_path)
        self.report(e)


if __name__ == '__main__':
    unittest.main()
