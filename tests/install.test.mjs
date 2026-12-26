// install.ps1 and native/build.ps1 with every download and cargo faked. Nothing leaves the temp folder.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const skip = process.platform !== 'win32';
const sha = (file) => createHash('sha256').update(readFileSync(file)).digest('hex').toUpperCase();

function powershell(script) {
  const out = spawnSync('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script], { encoding: 'utf8', windowsHide: true });
  return { code: out.status, text: out.stdout + out.stderr };
}

// A release folder, a profile with an older install, and the installer away from any checkout.
function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), 'halo-install-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const release = join(dir, 'release');
  const data = join(dir, 'data');
  const dataDir = join(data, 'plugin-data', 'opencode-rune-cua');
  const plugin = join(data, 'plugins', 'opencode-rune-cua');
  const exe = join(dataDir, 'opencode-rune-cua-overlay.exe');
  const configDir = join(dir, 'config', 'opencode');
  const requests = join(dir, 'requests.log');
  for (const path of [release, join(dir, 'bundle', 'mcp'), plugin, join(exe, '..'), configDir]) mkdirSync(path, { recursive: true });
  copyFileSync(join(root, 'install.ps1'), join(dir, 'install.ps1'));
  writeFileSync(join(plugin, 'plugin.toml'), 'old');
  writeFileSync(exe, 'old exe');
  writeFileSync(join(dir, 'bundle', 'plugin.toml'), 'new');
  writeFileSync(join(dir, 'bundle', 'targets.js'), 'new targets');
  writeFileSync(join(dir, 'bundle', 'mcp', 'proxy.mjs'), 'new proxy');
  writeFileSync(join(release, 'opencode-rune-cua-overlay.exe'), 'new exe');
  const zip = join(release, 'opencode-rune-cua-bundle.zip');
  powershell(`Compress-Archive -Path '${join(dir, 'bundle', '*')}' -DestinationPath '${zip}'`);
  writeFileSync(join(release, 'opencode-rune-cua-overlay.exe.sha256'), sha(join(release, 'opencode-rune-cua-overlay.exe')) + '\r\n');
  writeFileSync(zip + '.sha256', sha(zip) + '\r\n');
  const install = (flags = '', hold = '') => powershell(`
    $env:XDG_CONFIG_HOME = '${join(dir, 'config')}'
    ${hold}
    function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing)
      Add-Content -LiteralPath '${requests}' -Value $Uri
      $file = Join-Path '${release}' ($Uri -split '/')[-1]
      if (-not (Test-Path $file)) { throw '404' }
      if ($OutFile) { Copy-Item $file $OutFile } else { @{ Content = [IO.File]::ReadAllBytes($file) } } }
    try { & '${join(dir, 'install.ps1')}' -Data '${data}' ${flags} } catch { "FAILED $_"; exit 1 }`);
  const installed = () => [readFileSync(join(plugin, 'plugin.toml'), 'utf8'), readFileSync(exe, 'utf8')];
  return {
    dir, release, data, dataDir, plugin, exe, zip, configDir, requests, install, installed,
    leftovers: () => readdirSync(join(exe, '..')),
  };
}

test('a verified release replaces the installed one', { skip }, (t) => {
  const f = fixture(t);
  const run = f.install();
  assert.equal(run.code, 0, run.text);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
  assert.deepEqual(f.leftovers(), ['opencode-rune-cua-overlay.exe']);
  assert.equal(existsSync(join(f.dataDir, 'targets.js')), false);
  assert.match(run.text, /Computer use/);
  assert.doesNotMatch(run.text, /Cua halo/);
});

test('a bundle that does not match its SHA-256, or has none, changes nothing', { skip }, (t) => {
  const f = fixture(t);
  writeFileSync(f.zip + '.sha256', '0'.repeat(64));
  let run = f.install();
  assert.equal(run.code, 1);
  assert.match(run.text, /SHA-256 mismatch/);
  assert.deepEqual(f.installed(), ['old', 'old exe']);
  rmSync(f.zip + '.sha256');
  run = f.install();
  assert.equal(run.code, 1);
  assert.match(run.text, /AllowUnverifiedBundle/);
  assert.deepEqual(f.installed(), ['old', 'old exe']);
  assert.deepEqual(f.leftovers(), ['opencode-rune-cua-overlay.exe']);
  // The way in for the releases that never published one.
  run = f.install('-Version v0.9.0 -AllowUnverifiedBundle');
  assert.equal(run.code, 0, run.text);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
});

