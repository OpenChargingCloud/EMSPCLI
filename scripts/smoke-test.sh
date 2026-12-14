#!/bin/bash
#
# Smoke test for a built EMSPCLI binary (Linux / Debian CI):
# starts the EMSP in a temporary state directory and checks that
#   1. GET /               returns 200 with the embedded SPA (<title>EMSP</title>)
#   2. GET /api/v1/status  returns 401 when unauthenticated
#   3. SSH on port 22124   answers with an SSH-2.0-* banner
#
# Shared by .github/workflows/ci.yml and .github/workflows/nightly.yml.

set -u

ASSEMBLY="${1:-EMSPCLI/bin/Release/net11.0/cloud.charging.open.EMSP.dll}"
HTTP_PORT="${HTTP_PORT:-18124}"
SSH_PORT="${SSH_PORT:-22124}"

tmp="$(mktemp -d)"
pid=""

cleanup() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT

dotnet "$ASSEMBLY" \
    --port      "$HTTP_PORT" \
    --ssh-port  "$SSH_PORT" \
    --accounts  "$tmp/accounts" \
    --config    "$tmp/configuration.json" \
    --log-file  "$tmp/logs" \
    > "$tmp/console.log" 2>&1 &
pid=$!

# curl -w writes "000" itself when it could not connect, so nothing may be
# appended on failure ("000000" is not "000"), and "|| true" keeps curl's
# exit 7 from aborting the loop.
root=000
for _ in $(seq 1 60); do
    root="$(curl -sS -o "$tmp/index.html" -w '%{http_code}' "http://127.0.0.1:$HTTP_PORT/" 2>/dev/null || true)"
    root="${root:-000}"
    if [ "$root" != 000 ]; then
        break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
done

api="$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$HTTP_PORT/api/v1/status" 2>/dev/null || true)"
api="${api:-000}"

# An SSH server speaks first: the line it sends on being connected to is its
# version, and one that begins "SSH-2.0-" is the EMSP's command line ready.
ssh_banner="$(timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$SSH_PORT && head -n 1 <&3" 2>/dev/null | tr -d '\r' || true)"

running=0
kill -0 "$pid" 2>/dev/null && running=1

kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true
pid=""

echo "GET /                -> $root"
echo "GET /api/v1/status   -> $api"
echo "SSH $SSH_PORT            -> ${ssh_banner:-nothing}"

# Print what the banner says this was built from in every run, and surface a
# warning annotation if any assembly reports "unknown" or "-dirty".
built_from="$(awk '/^  built from/ { f = 1 } f && !/^  built from/ && !/^                 / { f = 0 } f' "$tmp/console.log" || true)"
if [ -n "$built_from" ]; then
    printf '%s\n' "$built_from"
    if printf '%s\n' "$built_from" | grep -qE '(unknown|-dirty)'; then
        echo "::warning::Build provenance stamp contains 'unknown' or '-dirty'."
    fi
fi

fault=0
if [ "$root" != 200 ]; then
    echo "The web interface did not answer."
    fault=1
elif ! grep -q "<title>EMSP</title>" "$tmp/index.html"; then
    echo "Something answered, but it is not the embedded web interface."
    fault=1
fi
if [ "$api" != 401 ]; then
    echo "The JSON API answered $api where 401 was expected: it is supposed to be shut to anyone not signed in."
    fault=1
fi
case "$ssh_banner" in
    SSH-2.0-*) ;;
    *) echo "The SSH server did not answer on $SSH_PORT."; fault=1 ;;
esac

if [ "$fault" != 0 ]; then
    echo
    if [ "$running" = 1 ]; then
        echo "It was still running when it was asked."
    else
        echo "It was no longer running when it was asked."
    fi
    echo "What it said, without first-start secrets:"
    awk '
        /BEGIN OPENSSH PRIVATE KEY/ { skip = 1; next }
        /END OPENSSH PRIVATE KEY/   { skip = 0; next }
        skip { next }
        tolower($0) ~ /password/ { next }
        { print }
    ' "$tmp/console.log" || echo "(nothing at all)"
    exit 1
fi
