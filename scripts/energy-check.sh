#!/bin/zsh
# Launches build/Notchpod.app in the background, lets it settle, samples it with `top` while idle,
# then quits it. Reports average CPU %, idle wakeups/s and memory against the budget.
# For comparison: Alcove / NotchNook idle at about 0.1–0.3 % CPU; Tangerine about 0.3 wakeups/s.
# Usage: scripts/energy-check.sh [idle-seconds=60] [settle-seconds=10] [launch args…]
#   e.g. scripts/energy-check.sh 60 10 -clipboardOn YES      (feature on)
#        FAKE_MUSIC=Playing scripts/energy-check.sh 60         (a fake Music "playing" post: compact bars animate)
#        scripts/energy-check.sh 60 10 -theme christmas.A -themeMotion live   (a theme with Live motion)
# Also reports WindowServer's CPU over the same window (themes animate in the render server, not in the app); compare
# a run against a Classic run made just before, with the Mac otherwise idle. APP=path overrides the bundle.
# Always launched with -noTour YES so the first-run tour window never opens during a measurement.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${APP:-$PWD/build/Notchpod.app}"
IDLE="${1:-60}"; SETTLE="${2:-10}"; STEP=10
shift 2 2>/dev/null || shift $#
pgrep -x Notchpod >/dev/null && { echo "Notchpod is already running; quit it first."; exit 1; }

# -g: stay in the background (Notchpod is an agent app: it never activates or opens a window at launch).
open -g "$APP" --args -noTour YES "$@"
for _ in {1..50}; do PID="$(pgrep -x Notchpod || true)"; [[ -n "$PID" ]] && break; sleep 0.1; done
[[ -n "${PID:-}" ]] || { echo "app did not start"; exit 1; }
trap 'kill "$PID" ${KID:-} 2>/dev/null || true' EXIT   # KID: the website build's adapter child
echo "pid $PID; settling ${SETTLE}s, then sampling ${IDLE}s idle (don't touch the mouse meanwhile for a clean reading)"
sleep "$SETTLE"
if [[ -n "${FAKE_MUSIC:-}" ]]; then
  DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} xcrun swift scripts/probe/fake-music.swift "$FAKE_MUSIC"
  sleep 2; echo "posted fake Music state: $FAKE_MUSIC"
fi

cpusec() { ps -o cputime= -p "$1" | awk -F: '{ s=$NF; m=(NF>1?$(NF-1):0); h=(NF>2?$(NF-2):0); sub(/.*-/, "", h); printf "%.2f", h*3600 + m*60 + s }'; }
T0="$(cpusec "$PID")"
WS="$(pgrep -x WindowServer | head -1)"; W0="$(cpusec "$WS")"
# Website build: the Now Playing adapter is a child /usr/bin/perl; measure it too.
KID="$(pgrep -P "$PID" perl || true)"; [[ -n "$KID" ]] && K0="$(cpusec "$KID")"
N=$(( IDLE / STEP + 1 ))
OUT="$(top -l "$N" -s "$STEP" -stats pid,cpu,idlew,power,mem -pid "$PID")"
# Rows for our pid, one per sample: PID %CPU IDLEW POWER MEM. Sample 1 has no interval, so skip it for CPU.
ROWS="$(awk -v p="$PID" '$1==p' <<<"$OUT")"
echo "$ROWS" | sed 's/^/  sample: /'
awk -v idle="$IDLE" -v step="$STEP" '
  { cpu[NR]=$2; w[NR]=$3; pw[NR]=$4; mem=$5 }
  END {
    for (i=2;i<=NR;i++) { c+=cpu[i]; p+=pw[i] }
    n=NR-1; dw=w[NR]-w[1]
    # IDLEW is a running total in some top builds and a per-interval count in others: report both readings.
    tot=0; for (i=2;i<=NR;i++) tot+=w[i]
    rate_total = dw/idle; rate_sum = tot/idle
    printf "avg CPU: %.2f %%   avg POWER: %.2f   mem: %s\n", c/n, p/n, mem
    printf "idle wakeups/s: %.2f (if IDLEW is cumulative) / %.2f (if per interval)\n", rate_total, rate_sum
    printf "budget: CPU <= 0.1 %% %s | wakeups <= 0.3/s (target 0) %s\n", (c/n<=0.1?"PASS":"FAIL"), ((rate_total<=0.3 && rate_sum<=0.3)?"PASS":"CHECK")
  }' <<<"$ROWS"
T1="$(cpusec "$PID")"; W1="$(cpusec "$WS")"
awk -v a="$T0" -v b="$T1" -v s="$(( (N - 1) * STEP ))" 'BEGIN { printf "exact CPU time while idle: %.2f s over %d s = %.3f %% (ps cputime, 10 ms resolution)\n", b-a, s, (b-a)/s*100 }'
awk -v a="$W0" -v b="$W1" -v s="$(( (N - 1) * STEP ))" 'BEGIN { printf "WindowServer over the same window: %.2f s = %.2f %% CPU (whole system; compare with a Classic run)\n", b-a, (b-a)/s*100 }'
if [[ -n "$KID" ]]; then
  K1="$(cpusec "$KID")"
  awk -v a="$K0" -v b="$K1" -v s="$(( (N - 1) * STEP ))" 'BEGIN { printf "adapter child (perl): %.2f s over %d s = %.3f %%\n", b-a, s, (b-a)/s*100 }'
  top -l 2 -s 5 -stats pid,cpu,idlew,mem -pid "$KID" | awk -v p="$KID" '$1==p' | tail -1 | sed 's/^/  adapter sample (pid cpu idlew mem): /'
fi
FP="$(footprint "$PID" 2>/dev/null | grep -m1 -i 'footprint' || true)"; [[ -n "$FP" ]] && echo "footprint: $FP"
kill "$PID" ${KID:-} 2>/dev/null || true; trap - EXIT
echo "quit pid $PID"
