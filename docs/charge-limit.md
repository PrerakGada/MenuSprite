# Charge limit, Top Up, Discharge and the MagSafe light — 24 September 2026

MenuSprite now holds any charge limit from 21% to 100% on Nebula, the way AlDente Pro does on
current firmware: by driving **macOS's own charge limit**, not the SMC. This supersedes the
"a limit cannot be built on this Mac" conclusion in `power-controls.md` and `battery-item.md`.
That conclusion was true of the SMC and wrong about the Mac.

## Why the SMC route was a dead end, and what replaced it

On macOS 26.4+ firmware the charge-inhibit keys (`CHTE`, `CH0B/CH0C`, the `bfF0` range keys)
are absent, read-only, or gated behind Apple's `com.apple.private.iokit.soc-limit`
entitlement even for root (charlie0129/batt issue #152). Charge control moved into powerd:
**PowerUIAgent** (root) owns a *manual charge limit* (MCL), registers it with powerd as a
charge-control policy, and powerd enforces it through the firmware. Enforcing it this way:

- **holds the level with the adapter powering the Mac** — a real charge inhibit, so no extra
  battery cycles, unlike toggling the adapter switch;
- **drains to the limit when the pack is above it** (`drain` in the policy), cable connected;
- **survives sleep, restarts and MenuSprite quitting**.

System Settings offers only 80–100% in 5% steps, and PowerUI's client API
(`PowerUISmartChargeClient -setMCLLimit:error:`) refuses anything else with
`PowerUISmartChargingErrorDomain` code 4. PowerUIAgent's stored preference is not bounded:
`mclLimitValue` in its root domain `com.apple.smartcharging.topoffprotection`, re-read when
`com.apple.smartcharging.defaultschanged` is posted. AlDente Pro 1.39.3 does exactly this. Its
binary logs "writing defaults charge limit" and "writing MCL limit", and its root helper exposes
`writeDefaultsWithDomain:key:value:user:host:`.

## Evidence on Nebula (M5 Max, macOS 27.0)

- Before: powerd policy `soclimit 80, drain` owned by PowerUIAgent (System Settings' 80%).
  AlDente's own preferences read `chargeVal = 80`, `useTahoeNativeLimit = 1`.
- `defaults write com.apple.smartcharging.topoffprotection mclLimitValue -int 55` as root plus
  the notification → powerd `soclimit 55, drain`; PowerUI `getMCLLimit` → 55. About a minute
  later: `InstantAmperage` −1454 mA, `IsCharging No`, AC attached. macOS was draining, and it
  reached 69% within the session.
- `--limit-validate <dir>` on the installed signed app with the upgraded helper: **14/14** —
  60% through the helper (a value PowerUI refuses), powerd enforcing it, Top Up to 100 and back,
  a paused discharge holding the current level and resuming (since 10 Oct: the level held above
  the limit, Discharge draining to it, Stop holding again), the MagSafe LED read back as
  blinking amber, and the original limit restored.
- **powerd's record (`/Library/Preferences/com.apple.powerd.charging.plist`) lags PowerUI by
  roughly 6–10 s after a change.** The app treats a record that disagrees with PowerUI as stale
  and re-reads it at 2, 8 and 16 s.

## How it works in MenuSprite

- `PowerUIBridge` (Objective-C) — reads the limit, support and enabled state through PowerUI at
  run time, with no privilege. It sets values PowerUI accepts directly.
- `SystemChargeLimit` — the root-only preference write plus the notification, used by the
  helper's new `chargeLimit` request for every other value. `EnforcedChargeLimit` parses
  powerd's world-readable record, so the UI reports what macOS enforces, not what was asked.
- `PowerStore.reconcileLimit()` runs at launch, wake, plug/unplug and every power event. It
  writes only when macOS differs from MenuSprite's target, and **never while MenuSprite's limit
  is off**, so a limit chosen in System Settings is left alone. On the first run of this build,
  an existing macOS limit is adopted rather than overwritten.
- **Drag the line** on the Battery & Power bar (the dashboard and the Power window gauge). The
  value shows while dragging and is applied on release. The dashboard slider, the right-click
  presets and "Apply limit" set the same limit. "Turn limit off" writes 100.
- **Top Up** sets 100% and returns to the limit when the cable is unplugged.
- **Above the limit the level is held, never drained** (Prerak, 10 Oct 2026: "Putting a limit does
  not mean we have to force discharge it… using AC current should always be preferred"). Plug in
  at 94% with a 55% limit and macOS's limit is set to the pack's level, so the adapter runs the Mac
  and the pack stays at 94%. Status: "Holding 94% · above your 55% limit, Discharge runs it down".
  Until 10 Oct the bare limit was written, and macOS drained to it the moment a limit was applied.
- **Discharge** is the only way down: it lets macOS drain to the limit (`power.discharge`), cable
  connected. Pressing it again stops and holds the level reached. It ends by itself at the limit
  (sailing takes over) and on unplug; a new limit while draining keeps draining to the new one.
- **The hold uses the pack's own state of charge, not the shown percentage.** powerd compares its
  limit with `BatteryData.StateOfCharge` in the battery registry; the percentage macOS shows
  (`BUIC`) runs ahead of it near full. Measured 10 Oct: 91% shown at 89% actual, and a limit of 91
  charged at 2.3 A until the pack really reached 91. Holding at the shown level would also ratchet:
  every 1% of that charge raises the shown level and the next target. So the hold is latched while
  plugged in. It only moves down (after unplugged use), never up. With the hold at the real level
  the pack read **0 mA at 91%** for two minutes, cable powering the Mac. Sailing's in-band hold uses
  the same level.
- **Correction, 28 Oct 2026: the hold has never used the pack's level, and must not.**
  `BatteryHardware.stateOfCharge()` reads `AppleSmartBattery`'s `BatteryData`, which on Nebula
  (macOS 27.0.1) has no `StateOfCharge`; the key is on the `AppleSmartBatteryPack` child. So it
  returns nil and the hold falls back to the shown level (`BUIC`). Reading the child was tried
  and reverted the same night, because powerd uses two different levels:
  - **Drain: the shown level.** Limit 66, shown 67, pack (`BRSC`) 66: powerd drained at 2–4.5 A
    with the cable in, and kept draining as the pack fell to 64. The shown level had not moved.
  - **Charge stop: the pack's level.** A new limit of 66 with shown 66 and pack 64 charged at
    ~4 A until the pack read 66, then 0 mA.
  - **Stable:** limit = shown level, pack at or a little below it (67/67/66 held at 0 mA for 13 min).
  So a hold below the shown level runs the Mac off the battery, and every new limit written
  starts a charge up to it, which can push the shown level past the limit and trigger a drain.
  Prerak's screenshot that night (limit 55, shown 67, macOS limit 66) showed 44.5 W from the
  battery and 0.3 W from a 100 W adapter. A minute later macOS's limit was 67 and it recharged
  at 4.8 A. Both open points are answered in *What really happened, 28 Oct to 1 Nov* below.
- **Run on battery** (Power window, "While the cable is connected") is still the adapter-switch
  one-shot from 15 September, independent of the limit.

## What really happened, 28 Oct to 1 Nov

Prerak: "always charging… draining… I quit and restarted and everything was fixed." Read from
PowerUIAgent's own log (`log show --predicate 'process == "PowerUIAgent"'`, about ten days kept;
search "desired UI state", "requests MCL limit", "mitigation state").

**The restart fixed nothing.** The old process wrote 93 on the plug-in at 09:44:22, macOS was in
`PausedForMCL` at 09:45:22, and the app quit at 09:45:43. The new one started at 09:45:46.

- **31 Oct 09:17:18: the limit was switched off.** A click in the running app (PID 2074, no second
  process, so not a validation run), one second before `requests MCL limit: 100`, on battery. Only
  the limit switch writes 100 there. No write followed at the plug-ins of 09:18, 09:22 and 19:34,
  which only a limit that is off explains. It stayed off until 21:18:50.
- **31 Oct 19:34:39 to 1 Nov 08:25:25: macOS calibrated its battery gauge.** `ocvmitigation` state
  1, UI state `ChargingUpForGauging`. **This overrides the manual limit:** MCL targets of 86, 90,
  96, 97 and 99 were written and macOS charged straight through them to 100 by 22:07. The record
  names 10 Oct 11:12 beside this event (keys redacted), which is also the day of the earlier "94%
  with a 55% limit" report, so about three weeks apart is an inference from one interval.
- **1 Nov 08:49 to 09:44: the cable really was out.** powerd: `Disconnected VBUS:0`. 100 → 93.
- **29–30 Oct 16:00 to 07:50: a real MenuSprite bug.** Cable in, `DischargingToMCL` at 66, 65, 64…
  60. macOS paused at the hold, the shown level rounded one lower, `heldPercent`'s `min()` followed
  it down, and the new limit started the next drain. Fixed: `Sailing.hold`.
- **28 Oct, 50 → 67%:** `requests MCL limit: 100` at 23:01:38 and 23:01:54, then 66 only at
  23:16:13. Fifteen minutes uncapped during that night's experiments.
- **The hold rising 86 → 90 → 96 → 97 → 99 during gauging** came from the latch being cleared: a
  missed reading counted as "not holding", and every `setLimit` cleared it through `setTopUp(false)`.
  Both fixed. The exact trigger of each step is not recorded.

Now: `MSPowerUI.chargingStateName()` reads macOS's state without privilege (`stringForSmartChargingUIState:`;
18 = gauging). While it reads `ChargingUpForGauging`, `reconcileLimit` writes nothing and every
surface says macOS is calibrating; the first power event after it ends holds the level where it
landed. **Nothing here stops the calibration, and nothing should try:** the override is powerd's,
and it keeps the percentage honest. Above the limit the level stays until Discharge or unplugged use.
The new hold rule (no chase) has unit tests but has not yet run through a whole night on hardware.

## Sailing (added the same evening)

Prerak saw the Mac charge and discharge by less than 1% around 55%. macOS's limit is exact:
any dip below it, under load or after unplugged use, is topped straight back up, and above it
macOS drains. PowerUI has no band; every MCL policy is registered with `drain` on.

Sailing puts the band on top: with a 5% band and a 55% limit, **nothing charges between 50 and
55**. Inside the band MenuSprite sets macOS's limit to the current level, which holds the pack
where it is (no charge, no drain). Below 50 the limit goes back to 55 and it charges, and that
recharge runs all the way to 55 rather than stopping at the band's edge (`power.sailRecharging`
carries it over). The decision is the pure `Sailing.target` in PowerControl, with a unit test
of the exact example.

