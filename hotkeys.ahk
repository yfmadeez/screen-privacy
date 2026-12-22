#Requires AutoHotkey v2.0
#SingleInstance Force
; Screen Privacy - hotkeys and on-screen badge (AutoHotkey v2)
; Hotkeys and badge settings come from config.ini. Double-click this file to reload after changes.

global Dir := A_ScriptDir
global StateFile := Dir "\badge-position.ini"
global Cfg := ReadConfig(Dir "\config.ini")
global ShowBadge := CfgGet("Indicator", "1") = "1"
global StandbyMode := CfgGet("Standby", "1") = "1"
global MonitorName := CfgGet("Monitor", "Primary")
global DarkBright := Integer(CfgGet("DarkBrightness", "0"))
global CheckMs := 1000 * Integer(CfgGet("CheckSeconds", "5"))
global IsDark := false
global Dismissed := false

if !FileExist(Dir "\ControlMyMonitor.exe") {
    MsgBox("ControlMyMonitor.exe was not found in:`n" Dir "`n`nRun install.bat in this folder first.", "Screen Privacy", "Icon!")
    ExitApp
}

; ---------- hotkeys ----------
Hotkey(ToAhkKey(CfgGet("HotkeyDark", "Ctrl+Alt+F")), GoDark)
Hotkey(ToAhkKey(CfgGet("HotkeyOn", "Ctrl+Alt+O")), GoOn)

; ---------- badge: small, always on top, draggable, with a close (x) ----------
global Badge := Gui("+AlwaysOnTop -Caption +ToolWindow")
Badge.BackColor := "B00020"
Badge.MarginX := 10, Badge.MarginY := 6
Badge.SetFont("s10 bold cWhite", "Segoe UI")
global BadgeLabel := Badge.AddText("", "● " CfgGet("IndicatorText", "SCREEN DARK"))
BadgeLabel.OnEvent("Click", (*) => PostMessage(0xA1, 2, 0, , "ahk_id " Badge.Hwnd))  ; drag
; Same spot, shown instead of the first one while the keyboard and mouse here are blocked
global BadgeLabelBlocked := Badge.AddText("xp yp Hidden", "● " CfgGet("IndicatorText", "SCREEN DARK") " + INPUT BLOCKED")
BadgeLabelBlocked.OnEvent("Click", (*) => PostMessage(0xA1, 2, 0, , "ahk_id " Badge.Hwnd))
Badge.SetFont("s10 norm cWhite", "Segoe UI")
global BadgeClose := Badge.AddText("x+12 yp", "✕")
BadgeClose.OnEvent("Click", DismissBadge)
BadgeLabel.GetPos(&lx, , &lw), BadgeClose.Move(lx + lw + 12)
OnMessage(0x232, SaveBadgePos)   ; WM_EXITSIZEMOVE: remember where it was dragged

; ---------- tray menu ----------
A_IconTip := "Screen privacy: checking..."
A_TrayMenu.Add()
A_TrayMenu.Add("Go dark", (*) => GoDark())
A_TrayMenu.Add("Screen on", (*) => GoOn())
A_TrayMenu.Add("Block/unblock keyboard and mouse here", ToggleBlock)
A_TrayMenu.Add("Show badge", ShowBadgeAgain)
A_TrayMenu.Add("Reset badge position", ResetBadgePos)

SetTimer(CheckMonitor, CheckMs)
CheckMonitor()

GoDark(*) {
    Run('cmd /c "' Dir '\Screen OFF.bat"', Dir, "Hide")
    SetState(true)
    SetTimer(CheckSoon, -4000)
}
GoOn(*) {
    Run('cmd /c "' Dir '\Screen ON.bat"', Dir, "Hide")
    SetState(false)
    SetTimer(CheckSoon, -4000)
}

; A one-time check. Its own function, because reusing CheckMonitor would end the regular checks.
CheckSoon() => CheckMonitor()

ToggleBlock(*) {
    if FileExist(Dir "\block.flag")
        FileDelete(Dir "\block.flag")
    else {
        FileAppend("1", Dir "\block.flag")
        Run('cmd /c "' Dir '\block-input.bat"', Dir, "Hide")
    }
    SetTimer(CheckSoon, -4000)
}

; block-input.ps1 keeps this event alive only while it is really blocking
IsBlocked() {
    h := DllCall("OpenEvent", "UInt", 0x100000, "Int", 0, "Str", "Local\ScreenPrivacyInputBlocked", "Ptr")
    if h
        DllCall("CloseHandle", "Ptr", h)
    return h != 0
}

