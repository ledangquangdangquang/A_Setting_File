<#
  Windows dev environment setup (Scoop).
  Installs apps, IDM, Unikey, configures Git, clones this repo and deploys the configs.
  Safe to re-run: steps that are already done are skipped.
  Install: iex "& { $(irm https://raw.githubusercontent.com/ledangquangdangquang/A_Setting_File/main/autoInstall.ps1) }"
#>
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar on PS 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 'Tls12'

# --- Settings ---
$RepoUrl   = 'https://github.com/ledangquangdangquang/A_Setting_File.git'
$RepoPath  = Join-Path $env:USERPROFILE 'A_Setting_File'
$ScoopDir  = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$Apps      = 'python', 'tree-sitter', 'starship', 'neovim', 'zen-browser', 'yazi', 'vcredist2022', 'snipaste', 'nerd-fonts/FiraCode-NF'
$IdmUrl    = 'https://mirror2.internetdownloadmanager.com/idman642build42.exe'
$UnikeyUrl = 'https://www.unikey.org/assets/release/unikey46RC2-230919-win64.zip'
$UnikeyDir = Join-Path $env:USERPROFILE 'Tools\Unikey'
$RustyUrl  = 'https://github.com/gelenmedya/rustyfiles/releases/latest/download/rustyfiles-win-Setup.exe'
$ConfigDir = Join-Path $env:USERPROFILE '.config'
$Deploy    = [ordered]@{                       # repo path -> destination folder
    'git-bash\.bashrc'                  = $env:USERPROFILE
    'oh-my-posh\Oh-my-posh-config.json' = $env:USERPROFILE
    'starship\starship.toml'            = $ConfigDir
    'nvim'                              = $env:LOCALAPPDATA
    'alacritty'                         = $env:APPDATA
    'rustyfiles'                        = $env:APPDATA
}

# --- Helpers ---
$Skipped = @()
function Log($Message, $Color = 'Cyan') { Write-Host $Message -ForegroundColor $Color }

# Run a native command (git, reg...) and throw if it exits with a non-zero code.
function Exec([scriptblock]$Command) {
    & $Command
    if ($LASTEXITCODE) { throw "Command failed (exit $LASTEXITCODE): $Command" }
}

# Optional step: on failure, warn and continue instead of stopping the whole script.
function Optional($Name, [scriptblock]$Body) {
    Log "== $Name"
    try { & $Body; Log "OK: $Name" Green }
    catch { Log "SKIPPED: $Name - $($_.Exception.Message)" Yellow; $script:Skipped += $Name }
}

trap { Log "FAILED: $_" Red; break }

# --- 1. Scoop ---
# Needed to run Scoop's .ps1 shims. Ignore the warning if a stricter scope overrides it.
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser -Force -ErrorAction SilentlyContinue
if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
    Log '== Installing Scoop'
    $installer = Join-Path $env:TEMP 'install-scoop.ps1'
    Invoke-RestMethod 'https://get.scoop.sh' -OutFile $installer
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($isAdmin) { & $installer -RunAsAdmin } else { & $installer }
    Remove-Item $installer
    $env:PATH = "$ScoopDir\shims;$env:PATH"
    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) { throw 'Scoop installation failed.' }
}

# --- 2. Apps (Git first: buckets are Git repos). Scoop skips apps that are already installed. ---
Log '== Installing apps'
scoop install git
$buckets = @((scoop bucket list).Name)
foreach ($b in 'extras', 'nerd-fonts') { if ($b -notin $buckets) { scoop bucket add $b } }
scoop update
scoop install @Apps

# Scoop does not report failures reliably, so check that every app folder exists.
$AppNames = @('git') + ($Apps | ForEach-Object { ($_ -split '/')[-1] })
$missing  = $AppNames | Where-Object { -not (Test-Path "$ScoopDir\apps\$_\current") }
if ($missing) { throw "Scoop could not install: $($missing -join ', ')" }

Optional 'Context menu entries' {
    foreach ($app in $AppNames) {
        $reg = "$ScoopDir\apps\$app\current\install-context.reg"
        if ($app -ne 'git' -and (Test-Path $reg)) { Exec { reg import $reg } }
    }
}

