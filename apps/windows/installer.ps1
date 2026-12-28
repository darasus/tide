# Run after build.ps1 -Store in a clean x64 Windows runner.
param([switch]$Sign, [switch]$TestInstall)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location "$PSScriptRoot/../.."
$version = ([xml](Get-Content apps/windows/Tide.csproj -Raw)).Project.PropertyGroup.Version
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid installer version' }
$dir = (Resolve-Path "dist/Tide-$version-Windows-x64-Trial").Path
$dist = (Resolve-Path dist).Path
$msi = "$dist\Tide-$version-Windows-x64.msi"
$files = @(Get-ChildItem $dir -File)
if (Get-ChildItem $dir -Directory) { throw 'Unexpected subdirectory in app payload' }
if (!(Test-Path "$dir\Tide.exe") -or !(Test-Path "$dir\tide_engine.dll")) { throw 'Missing app files' }
if ($TestInstall -and $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Install test requires a disposable GitHub runner' }

function Sign-TideFile([string]$Path) {
    & $tool sign /fd SHA256 /tr http://timestamp.acs.microsoft.com /td SHA256 /dlib $dlib /dmdf "$dist\metadata.json" $Path
    & $tool verify /pa /all /tw $Path
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or !$signature.TimeStamperCertificate -or
        $signature.SignerCertificate.GetNameInfo('SimpleName', $false) -ne 'Darasus B.V.') {
        throw "Unexpected signature on $Path"
    }
    Write-Output "Verified timestamp and Darasus B.V. signature on $Path"
}
if ($Sign) {
    $releasePush = $env:GITHUB_EVENT_NAME -eq 'push' -and $env:GITHUB_WORKFLOW -eq 'Tide release' -and
        $env:GITHUB_WORKFLOW_REF -eq 'darasus/tide/.github/workflows/release.yml@refs/heads/main'
    if ($env:GITHUB_REPOSITORY -ne 'darasus/tide' -or $env:GITHUB_REF -ne 'refs/heads/main' -or
        ($env:GITHUB_EVENT_NAME -ne 'workflow_dispatch' -and !$releasePush)) {
        throw 'Only manual runs or Tide release pushes on main can sign'
    }
    $tool = (Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" |
        Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1).FullName
    if (!$tool) { throw 'Missing x64 Windows SDK SignTool' }
    $url = 'https://api.nuget.org/v3-flatcontainer/microsoft.trusted.signing.client/1.0.95/microsoft.trusted.signing.client.1.0.95.nupkg'
    Invoke-WebRequest $url -OutFile "$dist\client.zip"
    if ((Get-FileHash "$dist\client.zip").Hash -ne '3bfcf1e0a3cb42af1692f0a8ed45c15de070c2de86f28a59b2795d904d8a920f') {
        throw 'Artifact Signing client checksum mismatch'
    }
    Expand-Archive "$dist\client.zip" "$dist\client"
    $dlib = "$dist\client\bin\x64\Azure.CodeSigning.Dlib.dll"
    @{ Endpoint = 'https://neu.codesigning.azure.net'
       CodeSigningAccountName = 'moviestream-03045010'
       CertificateProfileName = 'tide-windows'
       CorrelationId = "tide-$env:GITHUB_RUN_ID-$env:GITHUB_RUN_ATTEMPT"
    } | ConvertTo-Json | Set-Content "$dist\metadata.json" -Encoding utf8NoBOM
    Sign-TideFile "$dir\tide_engine.dll"
    Sign-TideFile "$dir\Tide.exe"
}

$wix = Join-Path $env:WIX 'bin'
$payload = foreach ($file in $files) {
    if ($file.Name -eq 'Tide.exe') { continue }
    if ($file.Name -notmatch '^[\w.\-]+$') { throw "Unexpected file name $file" }
    '<File Source="$(var.Payload)\' + $file.Name + '" />'
}
@('<Include xmlns="http://schemas.microsoft.com/wix/2006/wi">', $payload, '</Include>') |
    ForEach-Object { $_ } | Set-Content "$dist\Payload.wxi" -Encoding utf8
$license = (Get-Content LICENSE) -join '\par '
"{\rtf1\ansi\fs20 $license}" | Set-Content "$dist\License.rtf" -Encoding ascii
& "$wix\candle.exe" -arch x64 "-dVersion=$version" "-dPayload=$dir" "-I$dist" -out "$dist\Tide.wixobj" apps/windows/Installer.wxs
& "$wix\light.exe" -ext WixUIExtension -out $msi "$dist\Tide.wixobj"
if ($Sign) { Sign-TideFile $msi }
if ($TestInstall) {
    function Invoke-TideMsi([string]$Action) {
        $log = "$dist\msi-$Action.log"
        $p = Start-Process msiexec.exe -ArgumentList "/$Action `"$msi`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
        if ($p.ExitCode -ne 0) {
            Select-String 'Return value 3' $log -Context 10,0
            throw "MSI $Action failed with $($p.ExitCode)"
        }
    }
    $install = "$env:ProgramFiles\Tide"
    if (Test-Path $install) { throw 'Tide is already installed' }
    Invoke-TideMsi i
    try {
        foreach ($file in $files) {
            if ((Get-FileHash $file.FullName).Hash -ne (Get-FileHash "$install\$($file.Name)").Hash) {
                throw "Installed $file does not match the packaged file"
            }
        }
        $app = Start-Process "$install\Tide.exe" -WorkingDirectory $dist -ArgumentList '--smoke-test --trial' -PassThru
        if (!$app.WaitForExit(90000)) { $app.Kill(); throw 'Installed app timed out' }
        if ($app.ExitCode -ne 0) {
            if (Test-Path "$dist\smoke-error.txt") { Get-Content "$dist\smoke-error.txt" }
            throw 'Installed trial failed its smoke test'
        }
    } finally { Invoke-TideMsi x }
    if (Test-Path "$install\Tide.exe") { throw 'Uninstall failed' }
    Write-Output 'Verified installed payload, trial smoke test and uninstall'
}
Get-FileHash $msi | Format-List
