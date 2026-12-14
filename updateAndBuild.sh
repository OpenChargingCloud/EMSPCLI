#!/bin/bash
#
# Pull this repository, sync its pinned submodules, and build the solution.
#
# Nothing has to be fetched by hand first: the only part of the ISO 15118
# repository this solution builds is the PKI builder, which does not need ISO's
# schemas, and EMSP.csproj runs "npm ci" and "npm run build" for the frontend
# automatically when its inputs change.
#
# Override the build configuration with e.g.:
#   CONFIGURATION=Release ./updateAndBuild.sh

set -euo pipefail

cd "$(dirname "$0")"

CONFIGURATION="${CONFIGURATION:-Debug}"

git pull --ff-only
git submodule update --init --recursive
dotnet build EMSPCLI.slnx --configuration "$CONFIGURATION"
