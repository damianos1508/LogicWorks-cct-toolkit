# lw-open-check: Datei in einem eigenen LogicWorks-Fenster oeffnen und melden, ob ein Fehlerdialog erscheint.
#   powershell -ExecutionPolicy Bypass -File lw-open-check.ps1 -File X.cct [-Wait 6]
# Ausgabe: "OK <Titel>" oder "FEHLER <Dialogtext>". Das eigene Fenster wird danach geschlossen (ohne Speichern).
param([Parameter(Mandatory)][string]$File, [int]$Wait = 6)
if (-not (Test-Path -LiteralPath $File)) { "FEHLER Datei nicht gefunden: $File"; exit 1 }   # sonst oeffnet LogicWorks ein leeres Fenster und es kaeme OK
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public static class LwOC {
  public delegate bool P(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(P f, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, P f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static List<IntPtr> Wins(uint pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { uint q; GetWindowThreadProcessId(h, out q); if (q == pid && IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(64); GetClassName(h, s, 64); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
  public static List<IntPtr> Kids(IntPtr p) { var r = new List<IntPtr>(); EnumChildWindows(p, (h, l) => { r.Add(h); return true; }, IntPtr.Zero); return r; }
}
'@
$full = (Resolve-Path $File).Path
$p = Start-Process "C:\Program Files (x86)\LogicWorks 4.0\Program\LogicWorks.exe" -ArgumentList "`"$full`"" -PassThru
Start-Sleep $Wait
$msg = @()
foreach ($h in [LwOC]::Wins([uint32]$p.Id)) {
  if ([LwOC]::Cls($h) -eq '#32770') { $t = (([LwOC]::Kids($h) | ForEach-Object { [LwOC]::Txt($_) }) | Where-Object { $_ -and $_ -notmatch '^(OK|&?Ja|&?Nein|Abbrechen)$' }) -join ' '; $msg += $t }
}
if ($msg.Count) { "FEHLER " + ($msg -join ' | ') } else { "OK " + (Get-Process -Id $p.Id).MainWindowTitle }
# schliessen: Dialoge mit OK/Nein bestaetigen, dann Hauptfenster
for ($i = 0; $i -lt 15; $i++) {
  if (-not (Get-Process -Id $p.Id -ErrorAction SilentlyContinue)) { break }
  foreach ($h in [LwOC]::Wins([uint32]$p.Id)) {
    if ([LwOC]::Cls($h) -eq '#32770') { foreach ($k in [LwOC]::Kids($h)) { if ([LwOC]::Txt($k) -match '^(OK|&?Nein|&?No)$') { [void][LwOC]::SendMessage($k, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero) } } }
    else { [void][LwOC]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
  }
  Start-Sleep -Milliseconds 400
}
if (Get-Process -Id $p.Id -ErrorAction SilentlyContinue) { "Hinweis: Fenster PID $($p.Id) noch offen" }
