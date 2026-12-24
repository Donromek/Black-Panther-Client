# Test: składnia, prawdziwe okno launchera, oczy, pazury i pobieranie. Tylko gałąź testowa.
$sha = '717093319e49471ddde133ee5393b27f5b2a98c0'; $size = 11130787; $commit = '54d433e2c08b2160443e0c802bb50d3fff69476e'
if ($env:DUZY) { Set-DisplayResolution -Width 1920 -Height 1080 -Force }
$out = "$PSScriptRoot\wyniki\$(if ($env:DUZY) { 'duzy' } else { 'maly' })"; New-Item -ItemType Directory -Force $out | Out-Null
function Log($t) { "$(Get-Date -Format 'HH:mm:ss.fff') $t" | Out-File "$out\log.txt" -Append -Encoding utf8 }
Log "PowerShell $($PSVersionTable.PSVersion), $([Environment]::OSVersion.VersionString)"
$errs = $null
[void][Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\BlackPanther.ps1", [ref]$null, [ref]$errs)
Log "Skladnia: bledow $($errs.Count)"; foreach ($e in $errs) { Log $e.ToString() }
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class T { [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, IntPtr c, uint d); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y); }'
[void][T]::SystemParametersInfo(0x1043, 0, [IntPtr]1, 0)
# 1. launcher bez zadnych zmian: czy sie wlacza i dziala po 20 s
$p = Start-Process powershell.exe -PassThru -ArgumentList '-NoProfile -STA -ExecutionPolicy Bypass -File BlackPanther.ps1' -WorkingDirectory $PSScriptRoot -RedirectStandardError "$out\czysty-bledy.txt"
Start-Sleep 20; $p.Refresh()
Log "Launcher bez zmian: dziala=$(-not $p.HasExited) okno='$($p.MainWindowTitle)'"
if (-not $p.HasExited) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(8000)) { $p.Kill() } }
# 2. ta sama tresc + zrzuty i sprawdzenie krokow
$code = [IO.File]::ReadAllText("$PSScriptRoot\BlackPanther.ps1")
$probe = @'
function Snap($n) {
    $b = New-Object Windows.Media.Imaging.RenderTargetBitmap 1120, 660, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $b.Render($win); $j = New-Object Windows.Media.Imaging.JpegBitmapEncoder; $j.QualityLevel = 90
    $j.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b)); $f = [IO.File]::Create("$out\$n.jpg"); $j.Save($f); $f.Close()
    Log ("{0}: load={1} powieki={2:N2} poziom={3:N1} blask={4:N2} oczy={5:N2} menu={6:N2} film={7:N2}/{8}" -f $n, $script:load, $ui.EyesLids.ScaleY, $ui.EyesLevel.Y, $ui.EyesGlow.Opacity, $ui.Eyes.Opacity, $ui.Body.Opacity, $ui.Film.Opacity, $ui.Film.Visibility)
}
Log "Ekran $([Windows.SystemParameters]::PrimaryScreenWidth)x$([Windows.SystemParameters]::PrimaryScreenHeight). Okno zbudowane, oczy=$script:eyes, animacje=$([Windows.SystemParameters]::ClientAreaAnimation)"
$script:t0 = $null; $script:shots = [Collections.Generic.Queue[object]]@(@(0.7,'01-start'),@(1.1,'02-oczy'),@(1.38,'03-mrugniecie'),@(2.0,'04-menu'),@(4,'05-gotowe'))
$win.Add_Loaded({ $script:t0 = [Diagnostics.Stopwatch]::StartNew() })
$pt = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Send); $pt.Interval = [TimeSpan]::FromMilliseconds(15)
$pt.Add_Tick({ if ($script:t0 -and $script:shots.Count -and $script:t0.Elapsed.TotalSeconds -ge $script:shots.Peek()[0]) { $s = $script:shots.Dequeue(); Snap $s[1]; if (-not $script:shots.Count) { $pt.Stop() } } }); $pt.Start()
$run = New-Object Windows.Threading.DispatcherTimer; $run.Interval = [TimeSpan]::FromSeconds(9)
$run.Add_Tick({ $run.Stop(); try {
    Log "Rozmiar okna $($ui.Hero.ActualWidth)x$($ui.Hero.ActualHeight)"
    Log "Status: $($ui.Status.Text) | dialog=$($ui.Dialog.Visibility) '$($ui.DialogTitle.Text)' | profil=$($current.name) tag=$($ui.Play.Tag)"
    if ($script:asking -or $ui.Dialog.Visibility -eq 'Visible') { Close-Dialog $false }
    $win.Topmost = $true; $win.Left = [Math]::Min(0, [Windows.SystemParameters]::PrimaryScreenWidth - $win.ActualWidth); [void]$win.Activate(); [BpIcons]::Pause(300)
    $c = $ui.Play.PointToScreen((New-Object Windows.Point 60, 32)); [void][T]::SetCursorPos($c.X, $c.Y); [BpIcons]::Pause(900)
    Log "Kursor nad Graj: $($ui.Play.IsMouseOver)"; Snap '06-pazury'
    [void][T]::SetCursorPos(5, 5); [BpIcons]::Pause(400); Snap '07-bez-pazurow'
    Start-Eyes; $ui.Play.IsEnabled = $false; [BpIcons]::Pause(600); Snap '08-ladowanie-0'
    $fetch = New-Object BpFetcher "$out\tmp"; $fetch.Add("https://raw.githubusercontent.com/Donromek/Black-Panther-Client/$commit/tlo/pantera.mp4", 'pantera.mp4', "git:$sha", $size)
    $script:seen = [Collections.Generic.List[string]]::new(); $w = New-Object Windows.Threading.DispatcherTimer; $w.Interval = [TimeSpan]::FromMilliseconds(60); $w.Add_Tick({ $script:seen.Add(('{0:N2}' -f $script:load)) }); $w.Start()
    Wait-Fetch $fetch 'Pobieram gre'; $w.Stop(); Log "Postep w trakcie: $(($script:seen | Select-Object -Unique) -join ' ')"; [BpIcons]::Pause(500); Snap '09-po-pobraniu'
    Set-Eyes 0.95 4; [BpIcons]::Pause(2000); Snap '10-uruchamianie'; [BpIcons]::Pause(2300)
    Set-Eyes 1 0.25; [BpIcons]::Pause(500); Snap '11-koniec'
    Stop-Eyes; $ui.Play.IsEnabled = $true; [BpIcons]::Pause(1000); Snap '12-po-bledzie-gry'
    Log "Wszystkie kroki przeszly, oczy=$script:eyes"
  } catch { Log "BLAD: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" } finally { $win.Close() } }); $run.Start()

'@
$mark = '[void]$win.ShowDialog()'
if (-not $code.Contains($mark)) { Log 'Brak miejsca na test' ; exit 1 }
$code = $code.Replace('$root = $PSScriptRoot', '$root = $PSScriptRoot').Replace($mark, $probe + $mark)
[IO.File]::WriteAllText("$PSScriptRoot\BlackPanther-test.ps1", $code, (New-Object Text.UTF8Encoding $true))
$Error.Clear()
try { . "$PSScriptRoot\BlackPanther-test.ps1" } catch { Log "WYJATEK: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" }
Log "Bledy PowerShella: $($Error.Count)"; foreach ($e in $Error | Select-Object -First 15) { Log " - $($e.Exception.Message) @ $($e.InvocationInfo.ScriptLineNumber): $("$($e.InvocationInfo.Line)".Trim())" }
if (Test-Path "$out\tmp") { Remove-Item "$out\tmp" -Recurse -Force }
