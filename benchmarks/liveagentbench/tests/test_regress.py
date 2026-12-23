"""Offline tests: only the sanitized archives and in-memory trial fixtures are used."""
from contextlib import redirect_stdout
from copy import deepcopy
import io
import json
from pathlib import Path
import unittest
from unittest.mock import patch

from core import regress as gate


ARCHIVE = gate.ROOT / 'baselines'
LOCAL = ARCHIVE / '20261223-local-autonomy-b3b6005.json'
UPSTREAM = ARCHIVE / '20261223-upstream-616ddb0.json'
RECHECK = ARCHIVE / 'rechecks/20261223-upstream-616ddb0-ab.json'
DEMO = ARCHIVE / 'rechecks/20261223-merged-demo-a1.json'


class RegressTests(unittest.TestCase):
    def setUp(self):
        self.base = gate._load_snapshot(LOCAL)
        self.cand = deepcopy(self.base)

    def compare(self, **kwargs):
        return gate.compare_snapshots(self.base, self.cand, **kwargs)

    def assertIncomparable(self, result):
        self.assertFalse(result['ok'])
        self.assertFalse(result['comparable'])
        self.assertEqual(result['status'], 'incomparable')
        self.assertTrue(result['incomparable'])
        self.assertFalse(result['regressions'] or result['improvements'])

    def test_self_comparison_and_historical_totals(self):
        for path, passes, mean, executable in [(LOCAL, 3, 35.94, 47.92), (UPSTREAM, 1, 11.67, 15.56)]:
            snap = gate._load_snapshot(path)
            self.assertTrue(gate.compare_snapshots(snap, snap)['ok'])
            self.assertEqual((snap['task_count'], snap['valid_count'], snap['unsupported_count']), (12, 12, 3))
            self.assertEqual((snap['pass_count'], snap['mean_score_all'], snap['mean_score_executable']),
                             (passes, mean, executable))
            self.assertEqual({row['actual_seed'] for row in snap['tasks'].values()}, {17})
            self.assertEqual({row['model'] for row in snap['tasks'].values()}, {'deepseek-v4-flash'})

    def test_only_first_round_in_baseline_and_no_splicing(self):
        first, rerun, demo = map(gate._load_snapshot, (UPSTREAM, RECHECK, DEMO))
        self.assertEqual(first['tasks']['A1']['score'], 0)
        self.assertEqual([rerun['tasks'][t]['score'] for t in ('A1', 'B1')], [57.08, 0])
        self.assertEqual(demo['tasks']['A1']['score'], 57.5)
        self.assertIncomparable(gate.compare_snapshots(first, rerun))
        self.assertIncomparable(gate.compare_snapshots(first, demo))
        first['tasks']['A1'] = rerun['tasks']['A1']  # same binary, different iteration
        self.assertIncomparable(gate.compare_snapshots(first, first))

    def test_reasoning_effort_is_an_experiment_condition(self):
        self.cand['tasks']['A1']['reasoning_effort']='minimal'
        self.assertIncomparable(self.compare())
        self.base['tasks']['A1']['reasoning_effort']='low'
        self.assertIncomparable(self.compare())
        self.base['tasks']['A1']['reasoning_effort']='minimal'
        self.assertTrue(self.compare()['ok'])

    def test_pass_lost_and_exact_drop(self):
        self.cand['tasks']['F1'].update(outcome='agent_fail', passed=False)
        self.cand['tasks']['D2']['score'] = 45
        result = self.compare()
        self.assertFalse(result['ok'])
        self.assertTrue(result['comparable'])
        self.assertEqual(result['status'], 'regression')
        changes = {r['task']: r['status'] for r in result['rows'] if r['status'] != 'same'}
        self.assertEqual(changes, {'D2': 'REGRESSION_SCORE_DROP', 'F1': 'REGRESSION_PASS_LOST'})

    def test_decimal_threshold_is_inclusive(self):
        self.base['tasks']['D2']['score'] = 33.3
        self.cand['tasks']['D2']['score'] = 18.3
        self.assertEqual(self.compare()['status'], 'regression')

    def test_zero_score_executable_to_unsupported_is_regression(self):
        self.cand['tasks']['C1'].update(outcome='unsupported', protocol_complete='否')
        result = self.compare()
        self.assertFalse(result['ok'])
        self.assertIn('REGRESSION_SUPPORT_LOST', [r['status'] for r in result['rows']])

    def test_minor_variance_gain_and_new_product_binary(self):
        for row in self.cand['tasks'].values():
            row['binary_sha256'] = 'a' * 64
        self.cand['tasks']['A1']['score'] = 53
        self.cand['tasks']['B1']['score'] = 66.67
        self.assertTrue(self.compare()['ok'])
        self.assertEqual(len(self.compare()['improvements']), 1)

    def test_empty_missing_extra_and_missing_schema(self):
        for bad in ({}, None, {'tasks': {}}, dict(self.base, tasks={}, task_count=0), dict(self.base, valid_count=0),
                    dict(self.base, schema='liveagentbench.baseline.v1')):
            self.assertIncomparable(gate.compare_snapshots(bad, bad))
        del self.cand['tasks']['E2']  # unsupported is still required
        self.assertIncomparable(self.compare())
        self.cand['task_count'] -= 1
        self.cand['valid_count'] -= 1
        self.assertIncomparable(self.compare())
        self.assertIncomparable(gate.compare_snapshots(self.cand, self.base))

    def test_invalid_samples_on_either_side_and_malformed_scores(self):
        for key, value in [('valid', False), ('valid', 1), ('outcome', 'invalid'), ('outcome', 'other'),
                           ('passed', False), ('protocol_complete', '否'), ('run_id', 'bad'),
                           ('binary_sha256', ''), ('binary_sha256', 'a' * 64), ('actual_seed', True),
                           *(('score', s) for s in (None, True, -1, 101, '0', float('inf'), float('nan')))]:
            with self.subTest(key=key, value=value):
                bad = deepcopy(self.base)
                bad['tasks']['A1'][key] = value
                self.assertIncomparable(gate.compare_snapshots(self.base, bad))
                self.assertIncomparable(gate.compare_snapshots(bad, self.base))

    def test_different_or_missing_experiment_metadata(self):
        for key in ('model', 'actual_seed', 'scenario_sha256', 'task_sha256', 'rubric_version',
                    'shared_sha256', 'fixtures_sha256', 'judge_sha256'):
            with self.subTest(key=key):
                row = self.cand['tasks']['A1']
                old = row[key]
                row[key] = 18 if key == 'actual_seed' else 'a' * 64 if key.endswith('sha256') else 'changed'
                result = self.compare()
                self.assertIncomparable(result)
                self.assertIn(key, str(result['incomparable']))
                del row[key]
                self.assertIncomparable(gate.compare_snapshots(self.cand, self.cand))
                row[key] = old

    def test_threshold_cannot_disable_gate(self):
        for n in (0, -1, 101, float('inf'), float('nan')):
            self.assertIncomparable(self.compare(score_drop_threshold=n))

    def test_cli_exit_codes_and_duplicate_keys(self):
        for path, code in [(LOCAL, 0), (UPSTREAM, 1), (RECHECK, 2)]:
            out = io.StringIO()
            with redirect_stdout(out):
                try:
                    gate.main(['check', '--baseline', str(LOCAL), '--candidate-json', str(path)])
                except SystemExit as exc:
                    self.assertEqual(exc.code, code)
                else:
                    self.assertEqual(code, 0)
            self.assertEqual(json.loads(out.getvalue())['status'], ('pass', 'regression', 'incomparable')[code])
        with patch.object(Path, 'read_text', return_value='{"tasks":{"A1":{},"A1":{}}}'):
            with self.assertRaisesRegex(gate.Incomparable, 'duplicate'):
                gate._load_snapshot(LOCAL)


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path('20261223-093045-A1-0a5f5435')
        self.meta = {
            'task': 'A1', 'run_id': self.folder.name,
            'manifest': {'id': 'A1', 'rubric_version': 'v1', 'instruction': 'private', 'seed': 999},
            'context': {'iteration': 'first', 'execution_mode': 'live', 'track': 'controlled_real_mac_gui',
                        'product': 'Glide', 'actual_seed': 17, 'model': 'model-a', 'app_path': '/private',
                        'product_binary_sha256': '0' * 64},
            'hashes': {key: '1' * 64 for key in ('scenarios/A1.html', 'tasks/A1.json', 'core/shared.js',
                                                 'core/judge_AB.py')},
        }
        self.ev = {'task': 'A1', 'run_id': self.folder.name, 'valid': True, 'score': 70, 'passed': True,
                   'protocol_complete': True, 'outcome_status': 'pass', 'rubric_version': 'v1',
                   'hashes': self.meta['hashes'], 'metrics': {'correct_locks': 'private'},
                   'grader': {'judge_sha256': '1' * 64, 'wrapper_sha256': '2' * 64, 'mode': 'frozen_run_judge'},
                   'evidence': 'private'}

    def export(self, tasks=None, duplicate=False):
        folders = [self.folder]
        if duplicate:
            folders.append(Path('20261223-093046-A1-11111111'))
        with (patch.object(Path, 'iterdir', return_value=folders), patch.object(Path, 'is_dir', return_value=True),
              patch.object(Path, 'is_symlink', return_value=False), patch.object(gate.rep, '_load', return_value=self.meta),
              patch.object(gate.rep, '_evaluation', return_value=self.ev)):
            return gate.summarize_iteration('first', tasks)

    def test_no_latest_or_best_attempt_selection(self):
        for valid in (False, True):
            self.ev['valid'] = valid
            with self.assertRaisesRegex(gate.Incomparable, 'duplicate attempts'):
                self.export(duplicate=True)
        for tasks in ([], ['A1', 'A1'], ['A1', 'D1']):
            self.ev['valid'] = True
            with self.assertRaises(gate.Incomparable):
                self.export(tasks)

    def test_live_identity_validity_and_rubric_required(self):
        for change in ({'validity_errors': ['private']}, {'outcome_status': 'invalid_run'},
                       {'run_id': 'other'}, {'task': 'B1'}, {'rubric_version': 'v2'}, {'hashes': {}},
                       {'valid': False}, {'grader': {}}):
            with patch.dict(self.ev, change), self.assertRaises(gate.Incomparable):
                self.export()
        for change in ({'execution_mode': 'simulation'}, {'model': '/private'}, {'actual_seed': None}):
            with patch.dict(self.meta['context'], change), self.assertRaises(gate.Incomparable):
                self.export()

    def test_minimal_export_actual_seed_and_capability_loss(self):
        snap = self.export()
        self.assertEqual(snap['tasks']['A1']['actual_seed'], 17)
        self.assertNotIn('private', json.dumps(snap))
        self.ev['capability_blockers'] = [{'reason': 'private'}]
        other = self.export()
        self.assertNotIn('private', json.dumps(other))
        self.assertEqual(gate.compare_snapshots(snap, other)['status'], 'regression')


if __name__ == '__main__':
    unittest.main()
