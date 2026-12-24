# Test na prawdziwym Windowsie: serwery, eksport i wejście na serwer. Tylko gałąź testowa.
Set-DisplayResolution -Width 1920 -Height 1080 -Force
$out = "$PSScriptRoot\wyniki"; New-Item -ItemType Directory -Force $out | Out-Null
function Log($t) { "$(Get-Date -Format 'HH:mm:ss.fff') $t" | Out-File "$out\log.txt" -Append -Encoding utf8; if ("T" -as [type]) { [T]::Beat = [DateTime]::UtcNow.Ticks } }
$errs = $null
[void][Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\BlackPanther.ps1", [ref]$null, [ref]$errs)
Log "Skladnia: bledow $($errs.Count)"; foreach ($e in $errs) { Log $e.ToString() }
Add-Type -OutputAssembly "$env:TEMP\t-$PID.dll" -TypeDefinition @"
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
            if (new TimeSpan(DateTime.UtcNow.Ticks - Interlocked.Read(ref Beat)).TotalSeconds < quiet + dumps) continue;
            string text; try { main.Suspend(); try { text = new StackTrace(main, false).ToString(); } finally { main.Resume(); } } catch (Exception e) { text = e.ToString(); }
            File.AppendAllText(file, "=== proba " + Say + " " + DateTime.Now.ToString("HH:mm:ss") + "\r\n" + text + "\r\n");
            if (++dumps == 6) Process.GetCurrentProcess().Kill();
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
Add-Type -Path "$env:TEMP\t-$PID.dll"
[void][T]::SystemParametersInfo(0x1043, 0, [IntPtr]1, 0)
[T]::Serve(25599, 4, 20); [T]::Serve(25598, 212, 500)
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
    $settings.servers = [object[]]@([pscustomobject]@{ name = 'Nasz SMP'; address = '127.0.0.1:25599' }, [pscustomobject]@{ name = 'Survival PL'; address = '127.0.0.1:25598' }); Update-Servers; $serverCheck.next = [datetime]::MinValue
    [BpIcons]::Pause(2500); Log 'Lista jest'
    $w = $env:WARIANT; $row = if ($w -like 'serwer*') { $ui.ServerList.Children[0] } else { $ui.PickProfile }
    $c = $row.PointToScreen((New-Object Windows.Point 150, 20))
    foreach ($n in 1..12) {
        [void][T]::SetCursorPos(5, 5); [BpIcons]::Pause(300)
        if ($w -like '*bezfilmu') { $ui.Film.Pause() }
        [void][T]::SetCursorPos($c.X, $c.Y); [BpIcons]::Pause(1200); [T]::Say = "$n"; [T]::Beat = [DateTime]::UtcNow.Ticks
    }
    $shown = ''; $stop = $ui.Film.Position.TotalSeconds; [BpIcons]::Pause(400); $held = $ui.Film.Position.TotalSeconds - $stop
    if ($n -eq 12) { Screen "dymek-$w" }
    [void][T]::SetCursorPos(5, 5); [BpIcons]::Pause(1000); $p1 = $ui.Film.Position.TotalSeconds; [BpIcons]::Pause(1000); $p2 = $ui.Film.Position.TotalSeconds
    Log ("[$w] 12 razy OK; dymek widoczny=$shown, film w tym czasie +{0:N2} s, po zniknieciu dymka: film +{1:N2} s na sekunde" -f $held, ($p2 - $p1))
  } catch { Log "BLAD: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" } finally { if (-not $script:closed) { $win.Close() } } }); $run.Start()

'@
$mark = '[void]$win.ShowDialog()'
$key = "auth_access_token = '0'"
if (-not $code.Contains($mark) -or -not $code.Contains($key)) { Log 'Brak miejsca na test'; exit 1 }
$code = $code.Replace($mark, $probe + $mark).Replace($key, 'auth_access_token = $(if ($env:BP_KEY) { $env:BP_KEY } else { "0" })')
[IO.File]::WriteAllText("$PSScriptRoot\BlackPanther-test.ps1", $code, (New-Object Text.UTF8Encoding $true))
$Error.Clear()
if ($env:WARIANT -like 'stare*') { $f = "$PSScriptRoot\BlackPanther-test.ps1"; $old = [IO.File]::ReadAllText($f).Replace('DispatcherTimer(DispatcherPriority.Normal)', 'DispatcherTimer(DispatcherPriority.Background)'); [IO.File]::WriteAllText($f, $old, (New-Object Text.UTF8Encoding $true)) }
Add-Type -AssemblyName PresentationFramework, WindowsBase
Add-Type -ReferencedAssemblies WindowsBase, ([T].Assembly.Location) -TypeDefinition @"
using System; using System.IO; using System.Threading; using System.Windows.Threading;
public static class D {
    // gdy test stanie: które priorytety kolejki jeszcze działają i czy pomaga ruch myszki
    public static void Watch(Dispatcher d, string file, string name) {
        T.Beat = DateTime.UtcNow.Ticks;
        var t = new Thread(() => { while (true) { Thread.Sleep(500);
            long was = Interlocked.Read(ref T.Beat); if (new TimeSpan(DateTime.UtcNow.Ticks - was).TotalSeconds < 14) continue;
            string s = "[" + name + "] stoi po probie " + T.Say + ": ";
            foreach (var p in new[] { DispatcherPriority.Send, DispatcherPriority.Normal, DispatcherPriority.Render, DispatcherPriority.Input, DispatcherPriority.Background }) {
                var o = d.BeginInvoke(p, new Action(() => { })); s += p + "=" + (o.Wait(TimeSpan.FromSeconds(1.5)) == DispatcherOperationStatus.Completed ? "tak " : "NIE ");
            }
            T.SetCursorPos(5, 5); Thread.Sleep(4000);
            s += "| po zjechaniu myszka rusza=" + (Interlocked.Read(ref T.Beat) != was);
            File.AppendAllText(file, s + "\r\n");
            if (Interlocked.Read(ref T.Beat) == was) System.Diagnostics.Process.GetCurrentProcess().Kill();
        } }); t.IsBackground = true; t.Start();
    }
}
"@
[D]::Watch([Windows.Threading.Dispatcher]::CurrentDispatcher, "$out\kolejka.txt", $env:WARIANT)
try { . "$PSScriptRoot\BlackPanther-test.ps1" } catch { Log "WYJATEK: $($_.Exception.Message) @ $($_.InvocationInfo.PositionMessage)" }
Log "Bledy PowerShella: $($Error.Count)"; foreach ($e in $Error | Select-Object -First 15) { Log " - $($e.Exception.Message) @ $($e.InvocationInfo.ScriptLineNumber): $("$($e.InvocationInfo.Line)".Trim())" }
