param([switch]$Store)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location "$PSScriptRoot/../.."
$version = ([xml](Get-Content apps/windows/Tide.csproj -Raw)).Project.PropertyGroup.Version
$edition = if ($Store) { 'Trial' } else { 'Community' }
$dir = "dist/Tide-$version-Windows-x64-$edition"
if (Test-Path $dir) { throw "Output directory already exists. Move $dir before rebuilding." }
cargo rustc --profile windows --locked --lib --crate-type cdylib
dotnet publish apps/windows/Tide.csproj -c Release "-p:TideStore=$Store" -o $dir
Copy-Item target/windows/tide_engine.dll, LICENSE, apps/windows/Privacy.txt $dir
Copy-Item "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html" $dir
python scripts/notices.py --windows > "$dir/Third-Party-Notices.txt"
$deps = Get-Content apps/windows/obj/project.assets.json -Raw | ConvertFrom-Json -AsHashtable
$nuget = ($deps.packageFolders.Keys | Select-Object -First 1)
foreach ($package in 'microsoft.netcore.app.runtime.win-x64','microsoft.windowsdesktop.app.runtime.win-x64') {
    $lib = $deps.libraries.Keys | Where-Object { $_ -like "$package/*" } | Select-Object -First 1
    $base = if ($lib) { Join-Path $nuget $deps.libraries[$lib].path } else {
        (Get-ChildItem "$nuget/$package" -Directory | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1).FullName
    }
    $notices = Get-ChildItem $base -File | Where-Object { $_.Name -match '^(LICENSE|THIRD-PARTY-NOTICES)' }
    if (!$notices) { throw "Missing runtime notices for $package" }
    foreach ($notice in $notices) { Copy-Item $notice.FullName "$dir/$package-$($notice.Name)" }
}
$testArgs = if ($Store) { '--smoke-test --trial' } else { '--smoke-test' }
$process = Start-Process "$dir/Tide.exe" -ArgumentList $testArgs -PassThru
if (!$process.WaitForExit(90000)) { $process.Kill(); throw "Windows smoke test timed out" }
if ($process.ExitCode -ne 0) {
    if (Test-Path smoke-error.txt) { Get-Content smoke-error.txt }
    throw "Windows smoke test returned $($process.ExitCode)"
}
if (!(Test-Path Tide-Windows.png)) { throw "Missing UI capture" }
Compress-Archive -Path $dir -DestinationPath "$dir.zip" -Force
Write-Output "Verified $dir.zip"
