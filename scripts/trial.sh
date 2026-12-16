#!/bin/bash
# Development run: start the built app for SECONDS (default 60), then sample where every thread is and stop it.
# Usage: scripts/trial.sh [seconds]   -> trial.log (stdout/stderr), trial-sample.txt, ~/Library/Logs/FarCry3-recomp.log
cd "$(dirname "$0")/.." || exit 1
GAME="${FARCRY3_GAME_DIR:-$HOME/Library/Application Support/Steam/steamapps/common/Far Cry 3/bin}"
RT_VERBOSE=1 build/FarCry3.app/Contents/MacOS/FarCry3 "$GAME" > trial.log 2>&1 &
pid=$!
for _ in $(seq "${1:-60}"); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
done
if kill -0 "$pid" 2>/dev/null; then
    sample "$pid" 3 -file trial-sample.txt >/dev/null 2>&1
    kill "$pid"
    echo "still running after ${1:-60}s: sampled to trial-sample.txt, stopped"
else
    wait "$pid"
    echo "exited by itself with status $?"
fi
