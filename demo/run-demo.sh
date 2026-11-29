#!/bin/sh
set -eu
demo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
export LD_LIBRARY_PATH="$demo_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
chmod u+x "$demo_dir/nbDevOpsCockpitDemo"
exec "$demo_dir/nbDevOpsCockpitDemo" "$@"
