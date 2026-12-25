# Gemeinsames fuer lw-open-check, lw-shot und lw-click (mit . einbinden): Datei in einem eigenen LogicWorks oeffnen,
# Meldungsfenster bedienen, fotografieren, ohne Speichern schliessen. Andere laufende LogicWorks bleiben unberuehrt.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class LwWindow {
  delegate bool WindowVisitor(IntPtr window, IntPtr unused);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }

  [DllImport("user32.dll")] static extern bool EnumWindows(WindowVisitor visit, IntPtr unused);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, WindowVisitor visit, IntPtr unused);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern int GetClassName(IntPtr window, StringBuilder text, int size);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern int GetMenuString(IntPtr menu, uint index, StringBuilder text, int size, uint flags);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT point);
  [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr window, ref POINT point);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT point);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint dx, uint dy, uint data, IntPtr extra);
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr window);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr window, IntPtr dc);
  [DllImport("gdi32.dll")] static extern int GetDeviceCaps(IntPtr dc, int index);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out RECT rect);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
  [DllImport("user32.dll")] public static extern IntPtr GetMenu(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetSubMenu(IntPtr menu, int index);
  [DllImport("user32.dll")] public static extern int GetMenuItemCount(IntPtr menu);
  [DllImport("user32.dll")] public static extern uint GetMenuItemID(IntPtr menu, int index);

  const uint WM_MOUSEMOVE = 0x200, WM_LBUTTONDOWN = 0x201, WM_LBUTTONUP = 0x202;
  const uint LEFT_DOWN = 2, LEFT_UP = 4, MF_BYPOSITION = 0x400;
  const int HORZRES = 8, DESKTOPHORZRES = 118;

  public static List<IntPtr> VisibleWindows(uint processId) {
    var found = new List<IntPtr>();
    EnumWindows((window, unused) => {
      uint owner;
      GetWindowThreadProcessId(window, out owner);
      if (owner == processId && IsWindowVisible(window)) found.Add(window);
      return true;
    }, IntPtr.Zero);
    return found;
  }

  public static List<IntPtr> Children(IntPtr parent) {
    var found = new List<IntPtr>();
    EnumChildWindows(parent, (window, unused) => { found.Add(window); return true; }, IntPtr.Zero);
    return found;
  }

  public static bool IsDialog(IntPtr window) {
    var name = new StringBuilder(64);
    GetClassName(window, name, name.Capacity);
    return name.ToString() == "#32770";
  }

  public static string Text(IntPtr window) {
    var text = new StringBuilder(512);
    GetWindowText(window, text, text.Capacity);
    return text.ToString();
  }

  // Menuetext ohne & und ohne Tastenkuerzel
  public static string MenuText(IntPtr menu, int index) {
    var text = new StringBuilder(128);
    GetMenuString(menu, (uint)index, text, text.Capacity, MF_BYPOSITION);
    return text.ToString().Split('\t')[0].Replace("&", "").Trim();
  }

  public static RECT Bounds(IntPtr window) {
    RECT rect;
    GetWindowRect(window, out rect);
    return rect;
  }

  // Koordinaten des Bildschirmfotos -> Koordinaten der Maus (Windows-Skalierung, z. B. 125 %)
  public static double Scale() {
    IntPtr dc = GetDC(IntPtr.Zero);
    double scale = (double)GetDeviceCaps(dc, DESKTOPHORZRES) / GetDeviceCaps(dc, HORZRES);
    ReleaseDC(IntPtr.Zero, dc);
    return scale;
  }

  public static void MouseClick(int x, int y, int holdMilliseconds) {
    double scale = Scale();
    POINT old;
    GetCursorPos(out old);
    SetCursorPos((int)Math.Round(x / scale), (int)Math.Round(y / scale));
    Thread.Sleep(80);
    mouse_event(LEFT_DOWN, 0, 0, 0, IntPtr.Zero);
    Thread.Sleep(holdMilliseconds);
    mouse_event(LEFT_UP, 0, 0, 0, IntPtr.Zero);
    Thread.Sleep(80);
    SetCursorPos(old.X, old.Y);
  }

  public static void PostClick(int x, int y) {
    POINT point;
    point.X = x;
    point.Y = y;
    IntPtr window = WindowFromPoint(point);
    ScreenToClient(window, ref point);
    IntPtr position = (IntPtr)((point.Y << 16) | (point.X & 0xFFFF));
    PostMessage(window, WM_MOUSEMOVE, IntPtr.Zero, position);
    PostMessage(window, WM_LBUTTONDOWN, (IntPtr)1, position);
    PostMessage(window, WM_LBUTTONUP, IntPtr.Zero, position);
  }
}
'@

$LogicWorksExe = 'C:\Program Files (x86)\LogicWorks 4.0\Program\LogicWorks.exe'
$WM_CLOSE = 0x10
$WM_COMMAND = 0x111
$BM_CLICK = 0xF5

$OpenTimeout = 40   # Sekunden, die eine Datei nach $Wait noch bekommt

