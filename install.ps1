<#
  Installs opencode-rune-cua into an OpenCode (Rune) profile: the plugin folder and the prebuilt
  overlay sidecar. No Rust, no cargo, no build.

  .\install.ps1                      # official profile (%APPDATA%\rune-opencode)
  .\install.ps1 -Data <rune-data>    # another data root, such as an isolated build
  .\install.ps1 -Version v0.1.0      # pin a release instead of the latest
  .\install.ps1 -FromSource          # build the sidecar from this checkout instead of downloading
  .\install.ps1 -OverlayOnly         # only the overlay and proxy beside an opencode plugin add package

  -OverlayOnly installs the overlay exe and the MCP proxy files into
  <data>\plugin-data\opencode-rune-cua (mcp\proxy.mjs and targets.js) from the verified release
  bundle, and never creates or changes <data>\plugins\opencode-rune-cua.

  Without -OverlayOnly the script stops before downloading anything when the package is named in
  OpenCode's global opencode.json(c).

  Releases before v0.10.0 publish no SHA-256 for the plugin bundle. Installing one of those takes
  -AllowUnverifiedBundle.
#>
param(
  [string]$Data = (Join-Path $env:APPDATA 'rune-opencode'),
  [string]$Version = 'latest',
  [switch]$FromSource,
  [switch]$AllowUnverifiedBundle,
  [switch]$OverlayOnly
)
$ErrorActionPreference = 'Stop'
$repo = 'anak1n-twelf/opencode-rune-cua'
$id = 'opencode-rune-cua'
$overlayName = 'opencode-rune-cua-overlay.exe'

# The package (opencode plugin add) lives in OpenCode's cache and is named in the global config.
# Writing a plugin folder beside it makes Rune load that folder instead of the package, so the
# default install refuses before downloading. This reads only the global config, never the cache.
function Get-ConfiguredEntries {
  $configHome = if ($env:XDG_CONFIG_HOME -and $env:XDG_CONFIG_HOME.Trim()) { $env:XDG_CONFIG_HOME } else { Join-Path $env:USERPROFILE '.config' }
  $configDir = Join-Path $configHome 'opencode'
  $entries = @()
  foreach ($name in @('opencode.jsonc', 'opencode.json')) {
    $file = Join-Path $configDir $name
    if (-not (Test-Path -LiteralPath $file)) { continue }
    $text = Get-Content -LiteralPath $file -Raw
    if (-not $text) { continue }
    # Drop comments outside strings, then read the plugin entries of "plugins" (or the old "plugin") arrays.
    $clean = [regex]::Replace($text, '"(?:\\.|[^"\\])*"|//[^\r\n]*|/\*[\s\S]*?\*/', {
      param($m)
      if ($m.Value.StartsWith('"')) { $m.Value } else { '' }
    })
    foreach ($array in [regex]::Matches($clean, '"(?:plugins|plugin)"\s*:\s*\[(.*?)\]', [Text.RegularExpressions.RegexOptions]::Singleline)) {
      foreach ($item in [regex]::Matches($array.Groups[1].Value, '"((?:\\.|[^"\\])*)"')) {
        if ($item.Groups[1].Value -match '(^|[/#:@\\])opencode-rune-cua($|[#@/\\])') {
          $entries += "$file -> $($item.Groups[1].Value)"
        }
      }
    }
  }
  return $entries
}

if ($OverlayOnly -and $FromSource) {
  throw '-OverlayOnly installs the released overlay and proxy from the verified bundle; do not combine it with -FromSource. Nothing was changed.'
}
if (-not $OverlayOnly) {
  $configured = @(Get-ConfiguredEntries)
  if ($configured.Count -gt 0) {
    $nl = [Environment]::NewLine
    throw ("opencode-rune-cua is installed as a package in OpenCode's global config:" + $nl + "  " + ($configured -join ($nl + "  ")) + $nl +
      "Use -OverlayOnly to add only the overlay and the proxy beside the package, or remove the package first with 'opencode plugin remove github:anak1n-twelf/opencode-rune-cua#main'. Nothing was changed.")
  }
}

$plugins = Join-Path $Data 'plugins'
$pluginDir = Join-Path $plugins $id
$dataDir = Join-Path (Join-Path $Data 'plugin-data') $id
if (-not $OverlayOnly) { New-Item -ItemType Directory -Force $plugins | Out-Null }
New-Item -ItemType Directory -Force $dataDir | Out-Null

$base = if ($Version -eq 'latest') {
  "https://github.com/$repo/releases/latest/download"
} else {
  "https://github.com/$repo/releases/download/$Version"
}

function Get-File([string]$url, [string]$path, [string]$what) {
  try {
    Invoke-WebRequest -Uri $url -OutFile $path -UseBasicParsing
  } catch {
    throw "Could not download $what from $url`n$($_.Exception.Message)"
  }
}

