# lw-click: Schaltung in LogicWorks oeffnen, Schalter/Tasten anklicken, nach jedem Schritt ein Bildschirmfoto
#   powershell -File lw-click.ps1 -File X.cct -Out <ordner> -Steps "name:x,y x,y;name2:x,y" [-Wait 8] [-Pause 5]
#   Jeder Schritt: Klicks nacheinander (Bildschirmkoordinaten wie im lw-shot-Bild), dann -Pause Sekunden warten
#   (der Takt muss weiterlaufen), dann <ordner>\<name>.png. Am Ende wird das eigene Fenster ohne Speichern geschlossen.
#   -Real: echte Mausklicks (Zeiger springt kurz hin und zurueck). Ohne -Real: PostMessage - LogicWorks schaltet
#   damit aber keine Schalter um (geprueft 2026-10-20), also fuer Schalter immer -Real verwenden.
#   -Keep: eigenes Fenster am Ende offen lassen. -AttachPid N: in einem schon offenen LogicWorks (eigener Prozess N)
#   weiterklicken, ohne zu oeffnen oder zu schliessen.
#   Elemente eines Schritts: x,y = Klick; dbl=x,y = Doppelklick; k=TEXT = Tasten per SendKeys (_ = Leerzeichen, ^t = Strg+T).
param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$Out, [Parameter(Mandatory)][string]$Steps,
      [int]$Wait = 8, [double]$Pause = 5, [double]$ClickPause = 0.6, [switch]$Real, [int]$Hold = 400,
      [int]$AttachPid = 0, [switch]$Keep)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class LwC {
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
  [DllImport("user32.dll")] public static extern bool ScreenToClient(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
  [DllImport("gdi32.dll")] public static extern int GetDeviceCaps(IntPtr dc, int i);
  public static double Scale() { IntPtr dc = GetDC(IntPtr.Zero); return (double)GetDeviceCaps(dc, 118) / GetDeviceCaps(dc, 8); }   // DESKTOPHORZRES / HORZRES (Windows-Skalierung)
  public static int HoldMs = 120;
  public static void RealClick(int x, int y) {
    double s = Scale(); POINT old; GetCursorPos(out old); SetCursorPos((int)Math.Round(x / s), (int)Math.Round(y / s)); System.Threading.Thread.Sleep(80);
    mouse_event(2, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(HoldMs); mouse_event(4, 0, 0, 0, IntPtr.Zero);
    System.Threading.Thread.Sleep(80); SetCursorPos(old.X, old.Y);
  }
  public static void Click(int x, int y) {
    POINT p; p.X = x; p.Y = y; IntPtr h = WindowFromPoint(p); ScreenToClient(h, ref p);
    IntPtr l = (IntPtr)((p.Y << 16) | (p.X & 0xFFFF));
    PostMessage(h, 0x200, IntPtr.Zero, l); PostMessage(h, 0x201, (IntPtr)1, l); PostMessage(h, 0x202, IntPtr.Zero, l);
  }
}
'@
function Shot([string]$png) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save($png); $g.Dispose(); $bmp.Dispose()
}
[LwC]::HoldMs = $Hold
$full = (Resolve-Path $File).Path
New-Item -ItemType Directory -Force $Out | Out-Null
if ($AttachPid) { $p = Get-Process -Id $AttachPid } else {
  $p = Start-Process "C:\Program Files (x86)\LogicWorks 4.0\Program\LogicWorks.exe" -ArgumentList "`"$full`"" -PassThru
  Start-Sleep $Wait }
"PID $($p.Id)"
$main = (Get-Process -Id $p.Id).MainWindowHandle
foreach ($st in $Steps.Split(';')) {
  $name, $pts = $st.Split(':', 2)
  if ($main -ne [IntPtr]::Zero) { [void][LwC]::SetForegroundWindow($main); Start-Sleep -Milliseconds 300 }
  if ($pts) { foreach ($xy in $pts.Trim().Split(' ', [StringSplitOptions]::RemoveEmptyEntries)) {
    if ($xy -like 'k=*') { [System.Windows.Forms.SendKeys]::SendWait($xy.Substring(2).Replace('_', ' ')); Start-Sleep -Milliseconds ([int]($ClickPause * 1000)); continue }
    if ($xy -like 'dbl=*') { $x, $y = $xy.Substring(4).Split(','); [LwC]::RealClick([int]$x, [int]$y); Start-Sleep -Milliseconds 50; [LwC]::RealClick([int]$x, [int]$y); Start-Sleep -Milliseconds ([int]($ClickPause * 1000)); continue }
    $x, $y = $xy.Split(','); if ($Real) { [LwC]::RealClick([int]$x, [int]$y) } else { [LwC]::Click([int]$x, [int]$y) }; Start-Sleep -Milliseconds ([int]($ClickPause * 1000)) } }
  Start-Sleep -Milliseconds ([int]($Pause * 1000))
  Shot (Join-Path $Out "$name.png"); "Schritt ${name}: Bild gespeichert"
}
if ($Keep -or $AttachPid) { "offen gelassen (PID $($p.Id))" } else {
  & (Join-Path $PSScriptRoot 'lw-shot.ps1') -File $File -Png 'x' -ClosePid $p.Id
  "geschlossen" }