test('OverlayOnly installs the overlay and proxy beside the package and leaves the plugin folder alone', { skip }, (t) => {
  const f = fixture(t);
  const run = f.install('-OverlayOnly');
  assert.equal(run.code, 0, run.text);
  assert.equal(readFileSync(f.exe, 'utf8'), 'new exe');
  assert.equal(readFileSync(join(f.dataDir, 'targets.js'), 'utf8'), 'new targets');
  assert.equal(readFileSync(join(f.dataDir, 'mcp', 'proxy.mjs'), 'utf8'), 'new proxy');
  assert.equal(readFileSync(join(f.plugin, 'plugin.toml'), 'utf8'), 'old');
  assert.deepEqual(readdirSync(f.plugin), ['plugin.toml']);
  assert.equal(existsSync(join(f.dataDir, 'mcp', 'bundle.zip')), false);
  const proxy = join(f.dataDir, 'mcp', 'proxy.mjs');
  assert.ok(run.text.includes(`node "${proxy}" mcp`), run.text);
});

test('OverlayOnly does not create the plugin folder', { skip }, (t) => {
  const f = fixture(t);
  rmSync(join(f.data, 'plugins'), { recursive: true, force: true });
  const run = f.install('-OverlayOnly');
  assert.equal(run.code, 0, run.text);
  assert.equal(existsSync(join(f.data, 'plugins')), false);
});

test('OverlayOnly keeps the SHA-256 checks and changes nothing on a bad hash', { skip }, (t) => {
  const f = fixture(t);
  mkdirSync(join(f.dataDir, 'mcp'), { recursive: true });
  writeFileSync(join(f.dataDir, 'targets.js'), 'old targets');
  writeFileSync(join(f.dataDir, 'mcp', 'proxy.mjs'), 'old proxy');
  const overlaySha = join(f.release, 'opencode-rune-cua-overlay.exe.sha256');
  const goodOverlaySha = readFileSync(overlaySha);
  writeFileSync(overlaySha, '0'.repeat(64) + '\r\n');
  let run = f.install('-OverlayOnly');
  assert.equal(run.code, 1);
  assert.match(run.text, /SHA-256 mismatch for the overlay/);
  assert.equal(readFileSync(f.exe, 'utf8'), 'old exe');
  assert.equal(readFileSync(join(f.dataDir, 'targets.js'), 'utf8'), 'old targets');
  assert.equal(readFileSync(join(f.dataDir, 'mcp', 'proxy.mjs'), 'utf8'), 'old proxy');
  writeFileSync(overlaySha, goodOverlaySha);
  writeFileSync(f.zip + '.sha256', '0'.repeat(64) + '\r\n');
  run = f.install('-OverlayOnly');
  assert.equal(run.code, 1);
  assert.match(run.text, /SHA-256 mismatch for the plugin bundle/);
  assert.equal(readFileSync(f.exe, 'utf8'), 'old exe');
  assert.equal(readFileSync(join(f.dataDir, 'targets.js'), 'utf8'), 'old targets');
  assert.equal(readFileSync(join(f.dataDir, 'mcp', 'proxy.mjs'), 'utf8'), 'old proxy');
});

test('OverlayOnly restores the old files when a replacement step fails', { skip }, (t) => {
  const f = fixture(t);
  writeFileSync(join(f.dataDir, 'targets.js'), 'old targets');
  // A file where the mcp folder has to go makes the third replacement fail after two went in.
  writeFileSync(join(f.dataDir, 'mcp'), 'blocker');
  const run = f.install('-OverlayOnly');
  assert.equal(run.code, 1);
  assert.equal(readFileSync(f.exe, 'utf8'), 'old exe');
  assert.equal(readFileSync(join(f.dataDir, 'targets.js'), 'utf8'), 'old targets');
  assert.equal(readFileSync(join(f.dataDir, 'mcp'), 'utf8'), 'blocker');
  assert.deepEqual(f.leftovers().sort(), ['mcp', 'opencode-rune-cua-overlay.exe', 'targets.js']);
  assert.equal(readFileSync(join(f.plugin, 'plugin.toml'), 'utf8'), 'old');
});

test('OverlayOnly stops with a clear message while the old overlay exe is in use', { skip }, (t) => {
  const f = fixture(t);
  // A read-only handle without delete sharing is what a running overlay holds on its own exe.
  const hold = `$lock = [IO.File]::Open('${f.exe}', 'Open', 'Read', 'Read')`;
  const run = f.install('-OverlayOnly', hold);
  assert.equal(run.code, 1);
  assert.match(run.text, /in use/);
  assert.match(run.text, /Nothing was changed/);
  assert.equal(readFileSync(f.exe, 'utf8'), 'old exe');
  assert.equal(existsSync(join(f.dataDir, 'targets.js')), false);
  assert.equal(existsSync(join(f.dataDir, 'mcp')), false);
  assert.deepEqual(f.leftovers(), ['opencode-rune-cua-overlay.exe']);
  assert.equal(readFileSync(join(f.plugin, 'plugin.toml'), 'utf8'), 'old');
});