# Datei in einem neuen LogicWorks oeffnen und $Wait Sekunden warten (nach einer Druckermeldung von vorn, denn erst
# dann zeichnet LogicWorks) -> Prozess. Danach ist die Datei offen oder ein
# Meldungsfenster da; sonst ist es ein Fehler.
function Start-LogicWorks([string]$File, [int]$Wait) {
  # ohne diese Pruefung oeffnet LogicWorks ein leeres Fenster
  if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "Datei nicht gefunden: $File" }
  $path = (Resolve-Path -LiteralPath $File).ProviderPath
  $process = Start-Process -FilePath $LogicWorksExe -ArgumentList "`"$path`"" -PassThru
  $undisturbed = [Diagnostics.Stopwatch]::StartNew()
  do {
    Start-Sleep -Milliseconds 300
    $process.Refresh()
    if ($process.HasExited) { throw 'LogicWorks hat sich beim Oeffnen beendet' }
    if (Skip-PrinterDialogs $process.Id) { $undisturbed.Restart() }
    if ($undisturbed.Elapsed.TotalSeconds -lt $Wait) { continue }
    if ((Get-DialogWindows $process.Id) -or (Test-FileShown $process.Id (Split-Path $path -Leaf))) { return $process }
  } while ($undisturbed.Elapsed.TotalSeconds -lt $Wait + $OpenTimeout)
  Close-LogicWorks $process.Id
  throw "LogicWorks hat die Datei nach $($Wait + $OpenTimeout) s nicht geoeffnet (Standarddrucker erreichbar?): $File"
}

# Steht der Dateiname im Titel des Haupt- oder eines Unterfensters?
function Test-FileShown([int]$ProcessId, [string]$Name) {
  foreach ($window in [LwWindow]::VisibleWindows($ProcessId)) {
    foreach ($part in @($window) + [LwWindow]::Children($window)) {
      if ([LwWindow]::Text($part).Contains($Name)) { return $true }
    }
  }
  return $false
}

function Get-DialogWindows([int]$ProcessId) {
  [LwWindow]::VisibleWindows($ProcessId) | Where-Object { [LwWindow]::IsDialog($_) }
}

# Text eines Meldungsfensters ohne seine Knoepfe
function Get-DialogText([IntPtr]$Dialog) {
  $texts = [LwWindow]::Children($Dialog) | ForEach-Object { [LwWindow]::Text($_) }
  ($texts | Where-Object { $_ -and $_ -notmatch '^(OK|&?Ja|&?Nein|Abbrechen)$' }) -join ' '
}

# Knopf druecken, dessen Text auf $Pattern passt -> Text des Knopfs
function Push-DialogButton([IntPtr]$Dialog, [string]$Pattern) {
  foreach ($button in [LwWindow]::Children($Dialog)) {
    $text = [LwWindow]::Text($button)
    if ($text -match $Pattern) {
      [void][LwWindow]::SendMessage($button, $BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero)
      $text
    }
  }
}

# LogicWorks fragt beim Oeffnen den Standarddrucker nach der Blattgroesse und wartet, wenn er nicht antwortet.
# Diese Meldungen beenden (LogicWorks nimmt dann Standardwerte) -> gab es welche?
function Skip-PrinterDialogs([int]$ProcessId) {
  $found = $false
  for ($try = 0; $try -lt 10; $try++) {
    $dialogs = @(Get-DialogWindows $ProcessId |
      Where-Object { (Get-DialogText $_) -match 'Druckerverbindung|printer connection|Could not find a printer' })
    if (-not $dialogs) { break }
    $found = $true
    foreach ($dialog in $dialogs) { [void](Push-DialogButton $dialog '^&?(OK|Abbrechen|Cancel)$') }
    Start-Sleep -Milliseconds 300
  }
  return $found
}

# Schliessen; "Speichern?" wird mit Nein beantwortet, die Datei bleibt unveraendert. Wer danach noch laeuft, wird beendet.
function Close-LogicWorks([int]$ProcessId) {
  $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not $process) { return }
  if ($process.ProcessName -ne 'LogicWorks') { throw "Prozess $ProcessId ist kein LogicWorks" }
  for ($try = 0; $try -lt 20; $try++) {
    if ($process.HasExited) { return }
    foreach ($dialog in Get-DialogWindows $ProcessId) { [void](Push-DialogButton $dialog '^&?(OK|Nein|No)$') }
    foreach ($window in [LwWindow]::VisibleWindows($ProcessId)) {
      if ([LwWindow]::IsDialog($window)) { continue }
      [void][LwWindow]::PostMessage($window, $WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero)
    }
    Start-Sleep -Milliseconds 400
  }
  Stop-Process -InputObject $process -Force -ErrorAction SilentlyContinue
}

function Save-Bitmap([System.Drawing.Bitmap]$Bitmap, [string]$Png) {
  $Bitmap.Save($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Png))
  $Bitmap.Dispose()
}

# Hauptbildschirm in echten Bildpunkten; Windows meldet einem Skript die skalierte Groesse
function Get-ScreenSize {
  $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $scale = [LwWindow]::Scale()
  New-Object System.Drawing.Size ([Math]::Round($bounds.Width * $scale)), ([Math]::Round($bounds.Height * $scale))
}

function Save-Screen([string]$Png) {
  $size = Get-ScreenSize
  $bitmap = New-Object System.Drawing.Bitmap $size.Width, $size.Height
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen([System.Drawing.Point]::Empty, [System.Drawing.Point]::Empty, $size)
  $graphics.Dispose()
  Save-Bitmap $bitmap $Png
}

# nur dieses Fenster, auch wenn andere darueber liegen
function Save-Window([IntPtr]$Window, [string]$Png) {
  [void][LwWindow]::ShowWindow($Window, 3)   # maximieren
  Start-Sleep -Milliseconds 800
  $bounds = [LwWindow]::Bounds($Window)
  $bitmap = New-Object System.Drawing.Bitmap ($bounds.Right - $bounds.Left), ($bounds.Bottom - $bounds.Top)
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $dc = $graphics.GetHdc()
  [void][LwWindow]::PrintWindow($Window, $dc, 2)
  $graphics.ReleaseHdc($dc)
  $graphics.Dispose()
  Save-Bitmap $bitmap $Png
}
