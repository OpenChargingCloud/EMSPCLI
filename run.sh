#!/bin/bash
#
# Start the EMSP with whatever was passed here, e.g.
#
#   ./run.sh --any --verbose
#   CONFIGURATION=Release ./run.sh --any
#
# --help lists the switches.
#
# Nothing is collected here: every assembly carries the commit it was built
# from and the banner prints them. That is also what makes --no-build safe -
# a stale binary says so itself, instead of being described by hashes read
# from a working tree it was never built from.

set -euo pipefail

cd "$(dirname "$0")"

CONFIGURATION="${CONFIGURATION:-Debug}"
ASSEMBLY="EMSPCLI/bin/$CONFIGURATION/net11.0/cloud.charging.open.EMSP.dll"

if [ ! -f "$ASSEMBLY" ]; then
    echo "No $CONFIGURATION build found at '$ASSEMBLY'." >&2
    echo "Build it first with: dotnet build EMSPCLI.slnx --configuration $CONFIGURATION" >&2
    exit 1
fi

dotnet run --no-build --no-restore --configuration "$CONFIGURATION" --project EMSPCLI -- "$@"
