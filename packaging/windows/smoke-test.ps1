# Installs the built MSI and checks that it works: run by windows-build.yml on a throwaway GitHub runner.
# It installs and uninstalls digib00age, so it refuses to run anywhere else.
#
#   1. installs the previous public release, gives it a library, a setting and a reading place;
#   2. installs the new MSI over the top and checks all three are still there;
#   3. checks the version, the channel, the web pages and every file they load;
#   4. uninstalls, deletes the folder and does the same checks on a fresh install.
param(
    [Parameter(Mandatory = $true)][string]$Msi,
    [Parameter(Mandatory = $true)][string]$PreviousMsi,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][ValidateSet("beta", "final")][string]$Channel
)

$ErrorActionPreference = "Stop"
if (-not $env:GITHUB_ACTIONS) { throw "smoke-test.ps1 installs digib00age: it only runs on a GitHub runner." }

$install = "$env:SystemDrive\digib00age"
$work = Join-Path $env:RUNNER_TEMP "smoke"
$comics = Join-Path $work "comics"
$base = "http://127.0.0.1:9800"
New-Item -ItemType Directory -Force $comics | Out-Null

function Assert($condition, $message) {
    if (-not $condition) { throw "FAILED: $message" }
    Write-Host "ok: $message"
}

function Invoke-Msi($verb, $file) {
    $log = Join-Path $work "msi-$verb-$([IO.Path]::GetFileNameWithoutExtension($file)).log"
    $p = Start-Process msiexec.exe -ArgumentList "/$verb `"$file`" /qn /l*v `"$log`"" -Wait -PassThru
    Assert ($p.ExitCode -eq 0) "msiexec /$verb $([IO.Path]::GetFileName($file)) exit code $($p.ExitCode)"
}

function Start-Server {
    $exe = Join-Path $install "digib00age-server.exe"
    Assert (Test-Path $exe) "the server program is installed in $install"
    $p = Start-Process $exe -WorkingDirectory $install -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $work "server.out") -RedirectStandardError (Join-Path $work "server.err")
    foreach ($i in 1..60) {
        Start-Sleep -Seconds 1
        if ($p.HasExited) { break }
        try { Invoke-RestMethod "$base/api/ping" -TimeoutSec 2 | Out-Null; return $p } catch {}
    }
    Get-Content (Join-Path $work "server.out"), (Join-Path $work "server.err") | Write-Host
    throw "FAILED: the server didn't answer within 60 seconds"
}

function Stop-Server($p) {
    Stop-Process -Id $p.Id -Force
    $p.WaitForExit()
}

function Get-ReadingPlace {
    python -c "import sqlite3,sys; print(sqlite3.connect(sys.argv[1]).execute('select status, current_page from reading_progress where issue_id=1').fetchone())" (Join-Path $install "backend\digib00age.db")
}

function Test-Pages {
    $seen = @{}
    foreach ($page in "/", "/admin", "/editor", "/guide", "/guide/installing", "/guide/desktop-reader") {
        $html = (Invoke-WebRequest "$base$page").Content
        Assert ($html.Length -gt 500) "page $page loads"
        foreach ($m in [regex]::Matches($html, '(?:src|href)="(/static/[^"]+|/sw\.js|/manifest\.json)"')) {
            $seen[$m.Groups[1].Value] = $true
        }
    }
    $assets = @($seen.Keys)
    foreach ($asset in $assets) {
        $response = Invoke-WebRequest "$base$asset"
        Assert ($response.StatusCode -eq 200) "file $asset loads"
        if ($asset -match '\.css') {
            foreach ($m in [regex]::Matches([string]$response.Content, 'url\([''"]?([^''")]+\.(?:woff2?|ttf|png|svg))')) {
                $url = [Uri]::new([Uri]"$base$asset", $m.Groups[1].Value)
                Assert ((Invoke-WebRequest $url).StatusCode -eq 200) "file $($url.AbsolutePath) loads"
            }
        }
    }
    Assert ($assets.Count -gt 5) "the pages name their scripts and styles ($($assets.Count) files)"
}

function Test-Version {
    Assert ((Invoke-RestMethod "$base/api/ping").version -eq $Version) "the server says it is $Version"
    $installed = (Invoke-RestMethod "$base/api/admin/updates").installed
    Assert ($installed.version -eq $Version -and $installed.channel -eq $Channel) "Admin > Updates shows $Version $Channel"
}