CheckMonitor() {
    ; Only our own dark mode counts: if it wasn't turned on (no dark.flag), the monitor being
    ; off is just Windows' normal display sleep, so no badge (and no need to ask the monitor).
    if !FileExist(Dir "\dark.flag") {
        SetState(false)
        return
    }
    cmm := '"' Dir '\ControlMyMonitor.exe" /GetValue "' MonitorName '" '
    if StandbyMode {
        ; VCP D6 = power mode: 1 = on, anything else (standby/off/no answer) = dark
        SetState(RunWait(cmm "D6", Dir, "Hide") != 1)
    } else {
        SetState(RunWait(cmm "10", Dir, "Hide") <= DarkBright)
    }
}

SetState(dark) {
    global IsDark, Dismissed
    if (dark && !IsDark)
        Dismissed := false          ; a new dark period shows the badge again
    IsDark := dark
    blocked := IsBlocked()
    A_IconTip := (dark ? "Screen privacy: monitor is DARK" : "Screen privacy: monitor is ON") (blocked ? ", input blocked" : "")
    if (blocked != BadgeLabelBlocked.Visible) {
        BadgeLabelBlocked.Visible := blocked, BadgeLabel.Visible := !blocked
        (blocked ? BadgeLabelBlocked : BadgeLabel).GetPos(&lx, , &lw)
        BadgeClose.Move(lx + lw + 12)
        Badge.Hide()        ; shown again below, in its new size
    }
    if (ShowBadge && dark && !Dismissed) {
        ShowBadgeAt()
        ; the taskbar and other topmost windows can cover it, so bring it back on top
        DllCall("SetWindowPos", "Ptr", Badge.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    } else
        Badge.Hide()
}

ShowBadgeAt() {
    if WinExist("ahk_id " Badge.Hwnd) && DllCall("IsWindowVisible", "Ptr", Badge.Hwnd)
        return
    Badge.Show("Hide AutoSize")
    Badge.GetPos(, , &w, &h)
    x := IniRead(StateFile, "Badge", "X", "")
    y := IniRead(StateFile, "Badge", "Y", "")
    if (x != "" && y != "")
        ClampToWorkArea(&x, &y, w, h)
    if (x = "" || y = "" || !OnScreen(x, y)) {
        MonitorGetWorkArea(MonitorGetPrimary(), &l, &t, &r, &b)
        pos := CfgGet("IndicatorPosition", "bottom-left")
        x := InStr(pos, "left") ? l + 12 : InStr(pos, "right") ? r - w - 12 : l + (r - l - w) // 2
        y := InStr(pos, "top") ? t + 12 : b - h - 12
    }
    Badge.Show("NoActivate x" x " y" y)
}

DismissBadge(*) {
    global Dismissed
    Dismissed := true
    Badge.Hide()
}

ShowBadgeAgain(*) {
    global Dismissed
    Dismissed := false
    SetState(IsDark)
}

SaveBadgePos(wParam, lParam, msg, hwnd) {
    if (hwnd != Badge.Hwnd)
        return
    Badge.GetPos(&x, &y, &w, &h)
    ClampToWorkArea(&x, &y, w, h)
    Badge.Move(x, y)
    IniWrite(x, StateFile, "Badge", "X")
    IniWrite(y, StateFile, "Badge", "Y")
}

ResetBadgePos(*) {
    if FileExist(StateFile)
        FileDelete(StateFile)
    Badge.Hide()
    SetState(IsDark)
}

; Keep the badge fully inside the usable screen area of the monitor it is on (never on the taskbar)
ClampToWorkArea(&x, &y, w, h) {
    x := Integer(x), y := Integer(y)
    best := MonitorGetPrimary()
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &ml, &mt, &mr, &mb)
        if (x + w // 2 >= ml && x + w // 2 < mr && y + h // 2 >= mt && y + h // 2 < mb)
            best := A_Index
    }
    MonitorGetWorkArea(best, &l, &t, &r, &b)
    x := Max(l, Min(x, r - w))
    y := Max(t, Min(y, b - h))
}

OnScreen(x, y) {
    Loop MonitorGetCount() {
        MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        if (x >= l && x < r && y >= t && y < b)
            return true
    }
    return false
}

; "Ctrl+Alt+F" -> "^!f"
ToAhkKey(s) {
    mods := Map("ctrl", "^", "control", "^", "alt", "!", "shift", "+", "win", "#")
    out := "", parts := StrSplit(s, "+", " ")
    for i, p in parts
        out .= (i < parts.Length && mods.Has(StrLower(p))) ? mods[StrLower(p)] : StrLower(p)
    return out
}

CfgGet(key, def) => Cfg.Has(key) && Cfg[key] != "" ? Cfg[key] : def

ReadConfig(path) {
    m := Map()
    if !FileExist(path)
        return m
    Loop Read, path {
        line := Trim(A_LoopReadLine)
        if (line = "" || SubStr(line, 1, 1) = ";" || !InStr(line, "="))
            continue
        parts := StrSplit(line, "=", , 2)
        m[Trim(parts[1])] := Trim(parts[2])
    }
    return m
}
