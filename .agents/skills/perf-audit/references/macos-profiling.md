# macOS Runtime Profiling Commands (Safety-Gated)

Run these during a performance audit when static inspection touches rendering, AppKit/`NSTextView`, `FSEvents`, SQLite, or subprocesses.

## 1. Zero-Risk Diagnostic Log Sweep (Run First)

Check for recent `Conch`, `CursorUIViewService`, or `WindowServer` hangs, jetsams, or GPU stalls before launching anything:

```sh
ls -lt /Library/Logs/DiagnosticReports ~/Library/Logs/DiagnosticReports 2>/dev/null \
  | grep -E "Conch|CursorUIViewService|WindowServer|shutdown_stall|Jetsam|gpuRestart" \
  | head -n 20
```

## 2. Safety-Capped Launch Wrapper (Mandatory Hard Kill)

> **Prerequisite:** `vmmap` and `leaks` require a **Debug** build (`com.apple.security.get-task-allow` on SIP-enabled Apple Silicon); Release/notarized binaries fail with `Unable to acquire task port`.

Never launch a Debug/Release `Conch.app` without an automatic `kill -9` timer. Run `sample` (3s) in one 5-second capped launch, and run `lsof` / `vmmap` / `leaks` in a separate short launch (8–10s hard cap max) so `leaks` pausing the process isn't cut off mid-run by a 5s timer.

```sh
APP_BIN="$1" # e.g. DerivedData/verify/Build/Products/Debug/Conch.app/Contents/MacOS/Conch
"$APP_BIN" >/tmp/conch-audit.log 2>&1 &
CONCH_PID=$!
( sleep 5 && kill -9 "$CONCH_PID" 2>/dev/null || true ) &
KILLER_PID=$!
trap 'pkill -P "$KILLER_PID" 2>/dev/null || true; kill -9 "$CONCH_PID" "$KILLER_PID" 2>/dev/null || true' EXIT
```

## 3. Process Triad CPU & RSS Snapshot

Sample `Conch`, `CursorUIViewService`, and `WindowServer` before, during, and after the window:

```sh
ps -axo pid,%cpu,time,rss,comm \
  | awk 'NR==1 || /CursorUIViewService|WindowServer|\/Conch$/ {
      printf "%-6s %-6s %-10s %7.1f MB  %s\n", $1, $2, $3, $4/1024, $5
    }'
```

**Healthy targets (idle):**
- `Conch`: `< 2%` CPU, flat RSS.
- `CursorUIViewService`: `~0%` CPU, `< 45 MB` RSS, `+0.0 MB` growth across tab/sidebar toggles.
- `WindowServer`: no sustained spike attributable to Conch idle frames.

## 4. Main-Thread `AttributeGraph` & ViewBridge Stack Sample (3s)

```sh
sample "$CONCH_PID" 3 -file /tmp/conch-sample.txt
awk '/Sort by top of stack/,0' /tmp/conch-sample.txt | head -n 30
```

**Healthy targets:**
- Top frames dominated by kernel wait states (`mach_msg2_trap`, `kevent64`, `__ulock_wait2`, `poll`).
- `AG::Graph::UpdateStack::update()` `< 30` samples / 3s while idle.
- Zero `NSVB_ViewServiceImplicitAnimationDecodingProxy` or `withHostWindowFrameAnimationInProgress` frames.

## 5. File Descriptor Audit (EMFILE Regression Check)

```sh
lsof -p "$CONCH_PID" 2>/dev/null | awk 'NR>1 {print $5}' | sort | uniq -c | sort -rn
```

**Healthy target:** Total FDs well below `ProcessLimits` (`10240`); `PIPE` and `KQUEUE` counts return to baseline after git refreshes finish.

## 6. Physical Footprint & Leak Check

```sh
vmmap --summary "$CONCH_PID" 2>/dev/null | grep -E "Physical footprint|IOAccelerator|MALLOC|SQLite|TOTAL"
leaks "$CONCH_PID" 2>/dev/null | tail -n 20
```