function Add-Library {
    Invoke-RestMethod "$base/api/admin/config" -Method Post -ContentType "application/json" `
        -Body (@{ library_roots = @($comics); log_size_limit_mb = 7 } | ConvertTo-Json) | Out-Null
    Invoke-RestMethod "$base/api/scan" -Method Post | Out-Null
    foreach ($i in 1..60) {
        Start-Sleep -Seconds 1
        $status = Invoke-RestMethod "$base/api/scan/status"
        if (-not $status.running) { break }
    }
    Assert (-not $status.running -and $status.new_files -eq 3) "the scan found the 3 test comics ($($status.new_files))"
}

# Three small comics with ComicInfo.xml.
$maker = @'
import io, sys, zipfile
from PIL import Image
for n in (1, 2, 3):
    with zipfile.ZipFile(f"{sys.argv[1]}/Smoke Test {n:03}.cbz", "w") as z:
        z.writestr("ComicInfo.xml", f"<ComicInfo><Series>Smoke Test</Series><Number>{n}</Number></ComicInfo>")
        for page in range(4):
            data = io.BytesIO()
            Image.new("RGB", (400, 600), (60 * page, 40 * n, 90)).save(data, "JPEG")
            z.writestr(f"{page:03}.jpg", data.getvalue())
'@
$maker | Set-Content (Join-Path $work "make_comics.py")
python (Join-Path $work "make_comics.py") $comics

Write-Host "=== Upgrade from the previous release ==="
Invoke-Msi "i" $PreviousMsi
$server = Start-Server
Add-Library
Invoke-RestMethod "$base/api/progress/1" -Method Post -ContentType "application/json" `
    -Body '{"status":"reading","current_page":2}' | Out-Null
Stop-Server $server
$before = Get-ReadingPlace

Invoke-Msi "i" $Msi
$config = Get-Content (Join-Path $install "config.json") -Raw | ConvertFrom-Json
Assert ($config.library_roots -contains $comics -and $config.log_size_limit_mb -eq 7) "settings are kept by the upgrade"
# An upgrade must leave the same program files a fresh install would. Windows Installer keeps a file
# whose version number is the same or higher than the new one, so compare every file with the new MSI's own. That is
# harmless for these two libraries only, which newer releases keep compatible; anything else left behind
# (a Python file above all) can stop the server starting.
$keepable = "MSVCP140.dll", "sqlite3.dll"
$image = Join-Path $work "image"
$p = Start-Process msiexec.exe -ArgumentList "/a `"$Msi`" /qn TARGETDIR=`"$image`"" -Wait -PassThru
Assert ($p.ExitCode -eq 0) "the new MSI unpacks"
$root = (Get-ChildItem $image -Recurse -Filter digib00age-server.exe).Directory.FullName
$differ = @()
foreach ($file in Get-ChildItem $root -Recurse -File) {
    $relative = $file.FullName.Substring($root.Length + 1)
    $there = Join-Path $install $relative
    if ($relative -eq "config.json") { continue }
    if (-not (Test-Path -LiteralPath $there)) { $differ += "$relative (missing)"; continue }
    if ((Get-FileHash -LiteralPath $there).Hash -eq (Get-FileHash -LiteralPath $file.FullName).Hash) { continue }
    $old = (Get-Item -LiteralPath $there).VersionInfo.FileVersionRaw
    $new = $file.VersionInfo.FileVersionRaw
    if ($keepable -contains $file.Name -and $old -ge $new) {
        Write-Host "note: $relative from the previous release is kept ($old, this MSI has $new)"
    }
    else { $differ += "$relative ($old installed, $new in this MSI)" }
}
Assert ($differ.Count -eq 0) "the upgrade left every program file as it should ($($differ.Count) wrong: $(($differ | Select-Object -First 8) -join '; '))"
$server = Start-Server
Test-Version
Assert (@(Invoke-RestMethod "$base/api/library").Count -ge 1) "the library is kept by the upgrade"
Assert ((Get-ReadingPlace) -eq $before -and $before -match "reading") "the reading place is kept by the upgrade ($before)"
Test-Pages
Stop-Server $server

Write-Host "=== Fresh install ==="
Invoke-Msi "x" $Msi
Remove-Item -Recurse -Force $install
Remove-Item -Recurse -Force HKCU:\Software\digib00age -ErrorAction SilentlyContinue
Invoke-Msi "i" $Msi
$server = Start-Server
Test-Version
Add-Library
Test-Pages
Stop-Server $server
Invoke-Msi "x" $Msi
Write-Host "All smoke tests passed."
