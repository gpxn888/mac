"""Replay private snapshots locally with a new bundle ID and scaled geometry."""
from copy import deepcopy
import json
import os
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from native_view import prepare
from window_check import ids


def signature(ui):
    return (ui['mode'], sorted((r['key'], r['op']) for r in ui['controls']),
            bool(ui['field']), bool(ui['address']))


def check(original, bundle):
    baseline = deepcopy(original)
    prepare(baseline, bundle)
    renamed = deepcopy(original)
    prepare(renamed, 'org.example.unseen')
    assert baseline['ui'] == renamed['ui']
    for scale in (.67, 1.4, 2):
        scaled = deepcopy(original)
        for r in scaled['rows'] + scaled['containers'] + [scaled]:
            for k in ('x', 'y', 'w', 'h', 'width', 'height'):
                if k in r:
                    r[k] = round(r[k] * scale)
        prepare(scaled)
        assert signature(scaled['ui']) == signature(baseline['ui']), (bundle, scale)


if __name__ == '__main__':
    for tag, bundle in ids.items():
        check(json.loads((Path(os.environ['CHECKDIR']) / (tag + '.json')).read_text()), bundle)
        print(tag, 'layout and control references OK')
