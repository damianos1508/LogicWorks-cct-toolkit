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
trap { "FEHLER $_"; exit 1 }
. (Join-Path $PSScriptRoot 'LwWindow.ps1')

function Wait-Seconds([double]$Seconds) { Start-Sleep -Milliseconds ([int]($Seconds * 1000)) }

# ein Element eines Schritts ausfuehren
function Invoke-Element([string]$Element) {
  if ($Element -like 'k=*') {
    [System.Windows.Forms.SendKeys]::SendWait($Element.Substring(2).Replace('_', ' '))
    return
  }
  if ($Element -notmatch '^(dbl=)?(\d+),(\d+)$') { throw "Element '$Element' ist weder x,y noch dbl=x,y noch k=TEXT" }
  $double, $x, $y = $Matches[1], [int]$Matches[2], [int]$Matches[3]
  if ($double) {
    [LwWindow]::MouseClick($x, $y, $Hold)
    Start-Sleep -Milliseconds 50
  }
  if ($double -or $Real) { [LwWindow]::MouseClick($x, $y, $Hold) } else { [LwWindow]::PostClick($x, $y) }
}

[void](New-Item -ItemType Directory -Force $Out)
$process = if ($AttachPid) { Get-Process -Id $AttachPid -ErrorAction Stop } else { Start-LogicWorks $File $Wait }
"PID $($process.Id)"
$failed = $false
try {
  foreach ($step in $Steps.Split(';')) {
    $name, $elements = $step.Split(':', 2)
    [void][LwWindow]::SetForegroundWindow($process.MainWindowHandle)
    Start-Sleep -Milliseconds 300
    foreach ($element in "$elements".Split(' ', [StringSplitOptions]::RemoveEmptyEntries)) {
      Invoke-Element $element
      Wait-Seconds $ClickPause
    }
    Wait-Seconds $Pause
    Save-Screen (Join-Path $Out "$name.png")
    "Schritt ${name}: Bild gespeichert"
  }
} catch {
  "FEHLER $_"
  $failed = $true
}
if ($Keep -or $AttachPid) { "offen gelassen (PID $($process.Id))" } else { Close-LogicWorks $process.Id; 'geschlossen' }
if ($failed) { exit 1 }
