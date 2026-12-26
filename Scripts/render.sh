#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Art/Blender Sources/HiDinosaurCore/Resources/ModelsHD
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 10 --factory-startup --python-exit-code 1 --python tools/blender/studio.py -- "$@"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 10 --factory-startup --python-exit-code 1 --python tools/blender/swivel.py -- "$@"
