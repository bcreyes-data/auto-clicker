# Auto Clicker — Execution Handoff

**Written:** 2026-08-08 · **For:** an implementing agent (Sonnet) working in
`~/Documents/auto-clicker` · **Author of plan:** Opus session, after a full read of the repo.

Read this file top to bottom before touching code. It is written so you do not need to
re-explore the repo to get oriented — the survey has already been done and its findings are
recorded below.

---

## 1. Where the project actually stands

Verified on 2026-08-08 by reading every source file and running the suite.

**What exists and works:**

- A complete, genuinely well-built native macOS menu bar auto-clicker in Swift/SwiftUI.
  20 Swift files, ~3,000 lines including tests and scripts.
- `swift run AutoClickerTests` → **44 tests, all passing.**
- Clean architecture: `AutoClickerCore` is free of UI and of the real mouse. The engine talks
  to a `ClickEmitting` protocol and a `MonotonicClock` protocol, so whole runs are driven in
  tests against a fake emitter and a virtual clock, in microseconds, with zero flakiness.
  **This is the project's most valuable property. Do not compromise it.**
- Working local build/package pipeline: `Scripts/build_app.sh` (universal arm64 + x86_64,
  hardened runtime, Developer ID or ad-hoc fallback), `make_dmg.sh`, `notarize.sh`.
- `.github/workflows/ci.yml` and `release.yml` are written and look correct.
- README is thorough and honest.

**What does NOT exist — this is the gap:**

- **No git remote. No GitHub repo. No tags. No releases.** One local commit (`fa12e4a`).
  The stated goal — downloadable distribution via GitHub Releases — is at 0%.
- **Neither workflow has ever run.** CI is unverified; the release path is entirely untested.
- No `CHANGELOG.md`, no screenshots in the README, no issue templates.

**Toolchain on this machine:** Swift 6.2.1, Command Line Tools only (`/Library/Developer/
CommandLineTools`) — **no full Xcode.** This is a deliberate project constraint. Never
introduce anything that requires Xcode (no `.xcodeproj`, no XCTest, no swift-testing,
no `swift build --arch arm64 --arch x86_64`).

**Decisions already made by Brandon (2026-08-08) — do not re-litigate:**

| Question | Decision |
| --- | --- |
| Apple Developer account | **Has one.** Notarized releases are in scope. |
| Feature ambition | **Polish + differentiators.** Fix defects, then add the features paid Mac auto-clickers charge for. |
| Sparkle auto-update | **Skipped.** Users re-download from Releases. |

---

## 2. Ground rules

1. **Run `make test` after every task.** It must stay green. The suite is fast (< 2s).
2. **Every behavioral change gets a test** in `Sources/AutoClickerTests/`. The harness is
   home-grown (`TestKit.swift`) — mimic the existing style exactly: `runner.suite("Name")`,
   `runner.test("lowercase sentence describing the behavior") { ... }`, and
   `expect` / `expectEqual` / `expectClose`. Register new suites in `main.swift`.
3. **No external dependencies.** Zero. The package has none and that is a feature.
4. **Keep `AutoClickerCore` UI-free and mouse-free.** Anything that touches `NSScreen`,
   SwiftUI, or the real cursor either lives in `Sources/AutoClicker/` or goes behind a
   protocol. `SafetyGuards` is the pattern: it captures screen geometry on the main thread
   and hands the engine a pure closure.
5. **Match the comment style.** Comments in this codebase explain *why*, never *what*. Public
   API gets doc comments. Read a few before writing any. Do not add noise comments.
6. **Do not commit `dist/` or `.build/`** — both are gitignored, keep it that way.
7. **Stop and ask Brandon** at any step marked **[BRANDON]**. Those need a human (accounts,
   secrets, hardware verification). Do not attempt to work around them.
8. Commit in coherent chunks as you finish each task, with a clear message. Do not push
   until Phase 0 is done.

---

## 3. Known defects found in review

These are real, verified by reading the code. Fix them in Phase 1. File and line references
are from commit `fa12e4a`.

### D1 — The corner panic stop can take up to 20 seconds to respond *(highest severity)*

`ClickEngine.runLoop` (`Sources/AutoClickerCore/ClickEngine.swift:150-169`) only evaluates
`safetyGuard` **after** `clock.wait(until:)` returns. `SystemClock.wait`
(`Clock.swift:37-63`) aborts early only for `shouldAbort`, which is wired solely to
`stopRequested`.

So the guard is checked once per tick. At the minimum rate of 0.05 clicks/second the gap
between ticks is **20 seconds** — the "panic stop that needs no keyboard" advertised in the
README is, at low rates, not a panic stop at all.

