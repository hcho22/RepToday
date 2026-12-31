#!/usr/bin/env python3
"""Check the Trainer's clips at build time (ADR-0039).

Run by the `Check exercise clips` build phase of the RepToday target (`ios/RepToday/project.yml`):

    python3 tools/check-exercise-clips.py <Exercises.json> <ExerciseClips folder>

It prints one Xcode `warning:` line per served movement (audience neither `version2` nor `retired`) and
Trainer whose clip cannot play, saying what is missing, and one per file no movement shows. Those never
fail the build: the player shows the two pictures instead. While no clip is in the app at all, one line
says so.

It fails on a clip over 800 KB, because 140 of them ship in the app, and on inputs it cannot read, so a
broken check can never pass silently.
"""
import json
import sys
from pathlib import Path

TRAINERS = ('male', 'female')
LARGEST_CLIP_BYTES = 800_000


def fail(message):
    print(f'error: Exercise clip check: {message}', file=sys.stderr)
    return 1


def main(argv):
    if len(argv) != 2:
        return fail('usage: check-exercise-clips.py <Exercises.json> <ExerciseClips folder>')
    catalog_path, folder = Path(argv[0]), Path(argv[1])
    try:
        served = [entry for entry in json.loads(catalog_path.read_text()) if entry['audience'] not in ('version2', 'retired')]
        names = {entry['id']: entry['displayName'] for entry in served}
        held = {entry['id'] for entry in served if entry['isHold']}
    except (OSError, ValueError, KeyError, TypeError) as error:
        return fail(f'cannot read the exercise catalog ({error})')
    if not served:
        return fail('the exercise catalog serves no movement')
    try:
        manifest = json.loads((folder / 'clips.json').read_text())
        shown_as, holds = dict(manifest['shownAs']), dict(manifest['holds'])
        files = {path.name: path for path in folder.iterdir() if path.name != 'clips.json' and not path.name.startswith('.')}
    except (OSError, ValueError, KeyError, TypeError) as error:
        return fail(f'cannot read the clips folder ({error})')

    too_big = [path for name, path in sorted(files.items()) if name.endswith('.mp4') and path.stat().st_size > LARGEST_CLIP_BYTES]
    for path in too_big:
        fail(f'{path.name} is {path.stat().st_size:,} bytes, over {LARGEST_CLIP_BYTES:,}')

    if not any(name.endswith('.mp4') for name in files):
        print('note: no exercise clip is in the app, so every movement shows its two pictures')
        return 0

    used = set()
    for exercise_id, display_name in names.items():
        for trainer in TRAINERS:
            clip = f'{shown_as.get(exercise_id, exercise_id)}-{trainer}'
            wanted = {f'{clip}.mp4': 'clip', f'{clip}.heic': 'first picture'}
            used.update(wanted)
            missing = [what for name, what in wanted.items() if name not in files]
            if exercise_id in held and clip not in holds:
                missing.append('hold frames')
            if missing:
                print(f'warning: Exercise clip gap: {exercise_id} ({display_name}) is missing the {trainer} {" and ".join(missing)}')
    for name in sorted(set(files) - used):
        print(f'warning: Exercise clip {name} belongs to no movement, so nothing shows it')
    return 1 if too_big else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