# Checks a download against the SHA-256 published beside it. No checksum means no way to tell a good
# download from a hijacked one, so that is fatal. It comes from the same release: it catches a broken
# or swapped download, not a compromised release.
function Test-Download([string]$name, [string]$path, [string]$what, [string]$hint = '') {
  try {
    $raw = (Invoke-WebRequest -Uri "$base/$name.sha256" -UseBasicParsing).Content
  } catch {
    throw "Could not download the SHA-256 for $what from $base/$name.sha256; refusing to install it unverified.$hint`n$($_.Exception.Message)"
  }
  # Windows PowerShell hands back a byte[] for an octet-stream asset; PowerShell 7 gives a string.
  $expected = if ($raw -is [byte[]]) { [Text.Encoding]::UTF8.GetString($raw) } else { [string]$raw }
  # Trim() does not remove a UTF-8 byte order mark, so strip it explicitly.
  $expected = $expected.TrimStart([char]0xFEFF).Trim()
  if (-not $expected) { throw "The SHA-256 published for $what is empty; refusing to install it unverified." }
  $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
  if ($expected -ne $actual) { throw "SHA-256 mismatch for ${what}: expected $expected, got $actual" }
  Write-Host "SHA-256 verified: $what"
}

# Removing a junction with Remove-Item -Recurse can walk into the folder it points at, which would
# delete the checkout. rmdir only drops the link.
function Remove-Target([string]$path) {
  if (-not (Test-Path $path)) { return }
  $item = Get-Item $path -Force
  if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
    cmd /c rmdir "$path" | Out-Null
  } else {
    Remove-Item $path -Recurse -Force
  }
}

# Running through `irm | iex` leaves $PSScriptRoot empty; only a real checkout has plugin.toml next to us.
$checkout = $PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'plugin.toml'))

