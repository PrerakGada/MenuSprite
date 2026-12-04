# Left strip — sprites over the app's menus

Requested by Prerak on 29 September 2026. The right side of the menu bar is shared with macOS and
every other app, and on a notched MacBook it overflows quickly. The frontmost app's menus (Shell,
Edit, View, …) take the left half and are rarely used. The left strip draws MenuSprite's sprites
over those menus, so the right side keeps its room for everything else.

## Behaviour

- **On or off, and where to set it up** (27 Nov 2026, Prerak: put it somewhere people can configure it). The
  Sprites window has a **Left strip** page (third segment beside Gallery and Readings): *Use the left strip*
  (`MenuSprite.LeftStripEnabled`, on by default), what lies under the sprites with the Screen Recording status
  and its *Allow Screen Recording…* button, what pointing at it does, and a Left | Right switch per sprite. Off
  puts the strip's sprites back on the right without forgetting them (`SpritePlacement.showsLeft` is placement
  and switch together); placing a sprite on the left turns the strip on. The hub's Sprites card holds the same
  controls in short form, with *Left strip settings…* to the page. `LeftStripSettingsView.swift`.
- **Placement is per sprite and nothing moves by default.** Right-click a sprite → *Move to left
  side* / *Move to right side*, or the **Left | Right** switch in the sprite studio's header (next to
  *In menu bar*; disabled while the sprite is hidden; applies at once and is not part of undo). Stored as a list of sprite IDs in the `MenuSprite.LeftStripSprites`
  default (`SpritePlacement`), apart from the sprite configuration. The hub icon stays on the right.
- **Where it sits.** From just after the app's bold name (the Apple menu and the name stay visible)
  across the app's last menu, growing further if the sprites need more room, and never past the notch
  (`NSScreen.auxiliaryTopLeftArea`) or, on a display without one, the leftmost status item. Sprites
  that do not fit are clipped at the right. Pure rule: `LeftStripLayout` in `SystemMonitoring`, tested.
- **Every display with a menu bar has its own strip** (28 Nov 2026, Prerak: the strip was missing from the
  inactive monitor). With *Displays have separate Spaces* on, macOS draws a bar, status items included, on each
  display, so right-side sprites were already on both; the strip followed `NSScreen.main` only. Now `LeftStrip`
  keeps one `ScreenStrip` per display. **The inactive display's bar shows the menus of the app in front on that
  display, not the frontmost app's** (seen: Arc active on the built-in, Safari's menus dimmed on the LG), so each
  strip measures its own bar app: the frontmost app on the active display, elsewhere the owner of the topmost
  ordinary window there (Finder when none). **Accessibility reports a menu's x on its own display but its y on
  the active display**, so the display is matched by the Apple menu's x, never by y. The sprites' own buttons sit
  on one strip; other displays draw copies (image, title, tooltip), and pressing a copy first moves the buttons
  to that display, so the board, menu or drag happens there. A display that goes away hands the buttons on.
  Status items are not windows on macOS 27, so where neither a notch nor a status item bounds the strip and the
  menus could not be read, it takes only the sprites' room rather than running across the status items.
  Seen on screen 28 Nov: both strips through Safari (LG) → Arc → iTerm2 (built-in), and the strip moving to the
  LG when the built-in display went away. Not yet seen: clicking a copy to open a board on the other display.
