# Changelog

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
