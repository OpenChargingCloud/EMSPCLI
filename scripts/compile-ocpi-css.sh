#!/bin/bash
#
# Compiles the style sheets of WWCP_OCPI's web interfaces.
#
# The *_WebAPI projects of libs/WWCP_OCPI embed their CSS into the assembly, but
# its repository only holds the SCSS: without this, a fresh checkout does not
# build. They also run "tsc" as a program, so TypeScript has to be installed
# globally, as sass has:
#
#   npm install --global typescript@6 sass@1
#
# What to compile is read from each project's compilerconfig.json, as its own
# compileSASS.sh does. That one is not called because Windows checks it out with
# CRLF, which bash does not run, and because it starts sass twice for every file
# and needs jq; this starts it twice for every project.
#
# Shared by .github/workflows/ci.yml and .github/workflows/nightly.yml.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../libs/WWCP_OCPI"

for tool in node sass tsc; do
    if ! command -v "$tool" > /dev/null; then
        echo "'$tool' is not installed. Install Node.js, then: npm install --global typescript@6 sass@1" >&2
        exit 1
    fi
done

for config in *_WebAPI/compilerconfig.json; do

    project="$(dirname "$config")"
    echo "$project"

    # One "input:output" per line, relative to the project.
    pairs() {
        node -e '
            const [config, extension] = process.argv.slice(1);
            for (const { inputFile, outputFile } of JSON.parse(require("fs").readFileSync(config, "utf8").replace(/^\uFEFF/, "")))
                console.log(inputFile + ":" + outputFile.replace(/\.css$/, extension));
        ' "$config" "$1"
    }

    # Assigned on their own, so that a failing node ends this script.
    normal="$(pairs .css)"
    minified="$(pairs .min.css)"

    mapfile -t normal   <<< "$normal"
    mapfile -t minified <<< "$minified"

    (
        cd "$project"
        sass --no-source-map                    "${normal[@]}"
        sass --no-source-map --style=compressed "${minified[@]}"
    )

done
