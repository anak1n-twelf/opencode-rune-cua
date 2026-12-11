# opencode-rune-cua

An animated halo around the window an agent is driving with
[@cua](https://github.com/trycua/cua)'s `cua-driver`, so you can see at a glance which window is
being touched. It is a plugin for [OpenCode (Rune)](https://github.com/anomalyco/opencode-rune).

Unofficial: not affiliated with or endorsed by Anomaly or Cua.

![A window with the halo around it, while the agent drives it](docs/hero.svg)

## What it looks like

![The same desktop with the halo, and the agent's own capture of it without the halo](docs/capture.svg)

The picture above is the whole idea in one frame: the halo is drawn for you, and it never appears
in the screenshots the agent takes of its own work.

## Requirements

- Windows. The overlay is a Win32 layered window.
- OpenCode (Rune) 1.15 or newer (`App:PluginDataDir`). On 1.13 the plugin loads and its settings
  work; it just never draws.
- `cua-driver` as an MCP server. The plugin only watches the tool calls it already makes.

## Install

Nothing to compile:

```powershell
irm https://raw.githubusercontent.com/anak1n-twelf/opencode-rune-cua/main/install.ps1 | iex
```

It downloads the prebuilt overlay into `<data>/plugin-data/opencode-rune-cua/`, unpacks the plugin
into `<data>/plugins/opencode-rune-cua/`, and prints the two steps left:

1. Restart OpenCode (Rune).
2. **Settings → Extensions → Plugins → Cua halo → Enable.**

Then look at the plugin's **Status** row. If it says *No cua-driver call yet*, open
**Settings → Extensions → MCPs** and add a local server that runs `cua-driver mcp` (the
**cua-driver** row in the plugin copies that command for you).

The installer downloads from the repository's latest release, so that release has to exist. If the
download fails, check the [Releases](https://github.com/anak1n-twelf/opencode-rune-cua/releases)
page before anything else.

Other ways in:

| | |
| --- | --- |
| `.\install.ps1` from a checkout | Links this folder instead of copying it, so edits are live. |
| `.\install.ps1 -FromSource` | Builds the sidecar with cargo instead of downloading it (needs Rust). |
| By hand | `opencode-rune-cua-bundle.zip` into `<data>/plugins/opencode-rune-cua/`, and `opencode-rune-cua-overlay.exe` into `<data>/plugin-data/opencode-rune-cua/`. |
| `-Data <path>` | Any other data root, such as an isolated build. |

## Install with an agent

If a coding agent has PowerShell on this machine, paste this. It is written so the agent verifies
instead of assuming, and so it stops instead of "fixing" an MCP setup it does not understand.

```text
Install the OpenCode (Rune) plugin "Cua halo" from
https://github.com/anak1n-twelf/opencode-rune-cua on this Windows machine.

1. Run: irm https://raw.githubusercontent.com/anak1n-twelf/opencode-rune-cua/main/install.ps1 | iex
2. Require the line "SHA-256 verified", then confirm both paths exist:
   %APPDATA%\rune-opencode\plugins\opencode-rune-cua\plugin.toml
   %APPDATA%\rune-opencode\plugin-data\opencode-rune-cua\opencode-rune-cua-overlay.exe
3. Check that OpenCode (Rune) is 1.15 or newer. On 1.13 stop and tell me: the plugin loads but
   never draws.
4. Check that OpenCode has a local MCP server named cua-driver whose command is exactly:
   cua-driver mcp
   If it runs a proxy or another command, stop and show me the current config before changing it.
5. Restart OpenCode (Rune), then Settings -> Extensions -> Plugins -> Cua halo -> Enable.
6. Read the plugin's Status row and report it verbatim. Only say the halo works if Status says it
   is drawing around a window after a cua-driver call.

Do not install Rust, do not build from source, and do not copy files by hand unless the installer
fails. If it fails, show me the exact error.
```

A shell can do steps 1–4. Steps 5–6 need the app's UI (or computer use); if the agent cannot drive
the app, it should hand those two back to you instead of guessing.

## Settings

| Setting | |
| --- | --- |
| Status | What the halo is doing right now: off, waiting, drawing around *X*, stopped, or why it failed. |
| cua-driver | Copies `cua-driver mcp`, the command the MCP server needs. |
| Draw the halo | Turns the drawing off without disabling the plugin. |
| Show the label | A small tag near the top edge of the halo that says *opencode is using this computer*. On by default. |
| Colour | Iris (violet to cyan), Ember, Mint or Rose. |
| Fade after | 5, 10, 20, 45 or 90 seconds after the agent's last action. |

There is also a **Toggle the cua halo** command in the palette.

## Accessibility

- **Reduced motion**: when OpenCode reports it (`App:ReducedMotion`), the halo stops breathing and
  pulsing and draws a steady edge instead.
- **Screen readers**: each new target is announced through `App:Announce` ("Agent is now in …"), so
  the visual signal has a spoken equivalent.

## Why a Luau plugin and a Rust sidecar

OpenCode does not load native plugins at runtime: plugins are Luau folders, and Rust is compiled
into the app. So the part that has to be Rust is the window, and the part that has to be a plugin
is the Luau half.

![Server events feed the plugin, which drives the sidecar over stdin](docs/architecture.svg)

The sidecar draws because the plugin API cannot express what the halo needs: per-pixel alpha, a
z-order slot directly above its target (not above every window), and exclusion from screen capture,
so the agent never sees the halo in its own screenshots.

The plugin reads each cua-driver call from the server's event stream (`message.part.updated`) and
takes the target window from its arguments (`window_id`, `pid`, `app`, `window`, including inside
`run_steps`). No MCP proxy: `cua-driver` stays configured exactly as it is.

## How it behaves

![Working, fading and hidden](docs/states.svg)

- It only ever marks a window the agent *named*. A listing (such as `list_windows`) never moves it.
- It stays directly above that window in z-order, so anything covering the target covers the halo.
  What you see is what the agent can reach.
- It hides when the agent says `end_session` or `kill_app`, when the window is minimised, cloaked or
  closed, and after the idle timeout.
- It follows window moves from `SetWinEventHook` events rather than a fixed frame rate, and idles at
  a slow poll when there is nothing to draw.

## Debugging

| Flag / variable | |
| --- | --- |
| `--log <file>` or `CUA_HALO_LOG` | Overlay log: start (with hook and motion state), resolved target, frame, own rect, show/hide. |
| `--capture 1` or `CUA_HALO_CAPTURE=1` | Lets screen captures include the halo (to look at it; off by default). |
| `--dump <file.bmp>` | Writes the first rendered halo over a dark backdrop, to check the artwork without a screen. It needs a target: send `T <hwnd> <pid> <app> <window>` on stdin and keep it open. |
| `--color / --color2 / --idle` | Passed by the plugin from its settings. |
| `--still` | No breathing or pulse: the reduced-motion look. |
| `--label <text>` or `CUA_HALO_TEXT` | The text of the tag (default `opencode is using this computer`). An empty `CUA_HALO_TEXT` removes it. |
| `--no-label` | No tag. The plugin passes it when *Show the label* is off. |

The tag is drawn into the same bitmap as the halo, so it is excluded from screen capture too. To
show it in a demo or a screenshot, start the overlay with `--capture 1` (or `CUA_HALO_CAPTURE=1`).

## Development

| | |
| --- | --- |
| `cargo fmt --check`, `cargo clippy -D warnings` | Rust style and lints, inside `native/`. |
| `stylua --check .` | Luau formatting; the config is in `stylua.toml` (tabs, 120 columns). |
| `luau tests/parsers.luau` | 25 checks over the target parsers in `targets.luau`; plain Luau CLI, no host needed. |
| `luau-compile init.luau` | Syntax check without the host. |

Two workflows ship with the source: `checks.yml` runs all of it on every push, and `release.yml`
builds the overlay and attaches it, its SHA-256, the plugin bundle and a source zip to a `v*` tag.
Pushing a `v*` tag is the whole release process; the installer downloads from the resulting release.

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
- The binary is unsigned, so SmartScreen will warn on first run.