**Fix:** evaluate the safety guard inside the wait loop, at slice granularity (≤ 20 ms).
The cleanest shape: have the engine build one combined abort closure that records *why* it
aborted into a lock-protected field, and pass that as `shouldAbort`. After `wait` returns
`false`, read the recorded reason to distinguish `.userRequested` from `.safetyGuard`.
The guard needs the cursor position, so the closure calls `emitter.cursorLocation()` —
cheap, and already called every tick.

**Test:** `VirtualClock.wait` (`TestDoubles.swift:20-27`) checks `shouldAbort` once and then
jumps straight to the deadline, so it cannot distinguish a mid-wait guard check from an
at-tick one. Add a `SlicedVirtualClock` that advances toward the deadline in fixed
increments, consulting `shouldAbort` at each step. Then assert: with a 20-second interval and
a guard that starts firing partway through the wait, the run stops with `.safetyGuard` and
the elapsed virtual time is a small fraction of the interval.

### D2 — Fixed-point clicks send no pointer-move event

`CGEventClickEmitter.click` (`ClickEmitter.swift:41-49`) posts only down/up pairs at the
target point. macOS moves the cursor as a side effect, but **no `mouseMoved` event is posted**,
so applications that track hover state — menus, hover-activated buttons, many games — never
see the pointer arrive and may not respond to the click at all. This is the most common
reason a fixed-point auto-clicker "does nothing" in a specific app.

**Fix:** add `func move(to point: CGPoint)` to the `ClickEmitting` protocol. In
`CGEventClickEmitter`, post a `.mouseMoved` event (with the same event source) when the
target differs from the current cursor location. In `ClickEngine.runLoop`, call
`emitter.move(to:)` before `emitter.click(...)` when `settings.target` is `.fixed` and the
point differs from `emitter.cursorLocation()`.

**Test:** record moves in `FakeEmitter` and assert ordering — a move precedes the first click
at a fixed target, no move is emitted for a `.cursor` target, and no redundant move is emitted
when the pointer is already at the target.

### D3 — A fixed-point run traps the cursor, defeating the corner stop

Because each click warps the pointer to the fixed target, a user running at 50 clicks/second
on a fixed point physically cannot drag the pointer into a screen corner — it gets yanked back
20 ms later. In fixed mode the corner guard is effectively dead, leaving only the hotkey.

**Fix:** add a second guard, which is also a feature users expect: **"Stop if I move the
pointer."** Before each click at a fixed target, compare `emitter.cursorLocation()` to the
target; if it has drifted more than a threshold (start with 12 points) since the last click
the app itself made, the user is fighting the app — stop the run.

Implement as a new `StopReason.pointerMoved`, an `Advanced` toggle, and default it **on when
the target is fixed**. Note the ordering subtlety: the app's own warps must not trip it, so
compare against the target point, not against the previous observed cursor position.

**Test:** virtual clock + fake emitter; move the fake cursor away from the target mid-run and
assert the run stops with `.pointerMoved` and does not stop when the cursor stays put.

### D4 — "Use pointer" is unusable as designed

`MenuPanelView` (`MenuPanelView.swift:158-161`) offers a **Use pointer** button that captures
the cursor's current location. But the button only exists while the panel is open, which means
the pointer is *on the button*. It can only ever capture a point inside the panel.

**Fix:** this is solved by the point-picker overlay in **F1** below. Build F1, then have this
button open the picker rather than capture in place.

### D5 — Screen geometry goes stale mid-run

`SafetyGuards.screenCorners()` (`SafetyGuards.swift:20-33`) snapshots corner points once, when
the run starts. Plug in or unplug a display mid-run and the corner stop points at coordinates
that no longer exist.

**Fix:** low priority, do it last in Phase 1. Have `AppModel` observe
`NSApplication.didChangeScreenParametersNotification` and hand the engine an updated guard,
or back the guard with a small lock-protected box that the main thread refreshes.

### D6 — Persisted settings are not clamped on load

`AppModel.load()` (`AppModel.swift:319-339`) assigns raw decoded values straight to the
`@Published` properties. `ClickSettings.init` clamps everything downstream, so there is **no
safety hole** — the engine can never be handed an absurd rate. But a corrupt or hand-edited
defaults blob will display nonsense in the UI (e.g. a rate field reading `1e9`).

**Fix:** clamp on load using the `ClickSettings` bounds. Add a round-trip test.

---

## 4. Phase 0 — Get it on GitHub and prove the pipeline works

Do this **first**, before any code changes. It is the largest gap and it de-risks everything
after it: right now, two untested workflows stand between the project and its stated purpose.

### T0.1 — Create the repo **[BRANDON]**

Ask Brandon to run (his GitHub is `bcreyes-data`, and most of his repos are private — ask
which he wants here; **public is recommended** for a distributable MIT tool, since a private
repo cannot serve public release downloads):

```sh
gh repo create bcreyes-data/auto-clicker --public --source=. --remote=origin --push
```

Verify afterwards with `git remote -v` and `gh repo view`.