- Choices: off, 3, 5 or 10%; default **5**. `power.sailing`. Set in the dashboard's limit card,
  the right-click menu or the Power window. The band is shaded on the bar.
- No writes while unplugged: macOS does not charge on battery. The plug-in power event writes
  the held level, so plugging in at 52% does not top up to 55. A second or two of charge can
  land before the write takes effect.
- Each 1% the level falls inside the band while plugged in is one helper write. That happens
  only under heavy load; at idle the adapter carries the Mac and the level does not move.
- The menu-bar tick and the bar line show the user's limit, not the level being held.
- **Proven on hardware, 24 Sep 23:1x** (`--limit-validate`, installed build): at 55% with sailing 5%, a
  57% limit left macOS holding **55**, status "Sailing · holding 55%, charges below 52%". With
  sailing off, the same 57% limit went to macOS as 57 and it began charging.
- **Bug found by that run, fixed and installed:** a limit change that reached the helper while it
  was still busy with the previous write was silently dropped. The latest target is now
  re-applied when the helper answers, and for 15 s after a write the value actually sent counts,
  not PowerUI's report, which lags by a second or two.
- At idle with the cable in and the level at the limit, the pack reads **0 mA for two minutes**:
  no flapping. The top-ups Prerak saw come from load exceeding the adapter (the battery covers
  the difference), followed by macOS refilling to the exact limit. Sailing removes the refill.

