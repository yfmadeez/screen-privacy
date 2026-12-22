<#
  Screen Privacy - Remote Mic. The tray app on the computer you control. Start it with remote-mic.vbs.
  It shows mic\receive.html in a WebView2 window (the Edge engine built into Windows), which receives
  the sound and plays it into the virtual cable.
  Options:  -Hidden       start in the tray without opening the window
            -DataDir      where the window keeps its settings (for tests)
            -BrowserArgs  extra WebView2 options (for tests)
#>
param([switch]$Hidden, [string]$DataDir = "$env:LOCALAPPDATA\ScreenPrivacy\RemoteMic", [string]$BrowserArgs = '')
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$lib = Join-Path $dir 'webview2'

# Only one copy runs. Opening it again shows the window of the first one.
$first = $false
$mutex = New-Object Threading.Mutex($true, 'Local\ScreenPrivacyRemoteMic', [ref]$first)
$showSignal = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'Local\ScreenPrivacyRemoteMicShow')
if (-not $first) {
    if (-not $Hidden) { [void]$showSignal.Set() }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
function Show-Problem($text) { [void][Windows.Forms.MessageBox]::Show($text, 'Remote Mic', 'OK', 'Warning') }

if (-not (Test-Path (Join-Path $lib 'Microsoft.Web.WebView2.WinForms.dll'))) {
    Show-Problem "Remote Mic is not installed yet. Run install-mic.bat in this folder first:`n$dir"
    exit 1
}
Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.WinForms.dll')
[Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($lib)

$cfg = @{}
Get-Content (Join-Path $dir 'config.ini') | Where-Object { $_ -match '^\s*[^;#\s][^=]*=' } | ForEach-Object {
    $k, $v = $_ -split '=', 2; $cfg[$k.Trim()] = $v.Trim()
}
$query = foreach ($p in @(@('page', 'MicPage'), @('server', 'MicServer'), @('stun', 'MicStun'))) {
    if ($cfg[$p[1]]) { "$($p[0])=$([Uri]::EscapeDataString($cfg[$p[1]]))" }
}
# .example names never exist on the internet, so this address can only mean the local folder.
$site  = 'remote-mic.example'
$start = "https://$site/receive.html?$($query -join '&')"

# ---------- tray icon: a dot that shows the state ----------
function New-DotIcon($color) {
    $bmp = New-Object Drawing.Bitmap 16, 16
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $brush = New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml($color))
    $g.FillEllipse($brush, 0, 0, 15, 15)
    $g.FillRectangle([Drawing.Brushes]::White, 6, 3, 4, 6)    # a simple microphone
    $g.FillRectangle([Drawing.Brushes]::White, 5, 11, 6, 1)
    $g.FillRectangle([Drawing.Brushes]::White, 7, 9, 2, 3)
    $g.Dispose()
    return [Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$icons = @{ live = New-DotIcon '#188038'; off = New-DotIcon '#5F6368'; busy = New-DotIcon '#F29900'; error = New-DotIcon '#C5221F' }

$form = New-Object Windows.Forms.Form
$form.Text = 'Remote Mic'
$form.Icon = $icons.off
$form.AutoScaleMode = 'Dpi'
$form.ClientSize = New-Object Drawing.Size 460, 740
$form.StartPosition = 'CenterScreen'

$tray = New-Object Windows.Forms.NotifyIcon
$tray.Icon = $icons.off
$tray.Text = 'Remote Mic'
$tray.Visible = $true

$script:quitting = $false
function Show-Window {
    $form.ShowInTaskbar = $true
    $form.Opacity = 1
    $form.Show()
    $form.WindowState = 'Normal'
    $form.Activate()
}
function Close-App {
    $script:quitting = $true
    $form.Close()
}
$menu = New-Object Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Open', $null, { Show-Window })
[void]$menu.Items.Add('Quit', $null, { Close-App })
$tray.ContextMenuStrip = $menu
$tray.add_MouseClick({ if ($_.Button -eq 'Left') { Show-Window } })

# Closing the window keeps the mic working; Quit in the tray menu ends it.
$form.add_FormClosing({
    if ($_.CloseReason -eq 'UserClosing' -and -not $script:quitting) {
        $_.Cancel = $true
        $form.Hide()
    }
})

# ---------- the page ----------
$web = New-Object Microsoft.Web.WebView2.WinForms.WebView2
$web.Dock = 'Fill'
$props = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
$props.UserDataFolder = $DataDir
# Let the sound start without a click, and keep the page at full speed while its window is hidden.
$props.AdditionalBrowserArguments = "--autoplay-policy=no-user-gesture-required --disable-background-timer-throttling --disable-renderer-backgrounding --disable-backgrounding-occluded-windows $BrowserArgs"
$web.CreationProperties = $props
$form.Controls.Add($web)

$web.add_CoreWebView2InitializationCompleted({
    param($s, $e)
    if (-not $e.IsSuccess) {
        Show-Problem "Remote Mic could not start: $($e.InitializationException.Message)`n`nRun install-mic.bat again."
        Close-App
        return
    }
    $core = $web.CoreWebView2
    $core.Settings.AreDefaultContextMenusEnabled = $false
    $core.Settings.IsStatusBarEnabled = $false
    $core.SetVirtualHostNameToFolderMapping($site, (Join-Path $dir 'mic'), 'DenyCors')
    # The page needs one microphone permission to see the names of the sound devices.
    $core.add_PermissionRequested({
        param($s, $e)
        $ok = $e.PermissionKind -eq 'Microphone' -and ([Uri]$e.Uri).Host -eq $site
        $e.State = if ($ok) { 'Allow' } else { 'Deny' }
    })
    $core.add_WebMessageReceived({
        param($s, $e)
        $m = $e.TryGetWebMessageAsString() | ConvertFrom-Json
        $icon = $icons[$m.state]
        if ($icon) { $tray.Icon = $icon; $form.Icon = $icon }
        $text = "Remote Mic: $($m.text)"
        $tray.Text = $text.Substring(0, [Math]::Min(63, $text.Length))   # Windows allows 63 characters
    })
    # If the engine crashes, start over.
    $core.add_ProcessFailed({
        param($s, $e)
        if ($e.ProcessFailedKind -eq 'BrowserProcessExited') {
            $script:restart = $true
            Close-App
        } elseif ($e.ProcessFailedKind -eq 'RenderProcessExited') { $web.Reload() }
    })
    $web.Source = [Uri]$start
})

# When this computer is locked, the page drops the mic and makes a new link.
$script:restart = $false
$onSession = [Microsoft.Win32.SessionSwitchEventHandler] {
    param($s, $e)
    if ($e.Reason -eq 'SessionLock' -and $web.CoreWebView2) { $web.CoreWebView2.PostWebMessageAsString('locked') }
}
$form.add_Load({ [Microsoft.Win32.SystemEvents]::add_SessionSwitch($onSession) })

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 300
$timer.add_Tick({ if ($showSignal.WaitOne(0)) { Show-Window } })
$timer.Start()

# WebView2 only starts in a window that was shown once, so a hidden start shows it fully transparent.
if ($Hidden) {
    $form.Opacity = 0
    $form.ShowInTaskbar = $false
    $form.add_Shown({ if ($form.Opacity -eq 0) { $form.Hide() } })
}
[void]$web.EnsureCoreWebView2Async($null)
[Windows.Forms.Application]::Run($form)

[Microsoft.Win32.SystemEvents]::remove_SessionSwitch($onSession)
$tray.Visible = $false
$web.Dispose()
$mutex.ReleaseMutex()
$mutex.Dispose()
if ($script:restart) { Start-Process wscript.exe -ArgumentList "`"$dir\remote-mic.vbs`"", '-Hidden' }
