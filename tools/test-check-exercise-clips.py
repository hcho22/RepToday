#!/usr/bin/env python3
"""Tests for the build-time clip check (`check-exercise-clips.py`), over the app's real catalog.

Intent: ADR-0039 - a build lists each movement whose clip cannot play and fails on a clip over 800 KB.
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
CHECKER = ROOT / 'tools/check-exercise-clips.py'
RESOURCES = ROOT / 'ios/RepToday/RepToday/Resources'
CATALOG = RESOURCES / 'Exercises.json'


def run(catalog, folder):
    return subprocess.run(
        [sys.executable, str(CHECKER), str(catalog), str(folder)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True, check=False,
    )


class ExerciseClipCheckTests(unittest.TestCase):
    """Starts each test with every clip in place; the checker reads names and sizes, never the video."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name) / 'ExerciseClips'
        self.folder.mkdir()
        manifest = json.loads((RESOURCES / 'ExerciseClips/clips.json').read_text())
        for entry in json.loads(CATALOG.read_text()):
            if entry['audience'] in ('version2', 'retired') or entry['id'] in manifest['shownAs']:
                continue
            for trainer in ('male', 'female'):
                name = f'{entry["id"]}-{trainer}'
                (self.folder / f'{name}.mp4').write_bytes(b'clip')
                (self.folder / f'{name}.heic').write_bytes(b'picture')
                if entry['isHold']:
                    manifest['holds'][name] = {'from': 31, 'to': 119}
        self.manifest = manifest
        self.save_manifest()

    def save_manifest(self):
        (self.folder / 'clips.json').write_text(json.dumps(self.manifest))

    def test_the_apps_own_folder_passes(self):
        result = run(CATALOG, RESOURCES / 'ExerciseClips')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_a_full_set_of_140_clips_has_no_gap(self):
        self.assertEqual(len(list(self.folder.glob('*.mp4'))), 140)
        result = run(CATALOG, self.folder)
        self.assertEqual((result.returncode, result.stdout), (0, ''), result.stderr)

    def test_each_missing_part_is_named(self):
        (self.folder / 'push_standard-male.mp4').unlink()
        (self.folder / 'squat_pistol-female.heic').unlink()
        del self.manifest['holds']['core_forearm_plank-male']
        self.save_manifest()
        result = run(CATALOG, self.folder)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sorted(result.stdout.splitlines()), [
            'warning: Exercise clip gap: core_forearm_plank (Forearm Plank) is missing the male hold frames',
            'warning: Exercise clip gap: push_standard (Standard Push-Up) is missing the male clip',
            'warning: Exercise clip gap: squat_pistol (Pistol Squat) is missing the female first picture',
        ])

    def test_a_missing_clip_is_listed_for_the_movement_that_borrows_it_too(self):
        (self.folder / 'core_bird_dog-male.mp4').unlink()
        self.assertEqual(
            [line.split(' (')[0] for line in run(CATALOG, self.folder).stdout.splitlines()],
            ['warning: Exercise clip gap: core_bird_dog', 'warning: Exercise clip gap: pull_bird_dog'],
        )

    def test_a_misnamed_file_is_listed(self):
        (self.folder / 'push_standrad-male.mp4').write_bytes(b'clip')
        self.assertEqual(
            run(CATALOG, self.folder).stdout.splitlines(),
            ['warning: Exercise clip push_standrad-male.mp4 belongs to no movement, so nothing shows it'],
        )

    def test_a_clip_over_800_kb_fails_the_build(self):
        clip = self.folder / 'push_standard-male.mp4'
        clip.write_bytes(bytes(800_000))
        self.assertEqual(run(CATALOG, self.folder).returncode, 0)
        clip.write_bytes(bytes(800_001))
        result = run(CATALOG, self.folder)
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: Exercise clip check: push_standard-male.mp4 is 800,001 bytes, over 800,000', result.stderr)

    def test_unreadable_inputs_fail_the_build(self):
        self.assertEqual(run(self.folder / 'missing.json', self.folder).returncode, 1)
        self.assertEqual(run(CATALOG, self.folder / 'missing').returncode, 1)
        (self.folder / 'clips.json').write_text('{not json')
        self.assertEqual(run(CATALOG, self.folder).returncode, 1)


if __name__ == '__main__':
    unittest.main()
