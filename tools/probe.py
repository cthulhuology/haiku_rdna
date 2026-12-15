#!/usr/bin/env python3
"""Read Linux KFD topology; do not infer gfx from the CPU marketing name."""
from pathlib import Path
import json
import os

nodes = Path('/sys/class/kfd/kfd/topology/nodes')
gpus = []
for node in sorted(nodes.glob('*')):
    properties = dict(line.split() for line in (node / 'properties').read_text().splitlines())
    target = int(properties.get('gfx_target_version', '0'))
    if not target:
        continue
    major, rest = divmod(target, 10000)
    minor, step = divmod(rest, 100)
    gpus.append({'node': node.name, 'gfx': f'gfx{major}{minor}{step:x}',
                 'gfx_target_version': target, 'pci_device_id': hex(int(properties['device_id'])),
                 'wave_size': int(properties['wave_front_size']),
                 'render_minor': int(properties['drm_render_minor'])})
print(json.dumps({'gpus': gpus, 'kfd_accessible': os.access('/dev/kfd', os.R_OK | os.W_OK)}, indent=2))
if not any(g['gfx'] == 'gfx1151' and g['wave_size'] == 32 for g in gpus):
    raise SystemExit('required gfx1151 wave32 agent not found')
