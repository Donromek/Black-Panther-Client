# Test na prawdziwym Windowsie: serwery, eksport i wejście na serwer. Tylko gałąź testowa.
Set-DisplayResolution -Width 1920 -Height 1080 -Force
$out = "$PSScriptRoot\wyniki"; New-Item -ItemType Directory -Force $out | Out-Null
function Log($t) { "$(Get-Date -Format 'HH:mm:ss.fff') $t" | Out-File "$out\log.txt" -Append -Encoding utf8; if ("T" -as [type]) { [T]::Beat = [DateTime]::UtcNow.Ticks } }
$errs = $null
[void][Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\BlackPanther.ps1", [ref]$null, [ref]$errs)
Log "Skladnia: bledow $($errs.Count)"; foreach ($e in $errs) { Log $e.ToString() }
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.Net; using System.Net.Sockets; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class T {
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, IntPtr c, uint d);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    public static long Beat; public static string Say = "";
    // gdy log milczy zbyt długo, zapisuje, co robi główny wątek, a potem kończy test
    #pragma warning disable 618
    public static void Watch(Thread main, string file, int quiet) {
        Beat = DateTime.UtcNow.Ticks;
        var t = new Thread(() => { int dumps = 0; while (true) { Thread.Sleep(1000);
            if (new TimeSpan(DateTime.UtcNow.Ticks - Interlocked.Read(ref Beat)).TotalSeconds < quiet + dumps * 3) continue;
            string text; try { main.Suspend(); try { text = new StackTrace(main, false).ToString(); } finally { main.Resume(); } } catch (Exception e) { text = e.ToString(); }
            File.AppendAllText(file, "=== " + DateTime.Now.ToString("HH:mm:ss") + "\r\n" + text + "\r\n");
            if (++dumps == 4) Process.GetCurrentProcess().Kill();
        } }); t.IsBackground = true; t.Start();
    }
    #pragma warning restore 618
    public static List<string> Seen = new List<string>();
    static int Num(Stream s) { int v = 0, k = 0, b; do { b = s.ReadByte(); if (b < 0) throw new IOException(); v |= (b & 127) << k; k += 7; } while ((b & 128) != 0); return v; }
    static void Num(Stream s, int v) { uint u = (uint)v; do { byte b = (byte)(u & 127); u >>= 7; s.WriteByte((byte)(u != 0 ? b | 128 : b)); } while (u != 0); }
    // testowy serwer: odpowiada na ping i zapisuje, kto próbował wejść
    public static void Serve(int port, int online, int max) {
        var l = new TcpListener(IPAddress.Loopback, port); l.Start();
        var t = new Thread(() => { while (true) { var c = l.AcceptTcpClient(); ThreadPool.QueueUserWorkItem(_ => { try { using (c) { var s = c.GetStream();
            Num(s); Num(s); int proto = Num(s); int n = Num(s); var h = new byte[n]; s.Read(h, 0, n); int p = s.ReadByte() << 8 | s.ReadByte(); int next = Num(s);
            lock (Seen) Seen.Add(DateTime.Now.ToString("HH:mm:ss") + " protokol " + proto + " " + Encoding.UTF8.GetString(h) + ":" + p + (next == 1 ? " PING" : " WEJSCIE NA SERWER"));
            Num(s); Num(s);
            if (next == 1) { var j = Encoding.UTF8.GetBytes("{\"version\":{\"name\":\"1.21.11\",\"protocol\":774},\"players\":{\"max\":" + max + ",\"online\":" + online + "},\"description\":\"test\"}");
                var b = new MemoryStream(); Num(b, 0); Num(b, j.Length); b.Write(j, 0, j.Length); var o = new MemoryStream(); Num(o, (int)b.Length); b.WriteTo(o); s.Write(o.ToArray(), 0, (int)o.Length); Thread.Sleep(300); }
            else Thread.Sleep(15000);
        } } catch (Exception) { } }); } }); t.IsBackground = true; t.Start();
    }
}
"@
[void][T]::SystemParametersInfo(0x1043, 0, [IntPtr]1, 0)
[T]::Serve(25599, 4, 20); [T]::Serve(25598, 212, 500)
# launcher bez żadnych zmian: czy się włącza
$p = Start-Process powershell.exe -PassThru -ArgumentList '-NoProfile -STA -ExecutionPolicy Bypass -File BlackPanther.ps1' -WorkingDirectory $PSScriptRoot -RedirectStandardError "$out\czysty-bledy.txt"
Start-Sleep 15; $p.Refresh()
Log "Launcher bez zmian: dziala=$(-not $p.HasExited) okno='$($p.MainWindowTitle)'"
if (-not $p.HasExited) { [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(8000)) { $p.Kill() } }
# servers.dat z dwoma serwerami
New-Item -ItemType Directory -Force "$PSScriptRoot\game" | Out-Null
$m = New-Object IO.MemoryStream
function Str($t) { $b = [Text.Encoding]::UTF8.GetBytes($t); $m.WriteByte($b.Length -shr 8); $m.WriteByte($b.Length -band 255); $m.Write($b, 0, $b.Length) }
$m.WriteByte(10); Str ''; $m.WriteByte(9); Str 'servers'; $m.WriteByte(10); 0, 0, 0, 2 | ForEach-Object { $m.WriteByte($_) }
foreach ($s in @('Kreatywny', 'kreatywny.example.com'), @("$([char]0xA7)aBedWars", 'bw.example.com:25570')) { $m.WriteByte(1); Str 'hidden'; $m.WriteByte(0); $m.WriteByte(8); Str 'ip'; Str $s[1]; $m.WriteByte(8); Str 'name'; Str $s[0]; $m.WriteByte(0) }
$m.WriteByte(0); [IO.File]::WriteAllBytes("$PSScriptRoot\game\servers.dat", $m.ToArray())