Optional 'Alacritty (winget)' {
    if (Test-Path "$env:ProgramFiles\Alacritty\alacritty.exe") { return }
    Exec { winget install --id Alacritty.Alacritty -e --silent --accept-source-agreements --accept-package-agreements }
}

Optional 'RustyFiles' {
    if (Test-Path "$env:LOCALAPPDATA\rustyfiles\current\rustyfiles.exe") { return }
    $setup = Join-Path $env:TEMP 'rustyfiles-setup.exe'
    Invoke-WebRequest $RustyUrl -OutFile $setup -UseBasicParsing
    $p = Start-Process $setup '--silent' -Wait -PassThru   # Velopack installer, per-user, no admin
    Remove-Item $setup
    if ($p.ExitCode) { throw "installer exit code $($p.ExitCode)" }
}

# --- 3. Internet Download Manager ---
Optional 'Internet Download Manager' {
    if (Test-Path "${env:ProgramFiles(x86)}\Internet Download Manager\IDMan.exe") { return }
    $setup = Join-Path $env:TEMP 'idm_setup.exe'
    Invoke-WebRequest $IdmUrl -OutFile $setup -UseBasicParsing
    $p = Start-Process $setup '/S' -Wait -PassThru
    Remove-Item $setup
    if ($p.ExitCode) { throw "installer exit code $($p.ExitCode)" }
}

# --- 4. Unikey (+ start with Windows) ---
Optional 'Unikey' {
    $find = { Get-ChildItem $UnikeyDir -Recurse -Filter 'UniKeyNT.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 }
    $exe  = & $find
    if (-not $exe) {
        $zip = Join-Path $env:TEMP 'unikey.zip'
        Invoke-WebRequest $UnikeyUrl -OutFile $zip -UseBasicParsing
        Expand-Archive $zip $UnikeyDir -Force
        Remove-Item $zip
        $exe = & $find
        if (-not $exe) { throw 'UniKeyNT.exe not found in the downloaded zip' }
    }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut("$([Environment]::GetFolderPath('Startup'))\Unikey.lnk")
    $lnk.TargetPath = $exe.FullName
    $lnk.Save()
    if (-not (Get-Process UniKeyNT -ErrorAction SilentlyContinue)) { Start-Process $exe.FullName }
}

# --- 5. Git config ---
Log '== Git config'
foreach ($key in 'user.name', 'user.email') {
    if (-not (git config --global $key)) {
        do { $value = Read-Host "Git $key" } until ($value)
        Exec { git config --global $key $value }
    }
}
Exec { git config --global init.defaultBranch main }
# --% passes the rest verbatim, so the inner quotes survive on both PowerShell 5.1 and 7.
Exec {
    git config --global alias.acp --% "!f() { git add . && git commit -m \"$1\" && git push; }; f"
}

# --- 6. Clone the settings repo and deploy configs ---
Log '== Deploying configs'
if (-not (Test-Path "$RepoPath\.git")) { Exec { git clone --depth 1 $RepoUrl $RepoPath } }
New-Item $ConfigDir -ItemType Directory -Force | Out-Null
foreach ($src in $Deploy.Keys) {
    Copy-Item "$RepoPath\$src" $Deploy[$src] -Recurse -Force
    Log "  $src -> $($Deploy[$src])"
}
# RustyFiles dock pins hold absolute paths: point them at this user's profile.
# WriteAllText writes UTF-8 without BOM (a BOM breaks the JSON parser).
$pins = "$env:APPDATA\rustyfiles\dock-pins.json"
$json = (Get-Content $pins -Raw) -replace 'C:\\\\Users\\\\Admin', ($env:USERPROFILE -replace '\\', '\\')
[IO.File]::WriteAllText($pins, $json)

# --- 7. Summary ---
$summary = @($Deploy.Keys | ForEach-Object { "$_ -> $($Deploy[$_])" }) + "Unikey -> $UnikeyDir"
$summaryFile = Join-Path ([Environment]::GetFolderPath('Desktop')) 'setup_config_locations.txt'
$summary | Set-Content $summaryFile -Encoding UTF8

if ($Skipped) { Log "Done, but these optional steps were skipped: $($Skipped -join ', ')" Yellow }
else          { Log 'All done.' Green }
Log "Config locations saved to $summaryFile. Restart your terminal to apply the changes."
