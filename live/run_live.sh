#!/bin/zsh
# usage: ./run_live.sh check
#        ./run_live.sh <none|before|after|rekey> [episodes] [resume_from]
# Types episodes into the TypeBench window with exactly one tool active, then scores them.
# Build first with ./bench_build.sh. Results: ../results/live2/<tool>.jsonl
# While it runs, don't touch the keyboard or mouse. Esc stops it; so does losing the focus.
set -e
cd "$(dirname $0)"
TOOL=${1:-check}; N=${2:-20}; FROM=${3:-0}
B=$PWD/build/bench; OUT=$PWD/../results/live2; AGENT=gui/$(id -u)/local.justtype
PLIST=~/Library/LaunchAgents/local.justtype.plist
STATUS=~/Library/Application\ Support/JustType/status.txt
PY=${PY:-$(git rev-parse --path-format=absolute --git-common-dir)/../.venv/bin/python}
running() { pgrep -f "/JustType.app/Contents/MacOS/JustType" >/dev/null }

BAD=0
skip() { echo "  skip  $1" }
need() { if eval $2 >/dev/null 2>&1; then echo "  ok    $1"; else echo "  FIX   $1"; BAD=1; fi }
echo "checks:"
need "test builds exist (./bench_build.sh)" '[[ -x $B/TypeBench.app/Contents/MacOS/JustType && -d $B/after && -d $B/before ]]'
need "scoring works ($PY)" '$PY -c "import torch"'
need "no password field / secure entry is holding the keyboard" '! ioreg -l -w 0 | grep -q "\"kCGSSessionSecureInputPID\""'
[[ $KARABINER == ok ]] && skip "Karabiner-Elements check" ||
need "Karabiner-Elements is quit (suspect in the November crashes; KARABINER=ok skips this)" '! pgrep -x Karabiner-Core-Service'
[[ $BATTERY == ok ]] && skip "power check" ||
need "running on power (BATTERY=ok skips this)" 'pmset -g batt | grep -q "AC Power"'
[[ $TOOL != rekey ]] || need "Rekey is installed" '[[ -d /Applications/Rekey.app ]]'
[[ $BAD == 0 ]] || { echo "not starting"; exit 1; }
[[ $TOOL != check ]] || { echo "all good"; exit 0; }
[[ $TOOL == (none|before|after|rekey) ]] || { echo "unknown tool $TOOL"; exit 1; }

WAS_RUNNING=0; launchctl print $AGENT >/dev/null 2>&1 && WAS_RUNNING=1
stop_tools() {
  pkill -TERM -f "/JustType.app/Contents/MacOS/JustType" 2>/dev/null || true
  [[ ! -d /Applications/Rekey.app ]] || osascript -e 'quit app "Rekey"' 2>/dev/null || true
  for i in {1..20}; do running || return 0; sleep 0.25; done
  echo "JustType did not quit"; return 1
}
finish() {   # whatever happens, end with the installed JustType as it was
  trap - EXIT INT TERM
  pkill -TERM -f "/TypeBench.app/Contents/MacOS/JustType" 2>/dev/null || true
  stop_tools || true
  [[ $WAS_RUNNING == 0 ]] || launchctl bootstrap gui/$(id -u) $PLIST || echo "restart JustType yourself: launchctl bootstrap gui/$(id -u) $PLIST"
}
trap finish EXIT; trap 'exit 130' INT TERM
[[ $WAS_RUNNING == 0 ]] || launchctl bootout $AGENT
stop_tools

case $TOOL in
  before|after)
    open -n $B/$TOOL/JustType.app
    for i in {1..40}; do
      PID=$(pgrep -f "$B/$TOOL/JustType.app/Contents/MacOS/JustType" || true)
      [[ -n $PID ]] && grep -q "tap=true .*enabled=true .*pid=$PID " $STATUS && break
      [[ $i -lt 40 ]] || { echo "JustType ($TOOL) did not get its keyboard tap: $(cat $STATUS)"; exit 1; }
      sleep 0.25
    done ;;
  rekey) open -a Rekey; sleep 6 ;;
esac

mkdir -p $OUT
[[ $FROM != 0 ]] || rm -f $OUT/$TOOL.jsonl $OUT/$TOOL.jsonl.log
echo "$(date) tool=$TOOL n=$N from=$FROM karabiner=$(pgrep -x Karabiner-Core-Service >/dev/null && echo on || echo off)" >> $OUT/runs.log; sync
open -n -W $B/TypeBench.app --args bench $PWD/Resources/episodes.jsonl $OUT/$TOOL.jsonl $TOOL 40 90 $N $FROM
tail -1 $OUT/$TOOL.jsonl.log
[[ $(tail -1 $OUT/$TOOL.jsonl.log) == "bench done" ]] || exit 1   # `open` hides the exit code
(cd ../bench && $PY live_score.py $OUT/$TOOL.jsonl)