test('the package guard stops the default install before any download and names -OverlayOnly', { skip }, (t) => {
  const f = fixture(t);
  writeFileSync(join(f.configDir, 'opencode.jsonc'), `{
  "plugins": [
    "github:anak1n-twelf/opencode-rune-cua#main"
  ]
}`);
  const run = f.install();
  assert.equal(run.code, 1);
  assert.match(run.text, /installed as a package/);
  assert.match(run.text, /-OverlayOnly/);
  assert.match(run.text, /opencode plugin remove/);
  assert.equal(existsSync(f.requests), false, 'nothing may be downloaded');
  assert.deepEqual(f.installed(), ['old', 'old exe']);
  // The switch is the way in while the package is installed.
  const overlay = f.install('-OverlayOnly');
  assert.equal(overlay.code, 0, overlay.text);
  assert.equal(readFileSync(f.exe, 'utf8'), 'new exe');
  assert.equal(readFileSync(join(f.plugin, 'plugin.toml'), 'utf8'), 'old');
});

test('the package guard also reads opencode.json and ignores disabled entries', { skip }, (t) => {
  const f = fixture(t);
  writeFileSync(join(f.configDir, 'opencode.json'), JSON.stringify({ plugins: ['-opencode-rune-cua', 'github:anak1n-twelf/rune-other#main'] }));
  let run = f.install();
  assert.equal(run.code, 0, run.text);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
  rmSync(join(f.configDir, 'opencode.json'));
  writeFileSync(join(f.configDir, 'opencode.json'), JSON.stringify({ plugins: ['opencode-rune-cua@1.2.3'] }));
  run = f.install();
  assert.equal(run.code, 1);
  assert.match(run.text, /installed as a package/);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
});

test('the package guard ignores commented entries and proceeds with the default install', { skip }, (t) => {
  const f = fixture(t);
  writeFileSync(join(f.configDir, 'opencode.jsonc'), `{
  // "plugins": ["github:anak1n-twelf/opencode-rune-cua#main"]
  /* "plugin": ["opencode-rune-cua"] */
  "plugins": ["github:anak1n-twelf/rune-other#main"]
}`);
  const run = f.install();
  assert.equal(run.code, 0, run.text);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
  assert.equal(readFileSync(join(f.plugin, 'mcp', 'proxy.mjs'), 'utf8'), 'new proxy');
});

test('with no global config the default install runs; the cache is never consulted', { skip }, (t) => {
  const f = fixture(t);
  // A stale package cache folder must not count as an installed package.
  mkdirSync(join(f.dir, 'cache', 'opencode', 'npm', 'git-opencode-rune-cua-dead', '123', 'node_modules', 'opencode-rune-cua'), { recursive: true });
  const run = f.install();
  assert.equal(run.code, 0, run.text);
  assert.deepEqual(f.installed(), ['new', 'new exe']);
});

test('a failed cargo build installs nothing', { skip }, (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'halo-build-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const release = join(dir, 'target', 'release');
  mkdirSync(release, { recursive: true });
  writeFileSync(join(release, 'opencode-rune-cua-overlay.exe'), 'stale');
  const run = (code) => powershell(`
    $env:CARGO_TARGET_DIR = '${join(dir, 'target')}'
    function cargo { cmd /c exit ${code} }
    try { & '${join(root, 'native', 'build.ps1')}' -Data '${dir}' } catch { "FAILED $_"; exit 1 }`);
  const exe = join(dir, 'plugin-data', 'opencode-rune-cua', 'opencode-rune-cua-overlay.exe');
  const failed = run(101);
  assert.equal(failed.code, 1);
  assert.match(failed.text, /exit code 101/);
  assert.equal(existsSync(exe), false);
  assert.equal(run(0).code, 0);
  assert.equal(readFileSync(exe, 'utf8'), 'stale');
});

test('the release bundle carries every module the plugin loads', () => {
  const release = readFileSync(join(root, '.github/workflows/release.yml'), 'utf8');
  for (const file of ['app.js', 'init.js', 'overlay.js', 'targets.js']) assert.ok(release.includes(file), file);
  assert.match(release, /opencode-rune-cua-bundle\.zip\.sha256/);
});
