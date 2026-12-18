#!/usr/bin/env bash
# Starts the Lean "days since" service next to the React Router server in one
# Fly machine. The Lean service listens on 127.0.0.1:3001 only, so only the Bun
# server can reach it.
#
# Lean gives each thread a 1 GB stack by default, which a 512 MB machine can't
# reserve: the service then dies at startup with "failed to create thread".
# 8 MB is far more than the feed needs.
export LEAN_STACK_SIZE_KB=8192

# If the Lean service crashes, restart it after a second, so a crash costs
# /calendar a moment rather than taking the whole site down with it.
(
   while true; do
      days-since || echo "days-since exited with status $?; restarting" >&2
      sleep 1
   done
) &

# The site itself: when it exits, the machine stops and Fly restarts it.
exec bun run start
