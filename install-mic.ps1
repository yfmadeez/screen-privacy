<#
  Screen Privacy - Remote Mic installer, for the computer you control. Run via install-mic.bat
  (double-click). Safe to run again any time. Nothing is installed where you sit.
  Options:  -Yes        answer "yes" to the download questions
            -SkipCable  don't look for or install VB-CABLE
#>
param([switch]$Yes, [switch]$SkipCable)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # the progress bar makes downloads many times slower
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$lib = Join-Path $dir 'webview2'
$tmp = Join-Path $env:TEMP 'screen-privacy-mic'

function Step($msg) { Write-Host ''; Write-Host "== $msg" -ForegroundColor Cyan }
function Ask($question) {
    Write-Host ">>> QUESTION: $question Type Y or N, then Enter." -ForegroundColor Yellow
    return $Yes -or (Read-Host '[Y/N]') -match '^[Yy]'
}
# Downloaded programs run only if they are signed by the company they should come from.
function Test-Signer($file, $company) {
    $sig = Get-AuthenticodeSignature $file
    return $sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match $company
}

if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory -Path $tmp | Out-Null

# Stop a running copy, so its files can be replaced
Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*\remote-mic.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

# ---------------------------------------------------------------------------
Step 'WebView2 (Microsoft)'
$version = '1.0.4402.50'
$sha256  = 'CE932A5FC2E49A050839434EEC3D31F8FF0B7CB8E2FFCC79CB541B256F4B1F2B'
if ((Get-Content (Join-Path $lib 'version.txt') -ErrorAction SilentlyContinue) -eq $version) {
    Write-Host 'Already here.'
} else {
    Write-Host 'Downloading from nuget.org ...'
    $zip = Join-Path $tmp 'webview2.zip'
    Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg" -OutFile $zip -UseBasicParsing
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $sha256) { throw 'The WebView2 download is damaged or was changed. Run install-mic.bat again.' }
    $pkg = Join-Path $tmp 'webview2'
    Expand-Archive $zip -DestinationPath $pkg
    $arch = switch ($env:PROCESSOR_ARCHITECTURE) { 'ARM64' { 'win-arm64' } 'x86' { 'win-x86' } default { 'win-x64' } }
    New-Item -ItemType Directory -Path $lib -Force | Out-Null
    Copy-Item "$pkg\lib\net462\Microsoft.Web.WebView2.Core.dll", "$pkg\lib\net462\Microsoft.Web.WebView2.WinForms.dll",
        "$pkg\runtimes\$arch\native\WebView2Loader.dll", "$pkg\LICENSE.txt" $lib -Force
    Set-Content (Join-Path $lib 'version.txt') $version
    Write-Host 'Done.'
}

# The WebView2 engine itself is part of Windows 11 and of nearly every Windows 10
$id = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$engine = foreach ($key in "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$id", "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$id", "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$id") {
    (Get-ItemProperty $key -ErrorAction SilentlyContinue).pv
}
if (-not ($engine | Where-Object { $_ -and $_ -ne '0.0.0.0' })) {
    if (-not (Ask 'Remote Mic needs the free Microsoft WebView2 Runtime. Download and install it from Microsoft now?')) { throw 'Remote Mic cannot run without it.' }
    $setup = Join-Path $tmp 'MicrosoftEdgeWebview2Setup.exe'
    Invoke-WebRequest 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $setup -UseBasicParsing
    if (-not (Test-Signer $setup 'Microsoft Corporation')) { throw 'The WebView2 Runtime download is not signed by Microsoft.' }
    Start-Process $setup -ArgumentList '/silent', '/install' -Wait
}

# ---------------------------------------------------------------------------
Step 'Start menu and automatic start'
$ws = New-Object -ComObject WScript.Shell
function New-MicShortcut($path, $extra) {
    $s = $ws.CreateShortcut($path)
    $s.TargetPath = "$env:WINDIR\System32\wscript.exe"
    $s.Arguments = "`"$dir\remote-mic.vbs`"$extra"
    $s.WorkingDirectory = $dir
    $s.IconLocation = "$env:WINDIR\System32\mmres.dll,5"
    $s.Save()
}
$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Screen Privacy'
New-Item -ItemType Directory -Path $startMenu -Force | Out-Null
New-MicShortcut (Join-Path $startMenu 'Remote Mic.lnk') ''
New-MicShortcut (Join-Path ([Environment]::GetFolderPath('Startup')) 'Screen privacy remote mic.lnk') ' -Hidden'
Write-Host 'Added "Remote Mic" to the Start menu. It also starts by itself, in the tray, when you sign in.'

# ---------------------------------------------------------------------------
$restart = $false
if (-not $SkipCable) {
    Step 'VB-CABLE (VB-Audio, donationware)'
    if (Get-CimInstance Win32_SoundDevice | Where-Object { $_.Name -match 'VB-Audio' }) {
        Write-Host 'Already installed.'
    } else {
        Write-Host 'Remote Mic needs a virtual cable that apps such as Slack can use as a microphone.'
        Write-Host 'VB-CABLE is free (donations welcome). Its own installer opens: click "Install Driver".'
        if (Ask 'Download and install VB-CABLE from vb-audio.com now?') {
            try {
                $zip = Join-Path $tmp 'vbcable.zip'
                Invoke-WebRequest 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip' -OutFile $zip -UseBasicParsing
                $cable = Join-Path $tmp 'vbcable'
                Expand-Archive $zip -DestinationPath $cable
                $setup = Join-Path $cable $(if ([Environment]::Is64BitOperatingSystem) { 'VBCABLE_Setup_x64.exe' } else { 'VBCABLE_Setup.exe' })
                if (-not (Test-Signer $setup 'Burel')) { throw 'the download is not signed by VB-Audio (Vincent Burel).' }
                Start-Process $setup -Verb RunAs -Wait
                $restart = $true
            } catch {
                Write-Host "Could not install VB-CABLE: $($_.Exception.Message)" -ForegroundColor Yellow
                Write-Host 'Install it yourself from https://vb-audio.com/Cable/ and restart the computer.' -ForegroundColor Yellow
            }
        } else {
            Write-Host 'Skipped. Apps cannot hear the mic until VB-CABLE is installed.' -ForegroundColor Yellow
        }
    }
}

Step 'Done'
if ($restart) {
    Write-Host 'Restart this computer to finish installing VB-CABLE. Remote Mic starts by itself after you sign in.' -ForegroundColor Yellow
    Write-Host 'After the restart, check that your normal speakers are still the output in Windows sound settings.'
} else {
    Start-Process wscript.exe -ArgumentList "`"$dir\remote-mic.vbs`""
}
Write-Host 'In Slack or any other app on this computer, choose "CABLE Output" as the microphone.'
