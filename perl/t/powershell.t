# PowerShell-Skripte: Syntax und das Oeffnen der richtigen Datei, ohne LogicWorks zu starten.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

plan skip_all => 'keine PowerShell' unless (`powershell -NoProfile -Command "1" 2>&1` // '') =~ /^1/;

# Skriptdatei starten -> Ausgabe; ueber eine Datei fasst keine Shell die $-Zeichen an
sub powershell {
  my ($file, @args) = @_;
  my $args = join ' ', map { qq("$_") } $file, @args;
  return scalar `powershell -NoProfile -ExecutionPolicy Bypass -File $args 2>&1`;
}

# /c/Ordner -> C:/Ordner
sub windows_path { return $_[0] =~ s{^/([a-z])/}{\U$1\E:/}r }

subtest 'Syntax' => sub {
  my $script = put("$TMP/syntax.ps1", <<'PS');
param([string]$File)
$errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$errors)
"$($errors.Count) Fehler"
PS
  like powershell($script, windows_path($_)), qr/^0 Fehler/, s{.*/}{}r for glob "$PERL/*.ps1";
};

subtest 'fehlende Datei ist FEHLER' => sub {
  like powershell("$PERL/lw-open-check.ps1", '-File', 'C:/gibt/es/nicht.cct'), qr/^FEHLER .*nicht gefunden/m, 'lw-open-check';
};

# [1] ist fuer PowerShell ein Muster: LogicWorks oeffnete frueher nichts oder a1.cct, und es kam trotzdem "OK"
subtest 'Dateiname mit eckigen Klammern' => sub {
  my $script = put("$TMP/klammern.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
function Start-Process($FilePath, $ArgumentList, [switch]$PassThru) {
  $script:opened = $ArgumentList
  Get-Process -Id $PID
}
function Test-FileShown { $true }
Set-Location $PSScriptRoot
'x' | Set-Content -LiteralPath 'a[1].cct'
'x' | Set-Content 'a1.cct'
[void](Start-LogicWorks 'a[1].cct' 0)
$opened
PS
  like powershell($script, windows_path($PERL)), qr/^".*a\[1\]\.cct"/m, 'genau diese Datei wird geoeffnet';
};

# LogicWorks ohne die Datei (hier: ein Prozess ohne Fenster) darf nie als geoeffnet gelten
subtest 'Datei erscheint nicht' => sub {
  my $script = put("$TMP/haengt.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
$OpenTimeout = 0
function Start-Process { Get-Process -Id $PID }
function Close-LogicWorks { }
Set-Content "$PSScriptRoot/da.cct" 'x'
try { [void](Start-LogicWorks "$PSScriptRoot/da.cct" 0); 'OK' } catch { "FEHLER $_" }
PS
  like powershell($script, windows_path($PERL)), qr/^FEHLER LogicWorks hat die Datei nach 0 s nicht geoeffnet/m, 'ist ein Fehler';
};

# Druckermeldungen halten LogicWorks nur auf, ein Fehlerdialog daneben ist das Ergebnis und muss stehen bleiben
subtest 'nur Druckermeldungen werden weggeklickt' => sub {
  my $script = put("$TMP/drucker.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
$texts = @{ 1 = 'Warten Sie auf die Druckerverbindung'; 2 = 'Internal Error in printer.cct'; 3 = 'Could not find a printer to' }
$pushed = @()
function Get-DialogWindows { $texts.Keys | Where-Object { $_ -notin $pushed } | Sort-Object }
function Get-DialogText($Dialog) { $texts[[int]$Dialog] }
function Push-DialogButton($Dialog) { $script:pushed += [int]$Dialog }
"$(Skip-PrinterDialogs 0) $($pushed -join ',') $(Skip-PrinterDialogs 0)"
PS
  like powershell($script, windows_path($PERL)), qr/^True 1,3 False/m, 'Fehlerdialog bleibt';
};

# bei Windows-Skalierung (z. B. 125 %) fehlte frueher der rechte und untere Rand
subtest 'Foto zeigt den ganzen Bildschirm' => sub {
  my $script = put("$TMP/bildschirm.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
$size = Get-ScreenSize
$screens = Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)" }
"$($size.Width)x$($size.Height) von $screens"
PS
  my $output = powershell($script, windows_path($PERL));
  plan skip_all => 'kein Bildschirm' if $output !~ /von .*\dx\d/;
  like $output, qr/^(\d+x\d+) von .*\b\1\b/m, 'echte Aufloesung';
};

# die Meldung kommt nach etwa 4 s; bis zum Ende von -Wait zu warten verschenkt Zeit, danach zeichnet LogicWorks erst
subtest 'Druckermeldung wird sofort beendet, -Wait zaehlt danach' => sub {
  my $script = put("$TMP/sofort.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
$watch = [Diagnostics.Stopwatch]::StartNew()
$skipped = -1
function Start-Process { Get-Process -Id $PID }
function Test-FileShown { $true }
function Skip-PrinterDialogs {
  if ($script:skipped -ge 0) { return $false }
  $script:skipped = $watch.Elapsed.TotalSeconds
  return $true
}
Set-Content "$PSScriptRoot/da.cct" 'x'
[void](Start-LogicWorks "$PSScriptRoot/da.cct" 3)
"sofort=$($skipped -lt 2) danach=$($watch.Elapsed.TotalSeconds - $skipped -ge 3)"
PS
  like powershell($script, windows_path($PERL)), qr/^sofort=True danach=True/m, 'Reihenfolge';
};

subtest 'nur LogicWorks wird geschlossen' => sub {
  my $script = put("$TMP/fremd.ps1", <<'PS');
. "$($args[0])/LwWindow.ps1"
try { Close-LogicWorks $PID; 'geschlossen' } catch { "FEHLER $_" }
PS
  like powershell($script, windows_path($PERL)), qr/^FEHLER Prozess \d+ ist kein LogicWorks/m, 'fremde Prozessnummer';
};

done_testing;