### T0.2 — Watch CI's first run

`gh run watch`. It has never executed. Expect friction and fix what breaks:

- The runner is `macos-15`; this machine is on Swift 6.2.1. Check the runner's Swift version
  matches closely enough that `swift build` behaves the same.
- `Scripts/build_app.sh 0.0.0-ci` cross-compiles both slices — the slowest step, and the most
  likely to fail first on a runner.
- The universality assertion (`lipo -archs`) must pass.

Do not proceed until CI is green.

### T0.3 — Add release secrets **[BRANDON]**

The five secrets are already documented in `README.md:106-114`. Brandon has a Developer
account, so all five are obtainable. He must add them under Settings → Secrets and variables →
Actions:
`MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, `AC_APPLE_ID`, `AC_TEAM_ID`, `AC_PASSWORD`.

The certificate must specifically be a **Developer ID Application** certificate — not the
"Apple Development" certificate Xcode generates. That distinction is the single most common
reason this pipeline fails on first attempt.

### T0.4 — Dry-run the release pipeline

Trigger `release.yml` via `workflow_dispatch` with version `0.9.0-rc1` **before** tagging a
real version. This exercises certificate import, signing, notarization, stapling, and the
Gatekeeper check without burning the `v1.0.0` tag on a broken run.

Notarization takes minutes and fails for pedantic reasons. Budget for two or three attempts.
Known trip-wires already handled in the scripts, so do not "fix" them: the hardened runtime is
required and does *not* block `CGEvent` posting (that is gated by TCC, not entitlements); the
`.app` must be zipped with `ditto` before `notarytool` accepts it; `ITSAppUsesNonExemptEncryption`
is already declared so export compliance cannot stall.

**Acceptance:** a draft/RC release exists with a DMG that passes
`spctl -a -vvv -t install`. Then delete the RC release and its tag.

### T0.5 — Verify the artifact on real hardware **[BRANDON]**

Download the RC DMG *through a browser* (so the quarantine attribute is actually applied —
this is the whole point of the test), install to `/Applications`, launch, grant Accessibility,
confirm clicking works and ⌥⌘C toggles from another app.

---

## 5. Phase 1 — Fix the defects

Order: **D1 → D2 → D3 → D6 → D5**. D4 is deferred into F1.

D1 first because it is a safety defect in a feature the README explicitly sells. D2 next
because it is the most likely cause of "it doesn't work in my app" reports. D3 depends on the
`move(to:)` plumbing added in D2.

Each defect above states its own fix and its own test. Acceptance for the phase:

- `make test` green, with new tests covering all five.
- Suite count meaningfully above 44 (expect roughly 55–60).
- No new public API on `AutoClickerCore` without a doc comment.

---

## 6. Phase 2 — The differentiators

These are the features that paid Mac auto-clickers (OP Auto Clicker, MurGaa, Mac Auto Clicker)
charge for. Build them **in this order** — the order is by value-per-unit-of-work, and F1 is
a prerequisite for the others being pleasant to use.

### F1 — Point picker overlay *(also fixes D4)*

A transparent, borderless, full-screen `NSWindow` at screen-saver window level with a crosshair
cursor. Click anywhere to capture that screen point; Escape cancels. Must span **all** screens,
and must show the live coordinate under the cursor so the user can see what they're selecting.

Lives in `Sources/AutoClicker/` (it is pure AppKit/UI). Wire **Use pointer** in `MenuPanelView`
to open it. Coordinates must be converted to the same global top-left-origin display space that
`CGEvent` locations use — `SafetyGuards.cornerPoints()` (`SafetyGuards.swift:37-59`) already
does exactly this conversion; reuse its approach rather than reinventing the flip.

**Acceptance:** on a multi-monitor setup, picking a point on the secondary display produces
coordinates that a fixed-target run actually clicks.

### F2 — Presets

Named, saved configurations. Cheap to build, high perceived value.

- A `Preset` struct wrapping the existing `Persisted` payload plus a name and an id.
- Save current / rename / delete / reorder.
- A picker at the top of the panel, and the presets listed in the menu bar so a preset can be
  activated without opening the panel.
- Persist alongside the existing settings key. **Migrate the existing single-settings blob
  rather than orphaning it** — an upgrading user must not lose their configuration.

**Acceptance:** persistence round-trip test; a decode failure on the preset list falls back to
defaults without crashing.

### F3 — Click sequences

Instead of one point, an ordered list of points, each clicked in turn — the single biggest
functional differentiator for repetitive-UI work.

This is the largest change in the plan. Design it deliberately:

- Extend the target model. Prefer adding a case (`.sequence([SequenceStep])`) over mutating
  `ClickTarget`'s existing cases, so `.cursor` and `.fixed` behavior stays byte-identical and
  the existing engine tests keep their meaning.
- A `SequenceStep` should carry at minimum a point and a button; consider an optional
  per-step delay override and per-step click count.
- The engine advances one step per tick and wraps at the end. A click-count stop condition
  counts *clicks*, not cycles — but users will also want "stop after N cycles", so add
  `StopCondition.afterCycles(Int)`.
- Every step needs the D2 move-before-click treatment.
- UI: an editable list with add-via-picker (F1), reorder, delete, and a per-row "test this
  point" button.

**Acceptance:** engine tests covering step order, wrap-around, per-step buttons, interaction
with each stop condition, and a single-step sequence behaving identically to `.fixed`.

### F4 — Keystroke repeat

Repeat a key instead of a click — the other headline feature of commercial auto-clickers.

- New `KeyEmitting` protocol + `CGEventKeyEmitter` built on `CGEvent(keyboardEventSource:
  virtualKey:keyDown:)`, mirroring the structure of `ClickEmitting`/`CGEventClickEmitter`
  exactly (including the event source configuration in `ClickEmitter.swift:26-34` — the
  suppression-interval setup is there for a real reason: without it the user's own input feels
  frozen during a run).
- UI: a mode picker — Click / Keystroke — and a key recorder. `HotKeyRecorderView` is already
  a working key-capture control; generalize it rather than writing a second one.
- The engine should take an emitter abstraction that covers both, so the scheduler, stop
  conditions, jitter, and guards are shared and not duplicated.

**Acceptance:** engine tests against a fake key emitter proving the same rate accuracy,
stop conditions, and guard behavior as clicks.

**Watch the scope of `AppModel`.** It is 340 lines today and will roughly double. When it
passes ~450 lines, split the settings surface into its own observable type rather than letting
one class own everything.

---

## 7. Phase 3 — Ship 1.0.0

1. **Update `README.md`** to describe the new features. It is currently accurate and well
   written — keep the same voice (direct, explains tradeoffs, no marketing). The setting tables
   need new rows; the "Stopping a run" section needs the pointer-moved guard.
2. **Add screenshots** — a menu bar app with no screenshot in its README reads as abandoned.
   The panel, and the point picker in use.
3. **Add `CHANGELOG.md`**, Keep a Changelog format, `1.0.0` entry.
4. **Full re-verification:** `make test`, `make app`, `make dmg`, install locally, run through
   every feature by hand including all three stop mechanisms.
5. **Tag and push** **[BRANDON]**: `git tag v1.0.0 && git push origin v1.0.0`.
6. Watch the release run; verify the published DMG downloads and opens clean on a machine that
   has never seen the app.

---

## 8. Explicitly out of scope

Do not build these. They were considered and cut.

- Sparkle / in-app auto-update — Brandon's call, 2026-08-08.
- Any external dependency, for any reason.
- An `.xcodeproj`, XCTest, or swift-testing.
- Analytics, telemetry, or crash reporting.
- Screen-reading, image matching, or "click when you see X" — the README's scope note is a
  deliberate ethical boundary, not an oversight. Keep it.
- App Store distribution — sandboxing is incompatible with what this app does.

---

## 9. Quick reference

```sh
make test     # 44 tests today, ~2s, must stay green
make app      # universal signed .app → dist/
make dmg      # → dist/AutoClicker-<version>.dmg
make install  # copy to /Applications
make icon     # regenerate Resources/AppIcon.icns
```

| Path | What lives there |
| --- | --- |
| `Sources/AutoClickerCore/ClickEngine.swift` | Run loop, thread, stop reasons. Touched by D1, D2, D3, F3, F4. |
| `Sources/AutoClickerCore/ClickScheduler.swift` | Drift-free deadlines + jitter, `RunProgress`. Touched by F3 (`afterCycles`). |
| `Sources/AutoClickerCore/ClickEmitter.swift` | `ClickEmitting` protocol + CGEvent implementation. Touched by D2, F4. |
| `Sources/AutoClickerCore/ClickSettings.swift` | Validated settings value type, all clamping. Touched by D3, D6, F3, F4. |
| `Sources/AutoClickerCore/SafetyGuards.swift` | Corner-stop geometry. Touched by D3, D5. |
| `Sources/AutoClickerCore/Clock.swift` | `MonotonicClock` + `SystemClock`. Touched by D1. |
| `Sources/AutoClickerCore/HotKey.swift` | Carbon global hotkey + key-code naming. Reused by F4. |
| `Sources/AutoClicker/AppModel.swift` | The one place run state is decided. Touched by nearly everything. |
| `Sources/AutoClicker/MenuPanelView.swift` | The panel. Touched by F1–F4. |
| `Sources/AutoClickerTests/` | Home-grown harness; register new suites in `main.swift`. |

**After each phase, before committing:** run `make test`, then `git diff` and read it. Debug
leftovers, commented-out code, and stray print statements do not ship.
