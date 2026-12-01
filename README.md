# opencode-rune-cua

An animated halo around the window an agent is driving with
[@cua](https://github.com/trycua/cua)'s `cua-driver`, so you can see at a glance which window is
being touched. It is a plugin for [OpenCode (Rune)](https://github.com/anomalyco/opencode-rune).

Unofficial: not affiliated with or endorsed by Anomaly or Cua.

```
message.part.updated ──▶ init.luau ──stdin (T/A/H/Q)──▶ opencode-rune-cua-overlay.exe
```

## Requirements

- Windows. The overlay is a Win32 layered window.
- OpenCode (Rune) 1.15 or newer (`App:PluginDataDir`). On 1.13 the plugin loads and its
  settings work; it just never draws.
- `cua-driver` configured as an MCP server in OpenCode, as usual. The plugin only watches the
  tool calls it already makes.

## Install

1. **Build the sidecar** (once, and after every change under `native/`):

   ```powershell
   .\native\build.ps1                     # official profile: %APPDATA%\rune-opencode
   .\native\build.ps1 -Data <rune-data>   # or another data root, such as an isolated build
   ```

   It compiles with cargo (no dependencies, a second or two) and copies
   `opencode-rune-cua-overlay.exe` into `<rune-data>\plugin-data\opencode-rune-cua\`,
   which is where the plugin looks for it (`App:PluginDataDir`). No path is hardcoded.
2. **Install the plugin** by placing this folder where OpenCode loads plugins
   (`<rune-data>\plugins\opencode-rune-cua`, a copy or a junction), then enable it in
   **Settings → Extensions → Plugins**. Disabling it there stops the sidecar too.

## Settings

| Setting | |
| --- | --- |
| Draw the halo | Turns the drawing off without disabling the plugin. |
| Colour | Iris (violet to cyan), Ember, Mint or Rose. |
| Fade after | 5, 10, 20, 45 or 90 seconds after the agent's last action. |

There is also a **Toggle the cua halo** command in the palette.

## Accessibility

- **Reduced motion**: when OpenCode reports it (`App:ReducedMotion`), the halo stops breathing
  and pulsing and draws a steady edge instead.
- **Screen readers**: each new target is announced through `App:Announce` ("Agent is now in …"),
  so the visual signal has a spoken equivalent.

## Why a Luau plugin and a Rust sidecar

OpenCode does not load native plugins at runtime: plugins are Luau folders, and Rust is compiled
into the app. So the part that has to be Rust is the window, and the part that has to be a plugin
is the Luau half.

The sidecar draws because the plugin API cannot express what the halo needs: per-pixel alpha, a
z-order slot directly above its target (not above every window), and exclusion from screen
capture, so the agent never sees the halo in its own screenshots.

The plugin reads each cua-driver call from the server's event stream
(`message.part.updated`) and takes the target window from its arguments (`window_id`, `pid`,
`app`, `window`, including inside `run_steps`). No MCP proxy: `cua-driver` stays configured
exactly as it is.

## How it behaves

The halo is feedback, not a control, and it follows three rules that keep it honest:

- It only ever marks a window the agent *named*. A listing (such as `list_windows`) never moves it.
- It stays directly above that window in z-order, so anything covering the target covers the halo.
  What you see is what the agent can reach.
- It hides when the agent says `end_session` or `kill_app`, when the window is minimised,
  cloaked or closed, and after the idle timeout.

## Debugging

| Flag / variable | |
| --- | --- |
| `--log <file>` or `CUA_HALO_LOG` | Overlay log: start (with hook and motion state), resolved target, frame, own rect, show/hide. |
| `--capture 1` or `CUA_HALO_CAPTURE=1` | Lets screen captures include the halo (to look at it; off by default). |
| `--dump <file.bmp>` | Writes the first rendered halo over a dark backdrop, to check the artwork without a screen. |
| `--color / --color2 / --idle` | Passed by the plugin from its settings. |
| `--still` | No breathing or pulse: the reduced-motion look. |

## Development

| | |
| --- | --- |
| `cargo fmt --check`, `cargo clippy -D warnings` | Rust style and lints, inside `native/`. |
| `stylua --check .` | Luau formatting; the config is in `stylua.toml` (tabs, 120 columns). |
| `luau tests/parsers.luau` | 25 checks over the target parsers in `targets.luau`; plain Luau CLI, no host needed. |
| `luau-compile init.luau` | Syntax check without the host. |

Two workflows ship with the source: `checks.yml` runs all of it on every push, and
`release.yml` attaches the built `.exe`, its SHA-256 and a source zip to a `v*` tag. They are not in
this repository yet — the publishing token could not write workflow files — so upload them from the
source copy, or push again with a token that has the `workflow` scope.

## Status: an experiment

This is a test bed, not a product. It exists to try one idea end to end: a plugin that reacts to
the agent's own tool calls and draws outside its own window, with the drawing in a sidecar where
the plugin API cannot reach.

The repository was assembled in a single OpenCode (Rune) session with AI assistance, and the parts
that matter — the name, the scope, the licence and the design calls you can read here — were
reviewed and approved by a person. Treat 0.1.0 in the literal sense: expect rough edges, and pin a
commit if you build on it.

Along the way the agent drove real windows with cua-driver — the stack this plugin instruments —
and pointed the halo at them to check the drawing. That is the only part of this repository that
was tested by looking at it rather than by reading it.

## Licence

MIT. See [LICENSE](LICENSE).

OpenCode (Rune) and cua-driver are other people's work under their own licences: this plugin only
talks to them. It copies no code from either.

## Limitations

- Windows only (like the original).
- If another window covers the target, it covers the halo too. That is deliberate: it shows what
  is really in front.
- The binary is unsigned, so SmartScreen will warn on first run if you ship a prebuilt one.