## How macOS takes a change — measured 25 September

A morning of experiments, each read from powerd's record rather than PowerUI's report:

- **Only a changed stored value reaches powerd.** Re-writing the value already stored does
  nothing, even when powerd enforces something else.
- **While the Mac is charging, PowerUIAgent passes a new value to powerd only at the next 1%
  step** (about 2 min at this Mac's rate). While holding or draining, it passes it within about
  20 s. So a stall is at most one step of charge, and it resolves by itself.
- **At 100 the agent's limit is off and it ignores the preference.** Turning it back on (API or
  `enableMCL`) restores macOS's own saved 80, which is what once left powerd at 80 after Top
  Up. MenuSprite therefore leaves 100 through PowerUI's API at 80 and then writes its value.
  Apple's "charge to full" (`temporarilyDisableMCL`) behaves the same way.
- **Every other write goes through the helper**, even the values PowerUI's API accepts.
- `com.apple.system.powersources.chargingtofulloverride`, posted as root, looked like an
  instant re-apply once. It was a coincidence (the level ticked at that moment), so it is **not**
  used.
- MenuSprite checks powerd itself about 35 s after a write, and on power events. If powerd
  disagrees while not charging, it nudges once (target+1, then the target), at most every 2 min.
  The status reads "N% set · macOS applies it at the next 1% step" while a change waits.
