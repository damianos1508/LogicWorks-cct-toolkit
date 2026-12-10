# lw-shot: Schaltung in LogicWorks oeffnen, Bildschirmfoto speichern, eigenes Fenster wieder schliessen
#   powershell -File lw-shot.ps1 <datei.cct> <bild.png> [-Wait 8] [-Keep]
#   -Fenster  nur das eigene LogicWorks-Fenster aufnehmen (PrintWindow), auch wenn es verdeckt ist.
#   -Menue "Simulation>Clear Unknowns",...  Menuebefehle nach -Wait ausfuehren (WM_COMMAND), danach -Wait2 Sekunden warten.
#   -Keep  LogicWorks offen lassen.  Schliessen beantwortet "Speichern?" mit Nein - die Datei bleibt unveraendert.
#   Bereits laufende LogicWorks-Fenster werden nicht angefasst.
param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$Png, [int]$Wait = 8, [switch]$Keep, [int]$ClosePid = 0, [switch]$Fenster, [string[]]$Menue = @(), [int]$Wait2 = 5)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class LwW {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint f);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern IntPtr GetMenu(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetSubMenu(IntPtr m, int i);
  [DllImport("user32.dll")] public static extern int GetMenuItemCount(IntPtr m);
  [DllImport("user32.dll")] public static extern uint GetMenuItemID(IntPtr m, int i);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetMenuString(IntPtr m, uint i, StringBuilder s, int n, uint f);
}
'@
function Get-Windows([int]$procId) {
  $list = New-Object System.Collections.ArrayList
  [LwW]::EnumWindows({ param($h, $l) $p = 0; [void][LwW]::GetWindowThreadProcessId($h, [ref]$p); if ($p -eq $procId -and [LwW]::IsWindowVisible($h)) { [void]$list.Add($h) }; $true }, [IntPtr]::Zero) | Out-Null
  return $list
}
function Close-Lw([int]$procId) {
  foreach ($h in Get-Windows $procId) { [void][LwW]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }   # WM_CLOSE
  for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 300
    if (-not (Get-Process -Id $procId -ErrorAction SilentlyContinue)) { return }
    foreach ($h in Get-Windows $procId) {
      [LwW]::EnumChildWindows($h, { param($c, $l) $sb = New-Object System.Text.StringBuilder 64; [void][LwW]::GetWindowText($c, $sb, 64)
        if ($sb.ToString() -match '^&?(Nein|No)$') { [void][LwW]::SendMessage($c, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero) }; $true }, [IntPtr]::Zero) | Out-Null   # BM_CLICK
    }
  }
}
if ($ClosePid) { Close-Lw $ClosePid; exit }
$full = (Resolve-Path $File).Path
$p = Start-Process "C:\Program Files (x86)\LogicWorks 4.0\Program\LogicWorks.exe" -ArgumentList "`"$full`"" -PassThru
Start-Sleep $Wait
$main = (Get-Process -Id $p.Id).MainWindowHandle; if (!$Fenster -and $main -ne [IntPtr]::Zero) { [void][LwW]::SetForegroundWindow($main); Start-Sleep -Milliseconds 500 }
# -Menue "Simulation>Clear Unknowns": Menuebefehl per WM_COMMAND an das eigene Fenster (kein Mausklick); Meldungsfenster mit OK bestaetigen
function Get-MenuText($m, $i) { $sb = New-Object System.Text.StringBuilder 128; [void][LwW]::GetMenuString($m, [uint32]$i, $sb, 128, 0x400); ($sb.ToString() -replace "&", "" -replace "	.*$", "").Trim() }
foreach ($mp in $Menue) { $teil = $mp -split ">"; $m = [LwW]::GetMenu($main); $id = $null
  for ($k = 0; $k -lt $teil.Count; $k++) { $n = [LwW]::GetMenuItemCount($m); $hit = $null
    for ($i = 0; $i -lt $n; $i++) { if ((Get-MenuText $m $i) -eq $teil[$k]) { $hit = $i; break } }
    if ($null -eq $hit) { "Menue nicht gefunden: $mp"; break }
    if ($k -lt $teil.Count - 1) { $m = [LwW]::GetSubMenu($m, $hit) } else { $id = [LwW]::GetMenuItemID($m, $hit) } }
  if ($null -ne $id) { [void][LwW]::PostMessage($main, 0x111, [IntPtr][int]$id, [IntPtr]::Zero); "Menue: $mp (ID $id)"; Start-Sleep 2
    foreach ($h in Get-Windows $p.Id) { if ($h -ne $main) { [LwW]::EnumChildWindows($h, { param($c, $l) $sb = New-Object System.Text.StringBuilder 64; [void][LwW]::GetWindowText($c, $sb, 64); if ($sb.ToString() -match "^&?OK$") { [void][LwW]::SendMessage($c, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero); "  Meldung mit OK bestaetigt" }; $true }, [IntPtr]::Zero) | Out-Null } } } }
if ($Menue.Count) { Start-Sleep $Wait2 }
if ($Fenster -and $main -ne [IntPtr]::Zero) {   # nur das LogicWorks-Fenster (auch wenn andere Fenster darueber liegen)
  [void][LwW]::ShowWindow($main, 3); Start-Sleep -Milliseconds 800   # maximieren (ohne Vordergrund)
  $r = New-Object LwW+RECT; [void][LwW]::GetWindowRect($main, [ref]$r)
  $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T); $g = [System.Drawing.Graphics]::FromImage($bmp)
  $hdc = $g.GetHdc(); [void][LwW]::PrintWindow($main, $hdc, 2); $g.ReleaseHdc($hdc)
} else {
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size) }
$bmp.Save($Png); $g.Dispose(); $bmp.Dispose()
"Titel: " + (Get-Process -Id $p.Id).MainWindowTitle
if ($Keep) { "LogicWorks bleibt offen (PID $($p.Id)); schliessen mit: lw-shot.ps1 -File x -Png x -ClosePid $($p.Id)" } else { Close-Lw $p.Id; "geschlossen" }