- **Look — a choice, `MenuSprite.LeftStripBackground`** (hub → Sprites → *Left strip* → *Under the sprites*, or a
  strip sprite's right-click → *Left strip*, or the Sprites window's Left strip page). Changed 27 Nov 2026: friends found the black pill loud on light
  wallpapers, a separate block across the bar.
  - **Wallpaper** (default). macOS 26+ draws the menu bar without a background, so the strip paints the
    wallpaper's own pixels under the sprites, full bar height and square, and reads as part of the bar. Sprites
    take the menu bar's appearance, like the right side. `WallpaperBand` gets the picture from:
    1. **The screen**, only if MenuSprite already has Screen Recording (never asked for on its own; the
       *Allow Screen Recording…* button on the page and the hub card asks; a second press opens the settings pane).
       The bar's rows are captured from **only the windows below every app** (`windowLayer < 0`): on macOS 27.2
       WindowManager's `Wallpaper` and the window server's `underbelly`, which draws the shading behind the bar.
       Menu titles (the window server's `Menubar` window, main-menu level) and every app window are above, so they
       are never in the picture. **The shading follows the app in front** (one spot read 112 with iTerm in front,
       68 with Preview, 27 Nov), so the strip captures again 0.6 s and 1.5 s after every app switch, every 30 s,
       and fades between captures. The first build excluded only `Menubar` and so also copied a screenshot tool's
       dimming overlay once, leaving a dark box until the next refresh (Prerak's screenshot, 27 Nov 13:26). About
       0.1 s per capture, 0.9 MB kept. Exact for Aerials, shuffles, dynamic and third-party wallpapers; matched the
       live bar within 1/255 across app switches.
    2. **The picture file** otherwise (`NSWorkspace.desktopImageURL` + `desktopImageOptions`): decoded once at
       the size needed, placed as the desktop places it (Fill/Fit/Stretch/Centre, `WallpaperPlacement.rect`), the
       right picture of a dynamic HEIC (`h24` schedule, else its light/dark pair), and the bar's shading imitated.
       Not for Aerials (no still file) or a file that no longer exists.
    3. Neither → glass.
    **macOS darkens light wallpaper behind the menu bar** (measured 27 Nov, macOS 27.2.1, comparing the screen
    with the bare wallpaper): every channel drops by about ¾ of how far the pixel's luma is above 110/255; dark
    areas are untouched (192,168,161 → 145,121,114; 49,83,125 unchanged). Raw wallpaper would show as a lighter box.
    The band is also refreshed on unlock (+1.5 s and +5 s, as Aerials settle), wake, space change (+0.8 s) and
    screen change. A 3 pt fade at each end hides any seam.
  - **Glass**: a dark frosted pill (`.hudWindow` behind-window material), tinted by whatever is under it.
  - **Black pill**: the old look.
  In a **full-screen space** the strip stays a black pill whatever the choice, because macOS draws the bar black
  there (seen 27 Nov; the screen is not captured there). **Legibility trade-off:** sprites designed for a black
  bar (small coloured labels) lose contrast on a light wallpaper, exactly as they do on the right side.
  Off-screen check: `MenuSprite --wallpaper-band-render <dir> [picture …]` writes the file band (light and dark)
  for the current and any given pictures, and the screen band when the launching process may read the screen.
- **Pointing at the strip — a choice, `MenuSprite.LeftStripReveal`** (hub → Sprites → *Left strip*, or a strip
  sprite's right-click → *Left strip*):
  - **Sprites first · rest on the strip for the app's menus** (default, Prerak 29 Sep). Sprites take clicks,
    right-clicks and drags at once, no modifier. Resting on the strip for `MenuSprite.LeftStripHoverDelay` (1 s by
    default; 0.5–3 s in the hub card) fades it and lets clicks through to the menus; it returns when the pointer
    leaves, unless a menu is open (⌘ over it returns it at once). Clicking or dragging a sprite stops the fade until
    the pointer leaves. A 0.12 s dwell with ⌘ for the sprites was tried the same evening and rejected: it took two
    hands to read a board.
  - **Sprites stay · hold ⌘ for the app's menus** (the first design). Letting go of ⌘ brings the strip back,
    unless a menu is open.
  A menu opened through the faded strip keeps it faded until HIToolbox's end-of-menu-tracking notification.
  Keyboard access (⌃F2, ⌘? Help search) needs neither: dropdowns open above the strip.
- **Reordering: drag a strip sprite** (press, move more than 3 pt; in the ⌘-for-menus mode too). The others slide aside; on release the order is
  written into the sprite list (`MonitoringStore.reorder`, only the strip's sprites swap places among the slots they
  hold), and only the strip is re-arranged — right-side items are not rebuilt. The list's ⋯ → Move up/down still works.
- **Full screen follows the menu bar** (13 Nov 2026, Prerak: the strip was missing in full-screen apps on
  macOS 27.2). When macOS keeps the menu bar in full screen (*Automatically hide and show the menu bar*:
  Never or On Desktop Only, `AppleMenuBarVisibleInFullscreen`), the panel joins full-screen spaces
  (`.fullScreenAuxiliary`) and the strip sits on the bar there. When the bar auto-hides in full screen the
  panel stays out of those spaces. The setting is re-read on every app, space or screen change.
  **What was wrong:** without the flag, macOS 27.2 puts a panel into the full-screen spaces that exist when
  it is first shown and into none made afterwards (measured: the strip up since login sat in the desktop
  space only; a relaunched one sat in both). So the strip vanished from any app taken full screen after
  MenuSprite started. As a net, a strip that is shown but not in the space in front is ordered in again
  (`rejoinActiveSpace`, `NSWindow.isOnActiveSpace`). **Not yet seen on screen**: check by taking an app
  full screen while MenuSprite is running.
- **Hidden** whenever the menu bar is not there (auto-hide), measured from the screen's visible frame; where
  macOS keeps the bar in full screen and the visible frame does not show it, from the window server's own
  menu bar window (bounds, level and owner only).
- Clicks, the context menu and every board behave as on the right side: the same `SpriteMenuItem`
  draws into a strip button instead of a status item. Popovers opened from the strip get the process
  panels' outside-click and app-switch dismissal, because macOS only provides it for status items.

## What it reads, and what it costs

- The frontmost app's menu bar item **frames only** (no titles), through Accessibility, on app
  activation, space or screen change, again at +0.5 s and +1.5 s for apps still building their menus.
  Each read has a 0.3 s messaging timeout and runs off the main thread. Without Accessibility, the
  strip is placed after an estimate of the app name's width and covers up to the notch.
- Status-item window bounds and levels through `CGWindowListCopyWindowInfo`, at the same moments.
  No Screen Recording is needed and no window titles are read.
- ⌘ and the pointer are polled at 12.5 Hz **only while the pointer is over the strip or the strip is
  faded**. There is no global key monitor, so no Input Monitoring permission is needed, and nothing
  runs at idle.
- The strip exists only while at least one sprite is placed on it. Moving the last one back tears it
  down.

## Not yet verified on screen (29 Sep)

Built and unit-tested only; no GUI checks while Prerak works. On first use, check:
1. The strip's left edge sits just after the app name on the notched built-in display, and on an
   external display, and it moves when switching apps.
2. `auxiliaryTopLeftArea` is in global coordinates on the built-in display (the code handles both).
3. ⌘-point reveals; clicking a menu while holding ⌘ opens it; releasing ⌘ with the menu open keeps it
   faded (depends on the HIToolbox distributed notification reaching MenuSprite).
4. Boards open under their strip sprite and close on an outside click.

Not built: per-app readings (frontmost app CPU, RAM, CPU-energy, running time) for strip sprites.
That was the first idea in the request and is the natural next step.