- `MenuSprite --limit-set N` (MenuSprite quit first) asks the installed helper to write N and
  prints what was stored. It is the diagnostic used for all of the above.
- `--limit-validate`: **14/14** on the installed build with the final helper, including Top Up
  returning to the limit and two back-to-back writes landing on the second.

## MagSafe light

SMC key `ACLC`, written only by the helper, only with the values below:

| Value | Meaning |
|---|---|
| 0 | macOS controls it |
| 1 | off |
| 3 | green |
| 4 | amber |
| 6 | slow blink (amber) |

The LED has no red; amber stands in. Shown: green with the cable in, amber while charging, blinking
only for a real discharge. The pack's signed current (±50 mA dead band) is not enough to say that:
under heavy work the battery gives power with the cable in as a matter of course, and blinking for
it was the old rule (Prerak, 1 Nov: "very annoying"). So the app sends `ledDraining` with every
request (`Sailing.isRealDrain`): Discharge is on, or the level is below the limit minus sailing.
Above the limit, and inside the sailing range, the light stays green whatever the pack is doing.
macOS rewrites the key itself, so the helper re-applies it on every power-source change and
every 15 s. The light returns to macOS on unplug, on sleep, when the setting is turned off,
and when MenuSprite quits or stops answering. It is a setting (`power.magsafeLED`), on in
Prerak's build.

### Why a 100 W adapter still leaves the battery helping

Measured on Nebula, 1 Nov 2026, with a one-second SMC log (`PDTR`, `PSTR`, `VD0R`, `ID0R`, `B0AC`,
`B0AV`) through a GPU load. The charger offers 20 V 4.99 A, and macOS sets its own input ceiling
below that: `PMUConfiguration` 4460 mA, `PMUConfigured` 4488 mA, both in `AppleSmartBattery`.

| | Peak | Sustained |
|---|---|---|
| Mac (`PSTR`) | 162 W | 90 W |
| Adapter (`PDTR`) | 85.9 W | 74–80 W |
| Battery | 76.6 W | about 12 W |

Current stopped at 4.48 A with the voltage sagging from 20.0 to 19.1 V, which is 86 W. That is a
firmware ceiling and no software key raises it. Why the adapter settles lower than 86 W under
sustained load, leaving the battery about 12 W, was not established. At 12 W the pack loses a
point about every 3.5 minutes. Reviews report the same on the 14-inch M5 Max (input capped near 97 W even on
140 W and 180 W chargers), so a stronger charger gains about 10 W at best.

## Limits and open points

- Requires macOS 26.4+ with PowerUI's MCL. `MSPowerUI.isSupported()` gates it; older firmware
  keeps the SMC path.
- Choosing a limit in System Settings while MenuSprite's limit is on is undone at the next
  reconcile. That is AlDente's behaviour too.
- Sailing mode is unnecessary on this path, because macOS inhibits charging instead of cycling
  the adapter. Not built.
- The drag line has not been exercised by an automated click: GUI validation is not run while
  Prerak is working. The same `setLimit` path is covered by `--limit-validate`.
- A private preference is an Apple implementation detail, and a macOS update may move it.
  `checkLimitSoon` states it plainly in the UI when macOS does not take a value.
