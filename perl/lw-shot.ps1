# lw-shot: Schaltung in LogicWorks oeffnen, Bildschirmfoto speichern, eigenes Fenster wieder schliessen
#   powershell -File lw-shot.ps1 -File <datei.cct> -Png <bild.png> [-Wait 8] [-Keep]
#   -Window  nur das eigene LogicWorks-Fenster aufnehmen, auch wenn es verdeckt ist.
#   -Menu "Simulation>Clear Unknowns,..."  Menuebefehle nach -Wait ausfuehren, danach -Wait2 Sekunden warten.
#   -Keep  LogicWorks offen lassen; spaeter schliessen mit -ClosePid N (-File und -Png dann beliebig).
# Schliessen beantwortet "Speichern?" mit Nein - die Datei bleibt unveraendert.
param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$Png, [int]$Wait = 8, [switch]$Keep,
      [int]$ClosePid = 0, [switch]$Window, [string[]]$Menu = @(), [int]$Wait2 = 5)
trap { "FEHLER $_"; exit 1 }
. (Join-Path $PSScriptRoot 'LwWindow.ps1')

# "Menue>Untermenue>Befehl" -> Befehlsnummer
function Get-MenuCommand([IntPtr]$MainWindow, [string]$Path) {
  $menu = [LwWindow]::GetMenu($MainWindow)
  $names = $Path.Split('>')
  foreach ($depth in 0..($names.Count - 1)) {
    $index = 0..([LwWindow]::GetMenuItemCount($menu) - 1) |
      Where-Object { [LwWindow]::MenuText($menu, $_) -eq $names[$depth] } | Select-Object -First 1
    if ($null -eq $index) { throw "Menue nicht gefunden: $Path" }
    if ($depth -eq $names.Count - 1) { return [LwWindow]::GetMenuItemID($menu, $index) }
    $menu = [LwWindow]::GetSubMenu($menu, $index)
  }
}

if ($ClosePid) { Close-LogicWorks $ClosePid; exit }
$process = Start-LogicWorks $File $Wait
$failed = $false
try {
  $main = $process.MainWindowHandle
  if (-not $Window) { [void][LwWindow]::SetForegroundWindow($main); Start-Sleep -Milliseconds 500 }
  # powershell -File uebergibt eine Liste als einen Text
  $commands = @($Menu | ForEach-Object { $_.Split(',') })
  foreach ($path in $commands) {
    $id = Get-MenuCommand $main $path
    [void][LwWindow]::PostMessage($main, $WM_COMMAND, [IntPtr][int]$id, [IntPtr]::Zero)
    "Menue: $path (ID $id)"
    Start-Sleep 2
    $pushed = Get-DialogWindows $process.Id | ForEach-Object { Push-DialogButton $_ '^&?OK$' }
    if ($pushed) { '  Meldung mit OK bestaetigt' }
  }
  if ($commands) { Start-Sleep $Wait2 }
  if ($Window) { Save-Window $main $Png } else { Save-Screen $Png }
  $process.Refresh()
  "Titel: $($process.MainWindowTitle)"
} catch {
  "FEHLER $_"
  $failed = $true
}
if ($Keep) {
  "LogicWorks bleibt offen (PID $($process.Id)); schliessen mit: lw-shot.ps1 -File x -Png x -ClosePid $($process.Id)"
} else {
  Close-LogicWorks $process.Id
  'geschlossen'
}
if ($failed) { exit 1 }
