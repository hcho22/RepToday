#!/usr/bin/env python3
"""Tests for the exercise clip importer (`import-exercise-clips.swift`), over one finished clip. Needs a Mac.

Intent: ADR-0039 - a clip outside the accepted format never reaches the app, and one inside it arrives
see-through without losing any of the drawing, small enough and with the frames its hold loops over.
"""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / 'tools/fixtures/exercise-clips'
CLIP = 'squat_wall_sit-male'
CATALOG = [
    {'id': 'squat_wall_sit', 'isHold': True, 'audience': 'beginner'},
    {'id': 'push_wall', 'isHold': False, 'audience': 'retired'},
    {'id': 'pull_bird_dog', 'isHold': False, 'audience': 'beginner'},
]


class ImporterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        cls.importer = Path(directory.name) / 'import'
        subprocess.run(
            ['xcrun', 'swiftc', '-O', str(ROOT / 'tools/import-exercise-clips.swift'), '-o', str(cls.importer)], check=True)

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.source, self.app = Path(directory.name) / 'finished', Path(directory.name) / 'ExerciseClips'
        self.source.mkdir()
        self.app.mkdir()
        self.catalog = Path(directory.name) / 'catalog.json'
        self.catalog.write_text(json.dumps(CATALOG))
        (self.app / 'clips.json').write_text(json.dumps({'shownAs': {'pull_bird_dog': 'core_bird_dog'}, 'holds': {}}))

    def add(self, name=CLIP, change=lambda clip: clip):
        (self.source / f'{name}.mp4').write_bytes(change((FIXTURES / f'{CLIP}.mp4').read_bytes()))
        shutil.copy(FIXTURES / f'{CLIP}.png', self.source / f'{name}.png')

    def run_importer(self):
        return subprocess.run(
            [str(self.importer), str(self.source), '--to', str(self.app), '--catalog', str(self.catalog)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, check=False)

    def assert_refused(self, reason, name=CLIP):
        result = self.run_importer()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(f'refused {name}: {reason}', result.stdout)
        self.assertEqual([path.name for path in self.app.iterdir()], ['clips.json'])
        self.assertEqual(json.loads((self.app / 'clips.json').read_text())['holds'], {})

    def test_a_finished_clip_arrives_see_through_with_its_hold(self):
        self.add()
        result = self.run_importer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        clip = (self.app / f'{CLIP}.mp4').read_bytes()
        self.assertLess(len(clip), 800_000)
        self.assertIn(b'hvc1', clip)
        self.assertIn(b'almo', clip, 'the clip has no alpha layer')
        poster = subprocess.run(['sips', '-g', 'hasAlpha', '-g', 'pixelWidth', str(self.app / f'{CLIP}.heic')],
                                stdout=subprocess.PIPE, universal_newlines=True, check=True).stdout
        self.assertIn('hasAlpha: yes', poster)
        self.assertIn('pixelWidth: 1280', poster)
        hold = json.loads((self.app / 'clips.json').read_text())['holds'][CLIP]
        self.assertEqual(hold, {'from': 33, 'to': 117})

    def test_a_gap_between_the_legs_is_cut_out_and_the_ink_of_the_shoe_stays(self):
        """The two are equally dark and both lie inside the Trainer's outline."""
        self.add()
        result = self.run_importer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        bitmap = self.source / 'poster.bmp'
        subprocess.run(['sips', '-s', 'format', 'bmp', str(self.app / f'{CLIP}.heic'), '--out', str(bitmap)],
                       stdout=subprocess.DEVNULL, check=True)
        data = bitmap.read_bytes()
        start, (width, height, _, bits) = struct.unpack('<I', data[10:14])[0], struct.unpack('<iiHH', data[18:30])
        self.assertEqual((width, height, bits), (1280, -720, 32), 'the poster is not read the way this test reads it')
        for what, (x, y), alpha in (
            ('between the calves', (699, 543), 0),
            ('the line over the sole', (726, 600), 255),
            ('the line under the sole', (703, 622), 255),
        ):
            with self.subTest(what):
                self.assertAlmostEqual(data[start + (y * width + x) * 4 + 3], alpha, delta=15)

    def test_a_clip_tagged_hev1_is_refused(self):
        self.add(change=lambda clip: clip.replace(b'hvc1', b'hev1'))
        self.assert_refused('it is not HEVC tagged hvc1')

    def test_a_clip_over_600_kb_is_refused(self):
        self.add(change=lambda clip: clip + (200_000).to_bytes(4, 'big') + b'free' + bytes(199_992))
        self.assert_refused('it is 693 KB, over 600 KB')

    def test_a_cut_off_clip_is_refused(self):
        self.add(change=lambda clip: clip[:len(clip) // 2])
        self.assert_refused('it has 69 frames, not 120 to 150; some of its frames cannot be read')

    def test_a_poster_that_is_not_the_first_frame_is_refused(self):
        self.add()
        poster = self.source / f'{CLIP}.png'
        subprocess.run(['sips', '--flip', 'horizontal', str(poster)], stdout=subprocess.DEVNULL, check=True)
        self.assert_refused('its poster is not its first frame')

    def test_a_clip_no_movement_shows_is_refused(self):
        for name, reason in (
            ('push_wall-male', 'its name is not <id of an exercise the app offers>-<male|female>'),
            ('pull_bird_dog-male', 'pull_bird_dog shows the core_bird_dog clip'),
        ):
            with self.subTest(name):
                for old in self.source.iterdir():
                    old.unlink()
                self.add(name)
                self.assert_refused(reason, name)


if __name__ == '__main__':
    unittest.main()
