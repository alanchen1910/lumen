#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
env_dir=.build-stack/vision
if [[ ! -x "$env_dir/bin/python" ]]; then
  uv venv --python 3.12 "$env_dir"
fi
uv pip install --python "$env_dir/bin/python" opencv-python-headless==5.1.0.95 numpy==2.5.5 pyinstaller==6.22.3
output=.build-stack/frozen
mkdir -p "$output"
"$env_dir/bin/pyinstaller" -y -F --log-level WARN --name LumenVision --distpath "$output" --specpath "$output" --workpath .build-stack/freeze TrackingLab/markerless.py
"$env_dir/bin/python" - <<'PY'
from pathlib import Path
from importlib.metadata import distribution
notices=[]
for package in ['numpy','opencv-python-headless','pyinstaller']:
    dist = distribution(package)
    for path in dist.files:
        if 'license' in path.name.lower() and '.dist-info/' in str(path):
            notices.append(f"{package} {dist.version} · {path.name}\n"+Path(path.locate()).read_text())
import sys
license_file=Path(sys.base_prefix)/"lib/python3.12/LICENSE.txt"
if license_file.is_file():
    notices.append(license_file.read_text())
Path(".build-stack/frozen/Vision-Notices.txt").write_text("\n\n".join(notices))
PY
