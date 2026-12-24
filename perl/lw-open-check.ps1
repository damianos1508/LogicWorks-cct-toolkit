# lw-open-check: Datei in einem eigenen LogicWorks-Fenster oeffnen und melden, ob ein Fehlerdialog erscheint.
#   powershell -ExecutionPolicy Bypass -File lw-open-check.ps1 -File X.cct [-Wait 6]
# Ausgabe: "OK <Titel>" oder "FEHLER <Dialogtext>" (Exit-Code 1). Das eigene Fenster wird danach ohne Speichern geschlossen.
param([Parameter(Mandatory)][string]$File, [int]$Wait = 6)
trap { "FEHLER $_"; exit 1 }
. (Join-Path $PSScriptRoot 'LwWindow.ps1')

$process = Start-LogicWorks $File $Wait
$messages = @(Get-DialogWindows $process.Id | ForEach-Object { Get-DialogText $_ })
if ($messages) { 'FEHLER ' + ($messages -join ' | ') } else { "OK $($process.MainWindowTitle)" }
Close-LogicWorks $process.Id
if ($messages) { exit 1 }
