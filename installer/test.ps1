$ErrorActionPreference="Stop"
$exe=Join-Path (Split-Path $PSScriptRoot) "AuctionDB-Forever.exe"
$type=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe)).GetType('Swap')
$method=$type.GetMethod('Install',[Reflection.BindingFlags]'NonPublic,Static')
$root=Join-Path ([IO.Path]::GetTempPath()) ("AHDBTest-"+[guid]::NewGuid().ToString("N")+"\_forever_")
$dest=Join-Path $root 'Interface\AddOns\AuctionDB'
New-Item -ItemType Directory -Path "$root\Interface\AddOns","$root\WTF" -Force |Out-Null
New-Item -ItemType File -Path "$root\Wow.exe"|Out-Null
Set-Content "$root\WTF\AuctionDB.lua" "price history"
if ($null -ne $method.Invoke($null,[object[]]@([string]$root))) {throw 'unexpected backup'}
Set-Content "$dest\old.txt" "original"
$backup=$method.Invoke($null,[object[]]@([string]$root))
if ((Get-Content "$backup\old.txt") -ne 'original' -or (Test-Path "$dest\old.txt")) {throw 'backup failed'}
if ((Get-Content "$root\WTF\AuctionDB.lua") -ne 'price history') {throw 'history changed'}
foreach($file in Get-ChildItem "$PSScriptRoot\..\AuctionDB\*.lua") {
 if ((Get-FileHash $file.FullName).Hash -ne (Get-FileHash (Join-Path $dest $file.Name)).Hash) {throw 'payload mismatch'}
}
Rename-Item "$dest\AuctionDB.toc" 'unknown.txt'
try { $method.Invoke($null,[object[]]@([string]$root));throw 'unexpected overwrite' } catch { if ($_.Exception.Message -notmatch 'Unrecognized') {throw} }
if (!(Test-Path "$dest\unknown.txt")) {throw 'unknown folder changed'}
Write-Output "Fresh install, replacement, original backup, saved data, payload and refusal tests passed."

