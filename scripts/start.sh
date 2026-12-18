#!/usr/bin/env bash
# Starts the Lean "days since" service and the React Router server side by side
# in one Fly machine. The Lean service listens on 127.0.0.1:3001 only, so it is
# reachable from the Bun server and nothing else. If either process exits, this
# script exits with its status and Fly restarts the machine.
set -euo pipefail

days-since &
bun run start &

wait -n
exit $?