$code = [IO.File]::ReadAllText("$PSScriptRoot\BlackPanther.ps1")
$probe = @'
function Snap($n) {
    [BpIcons]::Pause(60)
    $b = New-Object Windows.Media.Imaging.RenderTargetBitmap 1120, 660, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $b.Render($win); $j = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $j.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b)); $f = [IO.File]::Create("$out\$n.png"); $j.Save($f); $f.Close()
}
function Screen($n) {
    $b = New-Object Drawing.Bitmap 1920, 1080; $g2 = [Drawing.Graphics]::FromImage($b); $g2.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save("$out\$n.jpg", [Drawing.Imaging.ImageFormat]::Jpeg); $g2.Dispose(); $b.Dispose()
}
function Press($e) { $e.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Over($e, $x, $y) { $c = $e.PointToScreen((New-Object Windows.Point $x, $y)); [void][T]::SetCursorPos($c.X, $c.Y); [BpIcons]::Pause(500) }
# odpowiada na okienko launchera, na które normalnie odpowiada gracz
function Later($ms, [scriptblock]$do) { $t = New-Object Windows.Threading.DispatcherTimer; $t.Interval = [TimeSpan]::FromMilliseconds($ms); $t.Tag = $do; $t.Add_Tick({ param($s) $s.Stop(); try { & $s.Tag } catch { Log "BLAD w okienku: $($_.Exception.Message)" } }); $t.Start() }
$run = New-Object Windows.Threading.DispatcherTimer; $run.Interval = [TimeSpan]::FromSeconds(6)
$run.Add_Tick({ $run.Stop(); try {
    if ($script:asking) { Close-Dialog $false; [BpIcons]::Pause(300) }
    $win.Topmost = $true; [void]$win.Activate(); [void][T]::SetCursorPos(5, 5); [BpIcons]::Pause(300)
    Snap '01-pusta-lista'
    Later 700 { Snap '02-okienko'; $script:serverForm.FindName('name').Text = 'Nasz SMP'; $script:serverForm.FindName('address').Text = 'zly adres!'; Close-Dialog $true
        Later 700 { Log "Zly adres: '$($script:serverForm.FindName('error').Text)'"; Snap '03-zly-adres'; $script:serverForm.FindName('address').Text = '127.0.0.1:25599'; Close-Dialog $true } }
    Edit-Servers
    Later 500 { $script:serverForm.FindName('name').Text = 'Survival PL'; $script:serverForm.FindName('address').Text = '127.0.0.1:25598'; Close-Dialog $true }
    Edit-Servers
    Later 500 { Press $script:serverForm.FindName('picks').Children[0]; [BpIcons]::Pause(100); Snap '04-wybrany-z-gry'; Close-Dialog $true }
    Edit-Servers
    Log "Zapisane: $(([IO.File]::ReadAllText($settingsFile) | ConvertFrom-Json).servers | ForEach-Object { "$($_.name)=$($_.address)" })"
    [BpIcons]::Pause(6500)
    foreach ($s in Get-Servers) { $i = $serverInfo[$s.address]; Log "$($s.name): on=$($i.on) gracze=$($i.players)/$($i.max) ping=$($i.ms)" }
    Snap '05-lista'
    Over $ui.ServerList.Children[0] 150 20; Log "Kursor na serwerze: $($ui.ServerList.Children[0].IsMouseOver)"; Snap '06-dolacz'
    [void][T]::SetCursorPos(5, 5)
    Later 500 { Snap '07-edycja'; Press $script:serverForm.FindName('saved').Children[2].FindName('remove'); Log "Po usunieciu w okienku: $($script:serverDraft.Count)"; Close-Dialog $false }
    Edit-Servers; Log "Anuluj zostawia: $(@(Get-Servers).Count)"
    Show-Page 'Profiles'; Update-ProfileList; [BpIcons]::Pause(300); Snap '08-profile'
    Log "Lista na innych stronach: $($ui.Servers.Visibility)"
    # przygotowanie gry tak jak po Graj
    Show-Page 'Play'; Initialize-GameDir; $info = Get-LaunchInfo; Log 'Gra pobrana'; Update-Mods; Log 'Mody Black Panther sa'; try { Install-Switcher; Log 'Mod do logowania jest' } catch { Log "Mod do logowania: $($_.Exception.Message)" }
    Log "Mod serwerow w grze: $(Test-Path "$game\mods\BlackPanther-Serwery-1.0.0.jar")"
    # eksport i ponowne wczytanie
    New-Item -ItemType Directory -Force "$game\config" | Out-Null; 'nie do paczki' | Out-File "$game\config\konto.json"
    $done = Export-Profile $current "$runtime\test.mrpack"; Log "Eksport: linki=$($done.links) pliki=$($done.own) rozmiar=$([int]((Get-Item "$runtime\test.mrpack").Length / 1KB)) KB"
    $zip = [IO.Compression.ZipFile]::OpenRead("$runtime\test.mrpack"); Log "W paczce: $(($zip.Entries | ForEach-Object { $_.FullName }) -join ', ')"; $zip.Dispose()
    $pack = Read-Pack "$runtime\test.mrpack"; Log "Wczytana: $($pack.name) / $($pack.minecraft) / $($pack.loader) $($pack.loaderVersion) / plikow $($pack.files.Count)"
    New-Item -ItemType Directory -Force "$runtime\import" | Out-Null; Install-PackFiles $pack "$runtime\import"
    $a = @(Get-ChildItem "$game\mods" -Filter *.jar | ForEach-Object Name | Sort-Object); $b = @(Get-ChildItem "$runtime\import\mods" -Filter *.jar | ForEach-Object Name | Sort-Object)
    Log "Po imporcie te same mody: $(($a -join '|') -eq ($b -join '|')) ($($a.Count) i $($b.Count))"
    # gra bez logowania: ma czekac i nie wchodzic na serwer
    $mesa = "$env:RUNNER_TEMP\mesa\x64"; if (Test-Path $mesa) { Copy-Item "$mesa\*.dll" (Split-Path $java) -Force; Log 'Programowe OpenGL dodane' }
    "onboardAccessibility:false`nskipMultiplayerWarning:true`nlang:pl_pl`nrenderDistance:2" | Out-File "$game\options.txt" -Encoding ascii
    $script:join = @(Get-Servers)[0]
    $g = Start-Game $info; $script:join = $null; $limit = (Get-Date).AddSeconds(200)
    Wait-Until { $g.Refresh(); $g.HasExited -or (Get-Date) -gt $limit -or $g.MainWindowHandle -ne 0 }
    Log "Okno gry: '$($g.MainWindowTitle)' zamknieta=$($g.HasExited)"; $win.Topmost = $false; $win.WindowState = 'Minimized'; $n = 0
    $limit = (Get-Date).AddSeconds(100); while ((Get-Date) -lt $limit -and -not $g.HasExited) { [BpIcons]::Pause(4000); $n++; Screen ('gra-bez-konta-{0:00}' -f $n) }
    Log "Bez logowania wejsc na serwer: $(@([T]::Seen -match 'WEJSCIE').Count)"
    if (-not $g.HasExited) { $g.Kill(); $g.WaitForExit() }
    Copy-Item "$game\logs\latest.log" "$out\gra-1.log" -ErrorAction SilentlyContinue
    # prawdziwe klikniecie serwera; zmyslony dlugi klucz udaje zalogowane konto na tej maszynie
    $win.WindowState = 'Normal'; $env:BP_KEY = 'x' * 200
    Later 2500 { Snap '09-laczenie' }
    Later 9000 { Snap '10-laczenie' }
    Log 'Klikam serwer'
    Press $ui.ServerList.Children[0]
    Log "Launcher zamkniety po starcie gry: $($script:closed), status: $($ui.Status.Text)"
  } catch { Log "BLAD: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" } finally { if (-not $script:closed) { $win.Close() } } }); $run.Start()

'@
$mark = '[void]$win.ShowDialog()'
$key = "auth_access_token = '0'"
if (-not $code.Contains($mark) -or -not $code.Contains($key)) { Log 'Brak miejsca na test'; exit 1 }
$code = $code.Replace($mark, $probe + $mark).Replace($key, 'auth_access_token = $(if ($env:BP_KEY) { $env:BP_KEY } else { "0" })')
[IO.File]::WriteAllText("$PSScriptRoot\BlackPanther-test.ps1", $code, (New-Object Text.UTF8Encoding $true))
$Error.Clear()
[T]::Watch([Threading.Thread]::CurrentThread, "$out\stos.txt", 330)
try { . "$PSScriptRoot\BlackPanther-test.ps1" } catch { Log "WYJATEK: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" }
Log "Bledy PowerShella: $($Error.Count)"; foreach ($e in $Error | Select-Object -First 15) { Log " - $($e.Exception.Message) @ $($e.InvocationInfo.ScriptLineNumber): $("$($e.InvocationInfo.Line)".Trim())" }
$limit = (Get-Date).AddSeconds(150); while ((Get-Date) -lt $limit -and -not ([T]::Seen -match 'WEJSCIE')) { Start-Sleep 2 }
Start-Sleep 2; Screen 'gra-wejscie'
Log "Po zalogowaniu wejsc na serwer: $(@([T]::Seen -match 'WEJSCIE').Count)"
[T]::Seen | Select-Object -Last 12 | ForEach-Object { Log "  $_" }
Copy-Item "$PSScriptRoot\game\logs\latest.log" "$out\gra-2.log" -ErrorAction SilentlyContinue
Get-Process javaw -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$PSScriptRoot\*" } | Stop-Process -Force