# Everything is downloaded, checked and unpacked here first; the installed files are only replaced
# once all of it is good. Same drive as the plugin folder, so each replacement is a rename.
$exePath = Join-Path $dataDir $overlayName
$stage = Join-Path $dataDir "install-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force $stage | Out-Null
try {
  # 1. The sidecar.
  $exe = $null
  if ($FromSource) {
    if (-not $checkout) { throw '-FromSource needs the repository, not the release script.' }
    $build = Join-Path $PSScriptRoot 'native/build.ps1'
    if (-not (Test-Path $build)) { throw '-FromSource needs the repository, not the release bundle.' }
    & $build -Data $Data
  } else {
    $exe = Join-Path $stage 'overlay.exe'
    Write-Host "Downloading the overlay from $base"
    Get-File "$base/$overlayName" $exe 'the overlay'
    Test-Download $overlayName $exe 'the overlay'
  }

  # 2. The release bundle: the plugin folder, or just the proxy files for -OverlayOnly.
  $new = Join-Path $stage 'plugin'
  $bundleRoot = $null
  if ($OverlayOnly -or -not $checkout) {
    $zip = Join-Path $stage 'bundle.zip'
    Get-File "$base/opencode-rune-cua-bundle.zip" $zip 'the plugin bundle'
    if ($AllowUnverifiedBundle) {
      Write-Warning 'The plugin bundle is not verified (-AllowUnverifiedBundle).'
    } else {
      Test-Download 'opencode-rune-cua-bundle.zip' $zip 'the plugin bundle' ' Releases before v0.10.0 have none: use -AllowUnverifiedBundle for those.'
    }
    $extract = if ($OverlayOnly) { Join-Path $stage 'bundle' } else { $new }
    Expand-Archive -Path $zip -DestinationPath $extract
    if (-not (Test-Path (Join-Path $extract 'plugin.toml'))) {
      throw 'The bundle did not contain plugin.toml; nothing was changed.'
    }
    if ($OverlayOnly) {
      if (-not (Test-Path (Join-Path $extract 'mcp\proxy.mjs')) -or -not (Test-Path (Join-Path $extract 'targets.js'))) {
        throw 'The bundle did not contain mcp\proxy.mjs and targets.js; nothing was changed.'
      }
      $bundleRoot = $extract
    }
  }

  # 3. Replace what is installed.
  if ($OverlayOnly) {
    # Stage the new overlay and proxy under the same data folder; the old files are moved aside
    # and put back if any step fails. plugins\opencode-rune-cua is not touched at all.
    $newRoot = Join-Path $stage 'new'
    $oldRoot = Join-Path $stage 'old'
    New-Item -ItemType Directory -Force (Join-Path $newRoot 'mcp') | Out-Null
    Move-Item -LiteralPath $exe -Destination (Join-Path $newRoot $overlayName)
    Copy-Item -LiteralPath (Join-Path $bundleRoot 'targets.js') -Destination (Join-Path $newRoot 'targets.js')
    Copy-Item -LiteralPath (Join-Path $bundleRoot 'mcp\proxy.mjs') -Destination (Join-Path $newRoot 'mcp\proxy.mjs')

    $relative = @($overlayName, 'targets.js', 'mcp\proxy.mjs')
    $backups = @()
    $installedFiles = @()
    try {
      foreach ($rel in $relative) {
        $target = Join-Path $dataDir $rel
        $backup = Join-Path $oldRoot $rel
        if (Test-Path -LiteralPath $target) {
          New-Item -ItemType Directory -Force (Split-Path $backup -Parent) | Out-Null
          try {
            Move-Item -LiteralPath $target -Destination $backup -ErrorAction Stop
          } catch {
            if ($rel -eq $overlayName) {
              throw "The overlay $target could not be replaced because it is in use (is the halo running?). Close OpenCode (Rune) or hide the halo, then run again. Nothing was changed.`n$($_.Exception.Message)"
            }
            throw "Could not move $target out of the way; nothing was changed.`n$($_.Exception.Message)"
          }
          $backups += @{ Target = $target; Backup = $backup }
        }
      }
      foreach ($rel in $relative) {
        $source = Join-Path $newRoot $rel
        $target = Join-Path $dataDir $rel
        $parent = Split-Path $target -Parent
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force $parent | Out-Null }
        Move-Item -LiteralPath $source -Destination $target -ErrorAction Stop
        $installedFiles += $target
      }
    } catch {
      foreach ($target in $installedFiles) {
        Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
      }
      for ($i = $backups.Count - 1; $i -ge 0; $i--) {
        $entry = $backups[$i]
        Move-Item -LiteralPath $entry.Backup -Destination $entry.Target -Force -ErrorAction SilentlyContinue
      }
      throw
    }
  } else {
    $hadOldExe = $false
    $newExeInstalled = $false
    $backupExe = Join-Path $stage 'previous-overlay.exe'
    if (-not $FromSource) {
      if (Test-Path -LiteralPath $exePath) {
        try {
          Move-Item -LiteralPath $exePath -Destination $backupExe -ErrorAction Stop
          $hadOldExe = $true
        } catch {
          throw "The overlay $exePath could not be replaced because it is in use (is the halo running?). Close OpenCode (Rune) or hide the halo, then run again. Nothing was changed.`n$($_.Exception.Message)"
        }
      }
      try {
        Move-Item -LiteralPath $exe -Destination $exePath -ErrorAction Stop
        $newExeInstalled = $true
      } catch {
        if ($hadOldExe) { Move-Item -LiteralPath $backupExe -Destination $exePath -Force -ErrorAction SilentlyContinue }
        throw
      }
    }
    try {
      if ($checkout) {
        Remove-Target $pluginDir
        cmd /c mklink /J "$pluginDir" "$PSScriptRoot" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not link $pluginDir to $PSScriptRoot." }
      } else {
        $old = Join-Path $stage 'previous'
        $isLink = (Test-Path $pluginDir) -and ((Get-Item $pluginDir -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint)
        if ($isLink) {
          Remove-Target $pluginDir
        } elseif (Test-Path $pluginDir) {
          Move-Item $pluginDir $old
        }
        try {
          Move-Item $new $pluginDir
        } catch {
          if (Test-Path $old) { Move-Item $old $pluginDir }
          throw
        }
      }
    } catch {
      if ($newExeInstalled) { Remove-Item -LiteralPath $exePath -Force -ErrorAction SilentlyContinue }
      if ($hadOldExe) { Move-Item -LiteralPath $backupExe -Destination $exePath -Force -ErrorAction SilentlyContinue }
      throw
    }
  }
} finally {
  # Never leave an unverified or partial download behind.
  Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($OverlayOnly) {
  $proxy = Join-Path $dataDir 'mcp\proxy.mjs'
  Write-Host 'opencode-rune-cua overlay and proxy are installed'
  Write-Host "  sidecar  $exePath"
  Write-Host "  proxy    $proxy"
  Write-Host "  targets  $(Join-Path $dataDir 'targets.js')"
  Write-Host ''
  Write-Host "  optional MCP command: node `"$proxy`" mcp"
  Write-Host 'Next: restart OpenCode (Rune). The installed plugin uses this overlay.'
} else {
  Write-Host 'opencode-rune-cua is installed'
  Write-Host "  plugin   $pluginDir"
  Write-Host "  sidecar  $exePath"
  Write-Host ''
  $proxy = Join-Path $pluginDir 'mcp/proxy.mjs'
  if (Test-Path -LiteralPath $proxy) {
    Write-Host "  optional MCP command: node `"$proxy`" mcp"
  }
  Write-Host 'Next: restart OpenCode (Rune), then Settings -> Extensions -> Plugins -> Computer use -> Enable.'
}
