$ErrorActionPreference="Stop"
$exe=Join-Path (Split-Path $PSScriptRoot) "AHDB-Reforged.exe"
$type=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe)).GetType('Swap')
$method=$type.GetMethod('Install',[Reflection.BindingFlags]'NonPublic,Static')
$root=Join-Path ([IO.Path]::GetTempPath()) ("AHDBTest-"+[guid]::NewGuid().ToString("N")+"\_forever_")
$dest=Join-Path $root 'Interface\AddOns\AHDBReforged'
New-Item -ItemType Directory -Path "$root\Interface\AddOns","$root\WTF" -Force |Out-Null
New-Item -ItemType File -Path "$root\Wow.exe"|Out-Null
Set-Content "$root\WTF\AHDBReforged.lua" "price history"
if ($method.Invoke($null,[object[]]@([string]$root)) -ne $false) {throw 'expected fresh install'}
if (Test-Path "$root\Interface\AHDBReforged Backups") {throw 'unexpected backup folder'}
Set-Content "$dest\old.txt" "original"
if ($method.Invoke($null,[object[]]@([string]$root)) -ne $true) {throw 'expected update'}
if (Test-Path "$dest\old.txt") {throw 'obsolete file remained'}
if (Test-Path "$root\Interface\AHDBReforged Backups") {throw 'unexpected backup folder'}
if ((Get-Content "$root\WTF\AHDBReforged.lua") -ne 'price history') {throw 'history changed'}
foreach($file in Get-ChildItem "$PSScriptRoot\..\AHDBReforged\*.lua") {
 if ((Get-FileHash $file.FullName).Hash -ne (Get-FileHash (Join-Path $dest $file.Name)).Hash) {throw 'payload mismatch'}
}
# Simulate an open handle (like WoW running): verify in-place update still succeeds.
Set-Content "$dest\Scan.lua" "stale scan"
Set-Content "$dest\obsolete.txt" "old"
$fs=[IO.File]::Open("$dest\AHDBReforged.blp",[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
try {
 if ($method.Invoke($null,[object[]]@([string]$root)) -ne $true) {throw 'expected live update'}
} finally {
 $fs.Close()
}
if (Test-Path "$dest\obsolete.txt") {throw 'in-place obsolete file remained'}
if ((Get-FileHash "$PSScriptRoot\..\AHDBReforged\Scan.lua").Hash -ne (Get-FileHash "$dest\Scan.lua").Hash) {throw 'in-place payload mismatch'}
Rename-Item "$dest\AHDBReforged.toc" 'unknown.txt'
try { $method.Invoke($null,[object[]]@([string]$root));throw 'unexpected overwrite' } catch { if ($_.Exception.Message -notmatch 'Unrecognized') {throw} }
if (!(Test-Path "$dest\unknown.txt")) {throw 'unknown folder changed'}
Write-Output "Fresh install, replacement, live in-place update, no backup folder, saved data, payload and refusal tests passed."

# Legacy upgrade and repeated install preserve newer data.
$legacy="$root\Interface\AddOns\AuctionDB"
$account="$root\WTF\Account\Test"
New-Item -ItemType Directory -Path $legacy,"$account\SavedVariables","$account\Realm\Char\SavedVariables" -Force | Out-Null
Set-Content "$legacy\AuctionDB.toc" '## Title: AHDB Reforged'
Set-Content "$account\SavedVariables\AuctionDB.lua" 'history'
Set-Content "$account\Realm\Char\SavedVariables\AuctionDB.lua.bak" 'character'
Rename-Item "$dest\unknown.txt" 'AHDBReforged.toc'
$null=$method.Invoke($null,[object[]]@([string]$root))
if ((Test-Path $legacy) -or !(Test-Path "$root\Interface\AHDBReforged-Backup-*\AuctionDB.toc")) {throw 'archive failed'}
if ((Get-Content "$account\SavedVariables\AHDBReforged.lua") -ne 'history') {throw 'account migration failed'}
if ((Get-Content "$account\Realm\Char\SavedVariables\AHDBReforged.lua.bak") -ne 'character') {throw 'character migration failed'}
Set-Content "$account\SavedVariables\AHDBReforged.lua" 'newer'
$null=$method.Invoke($null,[object[]]@([string]$root))
if ((Get-Content "$account\SavedVariables\AHDBReforged.lua") -ne 'newer') {throw 'new save overwritten'}
Write-Output 'Migration passed'
