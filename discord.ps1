# Towarzysz gry: pilnuje nazwy i ikony jej okna i pokazuje ją na Discordzie. Kończy się razem z grą, a gdy się wywaliła, otwiera launcher.
param([int]$gameId, [string]$client, [string]$details, [string]$state, [string]$title, [string]$icon, [string]$music)
$ErrorActionPreference = 'Stop'
$game = Get-Process -Id $gameId -ErrorAction SilentlyContinue
if (-not $game) { exit }

# Po awarii otwiera launcher, który wyjaśni jej przyczynę. Po zwykłym wyjściu z gry nic się nie dzieje.
function Close-Companion {
    try {
        $last = [IO.File]::ReadAllText("$PSScriptRoot\runtime\sesja.json") | ConvertFrom-Json
        if ($last.id -eq $gameId) {
            . "$PSScriptRoot\awarie.ps1"
            $open = $null
            $name = 'BlackPanther.' + ($PSScriptRoot.ToLowerInvariant() -replace '[^a-z0-9]', '_')
            # otwarty launcher sam zauważy awarię
            if ([Threading.Mutex]::TryOpenExisting($name, [ref]$open)) { $open.Dispose() }
            elseif (Find-Crash $last.dir ([datetime]$last.since) $gameId) { Start-Process "$PSScriptRoot\Black Panther.exe" -WorkingDirectory $PSScriptRoot }
        }
    } catch { }
    exit
}

# Gra sama zmienia nazwę okna (np. po wejściu na serwer), więc osobny wątek co chwilę ją poprawia
if ($title) {
    Add-Type -TypeDefinition @"
using System; using System.Diagnostics; using System.IO; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class BpWindow {
    delegate bool Each(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Each each, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr a, string b, uint flags, uint wait, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr a, IntPtr b, uint flags, uint wait, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr module, string file, uint type, int w, int h, uint flags);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    static IntPtr small, big; static int ticks;
    // moduł Muzyka w grze zostawia plik "wlacz": dopiero wtedy startuje skrypt, który czyta, co gra na komputerze
    static Process player; static DateTime started;
    static void Music(string folder, string script, int process) {
        try {
            if (!File.Exists(folder + "\\wlacz") || !File.Exists(script) || (DateTime.UtcNow - started).TotalSeconds < 20 || (player != null && !player.HasExited)) return;
            started = DateTime.UtcNow;
            var start = new ProcessStartInfo(Environment.SystemDirectory + "\\WindowsPowerShell\\v1.0\\powershell.exe", "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" " + process + " \"" + folder + "\"");
            start.UseShellExecute = false; start.CreateNoWindow = true;
            player = Process.Start(start);
        } catch { }
    }
    public static void Watch(int process, string title, string icon, string folder, string script) {
        if (icon != "brak") { big = LoadImage(IntPtr.Zero, icon, 1, GetSystemMetrics(11), GetSystemMetrics(12), 16); small = LoadImage(IntPtr.Zero, icon, 1, GetSystemMetrics(49), GetSystemMetrics(50), 16); }
        Each each = (window, data) => {
            int owner; GetWindowThreadProcessId(window, out owner);
            if (owner != process) return true;
            var text = new StringBuilder(260); GetClassName(window, text, 260);
            // tylko okno gry: zależnie od wersji ma klasę GLFW, SDL albo LWJGL; okna z błędami loaderów zostawiamy
            string kind = text.ToString();
            if (!kind.StartsWith("GLFW") && !kind.StartsWith("SDL") && kind != "LWJGL") return true;
            text.Clear(); GetWindowText(window, text, 260);
            IntPtr done;
            if (text.Length > 0 && text.ToString() != title) SendMessageTimeout(window, 0x000C, IntPtr.Zero, title, 2, 500, out done);
            // gra ustawia swoją ikonę chwilę po otwarciu okna
            if (ticks % 8 == 0 && small != IntPtr.Zero) { SendMessageTimeout(window, 0x0080, IntPtr.Zero, small, 2, 500, out done); SendMessageTimeout(window, 0x0080, (IntPtr)1, big, 2, 500, out done); }
            return true;
        };
        var thread = new Thread(() => { while (true) { EnumWindows(each, IntPtr.Zero); if (folder != "brak" && ticks % 4 == 0) Music(folder, script, process); ticks++; Thread.Sleep(250); } });
        thread.IsBackground = true; thread.Start();
    }
}
"@
    [BpWindow]::Watch($gameId, $title, $icon, $(if ($music) { $music } else { 'brak' }), "$PSScriptRoot\muzyka.ps1")
}
if ($client -notmatch '^\d+$') { $game.WaitForExit(); Close-Companion }
$began = [long]($game.StartTime.ToUniversalTime() - [DateTime]'1970-01-01').TotalSeconds

function Send-Frame($pipe, [int]$kind, $data) {
    $body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $data -Depth 6 -Compress))
    $frame = [BitConverter]::GetBytes($kind) + [BitConverter]::GetBytes($body.Length) + $body
    $task = $pipe.WriteAsync($frame, 0, $frame.Length)
    # zawieszony Discord nie może nas zatrzymać po zamknięciu gry
    while (-not $task.Wait(2000)) { if ($game.HasExited) { Close-Companion } }
}
# Czyta dokładnie $count bajtów; $null, gdy Discord się rozłączył albo gra się skończyła
function Read-Bytes($pipe, [int]$count) {
    $buffer = New-Object byte[] $count
    for ($got = 0; $got -lt $count; $got += $n) {
        $task = $pipe.ReadAsync($buffer, $got, $count - $got)
        while (-not $task.Wait(2000)) { if ($game.HasExited) { return $null } }
        $n = $task.Result
        if ($n -le 0) { return $null }
    }
    return , $buffer
}

while (-not $game.HasExited) {
    foreach ($i in 0..9) {
        $pipe = New-Object IO.Pipes.NamedPipeClientStream '.', "discord-ipc-$i", 'InOut', 'Asynchronous'
        try {
            $pipe.Connect(200)
            Send-Frame $pipe 0 @{ v = 1; client_id = $client }
            $sent = $false
            while ($head = Read-Bytes $pipe 8) {
                $kind = [BitConverter]::ToInt32($head, 0); $length = [BitConverter]::ToInt32($head, 4)
                if ($length -lt 0 -or $length -gt 1MB) { break }
                $text = if ($length) { $body = Read-Bytes $pipe $length; if ($null -eq $body) { break }; [Text.Encoding]::UTF8.GetString($body) } else { '{}' }
                if ($kind -eq 2) { break }                                        # Discord zamyka połączenie
                if ($kind -eq 3) { Send-Frame $pipe 4 ($text | ConvertFrom-Json) } # ping
                if ($kind -eq 1 -and -not $sent) {
                    $sent = $true
                    Send-Frame $pipe 1 @{ cmd = 'SET_ACTIVITY'; nonce = [Guid]::NewGuid().ToString(); args = @{ pid = $gameId; activity = @{
                        details = $details; state = $state; timestamps = @{ start = $began }
                        assets = @{ large_image = 'https://raw.githubusercontent.com/Donromek/Black-Panther-Client/main/tlo/logo.png'; large_text = 'Black Panther Client' } } } }
                }
            }
        } catch { } finally { $pipe.Dispose() }
        if ($game.HasExited) { Close-Companion }
    }
    # Discord jest wyłączony: sprawdzamy co jakiś czas, czy się włączył
    [void]$game.WaitForExit(20000)
}
Close-Companion
