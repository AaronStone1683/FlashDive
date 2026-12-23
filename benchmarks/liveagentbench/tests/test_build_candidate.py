"""Offline publication tests: fake bundles, no signing, app launch or permission checks."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import build_candidate as builder


class CandidateBuildTests(unittest.TestCase):
    def setUp(self):
        (builder.ROOT/'tmp').mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(dir=builder.ROOT/'tmp')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.target = self.root/'fixed/Glide.app'
        self.staged = self.root/'fixed/.stage/Glide.app'
        for app, version in [(self.target, 'old'), (self.staged, 'new')]:
            app.mkdir(parents=True)
            (app/'version').write_text(version)

    def test_exclusive_init(self):
        builder.reserve_slot(self.root)
        marker = self.root/'candidate-slot'
        self.assertEqual(marker.read_text(), 'candidate\n')
        marker.write_text('existing\n')
        with self.assertRaises(FileExistsError):builder.reserve_slot(self.root)
        self.assertEqual(marker.read_text(), 'existing\n')

    def test_replacement_and_backup(self):
        with patch.object(builder, 'verify') as verify, patch('builtins.print'):
            builder.publish(self.staged, self.target, 'pin')
        self.assertEqual([c.args[0] for c in verify.call_args_list], [self.staged, self.target, self.target])
        self.assertEqual((self.target/'version').read_text(), 'new')
        self.assertEqual((self.staged.parent/'previous.app/version').read_text(), 'old')

    def test_failed_signature_preserves_installed_and_staged_bundles(self):
        for failure in range(3):
            with patch.object(builder, 'verify', side_effect=[None]*failure+[RuntimeError('bad signature')]):
                with self.assertRaisesRegex(RuntimeError, 'bad signature'):
                    builder.publish(self.staged, self.target, 'pin')
            self.assertEqual((self.target/'version').read_text(), 'old')
            self.assertEqual((self.staged/'version').read_text(), 'new')

    def test_rejected_first_install_leaves_slot_empty(self):
        target = self.root/'Glide.app'
        with patch.object(builder, 'verify', side_effect=[None, KeyboardInterrupt()]):
            with self.assertRaises(KeyboardInterrupt):builder.publish(self.staged, target, 'pin')
        self.assertFalse(target.exists())
        self.assertTrue(self.staged.exists())
