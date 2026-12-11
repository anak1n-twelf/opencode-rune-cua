# Changelog

## Unreleased

- **A label on the halo.** The overlay draws a small tag near the top edge that says "opencode is
  using this computer", so anyone looking at the screen knows an agent is driving it. A new
  **Show the label** setting (on by default) turns it off; the overlay takes `--label <text>` /
  `CUA_HALO_TEXT` to change the text and `--no-label` to drop it.

## 0.2.0

- **Runs on the current Rune.** Official OpenCode Rune dev-1391 and later run JavaScript plugins and load `init.js`;
  the plugin now ships `init.js` and `targets.js` next to the Luau tree, which older Luau builds still load.
- `native/build.ps1` no longer points at a private Rune fork's data folder.

## 0.1.2

- README: remove the desktop captures. They showed a real session, and the drawings above them
  already carry the idea. No code change.

## 0.1.1

- README: add an "Install with an agent" section with a prompt that makes the agent verify the
  install, the Rune version and the MCP entry instead of assuming. No code change.

## 0.1.0

- Reads cua-driver tool calls from `message.part.updated` and draws a halo around the window they
  name. No MCP proxy: `cua-driver` stays configured as it is.
- Rust sidecar (`native/`): layered window with per-pixel alpha, click-through, no focus, z-order
  directly above its target, and excluded from screen capture.
- Follows window moves from `SetWinEventHook` events instead of guessing at a fixed frame rate,
  and idles at a slow poll when there is nothing to draw.
- Respects `App:ReducedMotion`: no breathing and no pulse, a steady edge.
- Announces the target window through `App:Announce` for screen readers, with English and Spanish
  strings.
- Settings: draw the halo, colour, fade time. Palette command.
- Target parsers live in `targets.luau` and are covered by `tests/parsers.luau`.
