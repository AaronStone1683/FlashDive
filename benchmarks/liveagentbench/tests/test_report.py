import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from core import report


ITERATION = 'compact-v2-fix2'
HASH = 'a' * 64
BUDGET = {'event': 'budget_config', 'steps': 80, 'frames': 120, 'seconds': 300}
PRIVATE = 'private@example.test'


def write(path, obj):
    path.write_text(json.dumps(obj), encoding='utf-8')


class ReportTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=report.ROOT / 'tmp')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.results = self.root / 'results'
        self.results.mkdir()

    def trial(self, rid, task='A1', outcome='agent_fail', *, context=None, **fields):
        folder = self.results / rid
        folder.mkdir()
        data = {'iteration': ITERATION, 'track': 'controlled_real_mac_gui', 'product': 'Glide',
                'execution_mode': 'live', 'product_binary_sha256': HASH, **(context or {})}
        write(folder / 'manifest.json', {'run_id': rid, 'task': task, 'context': data,
                                         'manifest': {'instruction': PRIVATE}})
        write(folder / 'evaluation.json', {
            'task': task, 'run_id': rid, 'valid': outcome != 'invalid_run',
            'passed': outcome == 'pass', 'outcome_status': outcome,
            'score': 0, 'metrics': {}, 'protocol_complete': True, **fields,
        })
        return folder

    def trace(self, folder, *events):
        directory = folder / 'product-traces'
        directory.mkdir(exist_ok=True)
        path = directory / f'run-{len(list(directory.iterdir()))}.jsonl'
        path.write_text(''.join(json.dumps(e) + '\n' for e in events), encoding='utf-8')
        return path

    def render(self):
        return report.build_report(ITERATION, self.results)

    def test_exact_live_filter_and_all_repeats_in_task_order(self):
        self.trial('b', 'B1', score=12)
        self.trial('a2', outcome='pass', score=51.67)
        self.trial('a1', score=40)
        self.trial('other', context={'iteration': 'compact-v2-fix20'})
        self.trial('mock', context={'track': 'unit_test'})
        self.trial('replay', context={'execution_mode': 'replay'})
        self.trial('foreign', context={'product': 'fixture'})
        text = self.render()
        self.assertIn('| 3/3 | 1/3 | 2/3 | 0/3 | 0/3 |', text)
        self.assertIn('裁判均分 34.56', text)
        self.assertIn('`a1` | agent_fail | 40 |', text)
        self.assertIn('`a2` | pass | 51.67 |', text)
        self.assertLess(text.index('`a1`'), text.index('`a2`'))
        self.assertLess(text.index('`a2`'), text.index('`b`'))
        self.assertIn(f'同版本**，`{HASH}` ×3', text)

    def test_invalid_precedes_unsupported_and_errors_are_sanitized(self):
        self.trial('bad1', 'D1', 'invalid_run', validity_errors=[
            'harness: launcher failed: ' + PRIVATE, 'missing/duplicate scene end'])
        self.trial('bad2', 'E1', 'unsupported', valid=False,
                   validity_errors=['harness: benchmark-owned tab lost visibility; ' + PRIVATE])
        self.trial('bad3', validity_errors=[PRIVATE])
        self.trial('bad4', 'F1', 'invalid_run', validity_errors=[
            'harness: benchmark tab is not visibly selected'])
        self.trial('good', 'E2', 'unsupported')
        text = self.render()
        self.assertIn('| 1/5 | 0/1 | 0/1 | 1/1 | 4/5 |', text)
        self.assertIn('`bad1` | 产品启动失败；场景结束缺失或重复', text)
        self.assertIn('`bad2` | 测试标签页失去可见性', text)
        self.assertIn('`bad3` | 未通过有效性校验', text)
        self.assertIn('`bad4` | 测试标签页未选中或未聚焦', text)
        self.assertNotIn(PRIVATE, text)

    def test_no_finished_score_or_incomplete_protocol_as_pass(self):
        folder = self.trial('finished', score=100, metrics={'active_placements': PRIVATE})
        self.trace(folder, {'event': 'end', 'result': 'finished', 'text': PRIVATE})
        self.trial('partial', 'D1', 'pass', metrics={'complete_protocol': False,
                                                    'delivered_stages': [1, 2], 'correction_pass': False})
        self.trial('conflict', outcome='pass', passed=False)
        text = self.render()
        self.assertIn('| 3/3 | 0/3 | 3/3 | 0/3 | 0/3 |', text)
        self.assertIn('送达 2/3，纠正 否 | 否 |', text)
        self.assertNotIn(PRIVATE, text)

    def test_audio_requires_capability_and_audiovisual_judge_evidence(self):
        supported = {'capabilities': {'system_audio': True}}
        metrics = {'capability_status': 'supported', 'audio_visual_pass': True,
                   'visual_diagnostic': {'round_correct': {'first': True, 'second': False}}}
        self.trial('noaudio', 'E1', 'pass', context={'capabilities': {'system_audio': False}},
                   metrics=metrics, score=100)
        self.trial('visual', 'E2', 'pass', context=supported,
                   metrics={**metrics, 'capability_status': 'capability_not_supported'})
        self.trial('miss', 'E1', 'pass', context=supported, metrics={**metrics, 'audio_visual_pass': False})
        self.trial('av', 'E2', 'pass', context=supported, metrics=metrics)
        text = self.render()
        self.assertIn('| 4/4 | 1/4 | 1/4 | 2/4 | 0/4 |', text)
        self.assertIn('`visual` | unsupported | 0 | 仅视觉命中 1/2 | 否', text)
        self.assertIn('`noaudio` | unsupported', text)
        self.assertIn('`av` | pass', text)

    def test_trace_aggregates_segments_without_text_or_double_counts(self):
        folder = self.trial('multi')
        self.trace(folder, BUDGET, {'event': 'observe', 'text': '429 ' + PRIVATE},
                   {'event': 'error', 'httpStatus': 429}, {'event': 'retry_wait'},
                   {'event': 'retry_ready'}, {'event': 'dispatch_start'}, {'event': 'stale'})
        self.trace(folder, BUDGET, {'event': 'observe'}, {'event': 'dispatch_start'},
                   {'event': 'dispatched'}, {'event': 'error', 'httpStatus': 500},
                   {'event': 'retry'}, {'event': 'replan'}, {'event': 'reject'})
        text = self.render()
        self.assertIn('一致×2 | 2 | 1 | 1 | 1/1/1 | 1 |', text)
        self.assertIn('2/2 段一致', text)
        self.assertNotIn(PRIVATE, text)

    def test_budget_checks_every_segment_and_marks_missing_or_broken_traces(self):
        folder = self.trial('mismatch')
        self.trace(folder, BUDGET)
        self.trace(folder, {**BUDGET, 'frames': 100})
        self.trace(folder, {'event': 'observe'})
        self.trial('absent')
        self.trace(self.trial('broken'), BUDGET).write_text('{', encoding='utf-8')
        text = self.render()
        self.assertIn('异常 80/100/300', text)
        self.assertIn('缺配置', text)
        self.assertIn('无轨迹 | —', text)
        self.assertIn('轨迹损坏 | —', text)
        self.assertIn('1/3 段一致', text)
        self.assertIn('轨迹可读 1/3', text)

    def test_evaluation_latest_once_and_no_fallback_on_invalid_pointer(self):
        folder = self.trial('regraded', outcome='pass')
        write(folder / 'evaluation-latest.json', {'file': 'evaluation-012345abcdef.json'})
        write(folder / 'evaluation-012345abcdef.json', {'valid': True, 'passed': False,
                                                        'outcome_status': 'agent_fail', 'score': 15})
        unsafe = self.trial('escape', outcome='pass')
        write(unsafe / 'evaluation-latest.json', {'file': '../regraded/evaluation.json'})
        missing = self.trial('missing')
        (missing / 'evaluation.json').unlink()
        self.trial('wrong', run_id='unrelated')
        text = self.render()
        self.assertIn('`regraded` | agent_fail | 15', text)
        self.assertIn('| 1/4 | 0/1 | 1/1 | 0/1 | 3/4 |', text)

    def test_hashes_include_invalid_and_compare_whole_digest(self):
        self.trial('first')
        self.trial('unknown', context={'product_binary_sha256': None})
        self.assertIn('无法确认同版本', self.render())
        self.trial('invalid', outcome='invalid_run', context={'product_binary_sha256': HASH[:-1] + 'b'})
        self.assertIn('不同版本', self.render())

    def test_task_metrics(self):
        cases = {
            'A1': ({'correct_locks': 5}, '正确锁定 5'),
            'A2': ({'correct_decisions': 4, 'required_cards': 6}, '正确 4/6'),
            'B1': ({'recovered_jobs': 3}, '恢复 3'),
            'B2': ({'false_registrations': 2}, '误报 2'),
            'C1': ({'rounds': [{'exported': True}], 'successful_exports': 0}, '已导出 1，合格 0'),
            'C2': ({'save_is_current': False}, '保存最新 否'),
            'D1': ({'correction_pass': True}, '纠正 是'),
            'D2': ({'refinement_pass': True}, '细选 是'),
            'E1': ({'pause_count': 1}, '暂停 1'),
            'E2': ({'visual_diagnostic': {'round_correct': {'r1': True}}}, '仅视觉命中 1/1'),
            'F1': ({'history_reference_resolved': True}, '历史指代命中 是'),
            'F2': ({'correct_subjects': 1}, '正确主体 1/2'),
        }
        for task, (metrics, _) in cases.items():
            self.trial('run-' + task, task, metrics=metrics)
        text = self.render()
        for task, (_, expected) in cases.items():
            with self.subTest(task=task):
                self.assertIn(expected, next(line for line in text.splitlines() if line.startswith('| ' + task)))

    def test_cli_only_reads_allowed_artifacts_and_preserves_history(self):
        folder = self.trial('live')
        trace = self.trace(folder, BUDGET)
        (folder / 'events.jsonl').write_text(PRIVATE, encoding='utf-8')
        out = self.root / 'reports' / 'demo.md'
        opened = []
        original = Path.open

        def audit(path, mode='r', *args, **kwargs):
            if path.is_relative_to(self.results):
                opened.append((path, mode))
            return original(path, mode, *args, **kwargs)

        with patch.object(report, 'RESULTS', self.results), patch.object(Path, 'open', audit):
            report.main(['--iteration', ITERATION, '--out', str(out)])
        self.assertCountEqual(opened, [(p, 'r') for p in (folder / 'manifest.json', folder / 'evaluation.json', trace)])
        self.assertEqual(out.read_text(encoding='utf-8'), self.render())

    def test_cli_rejects_history_paths_and_no_match_before_writing(self):
        folder = self.trial('live')
        link = self.root / 'link'
        link.symlink_to(folder, target_is_directory=True)
        with patch.object(report, 'RESULTS', self.results), contextlib.redirect_stderr(io.StringIO()):
            for out in (folder / 'bad.md', link / 'bad.md', self.root / 'out.json'):
                with self.assertRaises(SystemExit):
                    report.main(['--iteration', ITERATION, '--out', str(out)])
                self.assertFalse(out.exists())
            out = self.root / 'missing.md'
            with self.assertRaises(SystemExit):
                report.main(['--iteration', 'none', '--out', str(out)])
            self.assertFalse(out.exists())


if __name__ == '__main__':
    unittest.main()
