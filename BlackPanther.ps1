# Black Panther Launcher - sam pobiera i uruchamia Minecrafta (bez MultiMC)
Add-Type -AssemblyName System.Windows.Forms, PresentationFramework, PresentationCore, WindowsBase, System.Net.Http, System.IO.Compression, System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 16
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$cfg = Get-Content "$root\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$utf8 = New-Object System.Text.UTF8Encoding $false
$game = "$root\game"          # mody, światy, ustawienia gry
$runtime = "$root\runtime"    # Minecraft, biblioteki, zasoby i Java
$java = "$runtime\java\bin\javaw.exe"
$launchFile = "$runtime\launch.json"

function Set-Status($text) {
    $ui.Status.Text = $text
    Update-Window
}
# Odświeża okno i obsługuje kliknięcia w trakcie długiej pracy
function Update-Window { $win.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::Background) }
function Wait-Until([scriptblock]$done, [scriptblock]$tick = {}) {
    while (-not (& $done)) {
        & $tick
        # okno działa także w trakcie czekania; zwykły Start-Sleep zatrzymywałby animacje
        [BpIcons]::Pause(25)
        if ($script:closed) { throw 'Zamknięto launcher.' }
        Assert-Going
    }
}
# Anuluj przy starcie gry: najbliższe czekanie albo sprawdzenie przerywa całą pracę
function Assert-Going { if ($script:cancel) { throw 'Anulowano uruchamianie gry.' } }
# Okienko na tle launchera. Pierwszy akapit krótkiego tekstu jest tytułem. $list: wiersze @{ title, icon, from, to }.
function Set-Dialog($text, $title, $list) {
    if (-not $title) {
        $parts = $text -split '\r?\n\s*\n', 2
        if ($parts[0].Length -le 70) { $title = $parts[0]; $text = [string]$parts[1] } else { $title = 'Black Panther' }
    }
    $ui.DialogTitle.Text = $title
    $ui.DialogText.Text = "$text".Trim()
    $ui.DialogText.Visibility = if ($ui.DialogText.Text) { 'Visible' } else { 'Collapsed' }
    $ui.DialogList.Children.Clear()
    foreach ($item in $list) {
        if ($item -is [Windows.UIElement]) { [void]$ui.DialogList.Children.Add($item); continue }
        if ($item.text) {
            $row = New-Row 'NewsRow'
            $row.FindName('title').Text = $item.title
            $row.FindName('text').Text = $item.text
            [void]$ui.DialogList.Children.Add($row)
            continue
        }
        $row = New-Row 'ChangeRow'
        Set-RowIcon $row $item.icon $item.title
        $row.FindName('title').Text = $item.title
        $row.FindName('from').Text = $item.from
        $row.FindName('to').Text = $item.to
        [void]$ui.DialogList.Children.Add($row)
    }
    $ui.DialogScroll.Visibility = if ($list) { 'Visible' } else { 'Collapsed' }
    $ui.DialogScroll.ScrollToTop()
    if ($ui.Dialog.Visibility -ne 'Visible') {
        $ui.Dialog.Visibility = 'Visible'
        if ([Windows.SystemParameters]::ClientAreaAnimation) { $ui.Dialog.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation 0, 1, ([Windows.Duration][TimeSpan]::FromMilliseconds(140)))); Show-Smooth $ui.DialogBox }
    }
}
function Show-Dialog($text, $title, $list, $yes, $no) {
    if (-not $win.IsVisible) {
        $buttons = if ($no) { 'YesNo' } else { 'OK' }
        return [Windows.MessageBox]::Show([BpLang]::T($text), 'Black Panther', $buttons) -in 'Yes', 'OK'
    }
    # pytanie nie może się schować za oknem z kontami
    if ($script:grid -and [BpGrid]::Active) { $win.WindowState = 'Normal'; [void]$win.Activate() }
    # dwa okienka naraz: drugie czeka, aż gracz odpowie na pierwsze
    Wait-Until { -not $script:asking }
    $ask = [pscustomobject]@{ answer = $false; frame = New-Object Windows.Threading.DispatcherFrame }
    $script:asking = $ask
    try {
        if ($win.WindowState -eq 'Minimized') { $win.WindowState = 'Normal' }
        $ui.DialogWork.Visibility = 'Collapsed'
        $ui.DialogButtons.Visibility = 'Visible'
        $ui.DialogYes.Content = $yes
        $ui.DialogNo.Content = $no
        $ui.DialogNo.Visibility = if ($no) { 'Visible' } else { 'Collapsed' }
        Set-Dialog $text $title $list
        $before = [Windows.Input.Keyboard]::FocusedElement
        [void]$ui.DialogYes.Focus()
        [Windows.Threading.Dispatcher]::PushFrame($ask.frame)
        if (-not $script:closed) { $ui.Dialog.Visibility = 'Collapsed'; if ($before -is [Windows.UIElement]) { [void]$before.Focus() } }
    } finally { $script:asking = $null }
    return $ask.answer
}
function Close-Dialog([bool]$answer) {
    if (-not $script:asking) { return }
    $script:asking.answer = $answer
    $script:asking.frame.Continue = $false
}
function Show-Info($text, $title) { [void](Show-Dialog $text $title $null 'OK' '') }
function Confirm-Action($text, $yes = 'Tak', $no = 'Anuluj', $title, $list) { Show-Dialog $text $title $list $yes $no }
# To samo okienko w trakcie dłuższej pracy: pasek i opis powtarzają to, co widać na dole okna
function Show-Work($title, $list) {
    if ($script:asking) { return }
    $ui.DialogButtons.Visibility = 'Collapsed'
    $ui.DialogWork.Visibility = 'Visible'
    Set-Dialog '' $title $list
    [void]$ui.Dialog.Focus()
}
function Hide-Work { if (-not $script:asking -and -not $script:closed) { $ui.Dialog.Visibility = 'Collapsed' } }
# Krótkie potwierdzenie w rogu, znika samo
function Set-Done($text) {
    Set-Status $text
    $ui.ToastText.Text = $text
    if ($ui.Toast.Visibility -ne 'Visible') { $ui.Toast.Visibility = 'Visible'; Show-Smooth $ui.Toast -14 }
    $toastTimer.Stop(); $toastTimer.Start()
}
function Assert-Closed {
    if ($script:busy) { throw 'Poczekaj, aż launcher skończy przygotowywać grę.' }
    if (Get-Process javaw -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$runtime\java", [StringComparison]::OrdinalIgnoreCase) }) { throw 'Najpierw zamknij grę.' }
}
# Gry włączone przez ten launcher
function Get-Running {
    @(Get-CimInstance Win32_Process -Filter "Name='javaw.exe'" | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith("$runtime\java", [StringComparison]::OrdinalIgnoreCase) })
}
# Multikonta mogą działać obok siebie i obok jednej zwykłej gry
function Assert-CanPlay {
    if ($script:busy) { throw 'Poczekaj, aż launcher skończy przygotowywać grę.' }
    if ($current.multi) { return }
    if (Get-Running | Where-Object { -not (Get-SlotNumber $_) }) { throw 'Najpierw zamknij grę.' }
}
# ---------------------------------------------------------------- ustawienia
$settingsFile = "$root\settings.json"
$firstRun = -not (Test-Path -LiteralPath $settingsFile)
$settings = @{ ram = 4096; altRam = 2048; oneWindow = $false; gridSlots = @(1, 2, 3, 4); groups = @(); revive = $true; width = 1280; height = 720; jvm = ''; prelaunch = ''; gpu = $false; discord = $true; console = $false; farm = $false; clicker = $false; animation = $null; lang = ''; profile = ''; seen = ''; servers = @(); webhook = ''; clash = ''; color = '' }
if (Test-Path -LiteralPath "$root\ram.txt") { $settings.ram = [int](Get-Content -LiteralPath "$root\ram.txt") }
if (Test-Path -LiteralPath $settingsFile) {
    try {
        $saved = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($settings.Keys)) { if ($null -ne $saved.$k) { $settings[$k] = $saved.$k } }
    } catch { }
}

# Kolor przycisków, przełączników i oczu pantery: fiolet z logo albo dawna limonka z ustawień
$lime = $settings.color -eq 'limonka'
$accent = if ($lime) { '#C6D478' } else { '#A17CF3' }

# 2.6 zapisywała limit 512 MB, za mały na serwery z wieloma graczami
if ($settings.altRam -lt 1024) { $settings.altRam = 2048 }

# ---------------------------------------------------------------- język
$languages = [ordered]@{ pl = 'Polski'; en = 'English'; de = 'Deutsch'; es = 'Español'; fr = 'Français'; uk = 'Українська'; cs = 'Čeština' }
Add-Type -ReferencedAssemblies PresentationCore, PresentationFramework, WindowsBase, System.Xaml, System.Core -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Text; using System.Text.RegularExpressions;
using System.Windows; using System.Windows.Controls; using System.Windows.Documents; using System.Windows.Media;
// Tłumaczy napisy okna tuż przed ich narysowaniem, więc reszta launchera może zostać po polsku.
// Plik języka: wiersze "polski => obcy", \n to nowy wiersz, a {0}, {1} to wartości wstawiane przez launcher.
public static class BpLang {
    class Form { public Regex Find; public string Text; }
    static readonly Dictionary<string, string> words = new Dictionary<string, string>();
    static readonly Dictionary<string, Form> forms = new Dictionary<string, Form>();
    static readonly Dictionary<string, string> done = new Dictionary<string, string>();
    static readonly object gate = new object();
    static bool on, walking;
    // Późniejszy plik uzupełnia i zastępuje wcześniejszy
    public static void Load(string path) {
        foreach (var line in File.ReadAllLines(path, Encoding.UTF8)) {
            int i = line.IndexOf(" => ", StringComparison.Ordinal);
            if (i < 1) continue;
            string from = line.Substring(0, i).Replace("\\n", "\n"), to = line.Substring(i + 4).Replace("\\n", "\n");
            if (!Regex.IsMatch(from, @"\{\d\}")) { words[from] = to; continue; }
            forms[from] = new Form { Find = new Regex("^" + Regex.Replace(Regex.Escape(from), @"\\\{(\d)}", "(?<v$1>.+?)") + "$", RegexOptions.Singleline | RegexOptions.CultureInvariant), Text = to };
        }
        on = true;
    }
    public static Func<string, string> Get() { return T; }
    public static string T(string s) {
        if (!on || string.IsNullOrEmpty(s)) return s;
        lock (gate) {
            string t;
            if (done.TryGetValue(s, out t)) return t;
            t = Find(s, 0);
            if (done.Count > 4000) done.Clear();
            done[s] = t; done[t] = t;
            return t;
        }
    }
    static string Find(string s, int depth) {
        string t;
        if (words.TryGetValue(s, out t)) return t;
        if (depth > 3) return s;
        if (s.IndexOf('\r') >= 0) s = s.Replace("\r\n", "\n");
        foreach (var f in forms.Values) {
            var m = f.Find.Match(s);
            if (m.Success) return Regex.Replace(f.Text, @"\{(\d)\}", x => Find(m.Groups["v" + x.Groups[1].Value].Value, depth + 1));
        }
        // kilka akapitów albo zdań sklejonych w jeden napis
        foreach (var gap in new[] { "\n\n", "\n", ". " }) {
            if (s.IndexOf(gap, StringComparison.Ordinal) < 0) continue;
            var parts = s.Split(new[] { gap }, StringSplitOptions.None); bool any = false;
            for (int i = 0; i < parts.Length; i++) {
                bool dot = gap == ". " && i < parts.Length - 1;
                string part = dot ? parts[i] + "." : parts[i], now = Find(part, depth + 1);
                if (now == part && dot) { now = Find(parts[i], depth + 1); if (now == parts[i]) now = part; else now += "."; }
                if (now != part) any = true;
                parts[i] = now;
            }
            if (any) return string.Join(gap == ". " ? " " : gap, parts);
        }
        return s;
    }
    public static void Attach(Window win) {
        if (!on) return;
        win.LayoutUpdated += delegate {
            if (walking) return;
            walking = true;
            try { Walk(win); } finally { walking = false; }
        };
    }
    static void Walk(DependencyObject o) {
        var e = o as FrameworkElement;
        if (e != null) {
            if (e.Visibility == Visibility.Collapsed || e.Name == "ConsoleHistory") return;
            var tip = e.ToolTip as string;
            if (tip != null) { var t = T(tip); if (t != tip) e.ToolTip = t; }
        }
        var block = o as TextBlock;
        if (block != null) {
            // napisy przycisków tworzy sam przycisk, więc tłumaczy się jego treść
            if (block.TemplatedParent != null) return;
            var text = block.ReadLocalValue(TextBlock.TextProperty) as string;
            if (text != null) { var t = T(text); if (t != text) block.Text = t; } else Inlines(block.Inlines);
            return;
        }
        var box = o as ContentControl;
        if (box != null && !(box is ComboBoxItem)) {
            var text = box.Content as string;
            if (text != null) { var t = T(text); if (t != text) box.Content = t; }
        }
        for (int i = 0, n = VisualTreeHelper.GetChildrenCount(o); i < n; i++) Walk(VisualTreeHelper.GetChild(o, i));
    }
    static void Inlines(InlineCollection all) {
        // kopia listy, bo zmiana tekstu unieważnia jej przeglądanie
        foreach (var x in new List<Inline>(all)) {
            var run = x as Run; var span = x as Span;
            if (run != null) { var t = T(run.Text); if (t != run.Text) run.Text = t; }
            if (span != null) Inlines(span.Inlines);
        }
    }
}
'@
# nowy gracz dostaje język swojego Windowsa, a dotychczasowy zostaje przy polskim
if (-not $languages.Contains([string]$settings.lang)) {
    $system = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
    $settings.lang = if (-not $firstRun) { 'pl' } elseif ($languages.Contains($system)) { $system } else { 'en' }
}
# angielski uzupełnia napisy, których w innym języku jeszcze nie ma
if ($settings.lang -ne 'pl') {
    foreach ($l in @('en', $settings.lang) | Select-Object -Unique) { if (Test-Path -LiteralPath "$root\tlo\jezyk-$l.txt") { [BpLang]::Load("$root\tlo\jezyk-$l.txt") } }
}
function Save-Settings {
    $w = 0; $h = 0
    if (-not [int]::TryParse($ui.Width.Text, [ref]$w) -or -not [int]::TryParse($ui.Height.Text, [ref]$h) -or $w -lt 320 -or $h -lt 240) {
        throw 'Podaj poprawną rozdzielczość (minimum 320 x 240).'
    }
    $hook = $ui.Webhook.Text.Trim()
    if ($hook -and $hook -notmatch $hookRule) { throw $hookError }
    $settings.webhook = $hook
    $script:gpuBefore = $settings.gpu
    if ($current.multi) { $settings.altRam = [int]$ui.Ram.Value } elseif ($current.builtIn) { $settings.ram = [int]$ui.Ram.Value } else { $current.ram = [int]$ui.Ram.Value; Save-Profile $current }
    $settings.width = $w; $settings.height = $h
    $settings.jvm = $ui.Jvm.Text.Trim()
    $settings.prelaunch = $ui.PreLaunch.Text.Trim()
    $settings.gpu = [bool]$ui.Gpu.IsChecked
    $settings.discord = [bool]$ui.Discord.IsChecked
    $settings.oneWindow = [bool]$ui.OneWindow.IsChecked
    $settings.gridSlots = [int[]]@($ui.GridPick.Children | Where-Object { $_.Tag -and $_.IsChecked } | ForEach-Object { $_.Tag })
    $settings.revive = [bool]$ui.Revive.IsChecked
    Write-Settings
}
function Write-Settings { [IO.File]::WriteAllText($settingsFile, ($settings | ConvertTo-Json -Depth 4), $utf8) }

# ---------------------------------------------------------------- pobieranie
Add-Type -ReferencedAssemblies System.Net.Http -TypeDefinition @"
using System; using System.Collections.Generic; using System.IO; using System.Net.Http;
using System.Security.Cryptography; using System.Threading; using System.Threading.Tasks;
public class BpFetcher {
    class Job { public string Url, Path, Sha1; public long Size; }
    readonly string root; readonly List<Job> jobs = new List<Job>(); readonly HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    readonly CancellationTokenSource stop = new CancellationTokenSource();
    long done; public long Total; public long Done { get { return Interlocked.Read(ref done); } }
    public BpFetcher(string root) { this.root = Path.GetFullPath(root).TrimEnd('\\') + "\\"; }
    public void Add(string url, string relative, string sha1, long size) {
        string path = Path.GetFullPath(Path.Combine(root, relative));
        if (!path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new IOException("Niedozwolona ścieżka: " + relative);
        if (!url.StartsWith("https://")) throw new IOException("Niedozwolony adres: " + url);
        if (seen.Add(path)) { jobs.Add(new Job { Url = url, Path = path, Sha1 = sha1, Size = size }); Total += size; }
    }
    public void Cancel() { stop.Cancel(); }
    public Task Start() {
        return Task.Factory.StartNew(() => {
            using (var http = new HttpClient { Timeout = TimeSpan.FromMinutes(10) })
                Parallel.ForEach(jobs, new ParallelOptions { MaxDegreeOfParallelism = 12, CancellationToken = stop.Token }, j => Get(http, j));
        }, TaskCreationOptions.LongRunning);
    }
    // "git:" przed sumą oznacza sumę liczoną tak jak w Git (z nagłówkiem "blob rozmiar")
    public static bool Valid(string path, string sha1) {
        if (!File.Exists(path)) return false;
        bool git = sha1.StartsWith("git:");
        using (var f = File.OpenRead(path)) using (var h = SHA1.Create()) {
            if (git) { var head = System.Text.Encoding.ASCII.GetBytes("blob " + f.Length + (char)0); h.TransformBlock(head, 0, head.Length, head, 0); }
            var buffer = new byte[81920]; int n;
            while ((n = f.Read(buffer, 0, buffer.Length)) > 0) h.TransformBlock(buffer, 0, n, buffer, 0);
            h.TransformFinalBlock(buffer, 0, 0);
            return BitConverter.ToString(h.Hash).Replace("-", "").Equals(git ? sha1.Substring(4) : sha1, StringComparison.OrdinalIgnoreCase);
        }
    }
    public static Task<string[]> Sums(string[] paths) {
        return Task.Factory.StartNew(() => {
            var sums = new string[paths.Length];
            Parallel.For(0, paths.Length, new ParallelOptions { MaxDegreeOfParallelism = 4 }, i => {
                try { using (var f = File.OpenRead(paths[i])) using (var h = SHA1.Create()) sums[i] = BitConverter.ToString(h.ComputeHash(f)).Replace("-", "").ToLowerInvariant(); }
                catch (IOException) { sums[i] = ""; }
            });
            return sums;
        }, TaskCreationOptions.LongRunning);
    }
    void Get(HttpClient http, Job j) {
        if (Valid(j.Path, j.Sha1)) { Interlocked.Add(ref done, j.Size); return; }
        Directory.CreateDirectory(Path.GetDirectoryName(j.Path));
        string tmp = j.Path + ".tmp";
        for (int attempt = 1; ; attempt++) {
            long got = 0;
            try {
                using (var r = http.GetAsync(j.Url, HttpCompletionOption.ResponseHeadersRead, stop.Token).Result) {
                    r.EnsureSuccessStatusCode();
                    using (var input = r.Content.ReadAsStreamAsync().Result) using (var output = File.Create(tmp)) {
                        var buffer = new byte[81920]; int n;
                        while ((n = input.Read(buffer, 0, buffer.Length)) > 0) {
                            stop.Token.ThrowIfCancellationRequested();
                            output.Write(buffer, 0, n); got += n; Interlocked.Add(ref done, n);
                        }
                    }
                }
                if (!Valid(tmp, j.Sha1)) throw new IOException("Uszkodzony plik: " + Path.GetFileName(j.Path));
                if (File.Exists(j.Path)) File.Delete(j.Path);
                File.Move(tmp, j.Path);
                return;
            } catch (Exception) {
                Interlocked.Add(ref done, -got);
                if (attempt == 4 || stop.IsCancellationRequested) throw;
                Thread.Sleep(700 * attempt);
            }
        }
    }
}
"@

# Stan serwerów i lista zapisana w grze
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.IO.Compression; using System.Net.Sockets;
using System.Runtime.InteropServices; using System.Text; using System.Threading.Tasks;
public static class BpServers {
    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode)] static extern int DnsQuery_W(string name, ushort type, uint options, IntPtr extra, out IntPtr result, IntPtr reserved);
    [DllImport("dnsapi.dll")] static extern void DnsRecordListFree(IntPtr list, int type);
    // wynik: czas połączenia w ms, nowa linia i odpowiedź serwera; pusty napis, gdy serwer nie działa
    public static Task<string> Ask(string address) {
        return Task.Factory.StartNew(() => { try { return Query(address); } catch (Exception) { return ""; } }, TaskCreationOptions.LongRunning);
    }
    // duże serwery trzymają prawdziwy adres w rekordzie SRV
    static void FindReal(ref string host, ref int port) {
        IntPtr list;
        if (DnsQuery_W("_minecraft._tcp." + host, 33, 0, IntPtr.Zero, out list, IntPtr.Zero) != 0) return;
        try {
            for (IntPtr r = list; r != IntPtr.Zero; r = Marshal.ReadIntPtr(r)) {
                if (Marshal.ReadInt16(r, IntPtr.Size * 2) != 33) continue;
                int data = IntPtr.Size * 2 + 16;
                host = Marshal.PtrToStringUni(Marshal.ReadIntPtr(r, data));
                port = (ushort)Marshal.ReadInt16(r, data + IntPtr.Size + 4);
                return;
            }
        } finally { DnsRecordListFree(list, 1); }
    }
    static void Number(Stream s, int v) { uint u = (uint)v; do { byte b = (byte)(u & 127); u >>= 7; s.WriteByte((byte)(u != 0 ? b | 128 : b)); } while (u != 0); }
    static int Number(Stream s) {
        int v = 0;
        for (int shift = 0; shift < 35; shift += 7) { int b = s.ReadByte(); if (b < 0) throw new EndOfStreamException(); v |= (b & 127) << shift; if ((b & 128) == 0) return v; }
        throw new InvalidDataException();
    }
    static string Query(string address) {
        string host = address; int port = 25565, colon = address.LastIndexOf(':');
        if (colon > 0) { host = address.Substring(0, colon); port = int.Parse(address.Substring(colon + 1)); } else FindReal(ref host, ref port);
        using (var tcp = new TcpClient()) {
            var clock = Stopwatch.StartNew();
            var wait = tcp.BeginConnect(host, port, null, null);
            if (!wait.AsyncWaitHandle.WaitOne(4000)) return "";
            tcp.EndConnect(wait);
            long ms = Math.Max(1, clock.ElapsedMilliseconds);
            using (var net = tcp.GetStream()) {
                net.ReadTimeout = net.WriteTimeout = 4000;
                var hello = new MemoryStream(); var name = Encoding.UTF8.GetBytes(host);
                Number(hello, 0); Number(hello, -1); Number(hello, name.Length); hello.Write(name, 0, name.Length);
                hello.WriteByte((byte)(port >> 8)); hello.WriteByte((byte)port); Number(hello, 1);
                var send = new MemoryStream(); Number(send, (int)hello.Length); hello.WriteTo(send); Number(send, 1); Number(send, 0);
                net.Write(send.ToArray(), 0, (int)send.Length);
                Number(net);
                if (Number(net) != 0) return "";
                int size = Number(net), got = 0;
                if (size <= 0 || size > 1000000) return "";
                var text = new byte[size];
                while (got < size) {
                    int n = net.Read(text, got, size - got);
                    if (n <= 0 || clock.ElapsedMilliseconds > 10000) return "";
                    got += n;
                }
                return ms + "\n" + Encoding.UTF8.GetString(text);
            }
        }
    }
    // servers.dat z gry (format NBT): nazwa, tabulator, adres
    public static string[] Saved(string file) {
        var found = new List<string>();
        try {
            using (var r = new BinaryReader(new MemoryStream(File.ReadAllBytes(file)))) {
                if (r.ReadByte() != 10) return new string[0];
                Text(r);
                object list;
                if (!((Dictionary<string, object>)Value(r, 10, 0)).TryGetValue("servers", out list)) return new string[0];
                foreach (object o in (List<object>)list) {
                    var server = o as Dictionary<string, object>; object name, ip;
                    if (server != null && server.TryGetValue("ip", out ip)) found.Add((server.TryGetValue("name", out name) ? name : ip) + "\t" + ip);
                }
            }
        } catch (Exception) { }
        return found.ToArray();
    }
    // Wycina z servers.dat same wpisy, bajt w bajt. $at to miejsce rodzaju i liczby wpisów, $end to koniec listy.
    static List<KeyValuePair<string, byte[]>> Entries(byte[] data, out int at, out int end) {
        var found = new List<KeyValuePair<string, byte[]>>(); at = end = -1;
        using (var s = new MemoryStream(data)) using (var r = new BinaryReader(s)) {
            if (r.ReadByte() != 10) throw new InvalidDataException();
            Text(r);
            for (int t = r.ReadByte(); t != 0; t = r.ReadByte()) {
                if (Text(r) != "servers" || t != 9) { Value(r, t, 1); continue; }
                at = (int)s.Position;
                int item = r.ReadByte(), count = Int(r);
                if (count > 0 && item != 10) throw new InvalidDataException();
                for (int i = 0; i < count; i++) {
                    int from = (int)s.Position; object ip, hidden;
                    var server = (Dictionary<string, object>)Value(r, 10, 2);
                    // ukryte wpisy to ślad po "Połącz bezpośrednio", gracz ich nie zapisał
                    string address = server.TryGetValue("ip", out ip) ? (string)ip : "";
                    if (server.TryGetValue("hidden", out hidden) && hidden is byte && (byte)hidden != 0) address = "";
                    var raw = new byte[(int)s.Position - from]; Buffer.BlockCopy(data, from, raw, 0, raw.Length);
                    found.Add(new KeyValuePair<string, byte[]>(address, raw));
                }
                end = (int)s.Position;
            }
        }
        return found;
    }
    // Dopisuje do listy gracza serwery, których na niej nie ma. Zwraca nową zawartość pliku albo null, gdy nie ma czego dodać.
    public static byte[] Merge(byte[] mine, byte[] other, out int added) {
        int at, end, x, y; added = 0;
        if (mine == null || mine.Length == 0) mine = new byte[] { 10, 0, 0, 9, 0, 7, 115, 101, 114, 118, 101, 114, 115, 10, 0, 0, 0, 0, 0 };
        var have = new HashSet<string>(StringComparer.OrdinalIgnoreCase); var list = Entries(mine, out at, out end);
        if (at < 0) throw new InvalidDataException();
        foreach (var e in list) if (e.Key != "") have.Add(e.Key);
        var more = new MemoryStream();
        foreach (var e in Entries(other, out x, out y)) if (e.Key != "" && have.Add(e.Key)) { more.Write(e.Value, 0, e.Value.Length); added++; }
        if (added == 0) return null;
        int count = list.Count + added; var all = new MemoryStream();
        all.Write(mine, 0, at); all.WriteByte(10);
        foreach (int shift in new[] { 24, 16, 8, 0 }) all.WriteByte((byte)(count >> shift));
        all.Write(mine, at + 5, end - at - 5); more.WriteTo(all); all.Write(mine, end, mine.Length - end);
        return all.ToArray();
    }
    public class World { public string Name, Path, Version; public long Size; }
    public class Folder { public string Path; public World[] Worlds; public string[] Packs; public long PackSize; public int Servers, Mods; public long ModSize; public bool Options; public DateTime Used; }
    // Co da się przenieść z podanych folderów gry. Foldery, w których nic nie ma, pomija.
    public static Task<Folder[]> Look(string[] paths) {
        return Task.Factory.StartNew(() => {
            var all = new List<Folder>();
            foreach (string path in paths) try { var f = Look(path); if (f != null) all.Add(f); } catch (Exception) { }
            return all.ToArray();
        }, TaskCreationOptions.LongRunning);
    }
    static Folder Look(string path) {
        var f = new Folder { Path = path, Options = File.Exists(path + "\\options.txt") };
        var worlds = new List<World>(); var packs = new List<string>(); int x, y;
        if (Directory.Exists(path + "\\saves")) foreach (string dir in Directory.GetDirectories(path + "\\saves")) {
            if (!File.Exists(dir + "\\level.dat")) continue;
            worlds.Add(new World { Name = Path.GetFileName(dir), Path = dir, Size = Weigh(dir), Version = Version(dir + "\\level.dat") });
            var played = File.GetLastWriteTime(dir + "\\level.dat"); if (played > f.Used) f.Used = played;
        }
        foreach (string kind in new[] { "resourcepacks", "shaderpacks" }) if (Directory.Exists(path + "\\" + kind)) foreach (string item in Directory.GetFileSystemEntries(path + "\\" + kind)) {
            bool folder = Directory.Exists(item);
            if (!folder && !item.EndsWith(".zip", StringComparison.OrdinalIgnoreCase) && !(kind == "shaderpacks" && item.EndsWith(".zip.txt", StringComparison.OrdinalIgnoreCase))) continue;
            packs.Add(kind + "\\" + Path.GetFileName(item)); f.PackSize += folder ? Weigh(item) : new FileInfo(item).Length;
        }
        try { foreach (var e in Entries(File.ReadAllBytes(path + "\\servers.dat"), out x, out y)) if (e.Key != "") f.Servers++; } catch (Exception) { f.Servers = 0; }
        if (f.Options) { var changed = File.GetLastWriteTime(path + "\\options.txt"); if (changed > f.Used) f.Used = changed; }
        if (Directory.Exists(path + "\\mods")) foreach (var mod in new DirectoryInfo(path + "\\mods").GetFiles()) {
            if (!mod.Name.EndsWith(".jar", StringComparison.OrdinalIgnoreCase) && !mod.Name.EndsWith(".jar.disabled", StringComparison.OrdinalIgnoreCase)) continue;
            f.Mods++; f.ModSize += mod.Length; if (mod.LastWriteTime > f.Used && !f.Options) f.Used = mod.LastWriteTime;
        }
        f.Worlds = worlds.ToArray(); f.Packs = packs.ToArray();
        return worlds.Count + packs.Count + f.Servers + f.Mods > 0 || f.Options ? f : null;
    }
    static long Weigh(string dir) {
        long sum = 0;
        try {
            foreach (var i in new DirectoryInfo(dir).EnumerateFileSystemInfos()) {
                if ((i.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                var file = i as FileInfo; sum += file != null ? file.Length : Weigh(i.FullName);
            }
        } catch (IOException) { } catch (UnauthorizedAccessException) { }
        return sum;
    }
    // Wersja gry, w której świat był ostatnio otwarty; pusta przy światach sprzed 1.9
    static string Version(string file) {
        try {
            var data = new MemoryStream();
            using (var zip = new GZipStream(File.OpenRead(file), CompressionMode.Decompress)) zip.CopyTo(data);
            data.Position = 0;
            using (var r = new BinaryReader(data)) {
                if (r.ReadByte() != 10) return "";
                Text(r);
                var root = (Dictionary<string, object>)Value(r, 10, 0);
                return (string)((Dictionary<string, object>)((Dictionary<string, object>)root["Data"])["Version"])["Name"];
            }
        } catch (Exception) { return ""; }
    }
    // Otwarty świat trzyma swój plik session.lock
    public static bool InUse(string world) {
        string file = world + "\\session.lock";
        if (!File.Exists(file)) return false;
        try { using (File.Open(file, FileMode.Open, FileAccess.Read, FileShare.None)) return false; } catch (IOException) { return true; } catch (UnauthorizedAccessException) { return false; }
    }
    static int Int(BinaryReader r) { return r.ReadByte() << 24 | r.ReadByte() << 16 | r.ReadByte() << 8 | r.ReadByte(); }
    static string Text(BinaryReader r) { return Encoding.UTF8.GetString(r.ReadBytes(r.ReadByte() << 8 | r.ReadByte())); }
    static object Value(BinaryReader r, int type, int depth) {
        if (depth > 32) throw new InvalidDataException();
        switch (type) {
            case 1: return r.ReadByte();
            case 2: r.ReadBytes(2); return null;
            case 3: case 5: r.ReadBytes(4); return null;
            case 4: case 6: r.ReadBytes(8); return null;
            case 7: r.ReadBytes(Int(r)); return null;
            case 8: return Text(r);
            case 11: r.ReadBytes(checked(Int(r) * 4)); return null;
            case 12: r.ReadBytes(checked(Int(r) * 8)); return null;
            case 9: {
                int item = r.ReadByte(), count = Int(r); var list = new List<object>();
                for (int i = 0; i < count && item != 0; i++) list.Add(Value(r, item, depth + 1));
                return list;
            }
            case 10: {
                var map = new Dictionary<string, object>();
                for (int t = r.ReadByte(); t != 0; t = r.ReadByte()) { string key = Text(r); map[key] = Value(r, t, depth + 1); }
                return map;
            }
        }
        throw new InvalidDataException();
    }
}
"@

# Pliki multikont: naprawa pamięci podręcznej Fabric, wspólne paczki z serwerów i konsola kont
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.Linq; using System.Runtime.InteropServices; using System.Text; using System.Text.RegularExpressions;
public static class BpMulti {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool CreateHardLink(string link, string file, IntPtr security);

    // Przerwany zapis (np. brak miejsca albo wyłączony komputer) zostawia plik bez spisu treści na końcu
    public static bool Whole(string jar) {
        using (var s = new FileStream(jar, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
            int size = (int)Math.Min(s.Length, 65557); if (size < 22) return false;
            var end = new byte[size]; s.Seek(-size, SeekOrigin.End);
            for (int got = 0, n; got < size; got += n) if ((n = s.Read(end, got, size - got)) == 0) return false;
            for (int i = size - 22; i >= 0; i--) {
                if (BitConverter.ToUInt32(end, i) != 0x06054b50) continue;
                long length = BitConverter.ToUInt32(end, i + 12), start = BitConverter.ToUInt32(end, i + 16);
                if (start == 0xFFFFFFFF) return true;
                if (start + length > s.Length - size + i) continue;
                var first = new byte[4]; s.Seek(start, SeekOrigin.Begin);
                return s.Read(first, 0, 4) == 4 && (BitConverter.ToUInt32(first, 0) == 0x02014b50 || length == 0);
            }
            return false;
        }
    }
    // Usuwa uszkodzone pliki, które Fabric sam odtworzy przy starcie. Zwraca ich liczbę.
    public static int Repair(string game) {
        int bad = 0; string cache = Path.Combine(game, ".fabric");
        if (!Directory.Exists(cache)) return 0;
        foreach (string jar in Directory.GetFiles(cache, "*.jar", SearchOption.AllDirectories)) if (!Whole(jar)) { File.Delete(jar); bad++; }
        return bad;
    }
    static IEnumerable<string> Slots(string multi) {
        return Directory.Exists(multi) ? Directory.GetDirectories(multi, "konto-*").OrderBy(d => Number(d)) : Enumerable.Empty<string>();
    }
    // Numery kont z wybranej grupy; null to wszystkie
    public static int[] Only;
    static int[] Chosen(IEnumerable<int> slots) { var only = Only; return slots.Where(n => only == null || only.Contains(n)).OrderBy(n => n).ToArray(); }
    static int Number(string dir) { int n; return int.TryParse(Path.GetFileName(dir).Substring(6), out n) ? n : 0; }

    // Nowe konto dostaje gotowe pliki od innych, zamiast tworzyć je i pobierać od nowa
    public static void Share(string multi, int slot, string main, string version) {
        string mine = Path.Combine(multi, "konto-" + slot);
        var others = Slots(multi).Where(d => Number(d) != slot).ToList();
        string jars = Path.Combine(".fabric", "remappedJars", version), target = Path.Combine(mine, jars);
        if (version != "" && (!Directory.Exists(target) || Directory.GetFiles(target, "*.jar").Length == 0)) foreach (string other in others) {
            string from = Path.Combine(other, jars);
            if (!Directory.Exists(from)) continue;
            var files = Directory.GetFiles(from);
            if (files.Length == 0 || files.Any(f => !f.EndsWith(".jar") || !Whole(f))) continue;
            Directory.CreateDirectory(target);
            foreach (string f in files) {
                string to = Path.Combine(target, Path.GetFileName(f)), part = to + ".bp";
                File.Copy(f, part, true);
                if (!Whole(part)) { File.Delete(part); return; }
                File.Move(part, to);
            }
            break;
        }
        // paczki z serwerów: downloads\<id paczki>\<sha1>; gra i tak sprawdza sumę przed użyciem
        foreach (string other in others.Concat(new[] { main })) {
            string from = Path.Combine(other, "downloads");
            if (!Directory.Exists(from)) continue;
            foreach (string dir in Directory.GetDirectories(from)) foreach (string f in Directory.GetFiles(dir)) {
                if (!Regex.IsMatch(Path.GetFileName(f), "^[0-9a-f]{40}$") || File.GetLastWriteTimeUtc(f) > DateTime.UtcNow.AddMinutes(-1)) continue;
                string to = Path.Combine(mine, "downloads", Path.GetFileName(dir), Path.GetFileName(f));
                if (File.Exists(to)) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(to));
                // twarde dowiązanie: ten sam plik na dysku, bez kopiowania
                bool linked = false; try { linked = CreateHardLink(to, f, IntPtr.Zero); } catch (TypeLoadException) { }
                if (!linked) File.Copy(f, to);
            }
        }
    }

    // Konta, w których działa mod z konsolą. Zapisuje on numer procesu gry.
    public static int[] Listening(string multi) {
        var found = new List<int>();
        foreach (string dir in Slots(multi)) try {
            int pid; string file = Path.Combine(dir, "bp-konsola", "pid");
            if (!File.Exists(file) || !int.TryParse(File.ReadAllText(file), out pid)) continue;
            using (var p = Process.GetProcessById(pid)) if (p.ProcessName.StartsWith("java", StringComparison.OrdinalIgnoreCase)) found.Add(Number(dir));
        } catch (ArgumentException) { } catch (InvalidOperationException) { } catch (IOException) { }
        return found.ToArray();
    }
    // Ustawienia "nazwa:wartość" z głównego profilu. Przechodzą te, które zmieniły się tam od ostatniego razu,
    // więc to, co gracz ustawi w samym koncie, zostaje do następnej zmiany w głównym profilu.
    public static bool Follow(string from, string to, string seen, char sep, string skip) {
        if (!File.Exists(from)) return false;
        var name = new Func<string, string>(l => { int i = l.IndexOf(sep); return i < 1 || l[0] == '#' ? null : l.Substring(0, i); });
        var main = File.ReadAllLines(from, Encoding.UTF8).Where(l => name(l) != null && !Regex.IsMatch(l, skip)).ToList();
        var before = new HashSet<string>(File.Exists(seen) && File.Exists(to) ? File.ReadAllLines(seen, Encoding.UTF8) : new string[0]);
        var fresh = new Dictionary<string, string>();
        foreach (string l in main) if (!before.Contains(l)) fresh[name(l)] = l;
        if (fresh.Count == 0) return false;
        var lines = File.Exists(to) ? File.ReadAllLines(to, Encoding.UTF8).ToList() : new List<string>();
        for (int i = 0; i < lines.Count; i++) { string key = name(lines[i]), now; if (key != null && fresh.TryGetValue(key, out now)) { lines[i] = now; fresh.Remove(key); } }
        lines.AddRange(fresh.Values);
        File.WriteAllLines(to, lines, new UTF8Encoding(false));
        File.WriteAllLines(seen, main, new UTF8Encoding(false));
        return true;
    }
    // Lista serwerów (servers.dat): dopisuje te z głównego profilu, których konto nie ma. $seen: adresy już dopisane, żeby usunięty w koncie serwer nie wracał.
    public static bool FollowServers(string from, string to, string seen) {
        if (!File.Exists(from)) return false;
        if (!File.Exists(to)) { File.Copy(from, to); File.WriteAllLines(seen, Servers(File.ReadAllBytes(from)).Select(p => p.Key)); return true; }
        byte[] mine = File.ReadAllBytes(to); int start, end, count;
        var have = new HashSet<string>(Servers(mine, out start, out end, out count).Select(p => p.Key));
        if (File.Exists(seen)) have.UnionWith(File.ReadAllLines(seen));
        var all = Servers(File.ReadAllBytes(from)); var add = all.Where(p => have.Add(p.Key)).ToList();
        if (add.Count > 0) {
            // $start to miejsce typu i długości listy w pliku
            count += add.Count;
            byte[] head = { 10, (byte)(count >> 24), (byte)(count >> 16), (byte)(count >> 8), (byte)count };
            File.WriteAllBytes(to, mine.Take(start).Concat(head).Concat(mine.Skip(start + 5).Take(end - start - 5)).Concat(add.SelectMany(p => p.Value)).Concat(mine.Skip(end)).ToArray());
        }
        File.WriteAllLines(seen, have);
        return add.Count > 0;
    }
    static List<KeyValuePair<string, byte[]>> Servers(byte[] data) { int a, b, c; return Servers(data, out a, out b, out c); }
    static List<KeyValuePair<string, byte[]>> Servers(byte[] d, out int start, out int end, out int count) {
        var found = new List<KeyValuePair<string, byte[]>>(); start = end = count = 0;
        if (d[0] != 10) throw new InvalidDataException("servers.dat");
        int at = 3 + Short(d, 1);
        while (d[at] != 0) {
            int type = d[at]; string name = Text(d, at + 1); at += 3 + Short(d, at + 1);
            if (type != 9 || name != "servers") { at = Skip(d, at, type); continue; }
            start = at; count = Int(d, at + 1); int item = d[at]; at += 5;
            if (count > 0 && item != 10) throw new InvalidDataException("servers.dat");
            for (int i = 0; i < count; i++) {
                int from = at; string ip = "";
                while (d[at] != 0) { int t = d[at]; string key = Text(d, at + 1); at += 3 + Short(d, at + 1); if (t == 8 && key == "ip") ip = Text(d, at); at = Skip(d, at, t); }
                at++; found.Add(new KeyValuePair<string, byte[]>(ip.ToLowerInvariant(), d.Skip(from).Take(at - from).ToArray()));
            }
            end = at;
        }
        if (start == 0) throw new InvalidDataException("servers.dat");
        return found;
    }
    static int Short(byte[] d, int at) { return d[at] << 8 | d[at + 1]; }
    static int Int(byte[] d, int at) { return d[at] << 24 | d[at + 1] << 16 | d[at + 2] << 8 | d[at + 3]; }
    static string Text(byte[] d, int at) { return Encoding.UTF8.GetString(d, at + 2, Short(d, at)); }
    static int Skip(byte[] d, int at, int type) {
        if (type >= 1 && type <= 6) return at + new[] { 0, 1, 2, 4, 8, 4, 8 }[type];
        if (type == 7) return at + 4 + Int(d, at);
        if (type == 8) return at + 2 + Short(d, at);
        if (type == 11) return at + 4 + 4 * Int(d, at);
        if (type == 12) return at + 4 + 8 * Int(d, at);
        if (type == 9) { int item = d[at], n = Int(d, at + 1); at += 5; for (int i = 0; i < n; i++) at = Skip(d, at, item); return at; }
        if (type != 10) throw new InvalidDataException("servers.dat");
        while (d[at] != 0) { int t = d[at]; at += 3 + Short(d, at + 1); at = Skip(d, at, t); }
        return at + 1;
    }

    // Historia: czas, rodzaj i tekst w jednej linii, najwyżej 200 ostatnich
    static string Log(string multi) { return Path.Combine(multi, "historia-konsoli.txt"); }
    static void Remember(string multi, bool server, string text) {
        // hasła do kont na serwerach nie mogą zostać na dysku
        if (!server) text = Regex.Replace(text, @"^(/\S*(?:login|logowanie|zaloguj|register|reg|rejestracja|zarejestruj|password|passwd|haslo|hasło|pin|2fa)\S*|/l)\s+.+$", "$1 ***", RegexOptions.IgnoreCase);
        var all = History(multi).ToList(); string log = Log(multi); all.Add(DateTime.Now.ToString("dd.MM HH:mm") + "\t" + (server ? "serwer" : "czat") + "\t" + text);
        // najpierw obok, bo przerwany zapis zostawiał zepsute wpisy
        File.WriteAllLines(log + ".tmp", all.Skip(Math.Max(0, all.Count - 200)), new UTF8Encoding(false));
        File.Delete(log); File.Move(log + ".tmp", log);
    }
    // Zepsuty wpis, na przykład po nagłym wyłączeniu komputera, jest pomijany
    public static string[] History(string multi) { return File.Exists(Log(multi)) ? File.ReadAllLines(Log(multi), Encoding.UTF8).Where(l => l.IndexOf('\0') < 0 && l.Split('\t').Length >= 3).ToArray() : new string[0]; }
    public static DateTime HistoryTime(string multi) { return File.GetLastWriteTimeUtc(Log(multi)); }
    public static void Forget(string multi) { File.Delete(Log(multi)); }
    // Co stało się z kontami po "Wejdź na serwer"; pusty napis, gdy jeszcze nic nie wiadomo
    public static string Report(string multi) {
        var groups = new List<KeyValuePair<string, List<int>>>();
        foreach (int n in Listening(multi)) try {
            string file = Path.Combine(multi, "konto-" + n, "bp-konsola", "stan");
            if (!File.Exists(file)) continue;
            string text; using (var s = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(s, Encoding.UTF8)) text = r.ReadToEnd();
            var parts = text.Split(new[] { '\n' }, 2);
            string what = parts[0] == "weszlo" ? "Na serwerze" : parts[0] == "laczy" ? "Łączą się" : parts[0] == "niezalogowane" ? "Bez zalogowanego konta" : parts[0] == "odrzucone" ? "Nie weszły (" + (parts.Length > 1 && parts[1] != "" ? parts[1] : "powód na ekranie gry") + ")" : null;
            if (what == null) continue;
            var group = groups.FirstOrDefault(g => g.Key == what);
            if (group.Value == null) groups.Add(group = new KeyValuePair<string, List<int>>(what, new List<int>()));
            group.Value.Add(n);
        } catch (IOException) { }
        return string.Join(". ", groups.Select(g => g.Key + ": " + string.Join(", ", g.Value)));
    }
    // Kafelek konta: stan z moda, szczegóły (adres albo powód) i nick, który zostaje także po zamknięciu gry
    public static string[] Card(string multi, int slot) {
        string dir = Path.Combine(multi, "konto-" + slot, "bp-konsola");
        var parts = Peek(Path.Combine(dir, "karta")).Split(new[] { '\n' }, 2);
        return new[] { parts[0], parts.Length > 1 ? parts[1] : "", Peek(Path.Combine(dir, "nick")) };
    }
    static string Peek(string file) {
        if (!File.Exists(file)) return "";
        try { using (var s = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var r = new StreamReader(s, Encoding.UTF8)) return r.ReadToEnd().Trim(); }
        catch (IOException) { return ""; } catch (UnauthorizedAccessException) { return ""; }
    }
    // Przebieg sesji zapisuje mod: czas w ms, stan i szczegóły. Wypadnięcie to ekran rozłączenia zaraz po grze na serwerze,
    // a nieudane wejście się nie liczy.
    static string Flow(string multi, int slot) { return Path.Combine(multi, "konto-" + slot, "bp-konsola", "przebieg"); }
    static IEnumerable<string[]> Steps(string multi, int slot) { long t; return Peek(Flow(multi, slot)).Split('\n').Select(l => l.Split('\t')).Where(p => p.Length > 1 && long.TryParse(p[0], out t)); }
    static List<string[]> Lost(string multi, int slot) {
        var found = new List<string[]>(); string server = null; long left = 0;
        foreach (var p in Steps(multi, slot)) {
            long now = long.Parse(p[0]);
            if (p[1] == "serwer") { server = p.Length > 2 ? p[2] : ""; left = long.MaxValue; continue; }
            if (left == long.MaxValue) left = now;
            if (p[1] == "odrzucone" && server != null) { if (now - left < 3000) found.Add(new[] { p[0], server, p.Length > 2 ? p[2] : "" }); server = null; }
        }
        return found;
    }
    public static long Now() { return (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds; }
    // Konta, które wypadły po podanej chwili: czas, konto, nick, serwer i powód
    public static object[] Drops(string multi, long since) {
        var found = new List<object>();
        foreach (string dir in Slots(multi)) {
            int slot = Number(dir); var file = new FileInfo(Flow(multi, slot));
            if (!file.Exists || file.LastWriteTimeUtc < DateTime.UtcNow.AddMinutes(-2)) continue;
            foreach (var p in Lost(multi, slot)) if (long.Parse(p[0]) > since) found.Add(new[] { p[0], slot.ToString(), Peek(Path.Combine(dir, "bp-konsola", "nick")), p[1], p[2] });
        }
        return found.ToArray();
    }
    static long Mined(string file, string key) {
        long n; var m = Regex.Match(Peek(file), "^" + key + "=(\\d+)", RegexOptions.Multiline); return m.Success && long.TryParse(m.Groups[1].Value, out n) ? n : 0;
    }
    // Ostatnia sesja konta: ile sekund trwała, ile z tego na serwerze, ile razy wypadło, przedmioty i bloki z kopacza. Starsza niż doba się nie liczy.
    public static long[] Session(string multi, int slot) {
        var steps = Steps(multi, slot).ToList(); var file = new FileInfo(Flow(multi, slot));
        if (steps.Count == 0 || file.LastWriteTimeUtc < DateTime.UtcNow.AddDays(-1)) return null;
        long end = Math.Max(long.Parse(steps[steps.Count - 1][0]), (long)(file.LastWriteTimeUtc - new DateTime(1970, 1, 1)).TotalMilliseconds), on = 0;
        for (int i = 0; i < steps.Count; i++) if (steps[i][1] == "serwer") on += (i + 1 < steps.Count ? long.Parse(steps[i + 1][0]) : end) - long.Parse(steps[i][0]);
        string now = Path.Combine(multi, "konto-" + slot, "config", "kopaczlol-stats.properties"), before = Path.Combine(multi, "konto-" + slot, "bp-konsola", "kopacz-start");
        // po wyzerowaniu statystyk w kopaczu liczy się to, co przybyło od zera
        var mined = new[] { "items", "blocks" }.Select(k => { long a = Mined(before, k), b = Mined(now, k); return b < a ? b : b - a; }).ToArray();
        return new[] { (end - long.Parse(steps[0][0])) / 1000, on / 1000, Lost(multi, slot).Count, mined[0], mined[1] };
    }
    // Farmienie: rośliny, które umie mod, i inne spotykane nazwy
    static readonly string[] plants = { "nether_wart", "wheat", "carrots", "potatoes", "beetroots", "sweet_berries", "sugar_cane", "cactus", "bamboo", "melon", "pumpkin" };
    static readonly Dictionary<string, string> names = new Dictionary<string, string> {
        { "nether_warts", "nether_wart" }, { "netherwart", "nether_wart" }, { "wart", "nether_wart" }, { "warts", "nether_wart" }, { "wheats", "wheat" }, { "carrot", "carrots" }, { "potato", "potatoes" }, { "potatos", "potatoes" },
        { "beetroot", "beetroots" }, { "beet", "beetroots" }, { "beets", "beetroots" }, { "sweet_berry", "sweet_berries" }, { "sweet_berry_bush", "sweet_berries" }, { "berries", "sweet_berries" }, { "sugarcane", "sugar_cane" }, { "sugar_canes", "sugar_cane" },
        { "cane", "sugar_cane" }, { "cacti", "cactus" }, { "cactuses", "cactus" }, { "melons", "melon" }, { "watermelon", "melon" }, { "watermelons", "melon" }, { "pumpkins", "pumpkin" } };
    public static string Plant(string text) {
        string name = Regex.Replace((text ?? "").Trim().ToLowerInvariant(), "^minecraft:", ""); name = Regex.Replace(name, @"[\s\-_]+", "_");
        if (name == "") throw new ArgumentException("Wpisz nazwę rośliny po angielsku, na przykład wheat.");
        string known; if (names.TryGetValue(name, out known)) name = known;
        if (!plants.Contains(name)) throw new ArgumentException("Konta nie umieją tego zbierać. Wpisz jedną z tych nazw: " + string.Join(", ", plants) + ".");
        return name;
    }
    // Włączone konta z modem do farmienia. Plik mógł zostać z poprzedniego włączenia gry, więc numer procesu musi się zgadzać.
    static Dictionary<int, string[]> Farmers(string multi) {
        var found = new Dictionary<int, string[]>();
        foreach (int n in Listening(multi)) {
            string dir = Path.Combine(multi, "konto-" + n, "bp-konsola"); var parts = Peek(Path.Combine(dir, "farma")).Split('\n');
            if (parts.Length > 1 && parts[0] == Peek(Path.Combine(dir, "pid"))) found[n] = parts;
        }
        return found;
    }
    // Rozkaz dla wszystkich kont: nazwa rośliny albo "stop"
    public static string Farm(string multi, string plant) {
        var slots = Chosen(Farmers(multi).Keys);
        if (slots.Length == 0 && Only != null) throw new ArgumentException("Żadne konto z wybranej grupy nie jest włączone.");
        if (slots.Length == 0) throw new ArgumentException("Żadne włączone konto nie ma moda Black Panther Farmienie. Włącz farmienie w Ustawieniach i uruchom konta ponownie.");
        foreach (int n in slots) {
            string file = Path.Combine(multi, "konto-" + n, "bp-konsola", "farma.rozkaz");
            File.WriteAllText(file + ".tmp", plant, new UTF8Encoding(false));
            File.Delete(file); File.Move(file + ".tmp", file);
        }
        return (plant == "stop" ? "Zatrzymano konta: " : "Zbierają " + plant + ", konta: ") + string.Join(", ", slots);
    }
    // Co robią konta; pusty napis, gdy żadne nie farmi
    public static string FarmReport(string multi) {
        var words = new[] { "zbiera", "Zbierają", "szuka", "Szukają", "czeka", "Czekają, aż urośnie", "brak", "Nie widzą tej rośliny", "droga", "Nie mogą dojść", "pelny", "Mają pełny plecak", "poza", "Nie są w świecie", "blad", "Farmienie się zepsuło" };
        var all = Farmers(multi); var lines = new List<string>(); int sum = 0;
        for (int i = 0; i < words.Length; i += 2) {
            var group = all.Where(p => p.Value[1] == words[i]).OrderBy(p => p.Key).ToList();
            if (group.Count > 0) lines.Add(words[i + 1] + ": " + string.Join(", ", group.Select(p => p.Key)));
            foreach (var p in group) { int n; if (p.Value.Length > 2 && int.TryParse(p.Value[2], out n)) sum += n; }
        }
        return lines.Count == 0 ? "" : string.Join(". ", lines) + ". Zebrano razem: " + sum;
    }
    public static Func<string> Reporter(string multi) { return () => Report(multi); }
    // Dla wspólnego okna, które działa także po zamknięciu launchera
    public static Func<bool, string, string> Sender(string multi) { return (server, text) => Send(multi, server, text); }
    // Zostawia każdemu kontu ten sam czat albo adres serwera. Zwraca opis dla gracza.
    public static string Send(string multi, bool server, string text) {
        text = Regex.Replace(new string((text ?? "").Where(c => c >= ' ' && c != 127 && c != '\u00a7').ToArray()), " +", " ").Trim();
        if (text == "") throw new ArgumentException(server ? "Wpisz adres serwera." : "Wpisz wiadomość albo komendę.");
        if (server && !Regex.IsMatch(text, @"^[A-Za-z0-9._\-]{1,253}(:\d{1,5})?\z")) throw new ArgumentException("To nie jest adres serwera. Wpisz na przykład mc.serwer.pl.");
        if (text.Length > 256) throw new ArgumentException("Najwyżej 256 znaków.");
        var slots = Chosen(Listening(multi));
        if (slots.Length == 0 && Only != null) throw new ArgumentException("Żadne konto z wybranej grupy nie jest włączone.");
        if (slots.Length == 0) throw new ArgumentException("Żadne włączone konto nie ma jeszcze konsoli. Zamknij wszystkie konta i włącz je ponownie.");
        string away = ""; var states = slots.ToDictionary(n => n, n => Card(multi, n)[0]);
        if (server) {
            var busy = slots.Where(n => states[n] == "serwer" || states[n] == "laczy").ToArray();
            if (busy.Length == slots.Length) throw new ArgumentException("Wszystkie włączone konta są już połączone. Żeby zmienić serwer, kliknij najpierw Wyjdź z serwera.");
            if (busy.Length > 0) away = ". Pominięte, bo już połączone: " + string.Join(", ", busy);
            slots = slots.Except(busy).ToArray();
        } else {
            // konto, które się wczytuje albo jest w menu, zgubiłoby komendę bez śladu
            var there = slots.Where(n => states[n] == "serwer" || states[n] == "swiat").ToArray();
            if (there.Length == 0) throw new ArgumentException("Żadne konto nie jest jeszcze na serwerze. Poczekaj, aż wejdą, i wyślij ponownie.");
            if (there.Length < slots.Length) away = ". Nie są na serwerze: " + string.Join(", ", slots.Except(there));
            slots = there;
        }
        var ready = new List<string>();
        foreach (int n in slots) {
            string file = Path.Combine(multi, "konto-" + n, "bp-konsola", DateTime.UtcNow.Ticks.ToString("d19"));
            File.WriteAllText(file + ".tmp", (server ? "serwer\n" : "czat\n") + text, new UTF8Encoding(false));
            ready.Add(file);
        }
        if (server) foreach (int n in slots) File.Delete(Path.Combine(multi, "konto-" + n, "bp-konsola", "stan"));
        // najpierw wszystkie pliki, potem nazwy, żeby konta ruszyły razem
        foreach (string file in ready) File.Move(file + ".tmp", file + ".txt");
        try { Remember(multi, server, text); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        return "Wysłano na konta: " + string.Join(", ", slots) + away;
    }
    // Wszystkie konta wychodzą z serwera naraz, także te, które dopiero się łączą
    public static string Quit(string multi) {
        var slots = Chosen(Listening(multi)); var there = slots.Where(n => { string s = Card(multi, n)[0]; return s == "serwer" || s == "laczy"; }).ToArray();
        foreach (int n in slots) {
            string file = Path.Combine(multi, "konto-" + n, "bp-konsola", DateTime.UtcNow.Ticks.ToString("d19"));
            File.WriteAllText(file + ".tmp", "wyjscie"); File.Move(file + ".tmp", file + ".txt");
        }
        if (there.Length == 0) throw new ArgumentException("Żadne konto nie jest na serwerze.");
        return "Wychodzą z serwera: " + string.Join(", ", there);
    }
    // Jedno konto po awarii wraca tam, gdzie było
    public static void Join(string multi, int slot, string address) {
        if (!Regex.IsMatch(address ?? "", @"^[A-Za-z0-9._\-]{1,253}(:\d{1,5})?\z")) return;
        string file = Path.Combine(multi, "konto-" + slot, "bp-konsola", DateTime.UtcNow.Ticks.ToString("d19"));
        File.WriteAllText(file + ".tmp", "serwer\n" + address, new UTF8Encoding(false)); File.Move(file + ".tmp", file + ".txt");
    }
    // Serwer, na którym konto było w ostatniej chwili działania gry
    public static string LastServer(string multi, int slot) { var last = Steps(multi, slot).LastOrDefault(); return last != null && last[1] == "serwer" && last.Length > 2 ? last[2] : null; }

    [StructLayout(LayoutKind.Sequential)] struct Memory { public uint Size, Faults; public UIntPtr PeakWork, Work, A, B, C, D, Page, PeakPage; }
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr process, out long start, out long end, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern bool K32GetProcessMemoryInfo(IntPtr process, ref Memory memory, uint size);
    static readonly Dictionary<int, long[]> spent = new Dictionary<int, long[]>();
    // Ile gra zużywa: MB pamięci i procent całego procesora od poprzedniego pytania (za pierwszym razem -1)
    public static double[] Usage(int pid) {
        IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return null;
        try {
            var m = new Memory(); m.Size = (uint)Marshal.SizeOf(typeof(Memory)); long start, end, kernel, user;
            if (!K32GetProcessMemoryInfo(h, ref m, m.Size) || !GetProcessTimes(h, out start, out end, out kernel, out user)) return null;
            long now = DateTime.UtcNow.Ticks; long[] old; double part = -1;
            if (spent.TryGetValue(pid, out old) && old[2] == start && now - old[0] > 5000000) part = Math.Min(100, Math.Max(0, 100.0 * (kernel + user - old[1]) / (now - old[0]) / Environment.ProcessorCount));
            spent[pid] = new[] { now, kernel + user, start };
            return new[] { m.Work.ToUInt64() / 1048576.0, part };
        } finally { CloseHandle(h); }
    }
    public static Func<string> Quitter(string multi) { return () => Quit(multi); }
    // Wczytana gra co pół minuty odświeża datę przebiegu. Gdy przestaje, to się zawiesiła.
    public static bool Frozen(string multi, int slot) {
        var file = new FileInfo(Flow(multi, slot)); return Card(multi, slot)[0] != "" && file.Exists && file.LastWriteTimeUtc < DateTime.UtcNow.AddSeconds(-100);
    }
}
'@

# Reguły z plików Mojang: tylko Windows x64, bez trybów dodatkowych (demo, quick play)
function Test-Rules($rules) {
    if (-not $rules) { return $true }
    $ok = $false
    foreach ($r in $rules) {
        if ($r.features) { continue }
        if ($r.os.name -and $r.os.name -ne 'windows') { continue }
        if ($r.os.arch -eq 'x86') { continue }
        $ok = $r.action -eq 'allow'
    }
    return $ok
}
function Select-Arguments($list) {
    foreach ($a in $list) {
        if ($a -is [string]) { $a } elseif (Test-Rules $a.rules) { foreach ($v in $a.value) { $v } }
    }
}

# Pobiera pliki z kolejki, pokazując postęp
function Wait-Fetch($fetch, $label) {
    $task = $fetch.Start()
    $ui.Progress.Visibility = 'Visible'
    # pobierania jest kilka, więc każde zajmuje część drogi do 80%, a resztę dopełnia start gry
    $from = $script:load
    try {
        Wait-Until { $task.IsCompleted } {
            $ui.Progress.Value = 100 * $fetch.Done / [Math]::Max(1, $fetch.Total)
            Set-Eyes ($from + (0.8 - $from) * 0.7 * $ui.Progress.Value / 100)
            $ui.Status.Text = "${label}: {0:N1} z {1:N1} MB" -f ($fetch.Done / 1MB), ($fetch.Total / 1MB)
        }
    } catch {
        $fetch.Cancel()
        # przerwane pliki muszą się zwolnić, zanim gracz znowu kliknie Graj
        $limit = (Get-Date).AddSeconds(5)
        while ($script:cancel -and -not $script:closed -and -not $task.IsCompleted -and (Get-Date) -lt $limit) { [BpIcons]::Pause(25) }
        throw
    } finally { $ui.Progress.Visibility = 'Collapsed' }
    if ($task.IsFaulted) { throw "Pobieranie nie powiodło się. Spróbuj ponownie, pobrane pliki zostały zachowane.`n`n $($task.Exception.Flatten().InnerExceptions[0].GetBaseException().Message)" }
}

# Zapytanie do serwisu internetowego; okno cały czas działa. Z $body wysyła dane (POST).
$web = New-Object Net.Http.HttpClient
$web.Timeout = [TimeSpan]::FromSeconds(25)
[void]$web.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', 'minecraft-launcher')
function Invoke-Web($url, $body, [switch]$raw) {
    $task = if ($null -ne $body) {
        $web.PostAsync($url, (New-Object Net.Http.StringContent (ConvertTo-Json $body -Depth 6 -Compress), ([Text.Encoding]::UTF8), 'application/json'))
    } else { $web.GetAsync($url) }
    Wait-Until { $task.IsCompleted }
    $site = ([Uri]$url).Host
    if ($task.Status -ne 'RanToCompletion') { throw "Brak połączenia z $site. Sprawdź internet i spróbuj ponownie." }
    if (-not $task.Result.IsSuccessStatusCode) { throw "$site odpowiada błędem $([int]$task.Result.StatusCode)." }
    $text = $task.Result.Content.ReadAsStringAsync().Result
    if ($raw) { return $text }
    return ($text | ConvertFrom-Json)
}

# ---------------------------------------------------------------- profile
# Profil "Black Panther" to folder game obok launchera. Pozostałe leżą w profiles\<nazwa>, każdy z własnymi modami i światami.
$profilesDir = "$root\profiles"
$loaderNames = @{ vanilla = 'bez modów'; fabric = 'Fabric'; quilt = 'Quilt'; neoforge = 'NeoForge'; forge = 'Forge' }
$builtInId = 'blackpanther'
# Kropka na początku: żaden profil gracza nie dostanie takiej nazwy folderu
$multiDir = "$profilesDir\.multikonta"
$multiMax = 16

function Get-Profiles {
    [pscustomobject]@{ id = $builtInId; name = 'Black Panther'; minecraft = $cfg.minecraft; loader = 'fabric'; loaderVersion = ''; ram = 0
        client = $true; modpack = ''; icon = ''; warned = $false; dir = $root; game = "$root\game"; launch = "$runtime\launch.json"; builtIn = $true; multi = $false; tiers = $false }
    # ta sama wersja gry co główny profil, więc niczego nie pobiera drugi raz
    [pscustomobject]@{ id = 'multikonta'; name = 'Multikonta'; minecraft = $cfg.minecraft; loader = 'fabric'; loaderVersion = ''; ram = 0
        client = $true; modpack = ''; icon = ''; warned = $false; dir = $multiDir; game = "$multiDir\game"; launch = "$runtime\launch.json"; builtIn = $true; multi = $true; tiers = $false }
    if (-not (Test-Path -LiteralPath $profilesDir)) { return }
    foreach ($d in Get-ChildItem -LiteralPath $profilesDir -Directory | Sort-Object CreationTime) {
        $file = "$($d.FullName)\profile.json"
        if ($d.Name -like '.*' -or -not (Test-Path -LiteralPath $file)) { continue }
        try { $p = [IO.File]::ReadAllText($file) | ConvertFrom-Json } catch { continue }
        if (-not $loaderNames.ContainsKey([string]$p.loader) -or $p.minecraft -notmatch '^[\w\.\- ]+$') { continue }
        [pscustomobject]@{ id = $d.Name; name = [string]$p.name; minecraft = [string]$p.minecraft; loader = [string]$p.loader; loaderVersion = [string]$p.loaderVersion
            ram = [int]$p.ram; client = [bool]$p.client; modpack = [string]$p.modpack; icon = [string]$p.icon; warned = [bool]$p.warned
            tiers = [bool]$p.tiers; dir = $d.FullName; game = "$($d.FullName)\game"; launch = "$($d.FullName)\launch.json"; builtIn = $false }
    }
}
function Save-Profile($p) {
    if ($p.builtIn) { return }
    [IO.File]::WriteAllText("$($p.dir)\profile.json", ($p | Select-Object name, minecraft, loader, loaderVersion, ram, client, modpack, icon, warned, tiers | ConvertTo-Json), $utf8)
}
function Get-LoaderText($p) { if ($p.loader -eq 'vanilla') { 'bez modów' } else { "z $($loaderNames[$p.loader])" } }
function Get-Ram { if ($current.multi) { $settings.altRam } elseif ($current.builtIn -or $current.ram -lt 1024) { $settings.ram } else { $current.ram } }

# Od tej chwili Graj, Mody, Ustawienia i Naprawa dotyczą wybranego profilu
function Select-Profile($p) {
    $script:current = $p
    $script:game = $p.game
    $script:launchFile = $p.launch
    if ($settings.profile -ne $p.id) { $settings.profile = $p.id; Write-Settings }
}

# ---------------------------------------------------------------- multikonta
# Mody są wspólne (folder game), a każde okno ma swój folder konto-N: wybrane konto, ustawienia i logi.
# Listę zapisanych kont łączy launcher (BpKonta), bo okna nadpisywałyby sobie nawzajem jeden plik.
$slots = @{}     # numer konta -> działająca gra
function Get-SlotDir($n) { "$multiDir\konto-$n" }
function Get-GameDirs { if (-not $current.multi) { $game } else { @(1..$multiMax | ForEach-Object { Get-SlotDir $_ } | Where-Object { Test-Path -LiteralPath $_ }) } }
function Get-SlotNumber($p) { if ($p.CommandLine -match ([regex]::Escape("$multiDir\konto-") + '(\d+)')) { [int]$matches[1] } else { 0 } }
function Read-Slots {
    Remove-Dead
    $slots.Clear()
    foreach ($p in Get-Running) {
        $n = Get-SlotNumber $p
        $process = if ($n) { Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue }
        # uchwyt wzięty teraz pozwala odczytać później, z jakim kodem gra się zamknęła
        if ($process) { try { [void]$process.Handle } catch { }; $slots[$n] = $process }
    }
}
# wolne konta, po wybraniu grupy tylko z niej
function Get-Group { @($settings.groups | Where-Object { $_.name -eq $script:group })[0] }
function Get-GroupSlots { $group = Get-Group; if ($group) { @($group.slots | ForEach-Object { [int]$_ }) } else { 1..$multiMax } }
function Get-FreeSlots { @(Get-GroupSlots) | Where-Object { -not $slots.ContainsKey($_) } }
function Get-FreeSlot { [int]@(Get-FreeSlots)[0] }

$multiOptions = 'renderDistance:2', 'simulationDistance:5', 'entityDistanceScaling:0.5', 'maxFps:60', 'enableVsync:false', 'graphicsPreset:"custom"', 'ao:false', 'biomeBlendRadius:0',
    'chunkSectionFadeInTime:0.0', 'cutoutLeaves:false', 'entityShadows:false', 'mipmapLevels:0', 'maxAnisotropyBit:1', 'textureFiltering:0', 'improvedTransparency:false', 'particles:2', 'renderClouds:"false"', 'vignette:false',
    'weatherRadius:3', 'menuBackgroundBlurriness:0', 'prioritizeChunkUpdates:0', 'guiScale:2', 'fullscreen:false', 'pauseOnLostFocus:false', 'inactivityFpsLimit:"minimized"', 'bobView:false',
    'soundCategory_master:0.3', 'soundCategory_music:0.0', 'tutorialStep:none', 'skipMultiplayerWarning:true', 'joinedFirstServer:true', 'onboardAccessibility:false', 'realmsNotifications:false'
# Dynamic FPS: okno w tle rysuje 3 klatki, zminimalizowane żadnej. Mniej niż 2 klatki w tle spowalniałyby samą grę.
$multiFps = @{ enabled = $true; idle = @{ timeout = 0; condition = 'none' }; download_natives = $false; battery_tracker = @{ enabled = $false }
    states = @{
        hovered = @{ frame_rate_target = 15; enable_vsync = 'false'; volume_multipliers = @{ master = 0.0 } }
        unfocused = @{ frame_rate_target = 3; enable_vsync = 'false'; volume_multipliers = @{ master = 0.0 }; show_toasts = $false }
        invisible = @{ frame_rate_target = 0; enable_vsync = 'false'; volume_multipliers = @{ master = 0.0 }; show_toasts = $false } } } | ConvertTo-Json -Depth 5

# Z głównego profilu nie przechodzi to, co zwiększa zużycie (lista wyżej, paczki zasobów), ani ustawienia samego okna.
# Klawisze kopacza zostają z multikont, gdy główny profil ich nie ma, bo tam L otwiera postępy.
$multiKeep = '^(' + ((@($multiOptions -replace ':.*$') + 'version', 'lastServer', 'resourcePacks', 'incompatibleResourcePacks', 'fullscreenResolution', 'exclusiveFullscreen', 'overrideWidth', 'overrideHeight', 'startedCleanly', 'gamma') -join '|') + '):|^key_key\.kopaczlol\.\w+:key\.keyboard\.unknown$|^key_key\.advancements:key\.keyboard\.l$'
function Sync-Slot($dir) {
    $main = "$root\game"
    try { [void][BpMulti]::Follow("$main\options.txt", "$dir\options.txt", "$dir\config\bp-glowny-opcje.txt", ':', $multiKeep) } catch { }
    # ustawienia kopacza, bez statystyk
    try { [void][BpMulti]::Follow("$main\config\kopaczlol.properties", "$dir\config\kopaczlol.properties", "$dir\config\bp-glowny-kopacz.txt", '=', '^$') } catch { }
    try { [void][BpMulti]::FollowServers("$main\servers.dat", "$dir\servers.dat", "$dir\config\bp-glowny-serwery.txt") } catch { }
}

# Ustawienia powstają tylko wtedy, gdy ich brakuje, żeby zmiany gracza zostały
function Initialize-Slot($n) {
    $dir = Get-SlotDir $n
    $first = Get-SlotDir 1
    $new = -not (Test-Path -LiteralPath $dir)
    New-Item -ItemType Directory -Force "$dir\config" | Out-Null
    if ($new) {
        # lista serwerów z pierwszego konta albo z głównego profilu
        $servers = @("$first\servers.dat", "$root\game\servers.dat" | Where-Object { Test-Path -LiteralPath $_ })[0]
        if ($servers) { Copy-Item -LiteralPath $servers -Destination $dir }
    }
    if (-not (Test-Path -LiteralPath "$dir\options.txt")) {
        # po naprawie ustawień wszystko przechodzi od nowa
        foreach ($mark in 'bp-glowny-opcje.txt', 'bp-klawisze.txt') { if (Test-Path -LiteralPath "$dir\config\$mark") { Remove-Item -LiteralPath "$dir\config\$mark" } }
        if ($n -ne 1 -and (Test-Path -LiteralPath "$first\options.txt")) { Copy-Item -LiteralPath "$first\options.txt" -Destination $dir }
        else {
            $lines = @($multiOptions)
            if (Test-Path -LiteralPath "$root\game\options.txt") {
                # sterowanie i język takie jak w głównym profilu; wersja na początku, bo od niej zależy odczyt reszty
                $mine = @([IO.File]::ReadAllLines("$root\game\options.txt") | Where-Object { $_ -match '^(version|lang|mouseSensitivity|invertXMouse|invertYMouse|rawMouseInput|toggle\w+|autoJump|key_[^:]+):' })
                $lines = @($mine -match '^version:') + $lines + @($mine -notmatch '^version:')
            }
            [IO.File]::WriteAllLines("$dir\options.txt", [string[]]$lines, $utf8)
        }
    }
    # konta z wersji 2.5 raz dostają oszczędniejsze ustawienia; późniejsze zmiany gracza zostają
    if (-not (Test-Path -LiteralPath "$dir\config\bp-multi.txt")) {
        $lines = @([IO.File]::ReadAllLines("$dir\options.txt")) -replace '^renderDistance:4$', 'renderDistance:2'
        [IO.File]::WriteAllLines("$dir\options.txt", [string[]]$lines, $utf8)
        [IO.File]::WriteAllText("$dir\config\dynamic_fps.json", $multiFps, $utf8)
        [IO.File]::WriteAllText("$dir\config\bp-multi.txt", '2', $utf8)
    }
    Sync-Slot $dir
    # panel kopania nie ma własnego klawisza, a jego start dzieli L z postępami Minecrafta; raz na konto, żeby zmiany gracza zostały
    if (-not (Test-Path -LiteralPath "$dir\config\bp-klawisze.txt")) {
        $lines = @([IO.File]::ReadAllLines("$dir\options.txt"))
        # bez numeru wersji (4671 to Minecraft 1.21.11) gra pominęłaby klawisze
        if (-not ($lines -match '^version:')) { $lines = @('version:4671') + $lines }
        $keys = @{}
        foreach ($line in $lines) { if ($line -match '^key_([^:]+):(.+)$') { $keys[$Matches[1]] = $Matches[2] } }
        $new = @{}
        if ($keys['key.kopaczlol.panel'] -in $null, 'key.keyboard.unknown' -and $keys.Values -notcontains 'key.keyboard.k') { $new['key.kopaczlol.panel'] = 'key.keyboard.k' }
        if ($keys['key.kopaczlol.toggle'] -in $null, 'key.keyboard.l' -and $keys['key.advancements'] -in $null, 'key.keyboard.l') { $new['key.advancements'] = 'key.keyboard.unknown' }
        $lines = @($lines | Where-Object { $_ -notmatch '^key_([^:]+):' -or -not $new.ContainsKey($Matches[1]) }) + @($new.Keys | ForEach-Object { "key_${_}:$($new[$_])" })
        [IO.File]::WriteAllLines("$dir\options.txt", [string[]]$lines, $utf8)
        [IO.File]::WriteAllText("$dir\config\bp-klawisze.txt", '1', $utf8)
    }
    if (-not (Test-Path -LiteralPath "$dir\config\dynamic_fps.json")) { [IO.File]::WriteAllText("$dir\config\dynamic_fps.json", $multiFps, $utf8) }
    # konta we wspólnym oknie widać cały czas, więc rysują 5 klatek zamiast 3; własne ustawienie gracza zostaje
    $fps = if (Test-GridSlot $n) { 5 } else { 3 }
    # do wersji 2.45 we wspólnym oknie było 10 klatek
    $was = if ([IO.File]::ReadAllText("$dir\config\bp-multi.txt").Trim() -eq '2') { 3, 10 } else { 3, 5 }
    try {
        $dynamic = Get-Content -LiteralPath "$dir\config\dynamic_fps.json" -Raw | ConvertFrom-Json
        if ($dynamic.states.unfocused.frame_rate_target -in ($was -ne $fps)) {
            $dynamic.states.unfocused.frame_rate_target = $fps
            [IO.File]::WriteAllText("$dir\config\dynamic_fps.json", ($dynamic | ConvertTo-Json -Depth 8), $utf8)
        }
        [IO.File]::WriteAllText("$dir\config\bp-multi.txt", '3', $utf8)
    } catch { }
    return $dir
}

$place = Add-Type -Name Place -Namespace BlackPanther -PassThru -MemberDefinition @"
public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int w, int h, uint flags);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int how);
"@ | Where-Object { $_.Name -eq 'Place' }
# Cztery pierwsze okna w rogach ekranu, następne z lekkim przesunięciem
function Move-Slot($process, $n) {
    $rect = New-Object 'BlackPanther.Place+Rect'
    if (-not $place::GetWindowRect($process.MainWindowHandle, [ref]$rect)) { return }
    $area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $i = ($n - 1) % 4; $shift = 40 * [Math]::Floor(($n - 1) / 4)
    $x = if ($i % 2) { $area.Right - ($rect.Right - $rect.Left) - $shift } else { $area.Left + $shift }
    $y = if ($i -ge 2) { $area.Bottom - ($rect.Bottom - $rect.Top) - $shift } else { $area.Top + $shift }
    [void]$place::SetWindowPos($process.MainWindowHandle, [IntPtr]::Zero, $x, $y, 0, 0, 0x15)
}

# Alt + numer przełącza na to konto prosto z gry, Alt + ~ na następne. Gra trzyma mysz, więc bez tego trzeba by najpierw wyjść klawiszem Windows.
# Skróty są zajęte tylko wtedy, gdy na wierzchu jest gra z multikont albo wspólne okno.
Add-Type -TypeDefinition @'
using System; using System.Linq; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class BpKeys {
    delegate bool EnumProc(IntPtr window, IntPtr data);
    [StructLayout(LayoutKind.Sequential)] struct Msg { public IntPtr Window; public uint Id; public IntPtr W, L; public uint Time; public int X, Y, Private; }
    static volatile int[][] games = new int[0][];
    static Thread thread;
    // numery kont i procesy gier
    public static void Set(int[] numbers, int[] pids) {
        games = numbers.Select((n, i) => new[] { n, pids[i] }).OrderBy(g => g[0]).ToArray();
        if (thread != null || numbers.Length == 0) return;
        thread = new Thread(Run) { IsBackground = true, Name = "skroty" }; thread.Start();
    }
    static void Run() {
        var on = new bool[11]; Msg m;
        SetTimer(IntPtr.Zero, IntPtr.Zero, 200, IntPtr.Zero);
        while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) {
            if (m.Id == 0x312) { Switch((int)m.W); continue; }
            // zajęty przez inny program skrót spróbuje jeszcze raz za chwilę
            bool want = games.Length > 1 && Playing(); uint key;
            for (int i = 0; i < on.Length; i++) {
                if (want == on[i]) continue;
                key = i == 0 ? 0xC0u : (uint)(0x30 + i % 10);
                if (want) on[i] = RegisterHotKey(IntPtr.Zero, i, 0x4001, key); else { UnregisterHotKey(IntPtr.Zero, i); on[i] = false; }
            }
        }
    }
    static bool Playing() {
        IntPtr h = GetForegroundWindow(); uint pid; GetWindowThreadProcessId(h, out pid);
        if (games.Any(g => g[1] == pid)) return true;
        if (pid != GetCurrentProcessId()) return false;
        var name = new StringBuilder(64); GetClassName(h, name, 64); return name.ToString().StartsWith("WindowsForms");
    }
    static void Switch(int number) {
        var all = games; if (all.Length == 0) return;
        if (number == 0) {
            uint pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            int i = Array.FindIndex(all, g => g[1] == pid); number = all[(i + 1) % all.Length][0];
        }
        var game = all.FirstOrDefault(g => g[0] == number); if (game == null) return;
        IntPtr h = Find(game[1]); if (h == IntPtr.Zero || h == GetForegroundWindow()) return;
        if (IsIconic(h)) ShowWindowAsync(h, 9);
        SetForegroundWindow(h);
    }
    static IntPtr Find(int pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((w, d) => {
            uint p; GetWindowThreadProcessId(w, out p); if (p != pid || !IsWindowVisible(w)) return true;
            var name = new StringBuilder(20); GetClassName(w, name, 20); if (name.ToString() != "GLFW30") return true;
            found = w; return false;
        }, IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr window, int id, uint with, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr window, int id);
    [DllImport("user32.dll")] static extern int GetMessage(out Msg m, IntPtr window, uint from, uint to);
    [DllImport("user32.dll")] static extern IntPtr SetTimer(IntPtr window, IntPtr id, uint ms, IntPtr call);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int how);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder text, int max);
    [DllImport("kernel32.dll")] static extern uint GetCurrentProcessId();
}
'@

# Wspólne okno na wszystkie konta. Kod powstaje dopiero przy pierwszym koncie, żeby launcher startował szybciej.
$gridCode = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

// Jedno okno na wszystkie konta. Gry zostają osobnymi oknami (mysz i klawiatura działają zwyczajnie),
// tylko bez ramek i ustawione dokładnie na polach tego okna.
public static class BpGrid {
    public static Color Accent = Color.FromArgb(161, 124, 243);
    internal static volatile int[][] Wanted = new int[0][];
    internal static volatile string Note = "";
    // wybrana w launcherze grupa kont albo pusty napis
    public static volatile string Group = "";
    internal static volatile bool CanAdd, Leaving;
    internal static System.Windows.Controls.Primitives.ButtonBase Play;
    internal static string Art, Title;
    internal static Func<bool, string, string> Send;
    internal static Func<string> Report, Quit;
    public static Func<string, string> T = s => s;
    static Thread thread;
    static GridForm form;

    public static bool Active { get { var f = form; return f != null && f.Shown2; } }
    // Numery kont i procesy gier; pusta lista zwalnia okna
    public static void Set(int[] numbers, int[] pids, bool canAdd) {
        CanAdd = canAdd;
        Wanted = numbers.Select((n, i) => new[] { n, pids[i] }).OrderBy(x => x[0]).ToArray();
        if (thread != null || numbers.Length == 0) return;
        thread = new Thread(Run) { IsBackground = true, Name = "siatka" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
    }
    public static void Setup(string art, string title, System.Windows.Controls.Primitives.ButtonBase play) { Art = art; Title = title; Play = play; }
    // Wysyłanie z pola na dole okna: czy to adres serwera i tekst
    public static void Console(Func<bool, string, string> send, Func<string> report, Func<string> quit) { Report = report; Quit = quit; Send = send; }
    public static void Say(string text) { Note = T(text); }
    public static void Allow(bool add) { CanAdd = add; }
    // Kliknięty kafelek w launcherze: wspólne okno na wierzch, z tym kontem jako aktywnym
    public static void Open(int number) { var f = form; if (f != null && f.Shown2) f.BeginInvoke(new Action(() => f.Open(number))); }
    // Launcher się zamyka: okno zostaje, dopóki działa choć jedno konto
    public static void Leave() {
        CanAdd = false; Play = null; Note = ""; Leaving = true;
        if (thread != null) thread.Join();
    }
    static void Run() {
        try { SetThreadDpiAwarenessContext((IntPtr)(-4)); } catch (EntryPointNotFoundException) { }
        // nowo otwarty launcher przejmuje okna od poprzedniego
        using (var ask = new EventWaitHandle(false, EventResetMode.AutoReset, "BlackPanther.Siatka.Oddaj"))
        using (var own = new Mutex(false, "BlackPanther.Siatka")) {
            bool mine = false;
            try {
                try { mine = own.WaitOne(0); if (!mine) { ask.Set(); mine = own.WaitOne(5000); } } catch (AbandonedMutexException) { mine = true; }
                if (!mine) return;
                ask.Reset();
                using (form = new GridForm(ask)) { var h = form.Handle; Application.Run(); }
            } finally { form = null; if (mine) own.ReleaseMutex(); thread = null; }
        }
    }
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
}

class GridForm : Form {
    class Tile { public int N, Pid; public IntPtr H; public string Name = ""; public Rectangle Rect; public Size Old; public bool Docked; public Bitmap Shot; }
    class Zone { public Rectangle R; public int Id; public string Text; }
    delegate void HookProc(IntPtr hook, uint ev, IntPtr window, int obj, int child, uint thread, uint time);
    delegate bool EnumProc(IntPtr window, IntPtr data);
    [StructLayout(LayoutKind.Sequential)] struct Box { public int L, T, R, B; }

    const int Caption = 0xC00000, Thick = 0x40000, Boxes = 0x30000, Popup = unchecked((int)0x80000000);
    const uint NoSize = 1, NoMove = 2, NoZ = 4, NoActivate = 16, Changed = 32, Async = 0x4000;
    readonly List<Tile> tiles = new List<Tile>();
    readonly List<Zone> zones = new List<Zone>();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 200 };
    readonly EventWaitHandle ask;
    readonly HookProc hook;
    readonly IntPtr hookId;
    readonly PrivateFontCollection fonts = new PrivateFontCollection();
    readonly ITaskbarList bar;
    Font font;
    int fontDpi, big, active, hover = -99;
    bool leaving, wasMin;
    string shownNote = "", sent = "", shownGroup = "";
    bool shownAdd;
    readonly TextBox line = new TextBox { BorderStyle = BorderStyle.None, BackColor = Color.FromArgb(20, 22, 24), ForeColor = Color.FromArgb(236, 238, 241), MaxLength = 256, Visible = false };
    public volatile bool Shown2;

    public GridForm(EventWaitHandle ask) {
        this.ask = ask;
        Text = BpGrid.Title; BackColor = Color.FromArgb(6, 7, 8); AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.Manual;
        SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        try { Icon = new Icon(BpGrid.Art + "\\ikona-fiolet.ico"); } catch (Exception) { }
        try { fonts.AddFontFile(BpGrid.Art + "\\ChakraPetch-SemiBold.ttf"); } catch (Exception) { }
        MinimumSize = new Size(640, 420);
        var area = Screen.PrimaryScreen.WorkingArea;
        int w = area.Width * 88 / 100, h = area.Height * 90 / 100;
        Bounds = new Rectangle(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h);
        line.KeyDown += delegate(object s, KeyEventArgs e) { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; Say(false); } };
        Controls.Add(line);
        int dark = 1; DwmSetWindowAttribute(Handle, 20, ref dark, 4);
        try { bar = (ITaskbarList)new TaskbarList(); bar.HrInit(); } catch (Exception) { bar = null; }
        hook = OnForeground;
        hookId = SetWinEventHook(3, 3, IntPtr.Zero, hook, 0, 0, 0);
        timer.Tick += delegate { Tick(); };
        timer.Start();
    }

    float Scale2 { get { try { return GetDpiForWindow(Handle) / 96f; } catch (EntryPointNotFoundException) { return 1; } } }
    int S(int v) { return (int)Math.Round(v * Scale2); }

    // ---------------------------------------------------------------- gry
    void Tick() {
        if (ask.WaitOne(0)) { ReleaseAll(); Application.ExitThread(); return; }
        var want = BpGrid.Wanted;
        bool change = false;
        foreach (var t in tiles.ToArray()) {
            bool gone = t.H != IntPtr.Zero && !IsWindow(t.H);
            bool wanted = want.Any(x => x[0] == t.N && x[1] == t.Pid);
            if (!gone && wanted) continue;
            if (!gone && !BpGrid.Leaving) Free(t, tiles.IndexOf(t));
            else if (!gone) continue;
            tiles.Remove(t); change = true;
            if (t.Shot != null) t.Shot.Dispose();
            if (big == t.N) big = 0;
        }
        foreach (var x in want) {
            if (tiles.Any(t => t.N == x[0] && t.Pid == x[1])) continue;
            var h = Find(x[1]);
            if (h == IntPtr.Zero || !Answers(h)) continue;
            Box b; GetWindowRect(h, out b);
            tiles.Add(new Tile { N = x[0], Pid = x[1], H = h, Old = new Size(b.R - b.L, b.B - b.T) });
            tiles.Sort((a, c) => a.N.CompareTo(c.N));
            change = true;
        }
        if (tiles.Count == 0) {
            if (Visible) { Hide(); Shown2 = false; }
            if (BpGrid.Leaving) Application.ExitThread();
            return;
        }
        foreach (var t in tiles) {
            var text = new StringBuilder(300); InternalGetWindowText(t.H, text, 300);
            var s = text.ToString(); int i = s.IndexOf("Konto " + t.N + ": ", StringComparison.Ordinal);
            var name = i < 0 ? "" : s.Substring(i + ("Konto " + t.N + ": ").Length);
            if (name != t.Name) { t.Name = name; change = true; }
        }
        if (DateTime.UtcNow < watch && DateTime.UtcNow > look) {
            look = DateTime.UtcNow.AddSeconds(1);
            var now = BpGrid.T(BpGrid.Report()); if (now != "" && now != sent) { sent = now; change = true; }
        }
        if (BpGrid.Note != shownNote || AddVisible() != shownAdd || BpGrid.Send != null && BpGrid.Group != shownGroup) change = true;
        bool first = !Visible;
        if (first) {
            Show(); Shown2 = true;
            // program uruchomiony jako ukryty ma ukryte także pierwsze okno
            if (!IsWindowVisible(Handle)) ShowWindowAsync(Handle, 1);
        }
        if (change) Arrange();
        if (WindowState == FormWindowState.Minimized) return;
        foreach (var t in tiles) Dock2(t);
        // gry przestawiają się z opóźnieniem, więc sprawdzamy, czy żadna nie została pod wspólnym oknem
        for (var w = GetWindow(Handle, 2); w != IntPtr.Zero; w = GetWindow(w, 2)) {
            if (!tiles.Any(t => t.H == w && t.Docked)) continue;
            var front = GetForegroundWindow();
            Raise(tiles.Any(t => t.H == front) ? front : Handle);
            break;
        }
        if (first) { Activate(); Raise(IntPtr.Zero); }
        if (DateTime.UtcNow > nextShot && (DateTime.UtcNow > nextShot.AddSeconds(29) || Peeking())) { foreach (var t in tiles) Shoot(t); nextShot = DateTime.UtcNow.AddSeconds(1); Invalidate(); }
    }
    // Gry to osobne okna nad tym oknem, więc podgląd na pasku zadań i Alt+Tab pokazywałby puste tło.
    // Dlatego pod każdą grą leży jej obraz: co pół minuty, a gdy gracz patrzy na podgląd, co sekundę.
    DateTime nextShot;
    static readonly string[] Previews = { "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "TaskListThumbnailWnd", "XamlExplorerHostIslandWindow", "MultitaskingViewFrame", "TaskSwitcherWnd", "Xaml_WindowedPopupClass" };
    static bool Peeking() {
        foreach (var h in new[] { GetForegroundWindow(), GetAncestor(WindowFromPoint(Cursor.Position), 2) }) {
            var name = new StringBuilder(64); GetClassName(h, name, 64);
            if (Array.IndexOf(Previews, name.ToString()) >= 0) return true;
        }
        return false;
    }
    void Shoot(Tile t) {
        Box b;
        if (!t.Docked || IsIconic(t.H) || !Answers(t.H) || !GetWindowRect(t.H, out b) || b.R - b.L < 16 || b.B - b.T < 16) return;
        using (var full = new Bitmap(b.R - b.L, b.B - b.T, PixelFormat.Format32bppRgb)) {
            bool ok;
            using (var g = Graphics.FromImage(full)) { var dc = g.GetHdc(); try { ok = PrintWindow(t.H, dc, 2); } finally { g.ReleaseHdc(dc); } }
            // jednolity obraz to nieudana kopia, wtedy zostaje poprzedni albo nick
            int same = full.GetPixel(full.Width / 2, full.Height / 2).ToArgb(); bool blank = true;
            for (int i = 1; i < 12 && blank; i++) for (int j = 1; j < 12 && blank; j++) blank = full.GetPixel(full.Width * i / 12, full.Height * j / 12).ToArgb() == same;
            if (!ok || blank) return;
            int w = Math.Min(full.Width, 800), h = Math.Max(1, full.Height * w / full.Width);
            var small = new Bitmap(w, h, PixelFormat.Format32bppRgb);
            using (var g = Graphics.FromImage(small)) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.DrawImage(full, new Rectangle(0, 0, w, h)); }
            if (t.Shot != null) t.Shot.Dispose();
            t.Shot = small;
        }
    }
    static IntPtr Find(int pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((w, d) => {
            uint p; GetWindowThreadProcessId(w, out p);
            if (p != pid || !IsWindowVisible(w)) return true;
            var name = new StringBuilder(20); GetClassName(w, name, 20);
            if (name.ToString() != "GLFW30") return true;
            found = w; return false;
        }, IntPtr.Zero);
        return found;
    }
    // zajęta wczytywaniem gra nie może zatrzymać całego okna
    static bool Answers(IntPtr h) { IntPtr r; return SendMessageTimeout(h, 0, IntPtr.Zero, IntPtr.Zero, 2, 60, out r) != IntPtr.Zero; }

    void Dock2(Tile t) {
        int style = GetWindowLong(t.H, -16);
        if ((style & Popup) != 0) return; // pełny ekran (F11)
        if (IsIconic(t.H)) { ShowWindowAsync(t.H, 4); return; }
        int bare = style & ~(Caption | Thick | Boxes);
        Box b; GetWindowRect(t.H, out b);
        bool frame = bare != style;
        if (!frame && b.L == t.Rect.X && b.T == t.Rect.Y && b.R == t.Rect.Right && b.B == t.Rect.Bottom) return;
        if (frame) { if (!Answers(t.H)) return; SetWindowLong(t.H, -16, bare); }
        Place(t, frame ? Changed : 0);
        if (t.Docked) return;
        t.Docked = true; Tab(t, false);
        if (GetForegroundWindow() == t.H) { active = t.N; Raise(t.H); Invalidate(); } else Raise(GetForegroundWindow() == Handle ? IntPtr.Zero : Handle);
    }
    void Place(Tile t, uint flags) { SetWindowPos(t.H, IntPtr.Zero, t.Rect.X, t.Rect.Y, t.Rect.Width, t.Rect.Height, NoZ | NoActivate | Async | flags); }
    void Tab(Tile t, bool show) { if (bar == null) return; try { if (show) bar.AddTab(t.H); else bar.DeleteTab(t.H); } catch (COMException) { } }

    // Zwykłe okno z ramką, lekko przesunięte względem poprzedniego
    void Free(Tile t, int i) {
        int style = GetWindowLong(t.H, -16);
        if ((style & Popup) == 0) {
            SetWindowLong(t.H, -16, style | Caption | Thick | Boxes);
            ShowWindowAsync(t.H, 4);
            SetWindowPos(t.H, IntPtr.Zero, Math.Max(0, Left) + S(40) * i, Math.Max(0, Top) + S(40) * i, t.Old.Width, t.Old.Height, NoZ | NoActivate | Async | Changed);
        }
        Tab(t, true);
    }
    void ReleaseAll() { for (int i = 0; i < tiles.Count; i++) if (IsWindow(tiles[i].H)) Free(tiles[i], i); tiles.Clear(); }

    // ---------------------------------------------------------------- układ
    void Arrange() {
        if (WindowState == FormWindowState.Minimized || tiles.Count == 0) return;
        int top = S(40), gap = S(3), n = tiles.Count, foot = BpGrid.Send == null ? gap : S(40);
        var o = PointToScreen(Point.Empty);
        var area = new Rectangle(gap, top, ClientSize.Width - 2 * gap, ClientSize.Height - top - foot);
        var main = tiles.FirstOrDefault(t => t.N == big);
        if (main == null || n == 1) {
            int cols = (int)Math.Ceiling(Math.Sqrt(n)), rows = (n + cols - 1) / cols, i = 0;
            for (int r = 0; r < rows; r++) {
                int count = Math.Min(cols, n - i); // niepełny ostatni rząd wypełnia całą szerokość
                for (int c = 0; c < count; c++) tiles[i++].Rect = Cell(area, c, count, r, rows, gap);
            }
        } else {
            int side = area.Width / 5, rest = n - 1, cols = rest > 5 ? 2 : 1, rows = Math.Max(3, (rest + cols - 1) / cols), i = 0;
            main.Rect = new Rectangle(area.X, area.Y, area.Width - side - gap, area.Height);
            var strip = new Rectangle(area.Right - side, area.Y, side, area.Height);
            foreach (var t in tiles) if (t != main) { t.Rect = Cell(strip, i % cols, cols, i / cols, rows, gap); i++; }
        }
        foreach (var t in tiles) { t.Rect.Offset(o); if (t.Docked) Place(t, 0); }

        zones.Clear();
        int h = S(28), y = S(6), x = S(8), right = ClientSize.Width - S(8);
        shownNote = BpGrid.Note; shownAdd = AddVisible();
        if (shownAdd) { int w = Wide(BpGrid.T("+ Włącz konto")) + S(24); right -= w; zones.Add(new Zone { R = new Rectangle(right, y, w, h), Id = -1, Text = BpGrid.T("+ Włącz konto") }); right -= S(8); }
        else if (shownNote != "") { int w = Wide(shownNote) + S(16); right -= w; zones.Add(new Zone { R = new Rectangle(right, y, w, h), Id = -2, Text = shownNote }); right -= S(8); }
        var tabs = new List<Zone>();
        if (n > 1) tabs.Add(new Zone { Id = 0, Text = BpGrid.T("Wszystkie") });
        foreach (var t in tiles) tabs.Add(new Zone { Id = t.N, Text = t.Name == "" ? "Konto " + t.N : t.N + "  " + t.Name });
        int most = Math.Max(S(24), (right - x) / tabs.Count - S(6));
        foreach (var z in tabs) { int w = Math.Min(most, Wide(z.Text) + S(24)); z.R = new Rectangle(x, y, w, h); x += w + S(6); zones.Add(z); }
        if (BpGrid.Send != null) {
            y = ClientSize.Height - S(34); right = ClientSize.Width - S(8);
            foreach (var z in new[] { new Zone { Id = -5, Text = BpGrid.T("Wyjdź z serwera") }, new Zone { Id = -4, Text = BpGrid.T("Wejdź na serwer") }, new Zone { Id = -3, Text = BpGrid.T("Wyślij") } }) { int w = Wide(z.Text) + S(24); right -= w; z.R = new Rectangle(right, y, w, h); zones.Add(z); right -= S(8); }
            if (sent != "") { int w = Math.Min(Wide(sent) + S(16), Math.Max(0, right - S(8)) / 2); right -= w; zones.Add(new Zone { R = new Rectangle(right, y, w, h), Id = -2, Text = sent }); right -= S(8); }
            line.Font = Face(); field = new Rectangle(S(8), y, Math.Max(S(80), right - S(8)), h);
            line.SetBounds(field.X + S(10), field.Y + (h - line.Height) / 2, field.Width - S(20), line.Height);
            if (!line.Visible || shownGroup != BpGrid.Group) { line.Visible = true; shownGroup = BpGrid.Group; SendCue(line.Handle, 0x1501, (IntPtr)1, BpGrid.T(shownGroup == "" ? "Czat albo /komenda na wszystkie konta" : "Czat albo /komenda na grupę " + shownGroup)); }
        } else if (line.Visible) line.Visible = false;
        Invalidate();
    }
    Rectangle field;
    DateTime watch, look;
    void Say(bool server) {
        try { sent = BpGrid.T(BpGrid.Send(server, line.Text)); line.Clear(); watch = server ? DateTime.UtcNow.AddMinutes(2) : DateTime.MinValue; look = DateTime.UtcNow.AddSeconds(1); } catch (Exception e) { sent = BpGrid.T(e.GetBaseException().Message); }
        Arrange(); line.Focus();
    }
    void Quit() {
        watch = DateTime.MinValue;
        try { sent = BpGrid.T(BpGrid.Quit()); } catch (Exception e) { sent = BpGrid.T(e.GetBaseException().Message); }
        Arrange(); line.Focus();
    }
    static Rectangle Cell(Rectangle a, int c, int cols, int r, int rows, int gap) {
        int x1 = a.X + (a.Width + gap) * c / cols, x2 = a.X + (a.Width + gap) * (c + 1) / cols - gap;
        int y1 = a.Y + (a.Height + gap) * r / rows, y2 = a.Y + (a.Height + gap) * (r + 1) / rows - gap;
        return Rectangle.FromLTRB(x1, y1, x2, y2);
    }
    bool AddVisible() { return BpGrid.CanAdd && BpGrid.Note == ""; }
    Font Face() {
        int dpi = (int)(Scale2 * 96);
        if (font != null && fontDpi == dpi) return font;
        fontDpi = dpi; float size = 14 * Scale2;
        return font = fonts.Families.Length > 0 ? new Font(fonts.Families[0], size, FontStyle.Regular, GraphicsUnit.Pixel) : new Font("Segoe UI Semibold", size, FontStyle.Regular, GraphicsUnit.Pixel);
    }
    int Wide(string text) { using (var g = CreateGraphics()) return (int)Math.Ceiling(g.MeasureString(text, Face()).Width); }

    protected override void OnPaint(PaintEventArgs e) {
        var g = e.Graphics; g.SmoothingMode = SmoothingMode.AntiAlias; g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        var o = PointToScreen(Point.Empty);
        // ramka wokół konta, na którym teraz grasz
        var on = tiles.FirstOrDefault(t => t.N == active);
        if (on != null && tiles.Count > 1) { var r = on.Rect; r.Offset(-o.X, -o.Y); r.Inflate(S(2), S(2)); using (var b = new SolidBrush(BpGrid.Accent)) g.FillRectangle(b, r); }
        using (var f = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center, Trimming = StringTrimming.EllipsisCharacter, FormatFlags = StringFormatFlags.NoWrap })
        {
        // pod grą jej obraz albo nick; gołe okno widać tylko w podglądzie i podczas przesuwania
        foreach (var t in tiles) {
            var r = t.Rect; r.Offset(-o.X, -o.Y);
            if (r.Width <= 0 || !e.ClipRectangle.IntersectsWith(r)) continue;
            if (t.Shot != null) { g.DrawImage(t.Shot, r); continue; }
            using (var b = new SolidBrush(Color.FromArgb(14, 16, 19))) g.FillRectangle(b, r);
            using (var big2 = new Font(Face().FontFamily, Math.Max(12f, Math.Min(r.Height / 5f, r.Width / 10f)), FontStyle.Regular, GraphicsUnit.Pixel)) using (var b = new SolidBrush(Color.FromArgb(236, 238, 241))) g.DrawString(t.Name == "" ? BpGrid.T("Konto " + t.N) : t.Name, big2, b, r, f);
        }
        if (BpGrid.Send != null) using (var p = Round(field, S(4))) using (var b = new SolidBrush(line.BackColor)) g.FillPath(b, p);
        foreach (var z in zones) {
            bool pick = z.Id >= 0 && z.Id == big, note = z.Id == -2;
            var fill = pick ? Color.FromArgb(213, 218, 224) : z.Id == hover && !note ? Color.FromArgb(36, 39, 43) : Color.FromArgb(20, 22, 24);
            if (!note) using (var p = Round(z.R, S(4))) using (var b = new SolidBrush(fill)) g.FillPath(b, p);
            using (var b = new SolidBrush(pick ? Color.FromArgb(6, 7, 8) : note ? Color.FromArgb(140, 145, 152) : Color.FromArgb(236, 238, 241))) g.DrawString(z.Text, Face(), b, z.R, f);
        }
        }
    }
    static GraphicsPath Round(Rectangle r, int d) {
        d *= 2; var p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90); p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure(); return p;
    }

    // ---------------------------------------------------------------- mysz, okno
    Zone At(Point p) { return zones.FirstOrDefault(z => z.R.Contains(p)); }
    protected override void OnMouseMove(MouseEventArgs e) {
        var z = At(e.Location); int id = z == null ? -99 : z.Id;
        if (id != hover) { hover = id; Cursor = id > -2 || id <= -3 && id >= -5 ? Cursors.Hand : Cursors.Default; Invalidate(); }
    }
    protected override void OnMouseLeave(EventArgs e) { hover = -99; Invalidate(); }
    protected override void OnMouseUp(MouseEventArgs e) {
        var z = At(e.Location);
        if (BpGrid.Send != null && field.Contains(e.Location)) { line.Focus(); return; }
        if (z != null && (z.Id == -3 || z.Id == -4)) { Say(z.Id == -4); return; }
        if (z != null && z.Id == -5) { Quit(); return; }
        if (z != null && z.Id == -1) {
            var play = BpGrid.Play;
            if (play != null) play.Dispatcher.BeginInvoke(new Action(() => { if (play.IsEnabled && BpGrid.CanAdd) play.RaiseEvent(new System.Windows.RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); }));
        } else if (z != null && z.Id >= 0) Choose(z.Id);
        PassFocus();
    }
    // 0 = wszystkie obok siebie; ponowne kliknięcie powiększonego konta też wraca do siatki
    public void Choose(int n) {
        big = n == big ? 0 : n;
        if (n > 0) active = n;
        Arrange();
    }
    public void Open(int n) {
        active = n;
        if (big != 0) big = n;
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Arrange(); SetForegroundWindow(Handle); PassFocus();
    }
    void PassFocus() {
        var t = tiles.FirstOrDefault(x => x.N == active) ?? tiles.FirstOrDefault();
        if (t != null && t.Docked && GetForegroundWindow() == Handle) SetForegroundWindow(t.H);
    }
    protected override void OnActivated(EventArgs e) { base.OnActivated(e); if (MouseButtons == MouseButtons.None && !leaving && IsHandleCreated) BeginInvoke(new Action(Entered)); }
    // Windows włącza okno, zanim zgłosi kliknięcie, więc o konsoli decyduje miejsce kursora
    void Entered() {
        var p = PointToClient(Cursor.Position);
        if (BpGrid.Send == null || !ClientRectangle.Contains(p) || p.Y < ClientSize.Height - S(40)) PassFocus();
        else if (field.Contains(p)) line.Focus();
    }
    void OnForeground(IntPtr hk, uint ev, IntPtr h, int obj, int child, uint thread, uint time) {
        if (h == Handle) { Raise(IntPtr.Zero); return; }
        var t = tiles.FirstOrDefault(x => x.H == h);
        if (t == null || !t.Docked) return;
        if (active != t.N) { active = t.N; Invalidate(); }
        if (big != 0 && big != t.N) { big = t.N; Arrange(); }
        Raise(h); Tab(t, false);
    }
    // Wspólne okno tuż pod aktywną grą, a pozostałe gry między nimi
    void Raise(IntPtr first) {
        const uint f = NoMove | NoSize | NoActivate | Async;
        if (first != IntPtr.Zero && first != Handle) SetWindowPos(Handle, first, 0, 0, 0, 0, NoMove | NoSize | NoActivate);
        var above = first == Handle ? GetWindow(Handle, 3) : first;
        foreach (var t in tiles) if (t.H != first && t.Docked) SetWindowPos(t.H, above, 0, 0, 0, 0, f);
    }
    // po przeciągnięciu okna klawiatura wraca do gry
    protected override void OnResizeEnd(EventArgs e) { base.OnResizeEnd(e); PassFocus(); }
    protected override void OnMove(EventArgs e) { base.OnMove(e); if (Shown2) Arrange(); }
    protected override void OnResize(EventArgs e) {
        base.OnResize(e);
        if (!Shown2) return;
        bool min = WindowState == FormWindowState.Minimized;
        if (min != wasMin) { wasMin = min; var front = GetForegroundWindow(); foreach (var t in tiles.OrderBy(q => q.H == front)) ShowWindowAsync(t.H, !min ? 4 : t.H == front ? 6 : 7); }
        Arrange();
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if (e.CloseReason != CloseReason.UserClosing) { ReleaseAll(); base.OnFormClosing(e); Application.ExitThread(); return; }
        e.Cancel = true; leaving = true;
        try {
            var text = tiles.Count == 1 ? "Zamknąć grę na tym koncie?" : "Zamknąć gry na wszystkich kontach (" + tiles.Count + ")?";
            if (MessageBox.Show(this, BpGrid.T(text), "Black Panther", MessageBoxButtons.YesNo) == DialogResult.Yes) foreach (var t in tiles) PostMessage(t.H, 16, IntPtr.Zero, IntPtr.Zero);
        } finally { leaving = false; }
    }
    protected override void Dispose(bool all) { if (all) { timer.Dispose(); UnhookWinEvent(hookId); fonts.Dispose(); } base.Dispose(all); }

    [ComImport, Guid("56FDF342-FD6D-11d0-958A-006097C9A090"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ITaskbarList { void HrInit(); void AddTab(IntPtr h); void DeleteTab(IntPtr h); void ActivateTab(IntPtr h); void SetActiveAlt(IntPtr h); }
    [ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")] class TaskbarList { }
    [DllImport("user32.dll", EntryPoint = "SendMessageW", CharSet = CharSet.Unicode)] static extern IntPtr SendCue(IntPtr h, uint msg, IntPtr a, string text);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int InternalGetWindowText(IntPtr h, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr a, IntPtr b, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr a, IntPtr b);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int index, int value);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Box box);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint flags);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int how);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint which);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint a, uint b, IntPtr module, HookProc f, uint pid, uint thread, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attribute, ref int value, int size);
}
'@
function Test-GridSlot($n) { $settings.oneWindow -and @($settings.gridSlots) -contains $n }
function Update-Grid {
    if (-not $current.multi) { if ($script:grid) { [BpGrid]::Allow($false) }; return }
    $all = @($slots.Keys | Sort-Object)
    [BpKeys]::Set([int[]]$all, [int[]]@($all | ForEach-Object { $slots[$_].Id }))
    $on = @($slots.Keys | Where-Object { Test-GridSlot $_ } | Sort-Object)
    if (-not $script:grid) {
        if (-not $on) { return }
        Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.Core, PresentationFramework, PresentationCore, WindowsBase, System.Xaml -TypeDefinition $gridCode
        [BpGrid]::Setup("$root\tlo", "Minecraft $($current.minecraft) | Black Panther Client | Multikonta", $ui.Play)
        [BpGrid]::T = [BpLang]::Get()
        [BpGrid]::Accent = [Drawing.ColorTranslator]::FromHtml($accent)
        if ($settings.console) { [BpGrid]::Console([BpMulti]::Sender($multiDir), [BpMulti]::Reporter($multiDir), [BpMulti]::Quitter($multiDir)) }
        $script:grid = $true
        [BpGrid]::Group = $script:group
    }
    [BpGrid]::Set([int[]]$on, [int[]]@($on | ForEach-Object { $slots[$_].Id }), [bool](Get-FreeSlot))
}
# To samo na wszystkie włączone konta: czat, komenda albo wejście na serwer
function Send-Console([bool]$server) {
    $ui.ConsoleNote.Text = ''
    $note = [BpMulti]::Send($multiDir, $server, $ui.ConsoleText.Text)
    $on = [BpMulti]::Listening($multiDir)
    $old = @($slots.Keys | Where-Object { $on -notcontains $_ -and @(Get-GroupSlots) -contains $_ } | Sort-Object)
    if ($old) { $note += ". Bez konsoli: $($old -join ', '). Zamknij wszystkie konta i włącz je ponownie, żeby też ją miały." }
    $ui.ConsoleNote.Text = $note
    $script:consoleWatch = if ($server) { (Get-Date).AddMinutes(2) }
    $ui.ConsoleText.Clear()
    [void]$ui.ConsoleText.Focus()
    Show-History
}
# Najnowsze na górze, także to, co wpisano we wspólnym oknie. Kliknięcie wpisuje tekst ponownie.
$script:historyAt = $null
function Show-History {
    $script:historyAt = [BpMulti]::HistoryTime($multiDir)
    $ui.ConsoleHistory.Children.Clear()
    $lines = @([BpMulti]::History($multiDir))
    if (-not $lines) { Add-Message $ui.ConsoleHistory 'Tu pojawi się to, co wyślesz na konta.'; return }
    [Array]::Reverse($lines)
    foreach ($line in $lines) {
        $time, $kind, $text = $line -split "`t", 3
        $row = New-Row 'ConsoleRow'
        $row.Tag = $text
        $row.FindName('time').Text = $time
        $row.FindName('kind').Text = if ($kind -eq 'serwer') { 'wejście na serwer' } elseif ($text.StartsWith('/')) { 'komenda' } else { 'czat' }
        $row.FindName('title').Text = $text
        $row.Add_Click({ param($sender) $ui.ConsoleText.Text = $sender.Tag -replace '\*\*\*$', ''; [void]$ui.ConsoleText.Focus(); $ui.ConsoleText.CaretIndex = $ui.ConsoleText.Text.Length })
        [void]$ui.ConsoleHistory.Children.Add($row)
    }
}
# Farmienie: ta sama roślina dla wszystkich włączonych kont. Pole jest dopiero, gdy mod jest włączony.
function Show-Farm {
    $on = [bool](Get-ChildItem -Path "$multiDir\game\mods" -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'BlackPanther-Farmienie-*.jar' })
    $ui.FarmBox.Visibility = $ui.FarmNote.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    $ui.FarmHint.Text = if ($on) { 'Wpisz roślinę po angielsku, np. wheat albo sugar_cane. Konta ją zbiorą i posadzą nową.' } else { 'Farmienie zadziała, gdy uruchomisz konta ponownie.' }
    $note = [BpMulti]::FarmReport($multiDir)
    if ($note) { $ui.FarmNote.Text = $note }
}
function Send-Farm([bool]$stop) {
    $ui.FarmNote.Text = ''
    $plant = if ($stop) { 'stop' } else { [BpMulti]::Plant($ui.FarmPlant.Text) }
    $ui.FarmNote.Text = [BpMulti]::Farm($multiDir, $plant)
}
function Set-GridNote($text) { if ($script:grid) { [BpGrid]::Say($text) } }

# Kolejka: ile kont włączy jedno kliknięcie, po kolei od najniższego wolnego numeru
$script:queue = 1
$script:queueOn = $false
function Get-QueueSize { [Math]::Max(1, [Math]::Min($script:queue, @(Get-FreeSlots).Count)) }
function Set-Queue([int]$size) {
    if ($script:busy) { return }
    $script:queue = [Math]::Max(1, [Math]::Min($size, @(Get-FreeSlots).Count))
    Update-Slots
}
function Start-Queue($info) {
    $size = if ($script:pick) { 1 } else { Get-QueueSize }
    # lista z góry, bo w trakcie można wybrać inną grupę
    $list = @(Get-FreeSlots)
    $script:queueOn = $true
    $ui.QueuePick.Visibility = 'Collapsed'
    $ui.QueueStop.Visibility = if ($size -gt 1) { 'Visible' } else { 'Collapsed' }
    try {
        foreach ($i in 1..$size) {
            $ui.QueueText.Text = if ($size -gt 1) { "Włączam konto $i z $size" } else { 'Włączam konto' }
            $n = @(Start-Slot $info $list[$i - 1]) | Where-Object { $_ -is [int] } | Select-Object -Last 1
            if (-not $n -or -not $script:queueOn -or $i -eq $size) { break }
            # samo okno pojawia się dużo wcześniej niż menu; bez znaku od moda czekamy najwyżej 90 sekund
            Set-Status "Konto $n się wczytuje. Potem włączę następne."
            Set-GridNote "Kolejka: $i z $size"
            $limit = (Get-Date).AddSeconds(90)
            Wait-Until { -not $script:queueOn -or $slots[$n].HasExited -or [IO.File]::Exists("$(Get-SlotDir $n)\bp-konsola\gotowe") -or (Get-Date) -gt $limit }
            if ($slots[$n].HasExited) { throw "Konto $n zamknęło się podczas wczytywania, więc kolejka stoi." }
            if (-not $script:queueOn) { break }
        }
        if (-not $script:queueOn) { Set-Status 'Kolejka zatrzymana.' }
    } finally {
        $script:queueOn = $false
        $script:queue = if (Get-Group) { $multiMax } else { 1 }
        if (-not $script:closed) {
            $ui.QueueText.Text = 'Ile kont włączyć?'
            $ui.QueuePick.Visibility = 'Visible'
            $ui.QueueStop.Visibility = 'Collapsed'
        }
    }
}

# Kafelki kont: numer, nick i stan. Kliknięcie włącza konto albo pokazuje jego grę.
$script:pick = 0
$slotTiles = @{}
$tileStates = @{
    'loguje' = 'loguje się', '#F2A65A', 'Loguje się na ostatnie konto.'; 'menu' = 'w menu', '#D5DAE0', 'Jest w menu gry.'; 'laczy' = 'łączy się', '#F2A65A', 'Łączy się z serwerem.'
    'serwer' = 'na serwerze', $accent, 'Jest na serwerze'; 'swiat' = 'w świecie', $accent, 'Jest w świecie.'; 'odrzucone' = 'odrzucone', '#E5736B', 'Nie weszło na serwer'
    'niezalogowane' = 'bez konta', '#F2A65A', 'Wybierz konto ikoną kont w menu gry.'; 'wraca' = 'zaraz wróci', '#F2A65A', 'Konto się wywaliło. Launcher zaraz włączy je od nowa.'; 'padlo' = 'wywala się', '#E5736B', 'Trzy awarie z rzędu, więc launcher już go nie włącza. Kliknij, żeby spróbować ponownie'
    'zawieszone' = 'zawieszone', '#E5736B', 'Gra się zawiesiła. Zamknij ją krzyżykiem i kliknij kafelek, żeby włączyć konto od nowa.'
}
function Update-Tiles {
    if (-not $current.multi -or $ui.PagePlay.Visibility -ne 'Visible') { return }
    $picked = @(Get-GroupSlots)
    foreach ($n in 1..$multiMax) {
        $tile = $slotTiles[$n]
        if (-not $tile) {
            $tile = New-Row 'SlotTile'
            $tile.FindName('number').Text = "$n"
            $tile.DataContext = $n
            $tile.Add_Click({ param($sender) $slot = $sender.DataContext; Invoke-Safe { Open-Slot $slot } })
            $tile.FindName('close').DataContext = $n
            $tile.FindName('close').Add_Click({ param($sender, $e) $e.Handled = $true; $slot = $sender.DataContext; Invoke-Safe { Close-Slot $slot } })
            [void]$ui.SlotTiles.Children.Add($tile)
            $slotTiles[$n] = $tile
        }
        $on = $slots[$n] -and -not $slots[$n].HasExited
        $state, $detail, $nick = [BpMulti]::Card($multiDir, $n)
        if ($on -and [BpMulti]::Frozen($multiDir, $n)) { $state = 'zawieszone'; $detail = '' }
        if (-not $on) { $state = if ($revive[$n].stopped) { 'padlo' } elseif ($revive[$n].due) { 'wraca' } else { '' }; $detail = $revive[$n].stopped }
        $mine = $picked -contains $n
        $key = "$([bool]$on)|$state|$detail|$nick|$mine"
        if ($tile.Tag -eq $key) { continue }
        $tile.Tag = $key
        $word, $color, $tip = if (-not $on -and -not $state) { '', '#33FFFFFF', 'Kliknij, żeby włączyć to konto.' } elseif ($tileStates[$state]) { $tileStates[$state] } else { 'wczytuje się', '#F2A65A', 'Gra się wczytuje.' }
        $tile.FindName('state').Text = $word
        $tile.FindName('state').Foreground = $color
        $tile.FindName('dot').Fill = $color
        $tile.FindName('dot').Visibility = if ($on -or $state) { 'Visible' } else { 'Collapsed' }
        $tile.FindName('close').Visibility = if ($on -or $state -eq 'wraca') { 'Visible' } else { 'Collapsed' }
        $tile.FindName('nick').Margin = if ($on) { '10,0,24,19' } else { '10,0,24,4' }
        if (-not $on) { $tile.FindName('use').Text = '' }
        $tile.Content.Opacity = if ($mine) { 1 } else { 0.3 }
        $tile.FindName('number').Foreground = if ($on) { '#ECEEF1' } else { '#8C9198' }
        $tile.FindName('nick').Text = if ($nick) { $nick } elseif ($on) { "Konto $n" } else { 'Wolne' }
        $tile.FindName('nick').Foreground = if ($on) { '#ECEEF1' } else { '#8C9198' }
        $tile.BorderBrush = if (-not $on -and $state -ne 'padlo') { '#26FFFFFF' } elseif ($state -in 'serwer', 'swiat') { "#80$($accent.Substring(1))" } elseif ($state -in 'odrzucone', 'zawieszone', 'padlo') { '#80E5736B' } else { '#4DFFFFFF' }
        $tile.Background = if ($on) { '#D9101214' } else { '#59101214' }
        $tile.ToolTip = if ($detail) { "${tip}: $detail" } else { $tip }
    }
}
# Ile RAM-u i procesora bierze każde konto. Najbardziej obciążające jest pomarańczowe.
$script:usageText = ''
function Update-Usage {
    $script:usageText = ''
    if (-not $current.multi -or $ui.PagePlay.Visibility -ne 'Visible') { return }
    $use = @{}; $ram = 0; $cpu = 0; $top = 0
    foreach ($n in $slots.Keys) {
        $now = [BpMulti]::Usage($slots[$n].Id)
        if (-not $now) { continue }
        $use[$n] = $now; $ram += $now[0]; $cpu += [Math]::Max(0, $now[1])
        if ($slots.Count -gt 1 -and $now[1] -ge 5 -and (-not $top -or $now[1] -gt $use[$top][1])) { $top = $n }
    }
    $size = { param($mb) if ($mb -ge 1000) { '{0:N1} GB' -f ($mb / 1024) } else { "$([int]$mb) MB" } }
    foreach ($n in $use.Keys) {
        if (-not $slotTiles[$n]) { continue }
        $slotTiles[$n].FindName('use').Text = "$(& $size $use[$n][0])$(if ($use[$n][1] -ge 0) { "  $([Math]::Round($use[$n][1]))%" })"
        $slotTiles[$n].FindName('use').Foreground = if ($n -eq $top) { '#F2A65A' } else { '#8C9198' }
    }
    if ($use.Count) { $script:usageText = ". Razem biorą $(& $size $ram) RAM i $([Math]::Round($cpu))% procesora" }
}

# Grupy kont: wybrana ogranicza włączanie, konsolę, wychodzenie z serwera i farmienie do swoich kont
$script:group = ''
function Show-Groups {
    foreach ($box in $ui.GroupRow, $ui.ConsoleGroups) {
        $box.Children.Clear()
        foreach ($name in @('') + @($settings.groups | ForEach-Object { $_.name })) {
            $text = New-Object Windows.Controls.TextBlock -Property @{ Text = $(if ($name) { $name } else { 'Wszystkie' }); Margin = '12,0'; MaxWidth = 120; TextTrimming = 'CharacterEllipsis' }
            $chip = New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Content = $text; Tag = $name; Width = [double]::NaN; IsChecked = $name -eq $script:group }
            $chip.Add_Click({ param($sender) $pick = $sender.Tag; Invoke-Safe { Set-Group $pick } })
            [void]$box.Children.Add($chip)
        }
        $edit = New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Width = [double]::NaN }
        $edit.Content = New-Object Windows.Controls.TextBlock -Property @{ Text = $(if ($script:group) { 'Zmień grupę' } else { '+ Grupa' }); Margin = '12,0' }
        $edit.Add_Click({ param($sender) $sender.IsChecked = $false; Invoke-Safe { Edit-Group } })
        [void]$box.Children.Add($edit)
    }
    $ui.ConsoleHint.Text = if ($script:group) { "Czat, /komenda albo adres serwera trafi naraz na włączone konta z grupy $($script:group)." } else { 'Czat, /komenda albo adres serwera trafi naraz na wszystkie włączone multikonta.' }
}
function Set-Group([string]$name) {
    $script:group = $name
    $group = Get-Group
    if (-not $group) { $script:group = '' }
    [BpMulti]::Only = if ($group) { [int[]]@(Get-GroupSlots) } else { $null }
    if ($script:grid) { [BpGrid]::Group = $script:group }
    if (-not $script:busy) { $script:queue = if ($group) { $multiMax } else { 1 } }
    Show-Groups
    Update-Slots
}
function Edit-Group {
    $old = Get-Group
    $script:groupDrop = $false
    $script:groupForm = New-Row 'GroupForm'
    $script:groupForm.FindName('name').Text = if ($old) { $old.name } else { '' }
    foreach ($n in 1..$multiMax) { [void]$script:groupForm.FindName('picks').Children.Add((New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Content = "$n"; Tag = $n; IsChecked = [bool]($old -and $old.slots -contains $n) })) }
    $drop = $script:groupForm.FindName('drop')
    $drop.Visibility = if ($old) { 'Visible' } else { 'Collapsed' }
    $drop.Add_Click({ $script:groupDrop = $true; Close-Dialog $true })
    while (Show-Dialog '' $(if ($old) { 'Zmień grupę' } else { 'Nowa grupa' }) @($script:groupForm) 'Zapisz' 'Anuluj') {
        $rest = @($settings.groups | Where-Object { -not $old -or $_.name -ne $old.name })
        $name = ($script:groupForm.FindName('name').Text -replace '\s+', ' ').Trim()
        $picks = [int[]]@($script:groupForm.FindName('picks').Children | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
        $problem = if ($script:groupDrop) { } elseif (-not $name) { 'Wpisz nazwę grupy.' } elseif ($name -eq 'Wszystkie' -or $rest.name -contains $name) { 'Taka grupa już jest. Wpisz inną nazwę.' } elseif (-not $picks) { 'Wybierz choć jedno konto.' }
        if ($problem) {
            $note = $script:groupForm.FindName('error')
            $note.Text = $problem; $note.Visibility = 'Visible'
            continue
        }
        $settings.groups = [object[]]@($rest) + @(if (-not $script:groupDrop) { [pscustomobject]@{ name = $name; slots = $picks } })
        Write-Settings
        Set-Group $(if ($script:groupDrop) { '' } else { $name })
        break
    }
}

# Tryb oszczędny: plik wspólny dla wszystkich kont, a mod czyta go na bieżąco
$ecoFile = "$multiDir\oszczednie"
function Set-Eco([bool]$on) {
    [void][IO.Directory]::CreateDirectory($multiDir)
    if ($on) { [IO.File]::WriteAllText($ecoFile, '1') } else { [IO.File]::Delete($ecoFile) }
    $ui.Eco.IsChecked = $on
    Set-Status $(if ($on) { 'Konta w tle nic nie rysują. Najedź na okno konta myszą, żeby je zobaczyć.' } else { 'Tryb oszczędny wyłączony.' })
}

# Konta, które się wywaliły albo zawiesiły: launcher włącza je od nowa i wraca nimi na serwer. Po trzech awariach z rzędu odpuszcza.
$revive = @{}
$script:reviving = 0
function Add-Revive($n, $p) {
    $r = $revive[$n]
    if (-not $settings.revive -or $r.skip) { $revive.Remove($n); return }
    $code = try { $p.ExitCode } catch { $null }
    # mod zapisuje ten plik na początku każdego uruchomienia
    $mark = Get-Item -LiteralPath "$(Get-SlotDir $n)\bp-konsola\pid" -ErrorAction SilentlyContinue
    $since = if ($mark) { $mark.LastWriteTime.AddSeconds(-5) } else { (Get-Date).AddMinutes(-2) }
    $crash = if ($code -ne 0) { try { Get-Crash (Get-SlotDir $n) $since $p.Id (Get-About) } catch { } }
    # kod 0 to zwykłe wyjście, a 1 bez raportu to zamknięcie w Menedżerze zadań
    if (-not $r.frozen -and -not $crash -and $code -in $null, 0, 1) { $revive.Remove($n); return }
    if (-not $r) { $r = $revive[$n] = @{ tries = 0 } }
    $server = [BpMulti]::LastServer($multiDir, $n)
    if ($server -or -not $r.back) { $r.server = $server }
    if ((Get-Date) - $since -gt [TimeSpan]::FromMinutes(10)) { $r.tries = 0 }
    Set-Revive $n $(if ($r.frozen) { 'Gra się zawiesiła' } elseif ($crash) { $crash.title } else { "Gra zamknęła się z kodem $code" }) 5
}
function Set-Revive($n, $why, $wait) {
    $r = $revive[$n]
    $r.tries++; $r.frozen = $false; $r.stuck = 0
    if ($r.tries -lt 3) { $r.due = (Get-Date).AddSeconds($wait); Set-Status "Konto $n się wywaliło. Zaraz włączę je od nowa."; return }
    $r.due = $null; $r.stopped = $why
    Set-Status "Konto $n wywaliło się 3 razy z rzędu, więc go nie włączam. $why."
    if ($settings.webhook) { $dropCheck.lines += "Konto $n$(Get-SlotNick $n) wywaliło się 3 razy z rzędu i już się samo nie włączy." }
}
function Update-Revive {
    if (-not $current.multi -or -not $settings.revive) { return }
    foreach ($n in @($slots.Keys)) {
        if ($slots[$n].HasExited -or $n -eq $script:closing) { continue }
        $r = $revive[$n]
        if (-not [BpMulti]::Frozen($multiDir, $n)) { if ($r) { $r.stuck = 0 } }
        else {
            # po uśpieniu komputera gra odezwie się sama, więc dostaje jeszcze pół minuty
            if (-not $r) { $r = $revive[$n] = @{ tries = 0 } }
            $r.stuck++
            if ($r.stuck -ge 10) { $r.frozen = $true; $r.stuck = 0; try { $slots[$n].Kill() } catch { } }
        }
        if (-not $r.back -or -not [IO.File]::Exists("$(Get-SlotDir $n)\bp-konsola\gotowe")) { continue }
        $state = [BpMulti]::Card($multiDir, $n)[0]
        if ($state -eq 'menu') { [BpMulti]::Join($multiDir, $n, $r.server) }
        if ($state -in 'menu', 'serwer', 'swiat') { $r.back = $false }
    }
    if ($script:busy -or $script:asking -or $script:reviving -or $script:closing) { return }
    $n = @($revive.Keys | Where-Object { $revive[$_].due -and $revive[$_].due -le (Get-Date) -and -not $slots.ContainsKey($_) } | Sort-Object)[0]
    if (-not $n) { return }
    $script:reviving = $n
    # poza zegarem, bo start trwa, a zegar stałby do jego końca
    [void]$win.Dispatcher.BeginInvoke([Action]{ Start-Revive })
}
function Start-Revive {
    $n = $script:reviving
    $r = $revive[$n]
    if (-not $r) { $script:reviving = 0; return }
    $r.due = $null; $r.back = [bool]$r.server
    try { Open-Slot $n } finally { $script:reviving = 0 }
    # start nie doszedł do skutku, na przykład przez brak pamięci
    if (-not $script:closed -and $revive[$n] -eq $r -and -not $slots.ContainsKey($n) -and -not $r.due -and -not $r.stopped) { Set-Revive $n 'Nie udało się uruchomić gry' 30 }
}
# Zamyka jedno konto. Zawieszona gra sama by się nie zamknęła i blokowała kafelek.
$script:closing = 0
function Close-Slot($n) {
    $p = $slots[$n]
    # czekające na ponowne włączenie: krzyżyk to odwołuje
    if (-not $p -and $revive[$n] -and $script:reviving -ne $n) { $revive.Remove($n); Update-Tiles; return }
    if (-not $p -or $p.HasExited -or $script:closing) { return }
    if (-not (Confirm-Action 'Potem kliknij kafelek, żeby włączyć to konto od nowa.' 'Zamknij' 'Anuluj' "Zamknąć konto ${n}?")) { return }
    $script:closing = $n
    try {
        Set-Status "Zamykam konto $n..."
        $p.Refresh()
        if (-not $p.HasExited -and -not [BpMulti]::Frozen($multiDir, $n) -and $p.CloseMainWindow()) {
            $limit = (Get-Date).AddSeconds(8)
            Wait-Until { $p.HasExited -or (Get-Date) -gt $limit }
        }
        if (-not $p.HasExited) { try { $p.Kill() } catch { }; [void]$p.WaitForExit(5000) }
        if (-not $p.HasExited) { throw "Nie udało się zamknąć konta $n. Zamknij je w Menedżerze zadań." }
        if ($slots[$n] -eq $p) { $slots.Remove($n) }
        $revive.Remove($n)
        Set-Status "Konto $n jest zamknięte."
    } finally { $script:closing = 0; if (-not $script:closed) { Update-Slots } }
}
function Open-Slot($n) {
    if ($slots[$n] -and -not $slots[$n].HasExited) {
        if ($script:grid -and (Test-GridSlot $n)) { [BpGrid]::Open($n); return }
        $slots[$n].Refresh()
        $window = $slots[$n].MainWindowHandle
        if ($window -eq 0) { return }
        if ($place::IsIconic($window)) { [void]$place::ShowWindowAsync($window, 9) }
        [void]$place::SetForegroundWindow($window)
        return
    }
    if ($script:busy) { Set-GridNote 'Poczekaj, aż włączy się poprzednie konto.'; $ui.QueueText.Text = 'Poczekaj, inne konto się włącza'; return }
    $script:pick = $n
    try { $ui.Play.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } finally { $script:pick = 0 }
}

# ---------------------------------------------------------------- podsumowanie sesji i powiadomienia na Discordzie
# Adres webhooka leży tylko w ustawieniach launchera. Wysyłany jest numer i nick konta, serwer i powód rozłączenia.
$hookRule = '^https://(ptb\.|canary\.)?discord(app)?\.com/api/webhooks/\d+/[\w-]+\z'
$hookError = 'To nie jest adres webhooka. Na Discordzie wejdź w ustawienia kanału, Integracje, Webhooki i kliknij Kopiuj URL webhooka.'
$dropCheck = @{ since = [BpMulti]::Now(); lines = @(); sent = @(); task = $null; next = [datetime]::MinValue }
function Get-SlotNick($n) { $nick = [BpMulti]::Card($multiDir, $n)[2]; if ($nick) { " ($nick)" } else { '' } }
function Send-Webhook($url, $lines) {
    # znaki, z których Discord zrobiłby pogrubienie albo link
    $text = ($lines | ForEach-Object { [BpLang]::T($_) -replace '([\\*_~|`>\[\]])', '\$1' }) -join "`n"
    $body = @{ username = 'Black Panther'; content = $text.Substring(0, [Math]::Min(1900, $text.Length)); allowed_mentions = @{ parse = @() } } | ConvertTo-Json -Depth 3 -Compress
    $web.PostAsync($url, (New-Object Net.Http.StringContent $body, ([Text.Encoding]::UTF8), 'application/json'))
}
function Update-Drops {
    if (-not $settings.webhook) { $dropCheck.since = [BpMulti]::Now(); $dropCheck.lines = @(); return }
    foreach ($drop in [BpMulti]::Drops($multiDir, $dropCheck.since)) {
        $dropCheck.since = [Math]::Max($dropCheck.since, [long]$drop[0])
        $dropCheck.lines += "Konto $($drop[1])$(if ($drop[2]) { " ($($drop[2]))" }) wypadło z serwera $($drop[3])$(if ($drop[4]) { ": $($drop[4])" })"
    }
    if ($dropCheck.task) {
        if (-not $dropCheck.task.IsCompleted) { return }
        $code = if ($dropCheck.task.Status -eq 'RanToCompletion') { [int]$dropCheck.task.Result.StatusCode } else { 0 }
        $dropCheck.task = $null
        if ($code -in 401, 403, 404) { Set-Status 'Discord nie przyjął powiadomienia. Sprawdź adres webhooka w Ustawieniach.' }
        # bez internetu albo przy limicie Discorda spróbuje jeszcze raz za pół minuty
        elseif ($code -eq 0 -or $code -eq 429 -or $code -ge 500) { $dropCheck.lines = @($dropCheck.sent) + $dropCheck.lines; $dropCheck.next = (Get-Date).AddSeconds(30) }
    }
    if (-not $dropCheck.lines -or (Get-Date) -lt $dropCheck.next) { return }
    $dropCheck.sent = @($dropCheck.lines | Select-Object -Last 16)
    $dropCheck.lines = @()
    # kilka kont naraz, na przykład po restarcie serwera, trafia do jednej wiadomości
    $dropCheck.next = (Get-Date).AddSeconds(5)
    $dropCheck.task = Send-Webhook $settings.webhook $dropCheck.sent
}
function Test-Webhook {
    $url = $ui.Webhook.Text.Trim()
    if ($url -notmatch $hookRule) { throw $hookError }
    $task = Send-Webhook $url @('Powiadomienia z Black Panther działają.')
    Wait-Until { $task.IsCompleted }
    if ($task.Status -ne 'RanToCompletion') { throw 'Nie udało się połączyć z Discordem. Sprawdź internet.' }
    if (-not $task.Result.IsSuccessStatusCode) { throw "Discord nie przyjął wiadomości (kod $([int]$task.Result.StatusCode)). Skopiuj adres webhooka jeszcze raz." }
    $settings.webhook = $url
    Write-Settings
    Set-Done 'Wysłano. Sprawdź kanał na Discordzie.'
}
function Show-Session {
    $total = 0; $lost = 0; $rows = @()
    foreach ($n in 1..$multiMax) {
        $data = [BpMulti]::Session($multiDir, $n)
        if (-not $data) { continue }
        $total += $data[3]; $lost += $data[2]
        $text = "Włączone $(Format-PlayTime $data[0]), na serwerze $(Format-PlayTime $data[1])."
        $text += "`nWypadło z serwera: $($data[2])."
        if ($data[3] -or $data[4]) { $text += "`nWykopane przedmioty: $($data[3].ToString('N0')), bloki: $($data[4].ToString('N0'))." }
        $rows += @{ title = "Konto $n$(Get-SlotNick $n)"; text = $text }
    }
    if (-not $rows) { Show-Info 'Włącz konta, a tu zobaczysz, ile działały, ile razy wypadły z serwera i ile wykopały.' 'Nie ma jeszcze sesji'; return }
    [void](Show-Dialog "Razem wykopane przedmioty: $($total.ToString('N0')). Wypadnięcia z serwera: $lost. Każde konto liczy się od ostatniego włączenia." 'Podsumowanie sesji' $rows 'OK' '')
}

# Gry, które się zamknęły, znikają z listy, a wywalone czekają na ponowne włączenie
function Remove-Dead {
    foreach ($n in @($slots.Keys)) { if ($slots[$n].HasExited) {
        # kod inny niż 0 to awaria albo zamknięcie siłą; zwykłe wyjście z gry nie jest zgłaszane
        if ($slots[$n].ExitCode -and $settings.webhook -and $n -ne $script:closing) { $dropCheck.lines += "Konto $n$(Get-SlotNick $n) zamknęło się przez awarię gry." }
        if ($n -ne $script:closing) { Add-Revive $n $slots[$n] }
        $slots.Remove($n)
    } }
}
# Przycisk pokazuje, które konto włączy; film w tle stoi, gdy działają konta
function Update-Slots {
    Remove-Dead
    $free = Get-FreeSlot
    $ui.Play.Content = if (-not $current.multi) { 'Graj' } elseif (-not $free) { 'Włączone' } elseif ((Get-QueueSize) -gt 1) { "Włącz $(Get-QueueSize) $(if ((Get-QueueSize) -lt 5) { 'konta' } else { 'kont' })" } else { "Włącz konto $free" }
    $ui.QueueCount.Text = "$(Get-QueueSize)"
    Update-Tiles
    # numer konta potrzebuje miejsca, które zajmują pazury
    $ui.Play.Tag = if ($current.multi) { $null } else { 'claws' }
    if ($current.multi) {
        $ui.LoginState.Text = if ($slots.Count) { "Włączone konta: $(($slots.Keys | Sort-Object) -join ', ')$($script:usageText)$(if ($slots.Count -gt 1) { '. Zmiana konta w grze: Alt + numer' })" } else { 'Żadne konto nie jest włączone.' }
        $ui.LoginState.Foreground = if ($slots.Count) { $accent } else { '#8C9198' }
    }
    Update-Film
    Update-Grid
}
function Start-Slot($info, $n) {
    Read-Slots
    if ($script:pick) { $n = $script:pick }
    if (-not $n -or $slots.ContainsKey($n)) { $n = Get-FreeSlot }
    if (-not $n -and (Get-Group)) { throw 'Wszystkie konta z tej grupy już działają.' }
    if (-not $n) { throw "Działa już $multiMax kont. Zamknij któreś, żeby włączyć następne." }
    # w tle okno zajmuje mało RAM, ale przy starcie potrzebuje więcej; liczy się też miejsce razem z plikiem wymiany
    $os = Get-CimInstance Win32_OperatingSystem
    $free = [Math]::Min($os.FreePhysicalMemory, $os.FreeVirtualMemory) / 1024
    if ($free -lt 1500 -and $script:reviving -eq $n) { throw 'Za mało wolnej pamięci RAM.' }
    if ($free -lt 1500 -and -not (Confirm-Action "Zostało $([int]$free) MB wolnej pamięci. Następne konto może spowolnić komputer." 'Włącz mimo to' 'Anuluj' 'Mało wolnej pamięci RAM')) { return }
    if ($script:reviving -ne $n) { $revive.Remove($n) }
    $dir = Initialize-Slot $n
    # to tylko przyspiesza start: bez tych plików gra zrobi albo pobierze je sama
    try { [void][BpMulti]::Repair($dir); [BpMulti]::Share($multiDir, $n, "$root\game", "minecraft-$($info.minecraft)-$($info.loader)") } catch { }
    Set-Status "Włączam konto $n..."
    foreach ($old in 'gotowe', 'karta') { if (Test-Path -LiteralPath "$dir\bp-konsola\$old") { Remove-Item -LiteralPath "$dir\bp-konsola\$old" } }
    # od tego stanu kopacza liczy się podsumowanie sesji
    try {
        [void][IO.Directory]::CreateDirectory("$dir\bp-konsola")
        if (Test-Path -LiteralPath "$dir\config\kopaczlol-stats.properties") { Copy-Item -LiteralPath "$dir\config\kopaczlol-stats.properties" -Destination "$dir\bp-konsola\kopacz-start" -Force }
        elseif (Test-Path -LiteralPath "$dir\bp-konsola\kopacz-start") { Remove-Item -LiteralPath "$dir\bp-konsola\kopacz-start" }
    } catch { }
    Assert-Going
    $since = Get-Date
    $process = Start-Game $info $dir $n
    # gra, w którą grasz na głównym profilu, ma pierwszeństwo do procesora
    try { $process.PriorityClass = 'BelowNormal' } catch { }
    $slots[$n] = $process
    Update-Tiles
    Update-Grid
    Set-GridNote "Włączam konto $n..."
    try { Wait-GameWindow $process } catch {
        # konto anulowane przez gracza to nie awaria, więc launcher nie włącza go od nowa
        if ($script:cancel) { $slots.Remove($n); $revive.Remove($n) }
        throw
    }
    if ($process.HasExited) {
        if ($script:reviving -eq $n) { return }
        # przyczynę gracz widzi od razu, więc launcher nie włącza tego konta sam
        $revive[$n] = @{ skip = $true }
        $crash = Get-Crash $dir $since $process.Id (Get-About)
        if ($crash) { Show-Crash $crash "Konto ${n}: $($crash.title)"; return }
        throw "Konto $n zamknęło się podczas startu (kod $($process.ExitCode)). Przyczynę znajdziesz w zakładce Naprawa, pod przyciskiem Kopiuj logi."
    }
    if (-not (Test-GridSlot $n)) { Move-Slot $process $n }
    Set-Status "Konto $n jest włączone."
    return $n
}

# Nazwa folderu bez polskich znaków i spacji, bo starsze wersje gry się na nich wykładają
function New-ProfileDir($name) {
    $plain = -join ($name.Replace('ł', 'l').Replace('Ł', 'L').Normalize('FormD').ToCharArray() | Where-Object { [int]$_ -lt 128 })
    $slug = ($plain -replace '[^A-Za-z0-9\.]+', '-').Trim('-', '.')
    if ($slug.Length -gt 40) { $slug = $slug.Substring(0, 40).Trim('-', '.') }
    if (-not $slug -or $slug -match '^(con|prn|aux|nul|com\d|lpt\d)(\.|$)' -or $slug -in $builtInId, 'multikonta') { $slug = "profil-$slug".Trim('-') }
    $dir = "$profilesDir\$slug"
    for ($i = 2; Test-Path -LiteralPath $dir; $i++) { $dir = "$profilesDir\$slug-$i" }
    return $dir
}
# Nowy profil powstaje obok, w folderze z kropką, i dopiero gotowy dostaje swoją nazwę. $fill dostaje folder gry.
function New-Profile($data, [scriptblock]$fill) {
    $name = ([string]$data.name).Trim()
    if (-not $name) { throw 'Wpisz nazwę profilu.' }
    $stage = "$profilesDir\.nowy-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
    New-Item -ItemType Directory -Force "$stage\game\mods" | Out-Null
    try {
        if ($fill) { & $fill "$stage\game" }
        $dir = New-ProfileDir $name
        $p = [pscustomobject]@{ name = $name; minecraft = $data.minecraft; loader = $data.loader; loaderVersion = [string]$data.loaderVersion; ram = [int]$data.ram
            client = [bool]$data.client; modpack = [string]$data.modpack; icon = [string]$data.icon; warned = $false; tiers = [bool]$data.tiers; dir = $stage; builtIn = $false }
        Save-Profile $p
        Move-Item -LiteralPath $stage -Destination $dir
    } catch {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
        throw
    }
    return (Get-Profiles | Where-Object { $_.dir -eq $dir })
}

# ---------------------------------------------------------------- wersje gry i mod loaderów
function Get-VersionList {
    if (-not $script:versionList) { $script:versionList = (Invoke-Web 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json').versions }
    return $script:versionList
}
# Wydania od 1.7.10; starsze trzymają zasoby zupełnie inaczej
function Get-Releases { @(Get-VersionList | Where-Object { $_.type -eq 'release' -and $_.id -match '^\d+(\.\d+)+$' -and [version]$_.id -ge [version]'1.7.10' } | ForEach-Object { $_.id }) }

function Get-NeoForgePrefix($mc) {
    if ($mc -eq '1.20.1') { return '1.20.1-47.1.' }
    $n = $mc.Split('.')
    if ($n[0] -eq '1') { return "$($n[1]).$(if ($n[2]) { $n[2] } else { 0 })." }
    return "$($n[0]).$($n[1]).$(if ($n[2]) { $n[2] } else { 0 })."
}
function Get-NeoForgeProject($mc) { if ($mc -eq '1.20.1') { 'forge' } else { 'neoforge' } }

# Które loadery działają z daną wersją. Listy pobieramy raz; gdy serwis nie odpowiada, jego loadera nie proponujemy.
function Get-Loaders($mc) {
    if (-not $script:loaderLists) {
        $lists = @{}
        foreach ($s in @(
            @('fabric', 'https://meta.fabricmc.net/v2/versions/game'), @('quilt', 'https://meta.quiltmc.org/v3/versions/game'),
            @('neoforge', 'https://maven.neoforged.net/api/maven/versions/releases/net/neoforged/neoforge'),
            @('forge', 'https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json'))) {
            try { $lists[$s[0]] = Invoke-Web $s[1] } catch { if ($script:closed) { throw } }
        }
        $script:loaderLists = $lists
    }
    $l = $script:loaderLists
    'vanilla'
    if ($l.fabric.version -contains $mc) { 'fabric' }
    if ($mc -eq '1.20.1' -or @($l.neoforge.versions | Where-Object { $_.StartsWith((Get-NeoForgePrefix $mc)) }).Count) { 'neoforge' }
    # starsze wersje Forge mają instalator, którego nie da się uruchomić bez okna
    if ([version]$mc -ge [version]'1.12.2' -and $l.forge.promos."$mc-latest") { 'forge' }
    if ($l.quilt.version -contains $mc) { 'quilt' }
}

# Dopisuje do kolejki biblioteki Fabric albo Quilt i zwraca opis loadera
function Get-FabricLoader($mc, $fetch) {
    $base = if ($current.loader -eq 'quilt') { 'https://meta.quiltmc.org/v3' } else { 'https://meta.fabricmc.net/v2' }
    $loader = $current.loaderVersion
    if (-not $loader) {
        $list = @(Invoke-Web "$base/versions/loader/$mc")
        $stable = @($list | Where-Object { if ($null -ne $_.loader.stable) { $_.loader.stable } else { $_.loader.version -match '^\d+(\.\d+)+$' } })
        # Quilt podaje wersje bez kolejności
        if ($current.loader -eq 'quilt') { $stable = @($stable | Sort-Object { [version]$_.loader.version } -Descending) }
        $loader = (($stable + $list) | Select-Object -First 1).loader.version
    }
    if (-not $loader) { throw "$($loaderNames[$current.loader]) nie obsługuje Minecrafta $mc." }
    $json = Invoke-Web "$base/versions/loader/$mc/$loader/profile/json"
    $libs = foreach ($lib in $json.libraries) {
        $g, $a, $v = $lib.name.Split(':')
        $path = "$($g.Replace('.', '/'))/$a/$v/$a-$v.jar"
        $url = $lib.url.TrimEnd('/') + "/$path"
        $sha1 = $lib.sha1
        if (-not $sha1) { $sha1 = (Invoke-Web "$url.sha1" -raw).Trim().Substring(0, 40) }
        $fetch.Add($url, "libraries/$path", $sha1, [long]$lib.size)
        [pscustomobject]@{ key = "$g`:$a"; path = "libraries/$path" }
    }
    return [pscustomobject]@{ version = $loader; mainClass = $json.mainClass; libs = @($libs); jvm = @($json.arguments.jvm); game = @($json.arguments.game); legacy = '' }
}

# Forge i NeoForge instaluje ich własny, oficjalny instalator (bez okna), bo to on przerabia pliki gry
function Get-ForgeInstaller($mc) {
    $v = $current.loaderVersion
    if ($current.loader -eq 'neoforge') {
        $project = Get-NeoForgeProject $mc
        if (-not $v) {
            $all = @((Invoke-Web "https://maven.neoforged.net/api/maven/versions/releases/net/neoforged/$project").versions | Where-Object { $_.StartsWith((Get-NeoForgePrefix $mc)) })
            $v = @(@($all | Where-Object { $_ -match 'alpha|beta' }) + @($all | Where-Object { $_ -notmatch 'alpha|beta' })) | Select-Object -Last 1
            if (-not $v) { throw "NeoForge nie obsługuje Minecrafta $mc." }
        }
        if ($project -eq 'forge' -and $v -notlike "$mc-*") { $v = "$mc-$v" }
        return [pscustomobject]@{ version = $v; url = "https://maven.neoforged.net/releases/net/neoforged/$project/$v/$project-$v-installer.jar" }
    }
    if (-not $v) {
        $promos = (Invoke-Web 'https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json').promos
        $v = if ($promos."$mc-recommended") { $promos."$mc-recommended" } else { $promos."$mc-latest" }
        if (-not $v) { throw "Forge nie obsługuje Minecrafta $mc." }
    }
    if ($v -notlike "$mc-*") { $v = "$mc-$v" }
    return [pscustomobject]@{ version = $v; url = "https://maven.minecraftforge.net/net/minecraftforge/forge/$v/forge-$v-installer.jar" }
}
function Install-Forge($jar, $javaDir, $version) {
    $zip = [IO.Compression.ZipFile]::OpenRead($jar)
    try {
        $reader = New-Object IO.StreamReader $zip.GetEntry('install_profile.json').Open()
        try { $id = ($reader.ReadToEnd() | ConvertFrom-Json).version } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    if ($id -notmatch '^[\w\.\-]+$') { throw 'Tej wersji Forge nie da się zainstalować automatycznie. Wybierz nowszą.' }
    # instalator odmawia pracy bez pliku oficjalnego launchera
    if (-not (Test-Path -LiteralPath "$runtime\launcher_profiles.json")) { [IO.File]::WriteAllText("$runtime\launcher_profiles.json", '{"profiles":{}}', $utf8) }
    $start = New-Object Diagnostics.ProcessStartInfo "$runtime\$javaDir\bin\java.exe", "-jar `"$jar`" --installClient `"$runtime`""
    $start.WorkingDirectory = Split-Path $jar
    $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($start)
    $begin = Get-Date
    try { Wait-Until { $p.HasExited } { $ui.Status.Text = "Instaluję $($loaderNames[$current.loader]), to potrwa do kilku minut ({0:m\:ss})" -f ((Get-Date) - $begin) } }
    catch { if (-not $p.HasExited) { $p.Kill() }; throw }
    $file = "$runtime\versions\$id\$id.json"
    if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $file)) { throw "Instalator $($loaderNames[$current.loader]) zakończył się błędem (kod $($p.ExitCode)). Spróbuj ponownie." }
    $json = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $fetch = New-Object BpFetcher $runtime
    $libs = foreach ($lib in $json.libraries) {
        if (-not (Test-Rules $lib.rules)) { continue }
        $f = $lib.downloads.artifact
        if (-not $f.path) { continue }
        if ($f.url) { $fetch.Add($f.url, "libraries/$($f.path)", $f.sha1, [long]$f.size) }
        elseif (-not (Test-Path -LiteralPath "$runtime\libraries\$($f.path)")) { throw "Instalator nie przygotował pliku $($f.path)." }
        $n = $lib.name.Split('@')[0].Split(':')
        [pscustomobject]@{ key = (@($n[0], $n[1]) + @($n[3] | Where-Object { $_ })) -join ':'; path = "libraries/$($f.path)" }
    }
    Wait-Fetch $fetch "Pobieram $($loaderNames[$current.loader])"
    return [pscustomobject]@{ version = $version; mainClass = $json.mainClass; libs = @($libs); jvm = @(Select-Arguments $json.arguments.jvm)
        game = @(Select-Arguments $json.arguments.game); legacy = [string]$json.minecraftArguments }
}

# Java pobrana przez wcześniejsze wersje launchera leży w "java" i to jest Java 21
function Get-JavaDir($component) { if ($component -eq 'java-runtime-delta') { 'java' } else { "java-$component" } }

# Pobiera (albo sprawdza i naprawia) Minecrafta, loader i Javę wybranego profilu, a na końcu zapisuje launch.json
function Install-Game {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Launcher wymaga 64-bitowego Windowsa.' }
    Set-Status 'Sprawdzam wersję gry...'
    $mc = $current.minecraft
    $entry = Get-VersionList | Where-Object { $_.id -eq $mc }
    if (-not $entry) { throw "Nie ma takiej wersji Minecrafta: $mc" }
    $version = Invoke-Web $entry.url
    $fetch = New-Object BpFetcher $runtime

    $loader = $null; $installer = $null
    if ($current.loader -in 'fabric', 'quilt') { $loader = Get-FabricLoader $mc $fetch }
    if ($current.loader -in 'forge', 'neoforge') {
        $installer = Get-ForgeInstaller $mc
        $jar = "installers/$($current.loader)-$($installer.version)\installer.jar"
        $fetch.Add($installer.url, $jar, (Invoke-Web "$($installer.url).sha1" -raw).Trim().Substring(0, 40), 0)
    }

    $vanilla = New-Object Collections.Generic.List[object]
    $natives = New-Object Collections.Generic.List[string]
    foreach ($lib in $version.libraries) {
        $n = $lib.name.Split(':')
        if (-not (Test-Rules $lib.rules) -or $n[3] -match 'arm64|x86$|aarch') { continue }
        # do 1.18 pliki .dll były w osobnych archiwach, które launcher ma rozpakować
        if ($lib.natives.windows) {
            $f = $lib.downloads.classifiers.($lib.natives.windows.Replace('${arch}', '64'))
            if ($f) { $fetch.Add($f.url, "libraries/$($f.path)", $f.sha1, $f.size); $natives.Add("libraries/$($f.path)") }
        }
        $f = $lib.downloads.artifact
        if (-not $f) { continue }
        $fetch.Add($f.url, "libraries/$($f.path)", $f.sha1, $f.size)
        $vanilla.Add([pscustomobject]@{ key = (@($n[0], $n[1]) + @($n[3] | Where-Object { $_ })) -join ':'; path = "libraries/$($f.path)" })
    }
    $client = $version.downloads.client
    $fetch.Add($client.url, "versions/$mc.jar", $client.sha1, $client.size)
    $log = $version.logging.client
    if ($log) { $fetch.Add($log.file.url, "assets/log_configs/$($log.file.id)", $log.file.sha1, $log.file.size) }

    $index = $version.assetIndex
    $nativesDir = if ($natives.Count) { "natives-$mc" } else { 'natives' }
    New-Item -ItemType Directory -Force "$runtime\assets\indexes", "$runtime\$nativesDir" | Out-Null
    $indexFile = "$runtime\assets\indexes\$($index.id).json"
    [IO.File]::WriteAllText($indexFile, (Invoke-Web $index.url -raw), $utf8)
    if ((Get-FileHash -LiteralPath $indexFile -Algorithm SHA1).Hash -ne $index.sha1) { throw 'Uszkodzona lista zasobów. Spróbuj ponownie.' }
    foreach ($o in ([IO.File]::ReadAllText($indexFile) | ConvertFrom-Json).objects.PSObject.Properties.Value) {
        $part = "$($o.hash.Substring(0, 2))/$($o.hash)"
        $fetch.Add("https://resources.download.minecraft.net/$part", "assets/objects/$part", $o.hash, $o.size)
    }

    $component = if ($version.javaVersion.component) { $version.javaVersion.component } else { 'jre-legacy' }
    $javaDir = Get-JavaDir $component
    $all = Invoke-Web 'https://launchermeta.mojang.com/v1/products/java-runtime/2ec0cc96c44e5a76b9c8b7c39df7210883d12871/all.json'
    $jre = @($all.'windows-x64'.$component)[0]
    if (-not $jre) { throw 'Mojang nie udostępnia Javy dla tej wersji gry.' }
    foreach ($p in (Invoke-Web $jre.manifest.url).files.PSObject.Properties) {
        if ($p.Value.type -ne 'file') { continue }
        $raw = $p.Value.downloads.raw
        $fetch.Add($raw.url, "$javaDir/$($p.Name)", $raw.sha1, $raw.size)
    }

    Wait-Fetch $fetch 'Pobieram grę'
    if ($installer) { $loader = Install-Forge ([IO.Path]::GetFullPath("$runtime\$jar")) $javaDir $installer.version }
    foreach ($path in $natives) {
        $zip = [IO.Compression.ZipFile]::OpenRead("$runtime\$path")
        try {
            foreach ($e in $zip.Entries | Where-Object { $_.FullName -match '^[\w\.\-]+\.dll$' }) {
                $target = "$runtime\$nativesDir\$($e.FullName)"
                if (-not (Test-Path -LiteralPath $target) -or (Get-Item -LiteralPath $target).Length -ne $e.Length) { [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true) }
            }
        } finally { $zip.Dispose() }
    }

    # biblioteki loadera mają pierwszeństwo przed tymi samymi z Minecrafta
    $have = @($loader.libs | ForEach-Object { $_.key })
    $libs = @($loader.libs | ForEach-Object { $_.path }) + @($vanilla | Where-Object { $have -notcontains $_.key } | ForEach-Object { $_.path }) + "versions/$mc.jar"
    # do 1.12 argumenty były jednym napisem, a argumenty Javy ustalał sam launcher
    $old = -not $version.arguments
    $jvm = if ($old) { '-Djava.library.path=${natives_directory}', '-cp', '${classpath}' } else { Select-Arguments $version.arguments.jvm }
    $gameArgs = if ($loader.legacy) { $loader.legacy.Split(' ') } elseif ($old) { $version.minecraftArguments.Split(' ') } else { Select-Arguments $version.arguments.game }
    $info = [ordered]@{
        minecraft = $mc; loaderType = $current.loader; loader = $loader.version; java = $javaDir; natives = $nativesDir; legacy = ($component -eq 'jre-legacy')
        mainClass = $(if ($loader) { $loader.mainClass } else { $version.mainClass }); libraries = @($libs | Select-Object -Unique); assetIndex = $index.id
        jvm = @($jvm) + @($loader.jvm | Where-Object { $_ })
        game = @($gameArgs) + @($loader.game | Where-Object { $_ })
        log = $(if ($log) { $log.argument.Replace('${path}', "`${assets_root}\log_configs\$($log.file.id)") } else { '' })
    }
    [IO.File]::WriteAllText($launchFile, ($info | ConvertTo-Json -Depth 5), $utf8)
}

# Zwraca gotowy opis gry, a gdy czegoś brakuje, najpierw ją instaluje
function Get-LaunchInfo {
    foreach ($try in 1, 2) {
        if (Test-Path -LiteralPath $launchFile) {
            $info = [IO.File]::ReadAllText($launchFile) | ConvertFrom-Json
            # opis zapisany przez starszą wersję launchera nie ma tych pól
            if (-not $info.java) { $info | Add-Member java 'java' -Force }
            if (-not $info.natives) { $info | Add-Member natives 'natives' -Force }
            if (-not $info.loaderType) { $info | Add-Member loaderType 'fabric' -Force }
            $script:java = "$runtime\$($info.java)\bin\javaw.exe"
            $missing = $info.libraries | Where-Object { -not [IO.File]::Exists("$runtime\$_") }
            $same = $info.minecraft -eq $current.minecraft -and $info.loaderType -eq $current.loader -and (-not $current.loaderVersion -or $info.loader -like "*$($current.loaderVersion)")
            if ($same -and -not $missing -and [IO.File]::Exists($java)) { return $info }
        }
        if ($try -eq 1) { Install-Game }
    }
    throw 'Pliki gry są niekompletne. Użyj zakładki Naprawa.'
}

function ConvertTo-Argument($a) {
    if ($a -and $a -notmatch '[\s"]') { return $a }
    return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

# Gra dostaje język launchera raz i po każdej jego zmianie; język wybrany potem w samej grze zostaje
$gameLanguages = @{ pl = 'pl_pl'; en = 'en_us'; de = 'de_de'; es = 'es_es'; fr = 'fr_fr'; uk = 'uk_ua'; cs = 'cs_cz' }
function Sync-GameLanguage($folder, $minecraft) {
    $mark = "$folder\config\bp-jezyk.txt"
    if ((Test-Path -LiteralPath $mark) -and [IO.File]::ReadAllText($mark).Trim() -eq $settings.lang) { return }
    $code = $gameLanguages[[string]$settings.lang]
    # do wersji 1.10 druga część kodu była wielkimi literami
    if ($minecraft -match '^1\.(\d+)' -and [int]$Matches[1] -lt 11) { $code = $code.Substring(0, 3) + $code.Substring(3).ToUpperInvariant() }
    [void](Set-GameOptions @{ lang = $code } $folder)
    [IO.File]::WriteAllText($mark, $settings.lang, $utf8)
}

# Wspólne konta i paczki. Każda gra ma swój plik kont, bo kilka gier naraz nadpisywałoby sobie wspólny.
# Launcher porównuje go z tym, co gra dostała ostatnio, i zmiany (dodane, usunięte, nowe tokeny) przenosi na wspólną listę.
# Same konta zostają zaszyfrowane, launcher widzi tylko nazwy.
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.IO.Compression; using System.Linq; using System.Security.Cryptography; using System.Text;
public static class BpKonta {
    class Entry { public string Key, Copy; public byte[] Raw; }
    const string Dir = @"_IAS_ACCOUNTS_DO_NOT_SEND_TO_ANYONE\.hidden", Name = "accounts_v1.do_not_send_to_anyone", Base = "bp-wspolne", Seen = "game_disclaimer_shown";

    class Reader {
        public byte[] Data; public int At;
        public int Take(int n) { int from = At; if (n < 0 || from + n > Data.Length) throw new EndOfStreamException(); At += n; return from; }
        public int Short() { int i = Take(2); return Data[i] << 8 | Data[i + 1]; }
        public string Text() { int n = Short(); return Encoding.UTF8.GetString(Data, Take(n), n); }
    }
    static List<Entry> Parse(byte[] packed) {
        var all = new MemoryStream();
        using (var z = new DeflateStream(new MemoryStream(packed, 2, packed.Length - 2), CompressionMode.Decompress)) z.CopyTo(all);
        var r = new Reader { Data = all.ToArray() }; var list = new List<Entry>();
        for (int left = r.Short(); left > 0; left--) {
            int start = r.At; var e = new Entry(); string type = r.Text();
            if (type == "ias:microsoft_v1") {
                r.Take(1); e.Key = "m:" + BitConverter.ToString(r.Data, r.Take(16), 16); r.Text();
                int end = r.Short(); end += r.At; r.Text();
                // pod tą nazwą mod Black Panther trzyma kopię konta zabezpieczoną przez Windows
                using (var sha = SHA256.Create()) e.Copy = "bp-" + BitConverter.ToString(sha.ComputeHash(r.Data, r.At, end - r.At), 0, 16).Replace("-", "").ToLowerInvariant();
                r.Take(end - r.At);
            } else if (type == "ias:offline_v1" || type == "ias:offline_v2") {
                e.Key = "o:" + r.Text();
                if (type == "ias:offline_v2" && r.Data[r.Take(1)] != 0) r.Take(16);
            } else throw new NotSupportedException(type);
            e.Raw = r.Data.Skip(start).Take(r.At - start).ToArray();
            list.RemoveAll(o => o.Key == e.Key); list.Add(e);
        }
        return list;
    }
    static byte[] Pack(List<Entry> list) {
        var all = new MemoryStream(); all.WriteByte((byte)(list.Count >> 8)); all.WriteByte((byte)list.Count);
        foreach (var e in list) all.Write(e.Raw, 0, e.Raw.Length);
        var data = all.ToArray(); var o = new MemoryStream(); o.WriteByte(0x78); o.WriteByte(0x9C);
        using (var z = new DeflateStream(o, CompressionMode.Compress, true)) z.Write(data, 0, data.Length);
        uint a = 1, b = 0; foreach (byte x in data) { a = (a + x) % 65521; b = (b + a) % 65521; }
        foreach (uint x in new[] { b >> 8, b, a >> 8, a }) o.WriteByte((byte)x);
        return o.ToArray();
    }
    // Brak pliku albo plik ucięty daje null, a nieznany rodzaj konta przerywa pracę z tym folderem
    static List<Entry> Read(string file) {
        if (!File.Exists(file)) return null;
        try { return Parse(File.ReadAllBytes(file)); }
        catch (NotSupportedException) { throw; } catch (IOException) { } catch (InvalidDataException) { } catch (ArgumentException) { } catch (OverflowException) { }
        return null;
    }
    static void Write(string file, byte[] data) {
        if (File.Exists(file) && File.ReadAllBytes(file).SequenceEqual(data)) return;
        string part = file + ".bp-nowy"; File.WriteAllBytes(part, data);
        if (File.Exists(file)) File.Replace(part, file, null); else File.Move(part, file);
    }
    static void Copies(string from, string to, List<Entry> list) {
        foreach (string f in list.Select(e => e.Copy).Concat(new[] { Seen })) if (f != null && File.Exists(Path.Combine(from, f)) && !File.Exists(Path.Combine(to, f))) File.Copy(Path.Combine(from, f), Path.Combine(to, f));
    }
    static bool Same(Entry a, Entry b) { return a != null && b != null && a.Raw.SequenceEqual(b.Raw); }

    // games: wszystkie foldery gry, target: folder gry, która zaraz wystartuje (albo pusty). Do działającej gry nic nie zapisujemy.
    public static void Sync(string store, string[] games, string target) {
        string main = Path.Combine(store, "lista");
        var shared = Read(main); bool fresh = shared == null; if (fresh) shared = new List<Entry>();
        var skip = new HashSet<string>();
        foreach (string dir in games.Select(g => Path.Combine(g, Dir)).Where(d => File.Exists(Path.Combine(d, Name))).OrderBy(d => File.GetLastWriteTimeUtc(Path.Combine(d, Name)))) try {
            var mine = Read(Path.Combine(dir, Name)) ?? Read(Path.Combine(dir, "bp-lista")); if (mine == null) continue;
            var old = fresh ? null : Read(Path.Combine(dir, Base)); if (old == null) old = new List<Entry>();
            foreach (var e in mine) {
                if (Same(e, old.Find(o => o.Key == e.Key))) continue;
                int i = shared.FindIndex(o => o.Key == e.Key); if (i < 0) shared.Add(e); else shared[i] = e;
            }
            // kilka kont znikających naraz do zera to uszkodzony plik, a nie decyzja gracza
            if (mine.Count > 0 || old.Count == 1) shared.RemoveAll(e => old.Exists(o => o.Key == e.Key) && !mine.Exists(o => o.Key == e.Key));
            if (old.Count > 0 && !mine.Where(e => old.Exists(o => o.Key == e.Key)).Select(e => e.Key).SequenceEqual(old.Where(e => mine.Exists(o => o.Key == e.Key)).Select(e => e.Key)))
                shared = mine.Select(e => shared.Find(o => o.Key == e.Key)).Where(e => e != null).Concat(shared.Where(e => !mine.Exists(o => o.Key == e.Key))).ToList();
            Directory.CreateDirectory(store); Copies(dir, store, mine);
            Write(main, Pack(shared)); Write(Path.Combine(dir, Base), Pack(mine));
        } catch (NotSupportedException) { skip.Add(dir); }
        if (Directory.Exists(store)) foreach (string f in Directory.GetFiles(store, "bp-*")) if (!shared.Exists(e => e.Copy == Path.GetFileName(f))) File.Delete(f);
        if (string.IsNullOrEmpty(target)) return;
        string to = Path.Combine(target, Dir);
        if (skip.Contains(to) || (shared.Count == 0 && !File.Exists(Path.Combine(to, Name)))) return;
        Directory.CreateDirectory(to); Copies(store, to, shared);
        // najpierw plik gry: przerwany zapis nie może wyglądać jak usunięcie kont
        Write(Path.Combine(to, Name), Pack(shared)); Write(Path.Combine(to, Base), Pack(shared));
    }
}
'@

# Paczki zasobów wszystkich profili leżą w folderze głównego. Modpacki mają swoje, bo bez nich mogą nie działać.
function Get-SharedPacks($p) { if (-not $p.modpack -and (Test-Path -LiteralPath "$root\game")) { "$root\game\resourcepacks" } }
function Get-PackLines($lines) { @($lines | Where-Object { $_ -match '^(incompatibleR|r)esourcePacks:' }) }
function Get-PackKey($lines) { @(Read-PackLine $lines 'resourcePacks' | Where-Object { if (Get-PackMark) { $_ -like 'file/*' } else { $_ -and $_ -ne 'vanilla' } }) -join "`n" }
# Włączone paczki są wspólne dla profili z tą samą wersją gry. Liczy się ostatnia zmiana, w grze albo w launcherze.
function Sync-PackList {
    if ($current.multi -or $current.modpack) { return }
    $store = "$root\konta\paczki-$($current.minecraft).txt"
    $before = $lines = @(if (Test-Path -LiteralPath $store) { [IO.File]::ReadAllLines($store) })
    $group = @(Get-Profiles | Where-Object { -not $_.multi -and -not $_.modpack -and $_.minecraft -eq $current.minecraft -and (Test-Path -LiteralPath "$($_.game)\options.txt") })
    $known, $new = $group.Where({ Test-Path -LiteralPath "$($_.game)\config\bp-paczki.txt" }, 'Split')
    foreach ($p in @($known | Sort-Object { (Get-Item -LiteralPath "$($_.game)\options.txt").LastWriteTimeUtc }) + @($new)) {
        $mark = "$($p.game)\config\bp-paczki.txt"
        $mine = Get-PackLines ([IO.File]::ReadAllLines("$($p.game)\options.txt")); $key = Get-PackKey $mine
        if (Test-Path -LiteralPath $mark) { if ($mine -and [IO.File]::ReadAllText($mark) -ne $key) { $lines = $mine } }
        elseif (-not $lines -and $key) { $lines = $mine }
        [void][IO.Directory]::CreateDirectory("$($p.game)\config")
        [IO.File]::WriteAllText($mark, $key, $utf8)
    }
    if (-not $lines) { return }
    if (($lines -join "`n") -ne ($before -join "`n")) { [void][IO.Directory]::CreateDirectory("$root\konta"); [IO.File]::WriteAllLines($store, [string[]]$lines, $utf8) }
    $key = Get-PackKey $lines
    $mine = if (Test-Path -LiteralPath "$game\options.txt") { Get-PackKey ([IO.File]::ReadAllLines("$game\options.txt")) } else { '' }
    if ($mine -eq $key) { return }
    $change = [ordered]@{}
    foreach ($line in $lines) { $i = $line.IndexOf(':'); $change[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    [void](Set-GameOptions $change)
    [IO.File]::WriteAllText("$game\config\bp-paczki.txt", $key, $utf8)
}
# Ustawienia gry, sterowanie, HUD, moduły i serwery są te same we wszystkich profilach z klientem. Wygrywa ostatnia zmiana, a na początku główny profil.
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Security.Cryptography; using System.Text; using System.Text.RegularExpressions;
public static class BpUstawienia {
    const string Marks = @"config\bp-ustawienia.txt", Lines = @"config\bp-ustawienia-opcje.txt", Backup = "ustawienia-przed-polaczeniem";
    // konta, skiny, statystyki, shader i znaczniki launchera należą do jednego profilu; paczki łączy Sync-PackList
    static readonly Regex Own = new Regex(@"^config\\(ias|bp-(paczki|konto|fps|domyslnie|ustawienia|glowny|klawisze|multi)|blackpanther-skin|friendradar-launcher|kopaczlol-stats|iris\.properties|.*fingerprint)|\.(bak|old|tmp|log|bp-nowy)$", RegexOptions.IgnoreCase);
    static readonly Regex Packs = new Regex("^(incompatibleR|r)esourcePacks:");

    static string Hash(byte[] d) { using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(d), 0, 12).Replace("-", ""); }
    // plik pusty albo ucięty przez nagłe wyłączenie komputera nie może trafić do innych profili
    static byte[] Good(string file) {
        try {
            if (new FileInfo(file).Length > 2000000) return null;
            byte[] d = File.ReadAllBytes(file); if (d.Length == 0 || d[0] == 0) return null;
            if (file.EndsWith(".json", StringComparison.OrdinalIgnoreCase)) { int i = d.Length - 1; while (i > 0 && d[i] <= 32) i--; if (d[i] != '}' && d[i] != ']') return null; }
            return d;
        } catch (IOException) { return null; } catch (UnauthorizedAccessException) { return null; }
    }
    static void Write(string file, byte[] data) {
        Directory.CreateDirectory(Path.GetDirectoryName(file));
        string part = file + ".bp-nowy"; File.WriteAllBytes(part, data);
        if (File.Exists(file)) File.Replace(part, file, null); else File.Move(part, file);
    }
    static IEnumerable<string> Files(string game) {
        foreach (string f in new[] { "servers.dat", "crosshair_config.ccmcfg" }) if (File.Exists(Path.Combine(game, f))) yield return f;
        string config = Path.Combine(game, "config"); if (!Directory.Exists(config)) yield break;
        foreach (string f in Directory.GetFiles(config, "*", SearchOption.AllDirectories)) { string name = f.Substring(game.Length + 1); if (!Own.IsMatch(name)) yield return name; }
    }
    static Dictionary<string, string> Table(string file, char sep) {
        var t = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (File.Exists(file)) foreach (string l in File.ReadAllLines(file, Encoding.UTF8)) { int i = l.IndexOf(sep); if (i > 0) t[l.Substring(0, i)] = l.Substring(i + 1); }
        return t;
    }
    static void Save(string file, Dictionary<string, string> t, char sep) {
        byte[] data = new UTF8Encoding(false).GetBytes(string.Concat(t.Select(p => p.Key + sep + p.Value + "\n")));
        if (!File.Exists(file) || !File.ReadAllBytes(file).SequenceEqual(data)) Write(file, data);
    }
    static void Keep(string game, string name) {
        string to = Path.Combine(game, Backup, name); if (File.Exists(to)) return;
        Directory.CreateDirectory(Path.GetDirectoryName(to)); File.Copy(Path.Combine(game, name), to);
    }

    // games: foldery gry, główny pierwszy. Żadna z tych gier nie może teraz działać.
    public static void Sync(string store, string[] games) {
        games = games.Where(Directory.Exists).ToArray(); if (games.Length < 2 && !Directory.Exists(store)) return;
        var marks = games.ToDictionary(g => g, g => Table(Path.Combine(g, Marks), '|'));
        var first = games.Where(g => !File.Exists(Path.Combine(g, Marks))).ToList();
        foreach (string name in games.SelectMany(Files).Distinct(StringComparer.OrdinalIgnoreCase).ToList()) try {
            string common = Path.Combine(store, name); byte[] now = File.Exists(common) ? File.ReadAllBytes(common) : null, best = null; DateTime when = DateTime.MinValue;
            foreach (string g in games) {
                string file = Path.Combine(g, name), old; if (!File.Exists(file)) continue;
                bool known = marks[g].TryGetValue(name, out old); if (!known && (now != null || best != null)) continue;
                byte[] mine = Good(file); if (mine == null || (known && Hash(mine) == old)) continue;
                DateTime time = File.GetLastWriteTimeUtc(file); if (time > when) { best = mine; when = time; }
            }
            if (best != null) { now = best; Write(common, now); }
            if (now == null) continue;
            string hash = Hash(now);
            foreach (string g in games) try {
                string file = Path.Combine(g, name);
                if (!File.Exists(file) || Hash(File.ReadAllBytes(file)) != hash) { if (first.Contains(g) && File.Exists(file)) Keep(g, name); Write(file, now); }
                marks[g][name] = hash;
            } catch (IOException) { } catch (UnauthorizedAccessException) { }
        } catch (IOException) { } catch (UnauthorizedAccessException) { }

        // options.txt łączy się wierszami: profil bez jakiegoś moda nie ma jego klawiszy, a inne nie mogą ich przez to stracić
        string all = Path.Combine(store, "options.txt"); var shared = Table(all, ':');
        foreach (string g in games.Where(g => File.Exists(Path.Combine(g, "options.txt"))).OrderBy(g => File.Exists(Path.Combine(g, Lines)) ? File.GetLastWriteTimeUtc(Path.Combine(g, "options.txt")) : DateTime.MinValue)) {
            bool known = File.Exists(Path.Combine(g, Lines)); var old = Table(Path.Combine(g, Lines), ':'); string was;
            foreach (var p in Table(Path.Combine(g, "options.txt"), ':')) {
                if (Packs.IsMatch(p.Key + ":") || (known && old.TryGetValue(p.Key, out was) && was == p.Value)) continue;
                if (known && old.ContainsKey(p.Key) || !shared.ContainsKey(p.Key)) shared[p.Key] = p.Value;
            }
        }
        if (shared.Count > 0) {
            Save(all, shared, ':');
            foreach (string g in games) try {
                string file = Path.Combine(g, "options.txt"); var lines = File.Exists(file) ? File.ReadAllLines(file, Encoding.UTF8).ToList() : new List<string>();
                var left = new Dictionary<string, string>(shared, StringComparer.OrdinalIgnoreCase); bool changed = false; string now;
                for (int i = 0; i < lines.Count; i++) {
                    int at = lines[i].IndexOf(':'); if (at < 1 || !left.TryGetValue(lines[i].Substring(0, at), out now)) continue;
                    left.Remove(lines[i].Substring(0, at)); string line = lines[i].Substring(0, at + 1) + now; if (line != lines[i]) { lines[i] = line; changed = true; }
                }
                // numer wersji musi być na początku
                if (left.ContainsKey("version")) { lines.Insert(0, "version:" + left["version"]); left.Remove("version"); changed = true; }
                foreach (var p in left) { lines.Add(p.Key + ":" + p.Value); changed = true; }
                if (changed) { if (first.Contains(g) && File.Exists(file)) Keep(g, "options.txt"); Write(file, new UTF8Encoding(false).GetBytes(string.Join("\r\n", lines) + "\r\n")); }
                Save(Path.Combine(g, Lines), shared, ':');
            } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        foreach (string g in games) Save(Path.Combine(g, Marks), marks[g], '|');
    }
}
'@

# $folder: gra, która zaraz wystartuje. Bez niego tylko zbiera zmiany z profili.
function Sync-Shared($folder = '') {
    $plain = @(Get-Profiles | Where-Object { -not $_.multi })
    try {
        $all = @($plain | ForEach-Object { $_.game }) + @(1..$multiMax | ForEach-Object { Get-SlotDir $_ })
        [BpKonta]::Sync("$root\konta", [string[]]$all, $folder)
    } catch { }
    # gra zaloguje się na konto użyte ostatnio w którymkolwiek profilu; multikonta mają każde swoje
    try {
        $last = @($plain | ForEach-Object { "$($_.game)\config\bp-konto.txt" } | Where-Object { Test-Path -LiteralPath $_ } | Sort-Object { (Get-Item -LiteralPath $_).LastWriteTimeUtc })[-1]
        if ($folder -and $folder -eq $game -and $current.client -and $last -and $last -ne "$folder\config\bp-konto.txt") {
            [void][IO.Directory]::CreateDirectory("$folder\config")
            Copy-Item -LiteralPath $last -Destination "$folder\config\bp-konto.txt" -Force
        }
    } catch { }
    # włączonej grze nie można zabrać paczek ani zmienić ustawień; przed startem zwykłej gry działać mogą tylko multikonta
    if ($folder -ne $game -and (Get-Process javaw -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$runtime\java", [StringComparison]::OrdinalIgnoreCase) })) { return }
    foreach ($p in $plain) {
        $to = Get-SharedPacks $p; $from = "$($p.game)\resourcepacks"
        if (-not $to -or $to -eq $from -or -not (Test-Path -LiteralPath $from)) { continue }
        foreach ($item in Get-ChildItem -LiteralPath $from) { try {
            [void][IO.Directory]::CreateDirectory($to)
            # paczka o tej samej nazwie zostaje w profilu, nic nie jest kasowane
            if (-not (Test-Path -LiteralPath "$to\$($item.Name)")) { Move-Item -LiteralPath $item.FullName -Destination "$to\$($item.Name)" }
        } catch { } }
    }
    try { Sync-PackList } catch { }
    try { [BpUstawienia]::Sync("$root\ustawienia", [string[]]@($plain | Where-Object { $_.client -and -not $_.modpack } | ForEach-Object { $_.game })) } catch { }
}

# Czeka na okno gry, żeby pokazać błąd, jeśli start się nie uda. Anulowanie zamyka grę, która jeszcze nie ma okna.
function Wait-GameWindow($process) {
    $limit = (Get-Date).AddMinutes(5)
    try { Wait-Until { $process.Refresh(); $process.HasExited -or $process.MainWindowHandle -ne 0 -or (Get-Date) -gt $limit } } catch {
        if ($script:cancel -and -not $process.HasExited) { try { $process.Kill() } catch { }; [void]$process.WaitForExit(5000) }
        throw
    }
}
# Gra startuje bez konta: użytkownik loguje się w menu przez In-Game Account Switcher
function Start-Game($info, $folder = $game, $slot = 0) {
    # plik uszkodzony przy poprzednim starcie zatrzymywałby grę za każdym razem
    try { [void][BpMulti]::Repair($folder) } catch { }
    Sync-Shared $folder
    try { Sync-GameLanguage $folder $info.minecraft } catch { }
    $values = @{
        auth_player_name = 'Player'; auth_uuid = '00000000000000000000000000000000'; auth_access_token = '0'; auth_session = '0'
        user_properties = '{}'; user_type = $(if ($info.legacy) { 'legacy' } else { '' })
        # Forge szuka pliku gry po tej nazwie, a u nas leży on w versions\<wersja>.jar
        version_name = $(if ($info.loaderType -in 'fabric', 'quilt') { "$($info.loaderType)-loader-$($info.loader)-$($info.minecraft)" } else { $info.minecraft }); version_type = 'release'
        game_directory = $folder; assets_root = "$runtime\assets"; game_assets = "$runtime\assets"; assets_index_name = $info.assetIndex
        natives_directory = "$runtime\$($info.natives)"; library_directory = "$runtime\libraries"; classpath_separator = ';'; launcher_name = 'BlackPanther'; launcher_version = '2'
        classpath = ($info.libraries | ForEach-Object { "$runtime\$($_.Replace('/', '\'))" }) -join ';'
    }
    $fill = { param($a) [regex]::Replace($a, '\$\{(\w+)\}', { param($m) [string]$values[$m.Groups[1].Value] }) }
    $gameArgs = @($info.game)
    # identyfikatory konta są puste do czasu zalogowania w grze
    foreach ($skip in '--clientId', '--xuid') {
        $i = [Array]::IndexOf($gameArgs, $skip)
        if ($i -ge 0) { $gameArgs = @($gameArgs | Select-Object -Index (@(0..($gameArgs.Count - 1)) -ne $i -ne ($i + 1))) }
    }
    $packs = Get-SharedPacks $current
    if ($packs) { [void][IO.Directory]::CreateDirectory($packs); $gameArgs = @($gameArgs) + @('--resourcePackDir', $packs) }
    # Multikonta: Java trzyma mało pamięci na zapas i oddaje wolną, sprząta jednym wątkiem, najwyżej dwa rdzenie na okno i prostsza kompilacja kodu
    $memory = if ($slot) { "-Xms192M", '-XX:TieredStopAtLevel=1', '-XX:ReservedCodeCacheSize=96M', '-Xss512k', "-Xmx$(Get-Ram)M", '-XX:+UseSerialGC', '-XX:MaxNewSize=64M', '-XX:MinHeapFreeRatio=20', '-XX:MaxHeapFreeRatio=40', '-XX:ActiveProcessorCount=2', "-Dbp.konto=$slot", "-Dfabric.modsFolder=$game\mods" } else { "-Xms1024M", "-Xmx$(Get-Ram)M" }
    $size = if ($slot) { 854, 480 } else { $settings.width, $settings.height }
    # moda BlackPanther-Client: po zalogowaniu wejdź na ten serwer
    if ($script:join -and -not $slot) { $memory = @($memory) + "-Dbp.serwer=$($script:join.address)" }
    if ($current.tiers) { $memory = @($memory) + '-Dbp.tiery=1' }
    $before = @($memory) + @($info.jvm) + @($info.log | Where-Object { $_ })
    $after = @($info.mainClass) + $gameArgs + @('--width', "$($size[0])", '--height', "$($size[1])")
    $line = (@($before | ForEach-Object { ConvertTo-Argument (& $fill $_) }) + @($settings.jvm | Where-Object { $_ -and -not $slot }) +
        @($after | ForEach-Object { ConvertTo-Argument (& $fill $_) })) -join ' '
    $start = New-Object Diagnostics.ProcessStartInfo $java, $line
    $start.WorkingDirectory = $folder
    $start.UseShellExecute = $false
    return [Diagnostics.Process]::Start($start)
}

# Pilnuje nazwy i ikony okna gry oraz pokazuje na Discordzie, że trwa gra. Mały proces w tle żyje tyle co gra.
function Start-Companion($process) {
    if (-not (Test-Path -LiteralPath "$root\discord.ps1")) { return }
    $state = if ($current.modpack) { $current.modpack } elseif ($current.loader -eq 'vanilla') { 'Bez modów' } else { $loaderNames[$current.loader] }
    $discord = if ($settings.discord -and $cfg.discordId -match '^\d{15,22}$') { $cfg.discordId } else { 'brak' }
    # w profilu z klientem nazwę i ikonę ustawia sam klient, a tu są tylko na wszelki wypadek
    $values = '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "$root\discord.ps1", "$($process.Id)", $discord, "Minecraft $($current.minecraft)", $state, "Minecraft $($current.minecraft) | Black Panther Client", $(if ($current.client) { 'brak' } else { $iconFile }), $(if ($current.client -and -not $current.multi) { "$game\config\bp-muzyka" } else { 'brak' })
    $start = New-Object Diagnostics.ProcessStartInfo "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe", (($values | ForEach-Object { ConvertTo-Argument $_ }) -join ' ')
    $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    [void][Diagnostics.Process]::Start($start)
}
function Invoke-PreLaunch {
    if (-not $settings.prelaunch) { return }
    Set-Status 'Wykonuję komendę przed uruchomieniem...'
    $start = New-Object Diagnostics.ProcessStartInfo 'cmd.exe', "/d /s /c `"$($settings.prelaunch)`""
    $start.WorkingDirectory = $game
    $start.UseShellExecute = $false
    $p = [Diagnostics.Process]::Start($start)
    Wait-Until { $p.HasExited }
    if ($p.ExitCode -ne 0) { throw "Komenda przed uruchomieniem zakończyła się błędem (kod $($p.ExitCode))." }
}

# Windows: preferencja "wysoka wydajność" dla Javy launchera
function Set-GpuPreference {
    if (-not $settings.gpu -and -not $script:gpuBefore) { return }
    $key = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    if ($settings.gpu) { New-ItemProperty -Path $key -Name $java -Value 'GpuPreference=2;' -PropertyType String -Force | Out-Null }
    else { Remove-ItemProperty -Path $key -Name $java -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------------- automatyczna aktualizacja z GitHuba
# Repo jest źródłem prawdy: launcher porównuje sumy plików i pobiera tylko te, które się zmieniły.
$updateFile = "$runtime\update.json"
$updatable = '^(BlackPanther\.ps1|Black Panther\.exe|tlo/[\w\.\-]+\.(mp4|jpg|png|ico|ttf|txt)|discord\.ps1|muzyka\.ps1|awarie\.ps1|zmiany\.json|opisy\.json|config\.json|mods\.json|mods/[\w\.\+\- ]+\.jar)$'

function Invoke-GitHub($path, $accept = 'application/vnd.github+json') {
    $client = New-Object Net.Http.HttpClient
    try {
        $client.Timeout = [TimeSpan]::FromSeconds(8)
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', 'minecraft-launcher')
        [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('Accept', $accept)
        $task = $client.GetStringAsync("https://api.github.com/repos/$($cfg.repo)/$path")
        Wait-Until { $task.IsCompleted }
        if ($task.Status -ne 'RanToCompletion') { throw 'Brak połączenia z GitHubem.' }
        return $task.Result
    } finally { $client.Dispose() }
}
function Get-RemoteFiles($commit) {
    foreach ($f in (Invoke-GitHub "git/trees/${commit}?recursive=1" | ConvertFrom-Json).tree) {
        if ($f.type -ne 'blob' -or $f.path -notmatch $updatable) { continue }
        [pscustomobject]@{ path = $f.path; hash = "git:$($f.sha)"; size = [long]$f.size
            url = "https://raw.githubusercontent.com/$($cfg.repo)/$commit/" + (($f.path.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/') }
    }
}

# Zwraca $true, gdy zmienił się sam launcher i trzeba go włączyć od nowa
function Update-Launcher {
    # w folderze z .git powstają nowe wersje, więc aktualizacja nie może nadpisać tu zmian
    if ($cfg.repo -notmatch '^[\w\.\-]+/[\w\.\-]+$' -or (Test-Path -LiteralPath "$root\.git")) { return $false }
    Set-Status 'Sprawdzam aktualizacje...'
    $commit = (Invoke-GitHub 'commits/HEAD' 'application/vnd.github.sha').Trim()
    if ($commit -notmatch '^[0-9a-f]{40}$') { throw 'Niepoprawna odpowiedź GitHuba.' }
    $last = if (Test-Path -LiteralPath $updateFile) { [IO.File]::ReadAllText($updateFile) | ConvertFrom-Json }
    # nowsza wersja launchera może pobierać więcej plików niż ta, która zapisała ten stan
    if ($last.commit -eq $commit -and $last.rule -eq $updatable) { return $false }

    $files = @(Get-RemoteFiles $commit)
    if ($files.path -notcontains 'BlackPanther.ps1') { throw 'W repo brakuje plików launchera.' }
    $changed = @($files | Where-Object { -not [BpFetcher]::Valid("$root\$($_.path)", $_.hash) })
    $stage = "$runtime\update"
    if ($changed) {
        $fetch = New-Object BpFetcher $stage
        foreach ($f in $changed) { $fetch.Add($f.url, $f.path, $f.hash, $f.size) }
        Show-Work 'Aktualizuję Black Panther'
        Wait-Fetch $fetch 'Pobieram aktualizację'
        # zepsuty skrypt odciąłby wszystkich od kolejnych aktualizacji, więc go nie instalujemy
        if ($changed.path -contains 'BlackPanther.ps1') {
            $errors = $null
            [void][Management.Automation.Language.Parser]::ParseFile("$stage\BlackPanther.ps1", [ref]$null, [ref]$errors)
            if ($errors) { throw 'Nowa wersja launchera jest uszkodzona. Zostaje poprzednia.' }
        }
        # odtwarzany film blokuje swój plik; nowa czcionka musi mieć nową nazwę, bo jej pliku nie da się zwolnić
        if ($changed.path -like 'tlo/*') { $ui.Film.Close() }
        # skrypt na końcu: przerwana aktualizacja zostawia działający launcher, który ją dokończy
        foreach ($f in $changed | Sort-Object { $_.path -eq 'BlackPanther.ps1' }) {
            New-Item -ItemType Directory -Force (Split-Path "$root\$($f.path)") | Out-Null
            Copy-Item -LiteralPath "$stage\$($f.path)" -Destination "$root\$($f.path)" -Force
        }
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    # mody usunięte z repo znikają też z paczki; pliki dodane ręcznie zostają
    foreach ($old in $last.files) {
        if ($old -like 'mods/*' -and $old -match $updatable -and $files.path -notcontains $old -and (Test-Path -LiteralPath "$root\$old")) { Remove-Item -LiteralPath "$root\$old" }
    }
    # stara wersja naszego moda z ZIP-a, którego nikt jeszcze nie włączył, nie ma wpisu w update.json
    Get-ChildItem -LiteralPath "$root\mods" -Filter 'BlackPanther-*.jar' -ErrorAction SilentlyContinue |
        Where-Object { $files.path -notcontains "mods/$($_.Name)" } | Remove-Item
    New-Item -ItemType Directory -Force $runtime | Out-Null
    [IO.File]::WriteAllText($updateFile, (@{ commit = $commit; rule = $updatable; files = @($files.path) } | ConvertTo-Json), $utf8)
    # mody, ich lista, nowości i opis awarii są czytane dopiero wtedy, gdy są potrzebne, więc nie wymagają włączania launchera od nowa
    return @($changed | Where-Object { $_.path -notmatch '^(mods(/|\.json$)|zmiany\.json$|awarie\.ps1$)' }).Count -gt 0
}

function Invoke-Update {
    $script:busy = $true
    $ui.Play.IsEnabled = $false
    try {
        if (Update-Launcher) {
            Set-Status 'Zaktualizowano. Włączam nową wersję...'
            Start-Process "$root\Black Panther.exe" -WorkingDirectory $root
            $win.Close()
            return
        }
        $ui.Status.Text = 'Gotowe do startu'
    } catch {
        # bez internetu gra ma dalej działać
        $ui.Status.Text = "Gotowe do startu, bez aktualizacji. $($_.Exception.Message)"
    } finally {
        $script:busy = $false
        $ui.Play.IsEnabled = $true
    }
}

# ---------------------------------------------------------------- co nowego
# zmiany.json: lista wersji od najnowszej, każda z polami wersja, data i zmiany (tytul, opis)
function Get-News {
    if (-not (Test-Path -LiteralPath "$root\zmiany.json")) { return }
    # osobne przypisanie, bo ConvertFrom-Json oddaje całą listę jako jeden element
    $all = [IO.File]::ReadAllText("$root\zmiany.json") | ConvertFrom-Json
    $all | Where-Object { $_.wersja -and $_.zmiany }
}
function Show-NewsList($entries) {
    $many = @($entries).Count -gt 1
    $rows = foreach ($entry in $entries) { foreach ($change in $entry.zmiany) {
        @{ title = $(if ($many) { "$($entry.wersja)  $($change.tytul)" } else { [string]$change.tytul }); text = [string]$change.opis }
    } }
    [void](Show-Dialog '' "Co nowego w wersji $(@($entries)[0].wersja)" @($rows) 'Super' '')
}
# Po aktualizacji pokazuje raz to, czego gracz jeszcze nie widział. Uszkodzona lista zmian nie może przeszkodzić w graniu.
function Show-News {
    try {
        $all = @(Get-News)
        if (-not $all -or $settings.seen -eq $all[0].wersja) { return }
        $seen = @($all | ForEach-Object { [string]$_.wersja }).IndexOf([string]$settings.seen)
        $new = if ($settings.seen -and $seen -gt 0) { @($all[0..([Math]::Min($seen, 3) - 1)]) } else { @($all[0]) }
        $settings.seen = [string]$all[0].wersja
        Write-Settings
        # ktoś, kto dopiero pobrał launcher, nie ma poprzedniej wersji do porównania
        if (-not $firstRun) { Show-NewsList $new }
    } catch { if ($script:closed) { throw } }
}

# ---------------------------------------------------------------- awarie gry
# Launcher zamyka się po starcie gry, więc zapisuje, co włączył. Gdy gra się wywali, discord.ps1 otwiera go z powrotem.
$sessionFile = "$runtime\sesja.json"
function Save-Session($process, [datetime]$since) {
    # poprzednia gra może jeszcze działać, a jej czas nie może przepaść
    if (Test-Path -LiteralPath $sessionFile) { try { Save-PlayTime ([IO.File]::ReadAllText($sessionFile) | ConvertFrom-Json) } catch { } }
    $data = @{ id = $process.Id; dir = $game; since = $since.ToString('o'); ram = (Get-Ram); profile = $current.name; minecraft = $current.minecraft; loader = $current.loader }
    [IO.File]::WriteAllText($sessionFile, ($data | ConvertTo-Json), $utf8)
}
# Zwraca opis awarii albo $null. Bez pliku awarie.ps1 (np. brak internetu przy aktualizacji) launcher działa jak dawniej.
function Get-Crash($dir, [datetime]$since, [int]$process, $about) {
    if (-not (Test-Path -LiteralPath "$root\awarie.ps1")) { return }
    . "$root\awarie.ps1"
    $crash = Find-Crash $dir $since $process
    if (-not $crash) { return }
    # multikonta mają wspólny folder modów
    $info = Get-CrashInfo $crash $about.ram $(if (Test-Path -LiteralPath "$dir\mods") { "$dir\mods" } else { "$game\mods" })
    $info | Add-Member report (Get-CrashReport $info "Profil: $($about.profile), Minecraft $($about.minecraft) ($($about.loader)), RAM $($about.ram) MB") -PassThru
}
function Get-About { @{ ram = (Get-Ram); profile = $current.name; minecraft = $current.minecraft; loader = $current.loader } }
function Show-Crash($info, $title = $info.title) {
    Set-Status "$title."
    if (Show-Dialog $info.text $title $null 'Kopiuj raport' 'Zamknij') {
        [Windows.Clipboard]::SetText($info.report)
        Set-Done 'Skopiowano raport. Nie ma w nim nicków, czatu, serwerów ani koordynatów.'
    }
}
# Sprawdza grę włączoną poprzednio, gdy już nie działa
function Show-LastCrash {
    if (-not (Test-Path -LiteralPath $sessionFile)) { return }
    try {
        $last = [IO.File]::ReadAllText($sessionFile) | ConvertFrom-Json
        $alive = Get-Process -Id $last.id -ErrorAction SilentlyContinue
        if ($alive -and $alive.ProcessName -eq 'javaw') { return }
        # najpierw znika plik: ta sama awaria nie może wracać przy każdym włączeniu
        Remove-Item -LiteralPath $sessionFile
        Save-PlayTime $last
        $info = Get-Crash $last.dir ([datetime]$last.since) $last.id $last
    } catch { return }
    if ($info) { Show-Crash $info }
}

# ---------------------------------------------------------------- czas gry
# czas-gry.json: dzień -> profil -> sekundy. Zostaje tylko na tym komputerze.
$timeFile = "$root\czas-gry.json"
function Read-PlayTime {
    $days = @{}
    if (-not (Test-Path -LiteralPath $timeFile)) { return $days }
    try {
        foreach ($day in ([IO.File]::ReadAllText($timeFile) | ConvertFrom-Json).PSObject.Properties) {
            $days[$day.Name] = @{}
            foreach ($p in $day.Value.PSObject.Properties) { $days[$day.Name][$p.Name] = [int]$p.Value }
        }
    } catch { $days = @{}; Copy-Item -LiteralPath $timeFile -Destination "$timeFile.bak" -Force }
    return $days
}
# Gra przez północ liczy się osobno dla każdego dnia
function Add-PlayTime($days, $name, [datetime]$from, [datetime]$to) {
    while ($from -lt $to) {
        $end = $from.Date.AddDays(1)
        if ($end -gt $to) { $end = $to }
        $day = $from.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        if (-not $days[$day]) { $days[$day] = @{} }
        $days[$day][$name] = [int]$days[$day][$name] + [int]($end - $from).TotalSeconds
        $from = $end
    }
}
# Gra pisze do logu aż do zamknięcia, więc jego ostatni zapis to koniec grania, także gdy launcher był wtedy wyłączony
function Get-SessionEnd($last) {
    $alive = Get-Process -Id $last.id -ErrorAction SilentlyContinue
    if ($alive -and $alive.ProcessName -eq 'javaw') { return Get-Date }
    $log = Get-Item -LiteralPath "$($last.dir)\logs\latest.log" -ErrorAction SilentlyContinue
    if ($log) { return $log.LastWriteTime }
    return [datetime]$last.since
}
function Save-PlayTime($last) {
    try {
        $end = Get-SessionEnd $last
        if ($end -le [datetime]$last.since) { return }
        $days = Read-PlayTime
        Add-PlayTime $days ([string]$last.profile) ([datetime]$last.since) $end
        [IO.File]::WriteAllText($timeFile, ($days | ConvertTo-Json -Depth 4), $utf8)
    } catch { }
}
# Zapisany czas razem z grą, która właśnie trwa
function Get-PlayTime {
    $days = Read-PlayTime
    if (Test-Path -LiteralPath $sessionFile) {
        try { $last = [IO.File]::ReadAllText($sessionFile) | ConvertFrom-Json; Add-PlayTime $days ([string]$last.profile) ([datetime]$last.since) (Get-SessionEnd $last) } catch { }
    }
    return $days
}
function Format-PlayTime([int]$seconds) {
    $minutes = [Math]::Floor($seconds / 60)
    if ($minutes -lt 60) { return "$minutes min" }
    $rest = $minutes % 60
    return "$([Math]::Floor($minutes / 60)) godz.$(if ($rest) { " $rest min" })"
}
# Suma od podanego dnia; bez nazwy liczy wszystkie profile
function Measure-PlayTime($days, [string]$since, $name) {
    $sum = 0
    foreach ($day in $days.Keys) { if ($day -ge $since) { foreach ($p in $days[$day].Keys) { if (-not $name -or $p -eq $name) { $sum += $days[$day][$p] } } } }
    return $sum
}
function Get-PlayDays {
    $today = (Get-Date).Date
    # tydzień zaczyna się w poniedziałek
    $monday = $today.AddDays(-(([int]$today.DayOfWeek + 6) % 7))
    return $today.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture), $monday.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
}
function Update-PlayTime {
    $days = Get-PlayTime
    $today, $monday = Get-PlayDays
    $ui.PlayTimeRow.Visibility = if ($days.Count) { 'Visible' } else { 'Collapsed' }
    $ui.PlayTimeText.Text = "Czas gry: dziś $(Format-PlayTime (Measure-PlayTime $days $today)), w tym tygodniu $(Format-PlayTime (Measure-PlayTime $days $monday))"
}
# Słupki do okienek. $bars: @{ value; label; tip }, podpis może być pusty.
function New-Bars($title, $bars) {
    $box = New-Object Windows.Controls.StackPanel -Property @{ Margin = '0,0,12,18' }
    [void]$box.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $title; FontSize = 14; Foreground = '#A3A9B0'; TextWrapping = 'Wrap'; Margin = '0,0,0,8' }))
    $grid = New-Object Windows.Controls.Primitives.UniformGrid -Property @{ Rows = 1; Margin = '0,0,8,0' }
    $max = [Math]::Max(1, ($bars | ForEach-Object { $_.value } | Measure-Object -Maximum).Maximum)
    foreach ($b in $bars) {
        $column = New-Object Windows.Controls.StackPanel -Property @{ ToolTip = $b.tip; Background = 'Transparent' }
        $place = New-Object Windows.Controls.Border -Property @{ Height = 60 }
        $height = if ($b.value -gt 0) { [Math]::Max(3, 60 * $b.value / $max) } else { 2 }
        $place.Child = New-Object Windows.Controls.Border -Property @{ Height = $height; VerticalAlignment = 'Bottom'; Margin = '2,0'; CornerRadius = '2,2,0,0'; Background = $(if ($b.value -gt 0) { $accent } else { '#26FFFFFF' }) }
        [void]$column.Children.Add($place)
        [void]$column.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = [string]$b.label; FontSize = 11; Foreground = '#8C9198'; HorizontalAlignment = 'Center'; Margin = '-6,4,-6,0' }))
        [void]$grid.Children.Add($column)
    }
    [void]$box.Children.Add($grid)
    return $box
}
# Ostatnie $count dni razem z dzisiejszym
function Get-DayBars($days, [int]$count) {
    for ($i = $count - 1; $i -ge 0; $i--) {
        $day = (Get-Date).Date.AddDays(-$i)
        $key = $day.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $sum = 0
        if ($days[$key]) { foreach ($v in $days[$key].Values) { $sum += $v } }
        # przy 30 dniach podpisany jest co piąty słupek, licząc od dzisiaj
        @{ value = $sum; tip = "$($day.ToString('dd.MM')): $(Format-PlayTime $sum)"; label = $(if ($count -le 7 -or $i % 5 -eq 0) { $day.ToString('dd.MM') } else { '' }) }
    }
}
function Show-PlayTime {
    $days = Get-PlayTime
    $today, $monday = Get-PlayDays
    $names = $days.Values | ForEach-Object { $_.Keys } | Select-Object -Unique | Sort-Object { Measure-PlayTime $days '' $_ } -Descending
    $rows = foreach ($name in $names) {
        @{ title = "$name, łącznie $(Format-PlayTime (Measure-PlayTime $days '' $name))"; text = "Dziś $(Format-PlayTime (Measure-PlayTime $days $today $name)), w tym tygodniu $(Format-PlayTime (Measure-PlayTime $days $monday $name))" }
    }
    # @(): przy jednym dniu [0] dałoby samą pierwszą cyfrę daty, czyli rok 0001
    $first = @($days.Keys | Sort-Object)[0]
    $rows = @((New-Bars 'Ostatnie 7 dni' @(Get-DayBars $days 7)), (New-Bars 'Ostatnie 30 dni' @(Get-DayBars $days 30))) + @($rows)
    [void](Show-Dialog "Razem $(Format-PlayTime (Measure-PlayTime $days '')) od $(([datetime]$first).ToString('dd.MM.yyyy')). Multikonta nie są liczone." 'Czas gry' @($rows) 'OK' '')
}

# ---------------------------------------------------------------- znajomi online
# Mod w grze zapisuje klucz, którym launcher może tylko zapytać, kto z listy Friend Radaru gra. Serwer odpowiada wyłącznie
# o znajomych, którzy też Cię dodali, nie podaje ich pozycji ani serwera i nie pokazuje Cię jako grającego.
$friendWeb = New-Object Net.Http.HttpClient
$friendWeb.Timeout = [TimeSpan]::FromSeconds(8)
$friendCheck = @{ next = [datetime]::MinValue; tasks = $null; names = @{}; link = ''; dir = '' }
function Show-Friends($text, $names) {
    $ui.Friends.Visibility = if ($text) { 'Visible' } else { 'Collapsed' }
    $ui.FriendsTitle.Text = [string]$text
    $ui.FriendsList.Children.Clear()
    $names = @($names | Where-Object { $_ })
    foreach ($name in $names | Select-Object -First 6) {
        $chip = New-Row 'FriendChip'
        $chip.FindName('nick').Text = $name
        [void]$ui.FriendsList.Children.Add($chip)
    }
    if ($names.Count -gt 6) {
        $chip = New-Row 'FriendChip'
        $chip.FindName('nick').Text = "+$($names.Count - 6)"
        $chip.FindName('dot').Visibility = 'Collapsed'
        $chip.ToolTip = ($names | Select-Object -Skip 6) -join ", "
        [void]$ui.FriendsList.Children.Add($chip)
    }
}
function Start-FriendCheck {
    $friendCheck.next = (Get-Date).AddSeconds(30)
    $friendCheck.dir = $game
    $file = "$game\config\friendradar.json"
    if (-not $current.client -or -not (Test-Path -LiteralPath $file)) { Show-Friends; return }
    $radar = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $friendCheck.names = @{}
    if ($radar.enabled -and $radar.buddies) { foreach ($b in $radar.buddies.PSObject.Properties) {
        if ($b.Value -match '^[0-9a-f]{32}$' -and $radar.untracked -notcontains $b.Value -and $radar.untracked -notcontains $b.Name) { $friendCheck.names[$b.Value] = $b.Name }
    } }
    if (-not $friendCheck.names.Count) { Show-Friends; return }
    $friendCheck.link = "$game\config\friendradar-launcher.json"
    $link = if (Test-Path -LiteralPath $friendCheck.link) { [IO.File]::ReadAllText($friendCheck.link) | ConvertFrom-Json }
    # klucz wysyłamy tylko na serwer radaru ustawiony w grze
    if (-not $link -or $link.relay -ne $radar.relayUrl -or $link.relay -notlike 'https://*' -or $link.token -notmatch '^[0-9a-f]{64}$') {
        Show-Friends 'Wejdź raz na serwer na swoim koncie, a zobaczysz tu, którzy znajomi grają.'
        return
    }
    $friendCheck.tasks = @(foreach ($part in Get-Chunks @($friendCheck.names.Keys) 20) {
        $ask = New-Object Net.Http.HttpRequestMessage ([Net.Http.HttpMethod]::Post), "$($link.relay)/online"
        $ask.Headers.Authorization = New-Object Net.Http.Headers.AuthenticationHeaderValue 'Bearer', $link.token
        $ask.Content = New-Object Net.Http.StringContent (ConvertTo-Json @{ friends = @($part) } -Compress), ([Text.Encoding]::UTF8), 'application/json'
        $friendWeb.SendAsync($ask)
    })
}
function Read-FriendCheck {
    $tasks = $friendCheck.tasks
    if ($tasks | Where-Object { -not $_.IsCompleted }) { return }
    $friendCheck.tasks = $null
    # w międzyczasie gracz mógł zmienić profil
    if ($friendCheck.dir -ne $game) { $friendCheck.next = [datetime]::MinValue; return }
    $online = @()
    foreach ($task in $tasks) {
        # brak internetu albo awaria serwera radaru: bez znajomych, ale i bez błędu na ekranie
        if ($task.Status -ne 'RanToCompletion') { Show-Friends; return }
        if ([int]$task.Result.StatusCode -eq 401) {
            # klucz wygasł; nowy powstanie przy następnym wejściu do gry
            Remove-Item -LiteralPath $friendCheck.link -ErrorAction SilentlyContinue
            $friendCheck.next = [datetime]::MinValue
            return
        }
        if (-not $task.Result.IsSuccessStatusCode) { Show-Friends; return }
        $answer = $task.Result.Content.ReadAsStringAsync().Result | ConvertFrom-Json
        foreach ($f in $answer.friends) { if ($f.online) { $online += $friendCheck.names[[string]$f.id] } }
    }
    $online = @($online | Where-Object { $_ } | Sort-Object)
    if ($online) { Show-Friends "Znajomi online: $($online.Count)" $online } else { Show-Friends 'Żaden znajomy teraz nie gra.' }
}
function Update-Friends {
    try {
        if ($friendCheck.tasks) { Read-FriendCheck; return }
        if ($friendCheck.dir -and $friendCheck.dir -ne $game) { Show-Friends; $friendCheck.next = [datetime]::MinValue }
        if ($win.WindowState -eq 'Minimized' -or (Get-Date) -lt $friendCheck.next) { return }
        Update-PlayTime
        Start-FriendCheck
    } catch { $friendCheck.tasks = $null }
}

# ---------------------------------------------------------------- jednorazowe przeniesienie danych z MultiMC
function Get-MultiMCGame {
    $saved = if (Test-Path -LiteralPath "$root\multimc.txt") { Get-Content -LiteralPath "$root\multimc.txt" -Encoding UTF8 | Select-Object -First 1 }
    foreach ($exe in $cfg.multimcPath, $saved) {
        if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { continue }
        $base = Split-Path -LiteralPath $exe
        $dir = 'instances'
        if (Test-Path -LiteralPath "$base\multimc.cfg") {
            $line = Get-Content -LiteralPath "$base\multimc.cfg" -Encoding UTF8 | Where-Object { $_ -match '^InstanceDir=.' } | Select-Object -First 1
            if ($line) { $dir = $line.Substring('InstanceDir='.Length) }
        }
        if (-not [IO.Path]::IsPathRooted($dir)) { $dir = Join-Path $base $dir }
        foreach ($n in 'minecraft', '.minecraft') { if (Test-Path -LiteralPath "$dir\BlackPanther\$n") { return "$dir\BlackPanther\$n" } }
    }
}
function Initialize-GameDir {
    if ($current.multi -or -not $current.builtIn) { New-Item -ItemType Directory -Force "$game\mods" | Out-Null; return }
    if (-not (Test-Path -LiteralPath $game)) {
        $source = Get-MultiMCGame
        if ($source -and (Confirm-Action "Launcher przeniesie mody, światy, ustawienia i konta zapisane w Account Switcherze. Oryginały zostaną na swoim miejscu." 'Skopiuj' 'Zacznij z czystą grą' 'Skopiować dane z MultiMC?')) {
            # kopia powstaje obok i dopiero gotowa staje się folderem gry
            $start = New-Object Diagnostics.ProcessStartInfo 'robocopy.exe', "`"$source`" `"$game.import`" /E /MT:8 /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD logs crash-reports debug downloads .fabric /XF *.log *.backup-*"
            $start.UseShellExecute = $false; $start.CreateNoWindow = $true
            $p = [Diagnostics.Process]::Start($start)
            Set-Status 'Kopiuję dane z MultiMC, to może chwilę potrwać...'
            try { Wait-Until { $p.HasExited } } catch { if (-not $p.HasExited) { $p.Kill() }; throw }
            if ($p.ExitCode -ge 8) { throw "Nie udało się skopiować danych z MultiMC (kod $($p.ExitCode))." }
            $list = "$(Split-Path -LiteralPath $source)\blackpanther-mods.txt"
            if (Test-Path -LiteralPath $list) { Copy-Item -LiteralPath $list -Destination "$game.import" }
            Move-Item -LiteralPath "$game.import" -Destination $game
        }
    }
    New-Item -ItemType Directory -Force "$game\mods" | Out-Null
}

# ---------------------------------------------------------------- przenosiny z innych launcherów
# Kopiujemy tylko światy, mody, paczki, ustawienia gry i listę serwerów. Reszta (także config) zostaje, bo leżą tam zapisane konta.
function Test-GameFolder($path) { foreach ($n in 'saves', 'mods', 'resourcepacks', 'options.txt', 'servers.dat') { if (Test-Path -LiteralPath "$path\$n") { return $true } }; return $false }
# Folder gry w podanym miejscu: ono samo albo podfolder, w którym trzymają go Prism, MultiMC i GDLauncher
function Get-InnerGame($path) {
    foreach ($p in "$path\.minecraft", "$path\minecraft", "$path\instance", "$path\game", $path) { if (Test-GameFolder $p) { return $p } }
}
function Get-SubFolders($path) { if ($path -and (Test-Path -LiteralPath $path)) { Get-ChildItem -LiteralPath $path -Directory -ErrorAction SilentlyContinue } }
function Find-Games {
    $list = New-Object Collections.ArrayList
    $add = { param($launcher, $name, $path) if ($path) { [void]$list.Add([pscustomobject]@{ launcher = $launcher; name = $name; path = [string]$path }) } }
    $mojang = "$env:APPDATA\.minecraft"
    & $add 'Zwykły Minecraft' 'Główny folder gry' $mojang
    # instalacje z własnym folderem gry
    try {
        foreach ($p in ([IO.File]::ReadAllText("$mojang\launcher_profiles.json") | ConvertFrom-Json).profiles.PSObject.Properties.Value) {
            if ($p.gameDir) { & $add 'Zwykły Minecraft' $(if ($p.name) { $p.name } else { Split-Path -Leaf $p.gameDir }) $p.gameDir }
        }
    } catch { }
    foreach ($base in 'ModrinthApp', 'com.modrinth.theseus') { foreach ($d in Get-SubFolders "$env:APPDATA\$base\profiles") { & $add 'Modrinth App' $d.Name $d.FullName } }
    foreach ($d in Get-SubFolders "$env:USERPROFILE\curseforge\minecraft\Instances") { & $add 'CurseForge' $d.Name $d.FullName }
    foreach ($d in Get-SubFolders "$env:USERPROFILE\.lunarclient\profiles") { & $add 'Lunar Client' $d.Name $d.FullName }
    foreach ($d in Get-SubFolders "$env:APPDATA\ATLauncher\instances") { & $add 'ATLauncher' $d.Name $d.FullName }
    foreach ($d in Get-SubFolders "$env:APPDATA\gdlauncher_carbon\data\instances") { & $add 'GDLauncher' $d.Name (Get-InnerGame $d.FullName) }
    & $add 'TLauncher' 'Główny folder gry' "$env:APPDATA\.tlauncher\legacy\Minecraft\game"
    $multi = @($cfg.multimcPath; if (Test-Path -LiteralPath "$root\multimc.txt") { Get-Content -LiteralPath "$root\multimc.txt" -Encoding UTF8 | Select-Object -First 1 }) | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetDirectoryName($_) }
    foreach ($place in @(@('Prism Launcher', "$env:APPDATA\PrismLauncher", 'prismlauncher.cfg'), @('PolyMC', "$env:APPDATA\PolyMC", 'polymc.cfg')) + @($multi | ForEach-Object { , @('MultiMC', $_, 'multimc.cfg') })) {
        $dir = 'instances'
        if (Test-Path -LiteralPath "$($place[1])\$($place[2])") {
            $line = Get-Content -LiteralPath "$($place[1])\$($place[2])" -Encoding UTF8 | Where-Object { $_ -match '^InstanceDir=.' } | Select-Object -First 1
            if ($line) { $dir = $line.Substring('InstanceDir='.Length) }
        }
        if (-not [IO.Path]::IsPathRooted($dir)) { $dir = "$($place[1])\$dir" }
        foreach ($d in Get-SubFolders $dir) {
            $title = $d.Name
            if (Test-Path -LiteralPath "$($d.FullName)\instance.cfg") {
                $line = Get-Content -LiteralPath "$($d.FullName)\instance.cfg" -Encoding UTF8 | Where-Object { $_ -match '^name=.' } | Select-Object -First 1
                if ($line) { $title = $line.Substring(5) }
            }
            & $add $place[0] $title (Get-InnerGame $d.FullName)
        }
    }
    return $list
}
# Folder wskazany przez gracza: gra, profil albo cały folder z profilami
function Find-GamesIn($path) {
    $inner = Get-InnerGame $path
    if ($inner) { [pscustomobject]@{ launcher = 'Wybrany folder'; name = (Split-Path -Leaf $path); path = $inner } }
    foreach ($base in $path, "$path\instances", "$path\profiles") {
        foreach ($d in Get-SubFolders $base) {
            if ("$path\$($d.Name)" -eq $inner) { continue }
            $sub = Get-InnerGame $d.FullName
            if ($sub -and $sub -ne $inner) { [pscustomobject]@{ launcher = 'Wybrany folder'; name = $d.Name; path = $sub } }
        }
    }
}
# Dopisuje nazwy do tego, co znalazł osobny wątek; bez profilu, do którego kopiujemy, i bez powtórek
function Read-Games($places) {
    $names = [ordered]@{}
    foreach ($p in $places) {
        try { $full = [IO.Path]::GetFullPath($p.path).TrimEnd('\') } catch { continue }
        if ($full -ne [IO.Path]::GetFullPath($game).TrimEnd('\') -and -not $names.Contains($full)) { $names[$full] = $p }
    }
    if (-not $names.Count) { return }
    $task = [BpServers]::Look([string[]]@($names.Keys))
    Wait-Until { $task.IsCompleted }
    foreach ($f in $task.Result | Sort-Object Used -Descending) { [pscustomobject]@{ launcher = $names[$f.Path].launcher; name = $names[$f.Path].name; data = $f } }
}
function Test-Newer($world) { $world.Version -match '^\d+(\.\d+)+$' -and $current.minecraft -match '^\d+(\.\d+)+$' -and [version]$world.Version -gt [version]$current.minecraft }
function Format-Size($bytes) { if ($bytes -ge 1GB) { '{0:N1} GB' -f ($bytes / 1GB) } else { '{0:N0} MB' -f [Math]::Ceiling($bytes / 1MB) } }
# Robocopy, bo radzi sobie z długimi ścieżkami; okno w tym czasie działa
function Copy-Folder($from, $to, $files) {
    $names = -join ($files | ForEach-Object { " `"$_`"" })
    $start = New-Object Diagnostics.ProcessStartInfo 'robocopy.exe', "`"$from`" `"$to`"$names $(if (-not $files) { '/E' }) /XJ /MT:8 /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF session.lock"
    $start.UseShellExecute = $false; $start.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($start)
    try { Wait-Until { $p.HasExited } } catch { if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() }; throw }
    if ($p.ExitCode -ge 8) { throw "Nie udało się skopiować: $(Split-Path -Leaf $from) (kod $($p.ExitCode)). Nic nie zostało zmienione." }
}
# Warunek wersji gry z fabric.mod.json, np. ">=1.21.9 <1.22" albo "1.21.x". $null, gdy nie da się go odczytać.
function Test-GameRange($rule) {
    if ($current.minecraft -notmatch '^\d+(\.\d+)+$') { return $null }
    $full = { param($v) $n = @($v.Split('.') | ForEach-Object { [int]$_ }) + 0, 0, 0; [version]"$($n[0]).$($n[1]).$($n[2])" }
    $mc = & $full $current.minecraft
    $unknown = $false
    foreach ($option in @($rule)) {
        $ok = $true
        foreach ($part in ([string]$option).Trim() -split '\s+') {
            if ($part -notmatch '^(>=|<=|>|<|=|~|\^)?(\d{1,6}(?:\.\d{1,6}){0,2})(\.[xX*])?(-[\w\.\-]*)?$') { $ok = $null; break }
            $sign = $Matches[1]; $v = & $full $Matches[2]; $any = $Matches[3]
            $fits = if ($any) { "$mc.".StartsWith("$($Matches[2]).") } else { switch ($sign) {
                '>=' { $mc -ge $v } '<=' { $mc -le $v } '>' { $mc -gt $v } '<' { $mc -lt $v }
                '~' { $mc -ge $v -and $mc.Major -eq $v.Major -and $mc.Minor -eq $v.Minor }
                '^' { $mc -ge $v -and $mc.Major -eq $v.Major }
                default { $mc -eq $v }
            } }
            if (-not $fits) { $ok = $false; break }
        }
        if ($ok) { return $true }
        if ($null -eq $ok) { $unknown = $true }
    }
    if ($unknown) { return $null }
    return $false
}
# Czy mod spoza Modrinth pasuje do profilu. $null, gdy autor tego nie zapisał w pliku.
function Test-ModFits($path) {
    if ($current.loader -notin 'fabric', 'quilt') { return $null }
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($path)
        try {
            $entry = $zip.GetEntry('fabric.mod.json')
            if (-not $entry) { return $false }
            $reader = New-Object IO.StreamReader $entry.Open()
            try { $rule = ($reader.ReadToEnd() | ConvertFrom-Json).depends.minecraft } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
    } catch { return $null }
    if (-not $rule -or @($rule) -contains '*') { return $null }
    return Test-GameRange $rule
}
# Co zrobić z modami z innego launchera: które skopiować, które pobrać w wersji dla tego profilu, a których się nie da.
# Mod bez swojej biblioteki zatrzymałby start gry, więc taki też zostaje.
function Get-ModPlan($folder) {
    Set-Status 'Sprawdzam mody na Modrinth...'
    $files = @(Get-ChildItem -LiteralPath "$folder\mods" -File | Where-Object { $_.Name -match '\.jar(\.disabled)?$' } | Sort-Object { $_.Name -like '*.disabled' }, Name)
    $sums = @(Get-Hashes $files)
    $mine = @(Get-ModFiles); $mineSums = @(Get-Hashes $mine)
    [void](Update-ModInfo (@($sums) + $mineSums))
    $found = @{}
    foreach ($part in Get-Chunks @($sums | Where-Object { $_ } | Select-Object -Unique) 200) {
        foreach ($v in (Invoke-Web "$modrinth/version_files" @{ hashes = $part; algorithm = 'sha1' }).PSObject.Properties) { $found[$v.Name] = $v.Value }
    }
    # projekt z Modrinth albo identyfikator moda -> już jest w profilu
    $have = @{}
    foreach ($sum in $mineSums) { if ($known[$sum]) { $have[$known[$sum].project] = $true } }
    foreach ($f in $mine) { $id = Get-ModId $f.FullName; if ($id) { $have["id:$id"] = $true } }
    if ($current.client -and (Test-Path -LiteralPath "$root\mods.json")) {
        $pack = [IO.File]::ReadAllText("$root\mods.json") | ConvertFrom-Json
        foreach ($m in Get-PackMods $pack) { $have["id:$($m.id)"] = $true; if ($m.url -match '/data/(\w+)/versions/') { $have[$Matches[1]] = $true } }
        foreach ($id in @($pack.replaced) + @(Get-OwnJars | ForEach-Object { Get-ModIds $_.FullName })) { if ($id) { $have["id:$id"] = $true } }
    }
    $loaders = @(Get-ModLoaders)
    $here = 0; $missing = New-Object Collections.ArrayList; $pick = [ordered]@{}; $old = @{}; $other = @(); $same = 0; $all = 0
    for ($i = 0; $i -lt $files.Count; $i++) {
        if ($i % 8 -eq 0) { Update-Window }
        $v = $found[$sums[$i]]; $id = Get-ModId $files[$i].FullName
        $item = [pscustomobject]@{ file = $files[$i]; version = $v; id = $id; sum = $sums[$i]; from = $true; off = $files[$i].Name -like '*.disabled'
            title = $(if ($known[$sums[$i]]) { $known[$sums[$i]].title } else { (Get-ModMeta $files[$i] $sums[$i]).title }) }
        $fits = $v -and $v.game_versions -contains $current.minecraft -and @($v.loaders | Where-Object { $loaders -contains $_ })
        if ($v) { $all++; if ($fits) { $same++ } }
        if (($v -and $have[$v.project_id]) -or ($id -and $have["id:$id"])) { $here++; continue }
        if ($fits) {
            $have[$v.project_id] = $true; if ($id) { $have["id:$id"] = $true }
            $pick[$v.project_id] = $item
        } elseif ($v) { $old[$sums[$i]] = $item } else { $other += $item }
    }
    # mody w innej wersji: szukamy wydania dla tego profilu
    foreach ($types in @('release'), @('release', 'beta', 'alpha')) {
        # niestabilne tylko dla kogoś, kto już takiej używał
        $ask = @($old.Keys | Where-Object { $types.Count -eq 1 -or $old[$_].version.version_type -ne 'release' })
        foreach ($part in Get-Chunks $ask 200) {
            $answer = Invoke-Web "$modrinth/version_files/update" @{ hashes = $part; algorithm = 'sha1'; loaders = $loaders; game_versions = @($current.minecraft); version_types = $types }
            foreach ($v in $answer.PSObject.Properties) {
                $item = $old[$v.Name]; $old.Remove($v.Name)
                if (-not $item) { continue }
                if ($have[$v.Value.project_id] -or ($item.id -and $have["id:$($item.id)"])) { $here++; continue }
                $have[$v.Value.project_id] = $true; if ($item.id) { $have["id:$($item.id)"] = $true }
                $item.version = $v.Value; $item.from = $false
                $pick[$v.Value.project_id] = $item
            }
        }
    }
    foreach ($item in $old.Values) { if ($have[$item.version.project_id]) { $here++ } else { [void]$missing.Add($item.title) } }
    # Mod spoza Modrinth bierzemy, gdy sam podaje pasującą wersję gry albo gdy cały tamten profil jest w tej samej wersji
    foreach ($item in $other) {
        if ($item.id -and $have["id:$($item.id)"]) { $here++; continue }
        $fits = Test-ModFits $item.file.FullName
        if ($fits -or ($null -eq $fits -and $all -ge 3 -and $same / $all -ge 0.7)) {
            if ($item.id) { $have["id:$($item.id)"] = $true }
            $pick["plik:$($item.file.Name)"] = $item
        } else { [void]$missing.Add($item.title) }
    }
    # biblioteki; usunięcie jednego moda może zabrać podstawę innemu, więc sprawdzamy do skutku
    $answers = @{}
    do {
        $again = $false
        foreach ($key in @($pick.Keys)) {
            $item = $pick[$key]
            if (-not $item -or $item.off) { continue }
            foreach ($d in $item.version.dependencies | Where-Object { $_.dependency_type -eq 'required' }) {
                $project = $d.project_id
                if (-not $project -and $d.version_id) {
                    if (-not $answers[$d.version_id]) { $answers[$d.version_id] = (Invoke-Web "$modrinth/version/$($d.version_id)").project_id }
                    $project = $answers[$d.version_id]
                }
                if (-not $project -or ($pick.Contains($project) -and -not $pick[$project].off) -or ($have[$project] -and -not $pick.Contains($project))) { continue }
                # wyłączona biblioteka włączonego moda i tak musi działać
                if ($pick.Contains($project)) { $pick[$project].off = $false; $again = $true; continue }
                if (-not $answers.ContainsKey($project)) { $answers[$project] = Get-ModVersion $project }
                if ($answers[$project]) {
                    $pick[$project] = [pscustomobject]@{ file = $null; version = $answers[$project]; id = ''; sum = ''; from = $false; off = $false; title = $answers[$project].name }
                    $have[$project] = $true
                } else {
                    $pick.Remove($key); $have.Remove($key); [void]$missing.Add($item.title)
                }
                $again = $true
                if (-not $answers[$project]) { break }
            }
        }
    } while ($again)
    return [pscustomobject]@{ items = @($pick.Values); here = $here; missing = @($missing | Sort-Object -Unique) }
}

# $want: worlds, mods, packs, options, servers. Wszystko powstaje obok, w folderze tymczasowym, a do profilu trafia dopiero gotowe.
function Copy-Game($source, $want) {
    $data = $source.data
    $worlds = @(if ($want.worlds) { $data.Worlds | Where-Object { -not (Test-Newer $_) } })
    $packs = @(if ($want.packs) { $data.Packs | Where-Object { -not (Test-Path -LiteralPath "$game\$_") } })
    foreach ($w in $worlds) { if ([BpServers]::InUse($w.Path)) { throw "Świat $($w.Name) jest teraz otwarty w innej grze. Wyjdź z niego i spróbuj ponownie." } }
    $mods = if ($want.mods) { Get-ModPlan $data.Path }
    $size = [long]($worlds | Measure-Object Size -Sum).Sum + $(if ($packs) { $data.PackSize } else { 0 }) + $(if ($mods) { 2 * $data.ModSize } else { 0 })
    $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($game))
    if ($drive.AvailableFreeSpace -lt $size + 500MB) { throw "Na dysku $($drive.Name) jest za mało miejsca. Potrzeba $(Format-Size ($size + 500MB)), a wolne jest $(Format-Size $drive.AvailableFreeSpace)." }
    $done = [pscustomobject]@{ worlds = @(); packs = 0; same = $(if ($want.packs) { $data.Packs.Count - $packs.Count } else { 0 }); servers = 0; options = $false; problems = @(); mods = 0; swapped = 0; here = [int]$mods.here; missing = @($mods.missing | Where-Object { $_ }) }
    $stage = "$game\.przenosiny"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    $steps = [Math]::Max(1, $worlds.Count + $packs.Count); $step = 0
    $ui.Progress.Value = 0; $ui.Progress.Visibility = 'Visible'
    try {
        if ($mods.items) {
            $local = @($mods.items | Where-Object { $_.from } | ForEach-Object { $_.file.Name })
            foreach ($part in Get-Chunks $local 20) { Set-Status 'Kopiuję mody...'; Copy-Folder "$($data.Path)\mods" "$stage\mods" $part }
            $fetch = New-Object BpFetcher "$stage\mods"
            foreach ($item in $mods.items | Where-Object { -not $_.from }) { $f = Get-PrimaryFile $item.version; $fetch.Add($f.url, $f.filename, $f.hashes.sha1, $f.size) }
            if ($fetch.Total) { Wait-Fetch $fetch 'Pobieram mody'; $ui.Progress.Value = 0; $ui.Progress.Visibility = 'Visible' }
        }
        foreach ($w in $worlds) {
            Set-Status "Kopiuję świat $($w.Name) ($(Format-Size $w.Size))..."
            Copy-Folder $w.Path "$stage\saves\$($w.Name)"
            $step++; $ui.Progress.Value = 100 * $step / $steps
        }
        foreach ($kind in 'resourcepacks', 'shaderpacks') {
            $names = @($packs | Where-Object { $_ -like "$kind\*" } | ForEach-Object { $_.Substring($kind.Length + 1) })
            $folders = @($names | Where-Object { Test-Path -LiteralPath "$($data.Path)\$kind\$_" -PathType Container })
            $files = @($names | Where-Object { $folders -notcontains $_ })
            foreach ($n in $folders) {
                Set-Status "Kopiuję paczkę $n..."
                Copy-Folder "$($data.Path)\$kind\$n" "$stage\$kind\$n"
                $step++; $ui.Progress.Value = 100 * $step / $steps
            }
            for ($i = 0; $i -lt $files.Count; $i += 20) {
                Set-Status "Kopiuję paczki ($($i + 1) z $($files.Count))..."
                $part = @($files[$i..[Math]::Min($i + 19, $files.Count - 1)])
                Copy-Folder "$($data.Path)\$kind" "$stage\$kind" $part
                $step += $part.Count; $ui.Progress.Value = 100 * $step / $steps
            }
        }
        # robocopy pomija bez błędu plik, który zniknął w trakcie, więc brak świata wychodzi dopiero tutaj
        foreach ($w in $worlds) { if (-not (Test-Path -LiteralPath "$stage\saves\$($w.Name)\level.dat")) { throw "Nie udało się skopiować świata $($w.Name). Nic nie zostało zmienione." } }
        Set-Status 'Układam pliki w profilu...'
        foreach ($w in $worlds) {
            [void][IO.Directory]::CreateDirectory("$game\saves")
            $name = $w.Name
            for ($i = 2; Test-Path -LiteralPath "$game\saves\$name"; $i++) { $name = "$($w.Name) ($i)" }
            Move-Item -LiteralPath "$stage\saves\$($w.Name)" -Destination "$game\saves\$name"
            $done.worlds += $name
        }
        foreach ($item in $packs) {
            [void][IO.Directory]::CreateDirectory("$game\$(Split-Path -Parent $item)")
            if (Test-Path -LiteralPath "$stage\$item") { Move-Item -LiteralPath "$stage\$item" -Destination "$game\$item"; $done.packs++ }
        }
        if ($mods.items) {
            [void][IO.Directory]::CreateDirectory("$game\mods")
            $ids = @{}
            foreach ($f in Get-ModFiles) { $id = Get-ModId $f.FullName; if ($id) { $ids[$id] = $true } }
            foreach ($item in $mods.items) {
                $source = if ($item.from) { "$stage\mods\$($item.file.Name)" } else { "$stage\mods\$((Get-PrimaryFile $item.version).filename)" }
                $name = (Split-Path -Leaf $source) -replace '\.disabled$', ''
                if (-not (Test-Path -LiteralPath $source)) { $done.missing += $item.title; continue }
                $id = Get-ModId $source
                # ta sama biblioteka mogła już leżeć w profilu pod inną nazwą
                if (($id -and $ids[$id]) -or (Test-Path -LiteralPath "$game\mods\$name") -or (Test-Path -LiteralPath "$game\mods\$name.disabled")) { $done.here++; continue }
                Move-Item -LiteralPath $source -Destination "$game\mods\$name$(if ($item.off) { '.disabled' })"
                if ($id) { $ids[$id] = $true }
                $done.mods++; if (-not $item.from) { $done.swapped++ }
            }
        }
        $stamp = Get-Date -Format 'yyyy-MM-dd-HHmmss'
        if ($want.servers) {
            try {
                $mine = if (Test-Path -LiteralPath "$game\servers.dat") { [IO.File]::ReadAllBytes("$game\servers.dat") }
                $added = 0
                $new = [BpServers]::Merge($mine, [IO.File]::ReadAllBytes("$($data.Path)\servers.dat"), [ref]$added)
                if ($new) {
                    if ($mine) { [IO.File]::WriteAllBytes("$game\servers.dat.kopia-$stamp", $mine) }
                    [IO.File]::WriteAllBytes("$game\servers.dat", $new)
                    $done.servers = $added
                }
            } catch { $done.problems += 'Listy serwerów nie dało się odczytać, więc zostaje bez zmian.' }
        }
        if ($want.options) {
            try {
                $lines = @([IO.File]::ReadAllLines("$($data.Path)\options.txt"))
                $old = @(if (Test-Path -LiteralPath "$game\options.txt") { [IO.File]::ReadAllLines("$game\options.txt") })
                # bez przeniesionych paczek zostaje obecny wybór paczek
                if (-not $want.packs) { $lines = @($lines -notmatch '^(incompatibleR|r)esourcePacks:') + @($old -match '^(incompatibleR|r)esourcePacks:') }
                if ($old) { Copy-Item -LiteralPath "$game\options.txt" -Destination "$game\options.txt.kopia-$stamp" }
                [IO.File]::WriteAllLines("$game\options.txt", [string[]]$lines, $utf8)
                $done.options = $true
            } catch { $done.problems += 'Ustawień gry nie dało się przenieść, więc zostają bez zmian.' }
        }
    } finally {
        $ui.Progress.Visibility = 'Collapsed'
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
    # w drugim profilu paczki przechodzą od razu do wspólnego folderu
    Sync-Shared
    return $done
}
# Odczytuje identyfikator moda z pliku jar; pusty, gdy to nie jest mod Fabric
function Get-ModId($path) {
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($path)
        try {
            $entry = $zip.GetEntry('fabric.mod.json')
            if (-not $entry) { return '' }
            $reader = New-Object IO.StreamReader $entry.Open()
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
        # wyrażenie zamiast parsera JSON: część modów ma w opisach znaki, których PowerShell nie przyjmuje
        if ($text -match '(?m)^\s{0,4}"id"\s*:\s*"([a-z][a-z0-9\-_]+)"' -or $text -match '"id"\s*:\s*"([a-z][a-z0-9\-_]+)"') { return $Matches[1] }
    } catch {}
    return ''
}

# Czego mody same o sobie pilnują: wymagane mody, wersja gry i mody, z którymi nie działają. Sprawdzamy to przed startem,
# bo Fabric pokazuje to dopiero w swoim oknie. Czego nie da się odczytać, tego nie zgłaszamy.
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Globalization; using System.IO; using System.IO.Compression; using System.Linq; using System.Text;
public static class BpClash {
    class Mod { public string File, Id, Name, Version, Env; public Dictionary<string, object> Depends, Breaks; public List<string[]> Gives = new List<string[]>(); }
    // Część modów ma w opisach znaki, których zwykły parser JSON nie przyjmuje
    class Json {
        readonly string s; int i;
        public Json(string text) { s = text.TrimStart('\uFEFF'); }
        void Skip() { while (i < s.Length && char.IsWhiteSpace(s[i])) i++; }
        public object Read(int depth) {
            Skip();
            if (depth > 40 || i >= s.Length) throw new FormatException();
            char c = s[i];
            if (c == '{') {
                var map = new Dictionary<string, object>(); i++;
                while (true) { Skip(); if (s[i] == '}') { i++; return map; } if (s[i] == ',') { i++; continue; } string key = Text(); Skip(); if (s[i++] != ':') throw new FormatException(); map[key] = Read(depth + 1); }
            }
            if (c == '[') {
                var list = new List<object>(); i++;
                while (true) { Skip(); if (s[i] == ']') { i++; return list; } if (s[i] == ',') { i++; continue; } list.Add(Read(depth + 1)); }
            }
            if (c == '"') return Text();
            int from = i; while (i < s.Length && ",]} \t\r\n".IndexOf(s[i]) < 0) i++;
            if (i == from) throw new FormatException();
            return s.Substring(from, i - from);
        }
        string Text() {
            if (s[i++] != '"') throw new FormatException();
            var b = new StringBuilder();
            while (s[i] != '"') {
                if (s[i] != '\\') { b.Append(s[i++]); continue; }
                char c = s[i + 1]; i += 2;
                if (c == 'u') { b.Append((char)int.Parse(s.Substring(i, 4), NumberStyles.HexNumber)); i += 4; } else b.Append(c == 'n' ? '\n' : c == 't' ? '\t' : c);
            }
            i++; return b.ToString();
        }
    }
    static string Str(Dictionary<string, object> map, string key) { object v; return map.TryGetValue(key, out v) && v is string ? (string)v : ""; }
    static Dictionary<string, object> Map(Dictionary<string, object> map, string key) { object v; return map.TryGetValue(key, out v) && v is Dictionary<string, object> ? (Dictionary<string, object>)v : new Dictionary<string, object>(); }
    static Mod Load(Stream stream, string file, int depth) {
        using (var zip = new ZipArchive(stream, ZipArchiveMode.Read)) {
            var entry = zip.GetEntry("fabric.mod.json"); if (entry == null) return null;
            string text; using (var r = new StreamReader(entry.Open(), Encoding.UTF8)) text = r.ReadToEnd();
            var map = (Dictionary<string, object>)new Json(text).Read(0);
            var mod = new Mod { File = file, Id = Str(map, "id"), Name = Str(map, "name"), Version = Str(map, "version"), Env = Str(map, "environment"), Depends = Map(map, "depends"), Breaks = Map(map, "breaks") };
            if (mod.Name == "") mod.Name = mod.Id;
            mod.Gives.Add(new[] { mod.Id, mod.Version });
            object v;
            if (map.TryGetValue("provides", out v) && v is List<object>) foreach (var p in (List<object>)v) if (p is string) mod.Gives.Add(new[] { (string)p, mod.Version });
            if (depth < 4 && map.TryGetValue("jars", out v) && v is List<object>) foreach (var j in (List<object>)v) {
                var inner = j is Dictionary<string, object> ? zip.GetEntry(Str((Dictionary<string, object>)j, "file")) : null; if (inner == null) continue;
                using (var memory = new MemoryStream()) { using (var s = inner.Open()) s.CopyTo(memory); memory.Position = 0; var m = Load(memory, file, depth + 1); if (m != null) mod.Gives.AddRange(m.Gives); }
            }
            return mod;
        }
    }
    // null: to nie jest wersja w postaci liczb
    static int[] Numbers(string v, out string pre) {
        pre = null; int plus = v.IndexOf('+'); if (plus >= 0) v = v.Substring(0, plus);
        int dash = v.IndexOf('-'); if (dash >= 0) { pre = v.Substring(dash + 1); v = v.Substring(0, dash); }
        var parts = v.Split('.'); var n = new int[parts.Length];
        for (int i = 0; i < n.Length; i++) if (!int.TryParse(parts[i], NumberStyles.None, CultureInfo.InvariantCulture, out n[i])) return null;
        return n;
    }
    static int Compare(int[] a, string ap, int[] b, string bp) {
        for (int i = 0; i < Math.Max(a.Length, b.Length); i++) { int d = (i < a.Length ? a[i] : 0) - (i < b.Length ? b[i] : 0); if (d != 0) return d; }
        if (ap == bp) return 0; if (ap == null) return 1; if (bp == null) return -1; if (bp == "") return 1; if (ap == "") return -1;
        string[] x = ap.Split('.'), y = bp.Split('.');
        for (int i = 0; i < Math.Min(x.Length, y.Length); i++) { int p, q; bool pn = int.TryParse(x[i], out p), qn = int.TryParse(y[i], out q); int d = pn && qn ? p - q : pn ? -1 : qn ? 1 : string.CompareOrdinal(x[i], y[i]); if (d != 0) return d; }
        return x.Length - y.Length;
    }
    // null: nie wiadomo
    public static bool? Fits(string version, string rule) {
        rule = rule.Trim(); if (rule == "" || rule == "*") return true;
        string vp; var v = Numbers(version, out vp);
        foreach (var raw in rule.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries)) {
            string op = raw.StartsWith(">=") || raw.StartsWith("<=") ? raw.Substring(0, 2) : "><=~^".IndexOf(raw[0]) >= 0 ? raw.Substring(0, 1) : "", want = raw.Substring(op.Length);
            if ((op == "" || op == "=") && want == version) continue;
            if (v == null) return null;
            string wp; bool ok;
            if (op == "" && (want.EndsWith(".x") || want.EndsWith(".X") || want.EndsWith(".*"))) {
                var head = Numbers(want.Substring(0, want.Length - 2), out wp); if (head == null) return null;
                ok = true; for (int i = 0; i < head.Length; i++) if ((i < v.Length ? v[i] : 0) != head[i]) ok = false;
            } else {
                var w = Numbers(want, out wp); if (w == null) return null;
                int c = Compare(v, vp, w, wp); Func<int, int> at = i => (i < v.Length ? v[i] : 0) - (i < w.Length ? w[i] : 0);
                ok = op == ">=" ? c >= 0 : op == "<=" ? c <= 0 : op == ">" ? c > 0 : op == "<" ? c < 0 : op == "~" ? c >= 0 && at(0) == 0 && at(1) == 0 : op == "^" ? c >= 0 && at(0) == 0 : c == 0;
            }
            if (!ok) return false;
        }
        return true;
    }
    static bool? Any(string version, object rules) {
        var list = rules is List<object> ? ((List<object>)rules).OfType<string>().ToList() : new List<string> { rules as string ?? "*" }; bool? result = false;
        foreach (var r in list) { var f = Fits(version, r); if (f == true) return true; if (f == null) result = null; }
        return result;
    }
    // Każdy problem to: rodzaj, plik, mod, drugi mod albo wersja
    public static string[][] Check(string[] files, string minecraft, string loader) {
        var mods = new List<Mod>(); bool all = true;
        foreach (var f in files) try { using (var s = File.OpenRead(f)) { var m = Load(s, Path.GetFileName(f), 0); if (m != null && m.Id != "") mods.Add(m); } } catch { all = false; }
        var have = new Dictionary<string, List<string>>(); var names = new Dictionary<string, string>(); var result = new List<string[]>();
        have["minecraft"] = new List<string> { minecraft }; if (loader != "") have["fabricloader"] = new List<string> { loader };
        foreach (var m in mods.Where(m => m.Env != "server")) foreach (var g in m.Gives) { if (!have.ContainsKey(g[0])) have[g[0]] = new List<string>(); have[g[0]].Add(g[1]); if (g[0] == m.Id) names[g[0]] = m.Name; }
        foreach (var twice in mods.GroupBy(m => m.Id).Where(g => g.Count() > 1)) result.Add(new[] { "twice", twice.Last().File, twice.First().Name, string.Join(", ", twice.Select(m => m.File).ToArray()) });
        foreach (var m in mods.Where(m => m.Env != "server")) {
            foreach (var d in m.Depends) {
                // MixinExtras jest wbudowany w Fabric Loader
                if (d.Key == "java" || d.Key == "mixinextras" || d.Key == "fabricloader" && loader == "") continue;
                if (!have.ContainsKey(d.Key)) { if (all) result.Add(new[] { "missing", m.File, m.Name, d.Key }); }
                else if (have[d.Key].All(v => Any(v, d.Value) == false)) result.Add(new[] { d.Key == "minecraft" ? "game" : "old", m.File, m.Name, names.ContainsKey(d.Key) ? names[d.Key] : d.Key });
            }
            foreach (var b in m.Breaks) if (b.Key != m.Id && have.ContainsKey(b.Key) && have[b.Key].All(v => Any(v, b.Value) == true)) result.Add(new[] { "breaks", m.File, m.Name, names.ContainsKey(b.Key) ? names[b.Key] : b.Key });
        }
        return result.ToArray();
    }
}
'@ -ReferencedAssemblies System.Core, System.IO.Compression
function Get-Clashes {
    if ($current.loader -ne 'fabric' -or -not (Test-Path -LiteralPath "$game\mods")) { return }
    $files = @(Get-ChildItem -LiteralPath "$game\mods" -File | Where-Object { $_.Name -like '*.jar' } | ForEach-Object { $_.FullName })
    if (-not $files) { return }
    $nice = @{ 'fabric-api' = 'Fabric API'; 'friendradar' = 'Black Panther Client' }
    foreach ($c in [BpClash]::Check([string[]]$files, $current.minecraft, [string]$current.loaderVersion)) {
        switch ($c[0]) {
            'breaks' { @{ title = "$($c[2]) nie działa razem z $($c[3])"; text = 'Wyłącz jeden z nich w zakładce Mody.' } }
            'missing' { @{ title = "$($c[2]) potrzebuje moda $(if ($nice[$c[3]]) { $nice[$c[3]] } else { $c[3] })"; text = "Dodaj go w zakładce Mody albo wyłącz plik $($c[1])." } }
            'old' { @{ title = "$($c[2]) potrzebuje innej wersji $($c[3])"; text = 'Zaktualizuj oba w zakładce Mody.' } }
            'game' { @{ title = "$($c[2]) jest dla innej wersji Minecrafta"; text = "Wyłącz plik $($c[1]) albo znajdź wersję dla $($current.minecraft)." } }
            'twice' { @{ title = "$($c[2]) jest dodany dwa razy"; text = "Usuń starszy plik: $($c[3])." } }
        }
    }
}
# $true, gdy można uruchamiać. O te same problemy pytamy tylko raz.
function Confirm-Mods {
    try { $list = @(Get-Clashes) } catch { return $true }
    if (-not $list) { return $true }
    $mark = "$($current.id): $(($list | ForEach-Object { $_.title }) -join '; ')"
    if ($settings.clash -eq $mark) { return $true }
    if (-not (Confirm-Action 'Z tymi modami gra może się nie włączyć.' 'Uruchom mimo to' 'Anuluj' 'Mody się gryzą' $list)) { return $false }
    $settings.clash = $mark
    Write-Settings
    return $true
}

# Nasz mod zastępuje też mody, które wcześniej były osobnymi plikami; wymienia je w polu "provides"
function Get-ModIds($path) {
    $id = Get-ModId $path
    if (-not $id) { return }
    $id
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($path)
        try { $reader = New-Object IO.StreamReader $zip.GetEntry('fabric.mod.json').Open(); try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() } } finally { $zip.Dispose() }
        if ($text -match '"provides"\s*:\s*\[([^\]]*)\]') { [regex]::Matches($Matches[1], '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value } }
    } catch {}
}

# Multikonta dostają mody zmniejszające zużycie komputera, kopanie oraz konsolę i farmienie, które są tylko dla nich.
# W głównym profilu kopanie jest już w środku Black Panther Client. Profil Tiery nie ma clickera, a kopanie wyłącza mu -Dbp.tiery.
function Get-OwnJars { @(Get-ChildItem -LiteralPath "$root\mods" -Filter *.jar | Where-Object { if ($current.multi) { $_.Name -match '^BlackPanther-(Multi|Miner|Farmienie)-' } else { $_.Name -notmatch "^BlackPanther-(Multi|Miner|Farmienie$(if ($current.tiers) { '|Clicker' }))-" } }) }
function Get-PackMods($pack) { if ($current.multi) { @($pack.mods | Where-Object { $pack.multi.use -contains $_.id }) + @($pack.multi.mods | Where-Object { $_ }) } else { $pack.mods } }

# Dokłada mody z mods.json (pobierane od ich autorów z Modrinth, w sprawdzonych wersjach).
# Zwraca nazwy plików, którymi zarządza launcher. Mody dodane przez gracza mają pierwszeństwo.
function Install-Pack($old) {
    if (-not (Test-Path -LiteralPath "$root\mods.json")) { return }
    $pack = [IO.File]::ReadAllText("$root\mods.json") | ConvertFrom-Json
    $modsDir = "$game\mods"
    $own = @{}
    $ours = @(Get-OwnJars)
    $replaced = @($pack.replaced) + @($ours | ForEach-Object { Get-ModIds $_.FullName })
    foreach ($f in @(Get-ChildItem -LiteralPath $modsDir -File | Where-Object { $_.Name -match '\.jar(\.disabled)?$' })) {
        $name = $f.Name -replace '\.disabled$', ''
        if ($old -contains $name -or $ours.Name -contains $name) { continue }
        $id = Get-ModId $f.FullName
        if ($id -and $replaced -contains $id) {
            # starsza wersja moda, który jest teraz częścią paczki; odkładamy ją, a nie kasujemy
            New-Item -ItemType Directory -Force "$game\mods-zastapione" | Out-Null
            Move-Item -LiteralPath $f.FullName -Destination "$game\mods-zastapione\$($f.Name)" -Force
        } elseif ($id) { $own[$id] = $true }
    }
    $names = @()
    $stage = "$runtime\pack"
    $fetch = New-Object BpFetcher $stage
    $missing = @()
    foreach ($m in Get-PackMods $pack) {
        if ($m.name -notmatch '^[\w\.\+\- ]+\.jar$' -or $m.url -notlike 'https://cdn.modrinth.com/*') { throw "Zły wpis w mods.json: $($m.name)" }
        # "unless": mod gracza, który robi to samo (np. inny zoom na tym samym klawiszu)
        if ($own[$m.id] -or @($m.unless | Where-Object { $_ -and $own[$_] })) { continue }
        $names += $m.name
        if ((Test-Path -LiteralPath "$modsDir\$($m.name).disabled") -or [BpFetcher]::Valid("$modsDir\$($m.name)", $m.sha1)) { continue }
        $fetch.Add($m.url, $m.name, $m.sha1, $m.size)
        $missing += $m.name
    }
    if ($missing) {
        # najpierw komplet obok: mod bez swojej biblioteki zatrzymałby start gry
        Wait-Fetch $fetch 'Pobieram mody'
        foreach ($name in $missing) { Move-Item -LiteralPath "$stage\$name" -Destination "$modsDir\$name" -Force }
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    # "off": mod domyślnie wyłączony. Wyłączamy go tylko raz, a potem decyduje przełącznik gracza
    $doneFile = "$game\config\bp-domyslnie-wylaczone.txt"
    $done = @(if (Test-Path -LiteralPath $doneFile) { [IO.File]::ReadAllLines($doneFile) })
    $off = @(Get-PackMods $pack | Where-Object { $_.off -and $names -contains $_.name -and $done -notcontains $_.id })
    if ($off) {
        foreach ($m in $off) { if (Test-Path -LiteralPath "$modsDir\$($m.name)") { Move-Item -LiteralPath "$modsDir\$($m.name)" -Destination "$modsDir\$($m.name).disabled" -Force } }
        New-Item -ItemType Directory -Force "$game\config" | Out-Null
        [IO.File]::WriteAllLines($doneFile, [string[]]($done + $off.id), $utf8)
    }
    return $names
}
# Mody, o których decyduje przełącznik w Ustawieniach: klucz ustawienia i początek nazwy pliku. Farmienie jest dla multikont, clicker dla zwykłej gry.
$riskMods = @{ farm = 'BlackPanther-Farmienie-'; clicker = 'BlackPanther-Clicker-' }
function Get-RiskKey($name) { foreach ($k in $riskMods.Keys) { if ($name.StartsWith($riskMods[$k])) { return $k } } }
# Taki mod widać w zakładce Mody od razu po aktualizacji, a nie dopiero po kolejnym uruchomieniu gry
function Add-RiskMod {
    $key = if ($current.multi) { 'farm' } else { 'clicker' }
    $list = "$game\blackpanther-mods.txt"
    if (-not $current.client -or -not (Test-Path -LiteralPath $list) -or (Get-ModFiles | Where-Object { $_.Name -like "$($riskMods[$key])*" })) { return }
    $jar = Get-OwnJars | Where-Object { $_.Name -like "$($riskMods[$key])*" } | Select-Object -First 1
    if (-not $jar) { return }
    Copy-Item -LiteralPath $jar.FullName -Destination "$game\mods\$($jar.Name)$(if (-not $settings[$key]) { '.disabled' })"
    [IO.File]::WriteAllLines($list, [string[]]@(@(Get-ClientMods) + $jar.Name | Select-Object -Unique), $utf8)
}
# Konsola, farmienie i autoclicker: gracz włącza je sam i na własną odpowiedzialność. Zwraca, czy przełącznik zmienił stan.
function Switch-Risk($key, [bool]$on) {
    $what = @{ console = 'Konsola wszystkich kont'; farm = 'Farmienie'; clicker = 'Autoclicker' }[$key]
    if ($on -and -not (Confirm-Action "Wiele serwerów zabrania takich funkcji i może za nie zbanować. Sprawdź regulamin serwera, na którym grasz.`n`nWłączasz to na własną odpowiedzialność." 'Biorę to na siebie' 'Anuluj' $what)) { return $false }
    if ($riskMods[$key]) {
        $dir = if ($key -eq 'farm') { "$multiDir\game\mods" } elseif ($current.multi) { "$root\game\mods" } else { "$game\mods" }
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "$($riskMods[$key])*" })) {
            $name = ($f.Name -replace '\.disabled$', '') + $(if (-not $on) { '.disabled' })
            if ($f.Name -eq $name) { continue }
            try { Move-Item -LiteralPath $f.FullName -Destination "$dir\$name" -Force -ErrorAction Stop } catch { throw $(if ($key -eq 'farm') { 'Zamknij wszystkie konta i spróbuj ponownie.' } else { 'Najpierw zamknij grę.' }) }
        }
    }
    $settings[$key] = $on
    Write-Settings
    Update-Risk
    return $true
}
function Update-Risk {
    $show = { param($yes) if ($yes) { 'Visible' } else { 'Collapsed' } }
    $ui.RiskConsole.IsChecked = [bool]$settings.console; $ui.RiskFarm.IsChecked = [bool]$settings.farm; $ui.RiskClicker.IsChecked = [bool]$settings.clicker
    $ui.NavConsole.Visibility = & $show ($settings.console -or $settings.farm)
    $ui.ConsolePart.Visibility = $ui.HistoryPart.Visibility = $ui.HistoryScroll.Visibility = & $show $settings.console
    $ui.FarmPart.Visibility = & $show $settings.farm
    if ($script:grid) { if ($settings.console) { [BpGrid]::Console([BpMulti]::Sender($multiDir), [BpMulti]::Reporter($multiDir), [BpMulti]::Quitter($multiDir)) } else { [BpGrid]::Console($null, $null, $null) } }
    $win.UpdateLayout()
    foreach ($q in 'Play', 'Profiles', 'Mods', 'Shots', 'Skins', 'Console', 'Settings', 'Repair') { if ($ui["Nav$q"].IsChecked) { Move-Lamp $ui["Nav$q"] } }
}

# Instaluje mody z manifestu (URL) albo z folderu "mods" obok launchera i z mods.json.
# Usuwa tylko te pliki, które sam wcześniej zainstalował.
function Update-Mods {
    $modsDir = "$game\mods"
    $listFile = "$game\blackpanther-mods.txt"
    $old = if (Test-Path $listFile) { @(Get-Content $listFile -Encoding UTF8) } else { @() }
    $new = @()
    if ($cfg.manifestUrl) {
        Set-Status 'Sprawdzam aktualizacje...'
        $manifest = Invoke-RestMethod $cfg.manifestUrl
        if ($manifest.news) { $ui.News.Text = $manifest.news; $ui.News.Visibility = 'Visible' }
        foreach ($m in $manifest.mods) {
            if ($m.name -notmatch '^[\w\.\+\- ]+\.jar$') { throw "Zła nazwa moda: $($m.name)" }
            $target = Join-Path $modsDir $m.name
            if (-not (Test-Path -LiteralPath $target) -or (Get-FileHash -LiteralPath $target -Algorithm SHA1).Hash -ne $m.sha1) {
                Set-Status "Pobieram $($m.name)..."
                Invoke-WebRequest $m.url -OutFile "$target.tmp" -UseBasicParsing
                if ((Get-FileHash -LiteralPath "$target.tmp" -Algorithm SHA1).Hash -ne $m.sha1) { throw "Uszkodzony plik: $($m.name)" }
                Move-Item -LiteralPath "$target.tmp" -Destination $target -Force
            }
            $new += $m.name
        }
    } else {
        try { $new += @(Install-Pack $old) } catch {
            Assert-Going
            # bez internetu gra rusza z tym, co już jest na dysku
            $new += @($old)
            Show-Info "Gra uruchomi się bez nich.`n`n$($_.Exception.Message)" 'Nie udało się pobrać części modów'
        }
        $jars = @(Get-OwnJars)
        # przy błędzie pobierania stare pliki paczki zostają, ale nie obok swoich nowszych wersji
        $ids = @($jars | ForEach-Object { Get-ModIds $_.FullName })
        $new = @($new | Where-Object { $_ -and ($jars.Name -contains $_ -or -not (Test-Path -LiteralPath "$modsDir\$_") -or $ids -notcontains (Get-ModId "$modsDir\$_")) })
        foreach ($jar in $jars) {
            $new += $jar.Name
            # o farmieniu i autoclickerze decyduje przełącznik w Ustawieniach
            $key = Get-RiskKey $jar.Name
            if ($key) {
                $off = if ($settings[$key]) { '', '.disabled' } else { '.disabled', '' }
                Copy-Item -LiteralPath $jar.FullName -Destination "$modsDir\$($jar.Name)$($off[0])" -Force
                if (Test-Path -LiteralPath "$modsDir\$($jar.Name)$($off[1])") { Remove-Item -LiteralPath "$modsDir\$($jar.Name)$($off[1])" }
                continue
            }
            # mod wyłączony przez gracza zostaje wyłączony
            if (-not (Test-Path -LiteralPath "$modsDir\$($jar.Name).disabled")) { Copy-Item -LiteralPath $jar.FullName -Destination $modsDir -Force }
        }
        $new = @($new | Select-Object -Unique)
    }
    foreach ($name in $old) {
        if (-not $name -or $new -contains $name) { continue }
        foreach ($path in "$modsDir\$name", "$modsDir\$name.disabled") { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path } }
    }
    [IO.File]::WriteAllLines($listFile, [string[]]$new, $utf8)
}

# ---------------------------------------------------------------- więcej FPS
# Mod BlackPanther-Client mierzy średni FPS w grze i zapisuje go w folderze config. Nic nie wychodzi poza komputer.
function Read-Fps {
    try { $n = [IO.File]::ReadAllText("$game\config\bp-fps.txt").Trim().Split(';'); if ([int]$n[1] -ge 30) { return [int][Math]::Round([long]$n[0] / [int]$n[1]) } } catch { }
    return 0
}
function Read-FpsBackup { try { return [IO.File]::ReadAllText("$game\config\bp-fps-przed.json") | ConvertFrom-Json } catch { return $null } }
function Get-Machine {
    $names = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -and $_.Name -notmatch 'Virtual|Remote|Parsec|Basic|Meta|DisplayLink' } | ForEach-Object { [string]$_.Name })
    # Windows podaje w tej klasie najwyżej 4 GB pamięci karty, prawdziwa wartość jest w rejestrze
    $memory = @{}
    foreach ($key in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d+$' })) {
        try { $size = $key.GetValue('HardwareInformation.qwMemorySize'); if ($size -is [long]) { $memory[[string]$key.GetValue('DriverDesc')] = $size / 1GB } } catch { }
    }
    $strong = @($names | Where-Object { $_ -match 'NVIDIA|GeForce|Quadro|Radeon (\(TM\) )?(RX|Pro|R9|VII)|Arc(\(TM\))? [AB]\d' })
    $card = @($strong + $names)[0]
    [pscustomobject]@{ threads = [Environment]::ProcessorCount; ram = [int][Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
        card = $(if ($card) { $card } else { '?' }); video = [double]$memory[[string]$card]; dedicated = [bool]$strong; more = $strong.Count -and $names.Count -gt $strong.Count }
}
# Zawsze pod FPS. Mocniejszy komputer dostaje najwyżej większy zasięg widzenia, nigdy ładniejszą grafikę. Graczy widać zawsze z największej odległości.
function Get-FpsPlan($pc) {
    $level = if (-not $pc.dedicated -or $pc.ram -lt 8 -or $pc.threads -le 4) { 0 } elseif ($pc.ram -ge 15 -and $pc.threads -ge 8 -and $pc.video -ge 5.5) { 2 } else { 1 }
    $ram = if ($pc.ram -ge 15) { 4096 } elseif ($pc.ram -ge 7) { 3072 } else { 2048 }
    # więcej pamięci ustawionej przez gracza zostaje, o ile nie zabiera systemowi ponad połowy
    [pscustomobject]@{ distance = (6, 8, 10)[$level]; ram = [int][Math]::Max(2048, [Math]::Min([Math]::Max($settings.ram, $ram), [Math]::Floor($pc.ram / 2) * 1024))
        options = 'simulationDistance:5', 'enableVsync:false', 'maxFps:260', 'graphicsPreset:"custom"', 'ao:false', 'biomeBlendRadius:0', 'chunkSectionFadeInTime:0.0', 'cutoutLeaves:false',
            'entityShadows:false', 'maxAnisotropyBit:1', 'textureFiltering:0', 'improvedTransparency:false', 'renderClouds:"false"', 'vignette:false', 'weatherRadius:3', 'menuBackgroundBlurriness:0', 'prioritizeChunkUpdates:0',
            "particles:$(if ($level) { 1 } else { 2 })", 'entityDistanceScaling:5.0' }
}
# Zmienia w options.txt tylko podane wiersze i zwraca ich poprzednie wartości; $null usuwa wiersz
function Set-GameOptions($changes, $folder = $game) {
    $file = "$folder\options.txt"
    # bez numeru wersji (4671 to Minecraft 1.21.11) gra nie wczytałaby reszty
    $lines = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $file) { $lines.AddRange([string[]][IO.File]::ReadAllLines($file)) } else { $lines.Add('version:4671') }
    $before = [ordered]@{}
    foreach ($key in $changes.Keys) {
        $i = $lines.FindIndex([Predicate[string]]{ param($l) $l.StartsWith("${key}:") })
        $before[$key] = if ($i -ge 0) { $lines[$i].Substring($key.Length + 1) } else { $null }
        if ($null -eq $changes[$key]) { if ($i -ge 0) { $lines.RemoveAt($i) } }
        elseif ($i -ge 0) { $lines[$i] = "${key}:$($changes[$key])" } else { $lines.Add("${key}:$($changes[$key])") }
    }
    New-Item -ItemType Directory -Force "$folder\config" | Out-Null
    [IO.File]::WriteAllLines($file, $lines.ToArray(), $utf8)
    return $before
}
function Assert-GameClosed { if ($script:busy -or (Get-Running | Where-Object { -not (Get-SlotNumber $_) })) { throw 'Najpierw zamknij grę.' } }
function Start-FpsBoost {
    Assert-GameClosed
    Set-Status 'Sprawdzam komputer...'
    $pc = Get-Machine; $plan = Get-FpsPlan $pc
    Set-Status 'Gotowe do startu'
    $changes = [ordered]@{}
    foreach ($o in $plan.options) { $k, $v = $o -split ':', 2; $changes[$k] = $v }
    # krótszy zasięg wybrany przez gracza zostaje
    $now = 0
    if (Test-Path -LiteralPath "$game\options.txt") { foreach ($l in [IO.File]::ReadAllLines("$game\options.txt")) { if ($l -match '^renderDistance:(\d+)$') { $now = [int]$Matches[1] } } }
    $distance = if ($now -ge 2 -and $now -lt $plan.distance) { $now } else { $plan.distance }
    $changes['renderDistance'] = "$distance"
    $fps = Read-Fps
    $text = "Twój komputer: $($pc.card), $($pc.ram) GB RAM, $($pc.threads) wątków procesora.`n`nZasięg widzenia: $distance, pamięć gry: $($plan.ram) MB. Chmury, cienie, rozmycia i limit klatek będą wyłączone. Poprzednie ustawienia wrócą po kliknięciu Cofnij."
    if (-not $fps) { $text += "`n`nNie znam jeszcze Twojego FPS. Żeby zobaczyć różnicę, zagraj najpierw parę minut i dopiero wtedy to włącz." }
    if (-not (Show-Dialog $text 'Zwiększyć FPS?' $null 'Zwiększ FPS' 'Anuluj')) { return }
    $old = @{ fps = $fps; ram = $settings.ram; gpu = $settings.gpu; options = (Set-GameOptions $changes) }
    [IO.File]::WriteAllText("$game\config\bp-fps-przed.json", ($old | ConvertTo-Json -Depth 4), $utf8)
    if (Test-Path -LiteralPath "$game\config\bp-fps.txt") { Remove-Item -LiteralPath "$game\config\bp-fps.txt" }
    $settings.ram = $plan.ram
    if ($pc.more) { $settings.gpu = $true }
    Complete-Fps 'Gotowe. Zagraj parę minut, a launcher pokaże FPS po zmianie.'
}
function Undo-FpsBoost {
    Assert-GameClosed
    $old = Read-FpsBackup
    if (-not $old) { return }
    $changes = [ordered]@{}
    foreach ($o in $old.options.PSObject.Properties) { $changes[$o.Name] = $o.Value }
    [void](Set-GameOptions $changes)
    $script:gpuBefore = $settings.gpu
    $settings.ram = [int]$old.ram; $settings.gpu = [bool]$old.gpu
    try { Set-GpuPreference } catch { }
    foreach ($f in 'bp-fps-przed.json', 'bp-fps.txt') { if (Test-Path -LiteralPath "$game\config\$f") { Remove-Item -LiteralPath "$game\config\$f" } }
    Complete-Fps 'Poprzednie ustawienia wróciły.'
}
function Complete-Fps($text) {
    Write-Settings
    $ui.Gpu.IsChecked = [bool]$settings.gpu
    Update-ProfileUi
    Set-Done $text
}
function Show-Fps {
    # pomiar robi nasz mod, a nazwy ustawień dotyczą wersji gry klienta
    $ui.FpsPart.Visibility = if ($current.client -and -not $current.multi -and $current.builtIn) { 'Visible' } else { 'Collapsed' }
    if ($ui.FpsPart.Visibility -ne 'Visible') { return }
    $old = Read-FpsBackup; $fps = Read-Fps
    $ui.FpsBoost.Visibility = if ($old) { 'Collapsed' } else { 'Visible' }
    $ui.FpsUndo.Visibility = if ($old) { 'Visible' } else { 'Collapsed' }
    $ui.FpsText.Text = if (-not $old -and $fps) { "Średnio masz teraz $fps FPS. Launcher dobierze ustawienia do komputera, zawsze pod jak najwięcej klatek." }
        elseif (-not $old) { 'Launcher dobierze ustawienia do komputera, zawsze pod jak najwięcej klatek.' }
        elseif ($fps -and $old.fps) { "FPS przed zmianą: $($old.fps), teraz: $fps ($(([Math]::Round(($fps - $old.fps) * 100 / $old.fps)).ToString('+0;-0;0'))%)" }
        elseif ($fps) { "Po zmianie masz średnio $fps FPS." }
        elseif ($old.fps) { "Przed zmianą: $($old.fps) FPS. Zagraj parę minut, a pokażę wynik po zmianie." }
        else { 'Ustawienia pod FPS są włączone. Zagraj parę minut, a pokażę wynik.' }
}

# ---------------------------------------------------------------- Modrinth
$modrinth = 'https://api.modrinth.com/v2'
$cacheFile = "$runtime\modrinth.json"
# suma SHA1 pliku -> co to za mod; z dysku, żeby opisy były od razu i bez internetu
$known = @{}
if (Test-Path -LiteralPath $cacheFile) {
    # osobna zmienna, bo ConvertFrom-Json oddaje całą listę jako jeden obiekt
    try { $list = [IO.File]::ReadAllText($cacheFile) | ConvertFrom-Json; foreach ($m in $list) { $known[$m.sha1] = $m } } catch { }
}
# polskie objaśnienia popularnych modów; reszta ma opis autora z Modrinth
$plain = @{}
if ($settings.lang -eq 'pl' -and (Test-Path -LiteralPath "$root\opisy.json")) {
    try { foreach ($d in ([IO.File]::ReadAllText("$root\opisy.json") | ConvertFrom-Json).PSObject.Properties) { $plain[$d.Name] = $d.Value } } catch { }
}
$hashes = @{}      # plik|rozmiar|data -> suma
$checked = @{}     # sumy sprawdzone w tej sesji
$updates = @{}     # folder gry -> @{ suma starego pliku = nowa wersja }

function Get-ModLoaders { if ($current.loader -eq 'quilt') { 'quilt', 'fabric' } else { $current.loader } }
function Get-ModFiles { @(if (Test-Path -LiteralPath "$game\mods") { Get-ChildItem -LiteralPath "$game\mods" -File | Where-Object { $_.Name -match '\.jar(\.disabled)?$' } }) }
# Pliki, którymi zarządza launcher (mody Black Panther Client)
function Get-ClientMods {
    $list = "$game\blackpanther-mods.txt"
    if (Test-Path -LiteralPath $list) { @(Get-Content -LiteralPath $list -Encoding UTF8 | Where-Object { $_ }) } else { @() }
}
function Get-Hashes($files) {
    $new = @($files | Where-Object { -not $hashes["$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)"] })
    if ($new) {
        $task = [BpFetcher]::Sums([string[]]$new.FullName)
        Wait-Until { $task.IsCompleted }
        for ($i = 0; $i -lt $new.Count; $i++) { $hashes["$($new[$i].FullName)|$($new[$i].Length)|$($new[$i].LastWriteTimeUtc.Ticks)"] = $task.Result[$i] }
    }
    foreach ($f in $files) { $hashes["$($f.FullName)|$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"] }
}
function Get-Chunks($list, $size) { for ($i = 0; $i -lt $list.Count; $i += $size) { , @($list[$i..([Math]::Min($list.Count, $i + $size) - 1)]) } }
function ConvertTo-Query($value) { [Uri]::EscapeDataString((ConvertTo-Json @($value) -Compress -Depth 4)) }

# Rozpoznaje mody po sumach plików. Zwraca $true, gdy dowiedzieliśmy się czegoś nowego.
function Update-ModInfo($sums) {
    $ask = @($sums | Where-Object { $_ -and -not $checked[$_] } | Select-Object -Unique)
    if (-not $ask) { return $false }
    $found = @{}
    foreach ($part in Get-Chunks $ask 200) {
        foreach ($v in (Invoke-Web "$modrinth/version_files" @{ hashes = $part; algorithm = 'sha1' }).PSObject.Properties) { $found[$v.Name] = $v.Value }
    }
    $projects = @{}
    foreach ($part in Get-Chunks @($found.Values | ForEach-Object { $_.project_id } | Select-Object -Unique) 80) {
        foreach ($p in Invoke-Web "$modrinth/projects?ids=$(ConvertTo-Query $part)") { $projects[$p.id] = $p }
    }
    foreach ($sum in $found.Keys) {
        $v = $found[$sum]; $p = $projects[$v.project_id]
        $known[$sum] = [pscustomobject]@{ sha1 = $sum; project = $v.project_id; slug = $p.slug; title = $p.title; text = $p.description; icon = $p.icon_url
            version = $v.id; number = $v.version_number; date = ([DateTime]$v.date_published).ToUniversalTime().ToString('o') }
    }
    foreach ($sum in $ask) { $checked[$sum] = $true }
    New-Item -ItemType Directory -Force $runtime | Out-Null
    [IO.File]::WriteAllText($cacheFile, (ConvertTo-Json @($known.Values)), $utf8)
    return $found.Count -gt 0
}

# Nowsze stabilne wersje modów gracza dla wersji gry i loadera z profilu. Mody klienta aktualizuje sam launcher.
function Update-ModUpdates {
    if ($current.loader -eq 'vanilla') { return }
    $folder = $game
    $ours = Get-ClientMods
    $files = @(Get-ModFiles | Where-Object { $ours -notcontains ($_.Name -replace '\.disabled$', '') })
    $found = @{}
    if ($files) {
        $sums = @(Get-Hashes $files)
        [void](Update-ModInfo $sums)
        $mine = @($sums | Where-Object { $known[$_] })
        foreach ($part in Get-Chunks $mine 200) {
            $answer = Invoke-Web "$modrinth/version_files/update" @{ hashes = $part; algorithm = 'sha1'; loaders = @(Get-ModLoaders); game_versions = @($current.minecraft); version_types = @('release') }
            foreach ($v in $answer.PSObject.Properties) {
                $old = $known[$v.Name]
                # ktoś z nowszą betą nie dostaje "aktualizacji" do starszego wydania
                if ($v.Value.id -ne $old.version -and $v.Value.version_type -eq 'release' -and ([DateTime]$v.Value.date_published).ToUniversalTime() -gt ([DateTime]$old.date).ToUniversalTime()) { $found[$v.Name] = $v.Value }
            }
        }
    }
    $updates[$folder] = $found
}
function Get-Updates { if ($updates[$game]) { $updates[$game] } else { @{} } }

function Get-PrimaryFile($version) {
    $file = @(@($version.files | Where-Object { $_.primary }) + @($version.files))[0]
    if ($file.filename -notmatch '^[^\\/:*?"<>|]+\.jar$' -or $file.url -notlike 'https://cdn.modrinth.com/*') { throw "Modrinth podał nietypowy plik: $($file.filename)" }
    return $file
}
# Najnowsze stabilne wydanie moda dla profilu; $null, gdy autor go nie przygotował
function Get-ModVersion($project) {
    $url = "$modrinth/project/$([Uri]::EscapeDataString($project))/version?loaders=$(ConvertTo-Query (Get-ModLoaders))&game_versions=$(ConvertTo-Query $current.minecraft)"
    return @(Invoke-Web $url | Where-Object { $_.version_type -eq 'release' } | Sort-Object { [DateTime]$_.date_published } -Descending)[0]
}

# Dokłada do listy wersji brakujące mody, bez których gra by nie wstała
function Add-Dependencies($versions) {
    $have = @{}
    foreach ($sum in Get-Hashes (Get-ModFiles)) { if ($known[$sum]) { $have[$known[$sum].project] = $true } }
    foreach ($v in $versions) { $have[$v.project_id] = $true }
    $queue = New-Object Collections.Generic.Queue[object]
    foreach ($v in $versions) { $queue.Enqueue($v) }
    while ($queue.Count) {
        $v = $queue.Dequeue()
        $v
        foreach ($d in $v.dependencies | Where-Object { $_.dependency_type -eq 'required' }) {
            $project = $d.project_id
            if (-not $project -and $d.version_id) { $project = (Invoke-Web "$modrinth/version/$($d.version_id)").project_id }
            if (-not $project -or $have[$project]) { continue }
            $have[$project] = $true
            $need = Get-ModVersion $project
            if (-not $need) { throw "Ten mod wymaga innego, który nie ma stabilnej wersji dla Minecrafta $($current.minecraft)." }
            $queue.Enqueue($need)
        }
    }
}
# Pobiera wersje i dopiero gotowe wkłada do folderu mods. $replace: suma starego pliku -> projekt, który go zastępuje.
function Install-Versions($versions, $replace = @{}) {
    $stage = "$runtime\mody"
    $fetch = New-Object BpFetcher $stage
    $items = foreach ($v in $versions) {
        $f = Get-PrimaryFile $v
        $fetch.Add($f.url, $f.filename, $f.hashes.sha1, $f.size)
        [pscustomobject]@{ project = $v.project_id; name = $f.filename }
    }
    Wait-Fetch $fetch 'Pobieram mody'
    New-Item -ItemType Directory -Force "$game\mods" | Out-Null
    $files = Get-ModFiles
    $sums = @(Get-Hashes $files)
    foreach ($item in $items) {
        $suffix = ''
        for ($i = 0; $i -lt $files.Count; $i++) {
            if ($replace[$sums[$i]] -ne $item.project -or -not (Test-Path -LiteralPath $files[$i].FullName)) { continue }
            # stara wersja zostaje w mods-zastapione, żeby dało się do niej wrócić; wyłączony mod zostaje wyłączony
            if ($files[$i].Extension -eq '.disabled') { $suffix = '.disabled' }
            New-Item -ItemType Directory -Force "$game\mods-zastapione" | Out-Null
            Move-Item -LiteralPath $files[$i].FullName -Destination "$game\mods-zastapione\$($files[$i].Name -replace '\.disabled$', '')" -Force
        }
        Move-Item -LiteralPath "$stage\$($item.name)" -Destination "$game\mods\$($item.name)$suffix" -Force
    }
    Remove-Item -LiteralPath $stage -Recurse -Force
}

# Wspólna osłona dla dłuższych prac: bez drugiego kliknięcia w trakcie i bez włączonej gry
function Invoke-Busy([scriptblock]$action) {
    Assert-Closed
    $script:busy = $true
    $ui.Play.IsEnabled = $false
    try { & $action } finally {
        $script:busy = $false
        $ui.Play.IsEnabled = $true
    }
}

function Add-Mod($project, $title) {
    Invoke-Busy {
        Set-Status "Sprawdzam $title..."
        [void](Update-ModInfo (Get-Hashes (Get-ModFiles)))
        $version = Get-ModVersion $project
        if (-not $version) { throw "$title nie ma stabilnej wersji dla Minecrafta $($current.minecraft) $(Get-LoaderText $current)." }
        $list = @(Add-Dependencies @($version))
        Install-Versions $list
        $more = $list.Count - 1
        Set-Done $(if ($more) { "Dodano $title i potrzebne mu mody ($more)." } else { "Dodano $title." })
    }
}
function Update-UserMods($sums) {
    $found = Get-Updates
    $sums = @($sums | Where-Object { $found[$_] })
    if (-not $sums) { return }
    $list = @($sums | Sort-Object { $known[$_].title } | ForEach-Object { [pscustomobject]@{ title = $known[$_].title; icon = $known[$_].icon; from = $known[$_].number; to = $found[$_].version_number } })
    if (-not (Confirm-Action 'Stare wersje zostaną w folderze mods-zastapione.' 'Aktualizuj' 'Nie teraz' $(if ($list.Count -eq 1) { 'Zaktualizować ten mod?' } else { "Zaktualizować mody ($($list.Count))?" }) $list)) { return }
    Show-Work $(if ($list.Count -eq 1) { "Aktualizuję $($list[0].title)" } else { "Aktualizuję mody ($($list.Count))" }) $list
    try {
        Invoke-Busy {
            Set-Status 'Sprawdzam, czego potrzebują nowe wersje...'
            $replace = @{}
            foreach ($s in $sums) { $replace[$s] = $found[$s].project_id }
            Install-Versions @(Add-Dependencies @($sums | ForEach-Object { $found[$_] })) $replace
            Set-Status 'Sprawdzam, czy wszystko jest aktualne...'
            Update-ModUpdates
        }
    } finally { Hide-Work }
    Set-Done $(if ($list.Count -eq 1) { "Zaktualizowano $($list[0].title) do wersji $($list[0].to)." } else { "Zaktualizowano mody: $($list.Count)." })
}
# ---------------------------------------------------------------- paczki zasobów i shadery
$addKind = 'mod'     # co pokazuje zakładka Mody: mod, resourcepack albo shader
$kinds = @{
    resourcepack = @{ folder = 'resourcepacks'; loaders = @('minecraft'); yours = 'Twoje paczki'; none = 'Nie masz jeszcze paczek zasobów. Znajdziesz je w zakładce Dodaj z Modrinth.'; what = 'Paczki' }
    shader = @{ folder = 'shaderpacks'; loaders = @('iris'); yours = 'Twoje shadery'; none = 'Nie masz jeszcze shaderów. Znajdziesz je w zakładce Dodaj z Modrinth.'; what = 'Shadery' }
}
function Get-PackDir($kind) {
    $shared = if ($kind -eq 'resourcepack') { Get-SharedPacks $current }
    if ($shared) { $shared } else { "$game\$($kinds[$kind].folder)" }
}
function Get-Packs($kind) {
    $dir = Get-PackDir $kind
    if (-not (Test-Path -LiteralPath $dir)) { return }
    foreach ($f in Get-ChildItem -LiteralPath $dir) {
        if ($f.PSIsContainer) { if (Test-Path -LiteralPath "$($f.FullName)\$(if ($kind -eq 'shader') { 'shaders' } else { 'pack.mcmeta' })") { $f } }
        elseif ($f.Extension -eq '.zip') { $f }
    }
}
# Minecraft przed 1.13 zapisuje w options.txt same nazwy plików, nowszy dodaje przed nimi "file/"
function Get-PackMark { if ($current.minecraft -match '^1\.(\d+)' -and [int]$Matches[1] -lt 13) { '' } else { 'file/' } }
function Read-PackLine($lines, $key) {
    $line = @($lines -match "^${key}:")[0]
    if (-not $line) { return }
    # osobne przypisanie, bo ConvertFrom-Json oddaje całą listę jako jeden element
    try { $list = $line.Substring($key.Length + 1) | ConvertFrom-Json } catch { return }
    $list
}
# Zmienia listę włączonych paczek. $false, gdy gra nie ma jeszcze swoich ustawień.
function Edit-PackLines([scriptblock]$change) {
    $file = "$game\options.txt"
    if (-not (Test-Path -LiteralPath $file)) { return $false }
    $lines = @([IO.File]::ReadAllLines($file))
    foreach ($key in 'resourcePacks', 'incompatibleResourcePacks') {
        $new = @(& $change @(Read-PackLine $lines $key))
        $text = "${key}:" + $(if ($new) { ConvertTo-Json -InputObject ([object[]]$new) -Compress } else { '[]' })
        $lines = @($lines -notmatch "^${key}:") + $text
    }
    [IO.File]::WriteAllLines($file, [string[]]$lines, $utf8)
    return $true
}
# Ustawienia Irisa to plik .properties: znaki spoza ASCII są w nim zapisane jako \uXXXX
function Read-Iris {
    $all = [ordered]@{}
    if (Test-Path -LiteralPath "$game\config\iris.properties") {
        foreach ($line in [IO.File]::ReadAllLines("$game\config\iris.properties")) {
            if ($line -match '^\s*([^#!=\s][^=]*?)\s*=\s*(.*)$') { $key = $Matches[1]; $all[$key] = [regex]::Replace($Matches[2], '\\(u[0-9a-fA-F]{4}|.)', { param($m) $c = $m.Groups[1].Value; if ($c.Length -eq 5) { [string][char][Convert]::ToInt32($c.Substring(1), 16) } else { $c } }) }
        }
    }
    return $all
}
function Write-Iris($name, $on) {
    $all = Read-Iris
    if ($on) { $all['shaderPack'] = $name }
    $all['enableShaders'] = if ($on) { 'true' } else { 'false' }
    $lines = foreach ($key in $all.Keys) {
        "$key=" + (-join ([string]$all[$key]).ToCharArray().ForEach({ if ($_ -in '\', ':', '=', '#', '!') { "\$_" } elseif ([int]$_ -lt 32 -or [int]$_ -gt 126) { '\u{0:X4}' -f [int]$_ } else { "$_" } }))
    }
    [void][IO.Directory]::CreateDirectory("$game\config")
    [IO.File]::WriteAllLines("$game\config\iris.properties", [string[]]@($lines), $utf8)
}
function Get-ActivePacks($kind) {
    if ($kind -eq 'shader') { $iris = Read-Iris; if ($iris['enableShaders'] -eq 'true' -and $iris['shaderPack']) { $iris['shaderPack'] }; return }
    if (-not (Test-Path -LiteralPath "$game\options.txt")) { return }
    foreach ($n in Read-PackLine ([IO.File]::ReadAllLines("$game\options.txt")) 'resourcePacks') { $n -replace '^file/', '' }
}
# Włącza albo wyłącza paczkę. $false, gdy trzeba to zrobić w grze.
function Set-Pack($kind, $name, [bool]$on) {
    if ($kind -eq 'shader') { Write-Iris $name $on; return $true }
    $entry = "$(Get-PackMark)$name"
    # wpis na obu listach: paczkę dla innej wersji gra bez tego by wyłączyła, a zbędny wpis sama usuwa
    return Edit-PackLines { param($list) @($list | Where-Object { $_ -and $_ -ne $entry }) + @(if ($on) { $entry }) }
}
# Shadery działają dopiero z modem Iris (na Forge z jego odpowiednikiem Oculus)
function Add-Iris {
    $files = @(Get-ModFiles)
    $sums = @(Get-Hashes $files)
    $names = @(for ($i = 0; $i -lt $files.Count; $i++) { if ($files[$i].Name -match '^(iris-(fabric|neoforge|quilt|mc|\d)|oculus|optifine)' -or ($known[$sums[$i]] -and $known[$sums[$i]].slug -in 'iris', 'oculus')) { $files[$i].Name } })
    if ($names -like '*.jar') { return $true }
    if ($names) { throw 'Mod Iris jest wyłączony. Włącz go na liście Twoje mody, bo bez niego gra nie pokaże shaderów.' }
    $title = if ($current.loader -eq 'forge') { 'Oculus' } else { 'Iris' }
    if (-not (Confirm-Action "Bez niego gra nie pokaże shaderów. Launcher pobierze go z Modrinth razem z tym, czego potrzebuje." "Dodaj $title" 'Nie teraz' "Shadery potrzebują moda $title")) { return $false }
    Add-Mod $title.ToLower() $title
    return $true
}
function Get-PackVersion($kind, $project) {
    $url = "$modrinth/project/$([Uri]::EscapeDataString($project))/version?loaders=$(ConvertTo-Query $kinds[$kind].loaders)&game_versions=$(ConvertTo-Query $current.minecraft)"
    return @(Invoke-Web $url | Sort-Object { $_.version_type -ne 'release' }, { - ([DateTime]$_.date_published).Ticks })[0]
}
function Get-PackZip($version) {
    $file = @(@($version.files | Where-Object { $_.primary }) + @($version.files))[0]
    if ($file.filename -notmatch '^[^\\/:*?"<>|]+\.zip$' -or $file.url -notlike 'https://cdn.modrinth.com/*') { throw "Modrinth podał nietypowy plik: $($file.filename)" }
    return $file
}
# Pobiera paczki i dopiero gotowe wkłada do folderu. $replace: projekt -> stary plik, który odkładamy do paczki-zastapione.
function Install-Packs($kind, $versions, $replace = @{}) {
    $folder = Get-PackDir $kind; $stage = "$runtime\paczki"
    $fetch = New-Object BpFetcher $stage
    foreach ($v in $versions) { $f = Get-PackZip $v; $fetch.Add($f.url, "$($v.project_id)/$($f.filename)", $f.hashes.sha1, $f.size) }
    Wait-Fetch $fetch "Pobieram $($kinds[$kind].what.ToLower())"
    [void][IO.Directory]::CreateDirectory($folder)
    foreach ($v in $versions) {
        $name = (Get-PackZip $v).filename; $old = $replace[$v.project_id]
        foreach ($gone in @($old, $name | Where-Object { $_ -and (Test-Path -LiteralPath "$folder\$_") } | Select-Object -Unique)) {
            [void][IO.Directory]::CreateDirectory("$game\paczki-zastapione")
            $away = "$game\paczki-zastapione\$gone"
            if (Test-Path -LiteralPath $away) { Remove-Item -LiteralPath $away -Recurse -Force }
            Move-Item -LiteralPath "$folder\$gone" -Destination $away
        }
        Move-Item -LiteralPath "$stage\$($v.project_id)\$name" -Destination "$folder\$name"
        if (-not $old -or $old -eq $name) { continue }
        # nowa wersja ma inną nazwę pliku, a ma zostać włączona i z ustawieniami gracza
        if ($kind -eq 'shader') {
            if ((Test-Path -LiteralPath "$folder\$old.txt") -and -not (Test-Path -LiteralPath "$folder\$name.txt")) { Move-Item -LiteralPath "$folder\$old.txt" -Destination "$folder\$name.txt" }
            if ((Get-ActivePacks 'shader') -eq $old) { Write-Iris $name $true }
        } else { [void](Edit-PackLines { param($list) foreach ($n in $list) { if ($n -in $old, "file/$old") { $n.Substring(0, $n.Length - $old.Length) + $name } else { $n } } }) }
    }
    Remove-Item -LiteralPath $stage -Recurse -Force
}
function Add-Pack($kind, $hit) {
    if ($kind -eq 'shader' -and -not (Add-Iris)) { return $false }
    $script:packOn = $false; $script:packNeeds = @()
    Invoke-Busy {
        Set-Status "Sprawdzam $($hit.title)..."
        $version = Get-PackVersion $kind $hit.project_id
        if (-not $version) { throw "$($hit.title) nie ma wersji dla Minecrafta $($current.minecraft)." }
        Install-Packs $kind @($version)
        $script:packOn = Set-Pack $kind (Get-PackZip $version).filename $true
        $script:packNeeds = @($version.dependencies | Where-Object { $_.dependency_type -eq 'required' -and $_.project_id } | ForEach-Object { $_.project_id })
        Set-Done $(if ($script:packOn) { "Dodano i włączono $($hit.title)." } else { "Dodano $($hit.title). Włączysz ją w grze: Opcje, Paczki zasobów." })
    }
    # część paczek działa dopiero z modem, np. animacje z Entity Model Features
    if ($script:packNeeds -and $current.loader -ne 'vanilla') {
        $have = @(Get-Hashes (Get-ModFiles) | ForEach-Object { if ($known[$_]) { $known[$_].project } })
        $needs = @(Invoke-Web "$modrinth/projects?ids=$(ConvertTo-Query $script:packNeeds)" | Where-Object { $_.project_type -eq 'mod' -and $have -notcontains $_.id })
        if ($needs -and (Confirm-Action "Bez nich $($hit.title) nie zadziała w pełni: $($needs.title -join ', ')." 'Dodaj mody' 'Nie teraz' 'Ta paczka potrzebuje modów')) { foreach ($p in $needs) { Add-Mod $p.id $p.title } }
    }
    return $true
}
function Get-PackUpdates { if ($updates["$game|$addKind"]) { $updates["$game|$addKind"] } else { @{} } }
function Update-PackUpdates($kind) {
    $key = "$game|$kind"; $found = @{}
    $files = @(Get-Packs $kind | Where-Object { -not $_.PSIsContainer })
    if ($files) {
        $sums = @(Get-Hashes $files)
        [void](Update-ModInfo $sums)
        foreach ($part in Get-Chunks @($sums | Where-Object { $known[$_] } | Select-Object -Unique) 200) {
            $answer = Invoke-Web "$modrinth/version_files/update" @{ hashes = $part; algorithm = 'sha1'; loaders = $kinds[$kind].loaders; game_versions = @($current.minecraft); version_types = @('release') }
            foreach ($v in $answer.PSObject.Properties) {
                $old = $known[$v.Name]
                if ($v.Value.id -ne $old.version -and ([DateTime]$v.Value.date_published).ToUniversalTime() -gt ([DateTime]$old.date).ToUniversalTime()) { $found[$v.Name] = $v.Value }
            }
        }
    }
    $updates[$key] = $found
}
function Update-UserPacks($kind, $sums) {
    $found = Get-PackUpdates
    $files = @(Get-Packs $kind | Where-Object { -not $_.PSIsContainer })
    $all = @(Get-Hashes $files)
    $replace = @{}; $versions = @(); $list = @()
    for ($i = 0; $i -lt $files.Count; $i++) {
        $new = $found[$all[$i]]
        if (-not $new -or $sums -notcontains $all[$i] -or $replace[$new.project_id]) { continue }
        $replace[$new.project_id] = $files[$i].Name; $versions += $new
        $list += [pscustomobject]@{ title = $known[$all[$i]].title; icon = $known[$all[$i]].icon; from = $known[$all[$i]].number; to = $new.version_number }
    }
    if (-not $versions -or -not (Confirm-Action 'Stare wersje zostaną w folderze paczki-zastapione.' 'Aktualizuj' 'Nie teraz' "Zaktualizować $($kinds[$kind].what.ToLower()) ($($list.Count))?" $list)) { return }
    Show-Work "Aktualizuję $($kinds[$kind].what.ToLower())" $list
    try { Invoke-Busy { Install-Packs $kind $versions $replace; Update-PackUpdates $kind } } finally { Hide-Work }
    Set-Done "Zaktualizowano: $($list.Count)."
}
function Find-Project($type, $query, $offset) {
    if ($type -eq 'curse') { return Invoke-Web "$curse/szukaj?offset=$offset&q=$([Uri]::EscapeDataString($query))" }
    $facets = @(, @("project_type:$type"))
    if ($type -eq 'mod') {
        $facets += , @("versions:$($current.minecraft)")
        $facets += , @(Get-ModLoaders | ForEach-Object { "categories:$_" })
        $facets += , @('client_side:required', 'client_side:optional', 'client_side:unknown')
    }
    if ($kinds[$type]) {
        $facets += , @("versions:$($current.minecraft)")
        if ($type -eq 'shader') { $facets += , @('categories:iris') }
    }
    $sort = if ($query) { 'relevance' } else { 'downloads' }
    $json = '[' + (($facets | ForEach-Object { '["' + ($_ -join '","') + '"]' }) -join ',') + ']'
    return Invoke-Web "$modrinth/search?limit=20&offset=$offset&index=$sort&query=$([Uri]::EscapeDataString($query))&facets=$([Uri]::EscapeDataString($json))"
}

# ---------------------------------------------------------------- modpacki (.mrpack)
$packHosts = 'cdn.modrinth.com', 'github.com', 'raw.githubusercontent.com', 'gitlab.com'
# CurseForge wymaga klucza, a ten nie może leżeć w publicznym repo. Trzyma go nasz serwer, którego adres jest w config.json.
$curse = if ([string]$cfg.curseforge -like 'https://*') { ([string]$cfg.curseforge).TrimEnd('/') }
$curseHosts = 'edge.forgecdn.net', 'mediafilez.forgecdn.net', 'media.forgecdn.net'
function Read-Pack($file) {
    try { $zip = [IO.Compression.ZipFile]::OpenRead($file) } catch { throw 'To nie jest plik .mrpack albo jest uszkodzony.' }
    try {
        $entry = $zip.GetEntry('modrinth.index.json')
        $foreign = if (-not $entry) { $zip.GetEntry('manifest.json') }
        if ($foreign) { $entry = $foreign }
        if (-not $entry) { throw 'W tym pliku nie ma modpacka.' }
        $reader = New-Object IO.StreamReader $entry.Open()
        try { $index = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    if ($foreign) { return Read-CursePack $file $index }
    if ($index.formatVersion -ne 1 -or $index.game -ne 'minecraft') { throw 'Launcher nie zna tego formatu modpacka.' }
    $d = $index.dependencies
    $loader, $version = if ($d.'fabric-loader') { 'fabric', $d.'fabric-loader' } elseif ($d.'quilt-loader') { 'quilt', $d.'quilt-loader' } elseif ($d.neoforge) { 'neoforge', $d.neoforge } elseif ($d.forge) { 'forge', $d.forge } else { 'vanilla', '' }
    if ($version -and $version -notmatch '^[\w\.\-\+]+$') { throw 'Modpack podaje niepoprawną wersję loadera.' }
    return [pscustomobject]@{ file = $file; name = [string]$index.name; number = [string]$index.versionId; minecraft = [string]$d.minecraft; loader = $loader; loaderVersion = $version; files = @($index.files) }
}
# Modpack z CurseForge: w środku są same numery plików
function Read-CursePack($file, $index) {
    if ($index.manifestType -ne 'minecraftModpack' -or $index.manifestVersion -ne 1) { throw 'Launcher nie zna tego formatu modpacka.' }
    if (-not $curse) { throw 'Launcher nie obsługuje jeszcze modpacków z CurseForge.' }
    $mc = [string]$index.minecraft.version
    if ($mc -notmatch '^[\w\.\-]+$') { throw 'Modpack podaje niepoprawną wersję gry.' }
    $main = @(@($index.minecraft.modLoaders | Where-Object { $_.primary }) + @($index.minecraft.modLoaders))[0]
    $loader = 'vanilla'; $version = ''
    if ($main) {
        if ($main.id -notmatch '^(forge|neoforge|fabric|quilt)-([\w\.\-\+]+)$') { throw "Launcher nie zna loadera z tego modpacka: $($main.id)" }
        $loader = $Matches[1]; $version = $Matches[2]
        if ($version.StartsWith("$mc-")) { $version = $version.Substring($mc.Length + 1) }
    }
    $folder = if ($index.overrides) { [string]$index.overrides } else { 'overrides' }
    return [pscustomobject]@{ file = $file; name = [string]$index.name; number = [string]$index.version; minecraft = $mc; loader = $loader; loaderVersion = $version
        files = @(); wanted = @($index.files | Where-Object { $_ }); overrides = @("$($folder.Trim('/'))/"); manual = @() }
}
# Zamienia numery na adresy. Pliki, których autorzy nie pozwalają pobierać innym programom, gracz pobiera sam ze strony.
function Complete-CursePack($pack, $title) {
    if (-not $pack.wanted) { return $true }
    Set-Status 'Sprawdzam pliki modpacka na CurseForge...'
    $info = @{}
    foreach ($part in Get-Chunks @($pack.wanted | ForEach-Object { [int]$_.fileID } | Select-Object -Unique) 200) {
        foreach ($f in Invoke-Web "$curse/pliki" @{ ids = $part }) { $info[[int]$f.id] = $f }
    }
    $lost = @($pack.wanted | Where-Object { -not $info[[int]$_.fileID] })
    if ($lost) { throw "Tego modpacka nie da się złożyć, bo z CurseForge zniknęły jego pliki: $($lost.Count)." }
    $files = @(); $manual = @()
    foreach ($w in $pack.wanted) {
        $f = $info[[int]$w.fileID]
        if ($f.name -notmatch '^[^\\/:*?"<>|]+\.(jar|zip)$') { throw "CurseForge podał nietypowy plik: $($f.name)" }
        $folder = switch ([int]$f.kind) { 6 { 'mods' } 12 { 'resourcepacks' } 6552 { 'shaderpacks' } default { if ($f.name -like '*.jar') { 'mods' } else { 'resourcepacks' } } }
        # dodatki nieobowiązkowe trafiają do profilu wyłączone
        $off = if ($null -ne $w.required -and -not $w.required) { if ($folder -eq 'mods') { '.disabled' } else { continue } }
        $item = [pscustomobject]@{ path = "$folder/$($f.name)$off"; hashes = [pscustomobject]@{ sha1 = [string]$f.sha1 }; fileSize = [long]$f.size; downloads = @($f.url | Where-Object { $_ }); name = $f.name; title = $f.title; page = [string]$f.page; local = '' }
        if ($f.url -and $f.sha1) { $files += $item } else { $manual += $item }
    }
    $pack.files = $files; $pack.manual = $manual
    if (-not $manual) { return $true }
    $ok = Find-ManualFiles $manual
    if ($ok) { Show-Work $title }
    return $ok
}
function Find-ManualFiles($manual) {
    $downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
    while ($true) {
        foreach ($m in $manual | Where-Object { -not $_.local }) {
            foreach ($f in Get-ChildItem -LiteralPath $downloads -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq $m.fileSize }) {
                if ($m.hashes.sha1) { if (@(Get-Hashes @($f))[0] -eq $m.hashes.sha1) { $m.local = $f.FullName; break } }
                elseif ($f.Name -eq $m.name) { $m.local = $f.FullName; break }
            }
        }
        $left = @($manual | Where-Object { -not $_.local })
        if (-not $left) { return $true }
        $rows = @(foreach ($m in $left) {
            $row = New-Row 'SavedServer'
            $row.FindName('title').Text = $m.title; $row.FindName('text').Text = $m.name
            $button = $row.FindName('remove'); $button.Content = 'Otwórz stronę'; $button.Tag = $m.page
            if ($m.page -notlike 'https://www.curseforge.com/*') { $button.Visibility = 'Collapsed' }
            $button.Add_Click({ param($sender) Start-Process $sender.Tag })
            $row
        })
        if (-not (Show-Dialog 'Autorzy tych plików pozwalają pobierać je tylko ze strony CurseForge. Pobierz każdy z nich do folderu Pobrane i kliknij Sprawdź, a launcher sam je znajdzie.' "Pobierz ręcznie ($($left.Count))" $rows 'Sprawdź' 'Anuluj')) { return $false }
    }
}
function Install-PackFiles($pack, $target) {
    $base = [IO.Path]::GetFullPath($target).TrimEnd('\') + '\'
    $fetch = New-Object BpFetcher $target
    foreach ($f in $pack.files) {
        if ($f.env.client -eq 'unsupported') { continue }
        $url = @($f.downloads | Where-Object { $_ -like 'https://*' -and ($packHosts + $(if ($pack.overrides) { $curseHosts })) -contains ([Uri]$_).Host })[0]
        if (-not $url) { throw "Modpack pobiera plik spoza dozwolonych stron: $($f.path)" }
        $fetch.Add($url, $f.path, $f.hashes.sha1, [long]$f.fileSize)
    }
    Wait-Fetch $fetch 'Pobieram modpack'
    foreach ($m in $pack.manual) {
        $path = [IO.Path]::GetFullPath($base + $m.path)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        Copy-Item -LiteralPath $m.local -Destination $path
    }
    # ustawienia autora modpacka; "client-overrides" na końcu, bo mają pierwszeństwo
    # profil z kodu nie ma pliku z ustawieniami
    if (-not $pack.file) { return }
    Set-Status 'Kopiuję ustawienia modpacka...'
    $zip = [IO.Compression.ZipFile]::OpenRead($pack.file)
    try {
        foreach ($folder in $(if ($pack.overrides) { $pack.overrides } else { 'overrides/', 'client-overrides/' })) {
            foreach ($e in $zip.Entries) {
                # część programów zapisuje w ZIP ścieżki z odwrotnym ukośnikiem
                $inner = $e.FullName.Replace('\', '/')
                if (-not $inner.StartsWith($folder) -or $inner.EndsWith('/')) { continue }
                $path = [IO.Path]::GetFullPath($base + $inner.Substring($folder.Length))
                if (-not $path.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { throw "Niedozwolona ścieżka w modpacku: $($e.FullName)" }
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $path, $true)
            }
        }
    } finally { $zip.Dispose() }
}
# Zapisuje profil jako .mrpack: mody z Modrinth jako linki, pozostałe w środku.
# Bez ustawień gry i folderu config, bo są tam zapisane konta, klucze i komendy gracza.
function Export-Profile($p, $target) {
    $info = if (Test-Path -LiteralPath $p.launch) { [IO.File]::ReadAllText($p.launch) | ConvertFrom-Json }
    $version = if ($p.loaderVersion) { $p.loaderVersion } elseif ($info.minecraft -eq $p.minecraft -and $info.loaderType -eq $p.loader) { $info.loader }
    if ($p.loader -ne 'vanilla' -and -not $version) { throw 'Najpierw uruchom ten profil przyciskiem Graj.' }
    $mods = @(if (Test-Path -LiteralPath "$($p.game)\mods") { Get-ChildItem -LiteralPath "$($p.game)\mods" -File | Where-Object { $_.Name -like '*.jar' } })
    if (-not $mods) { throw 'Ten profil nie ma jeszcze modów. Najpierw uruchom go przyciskiem Graj.' }
    $sums = @(Get-Hashes $mods)
    $found = @{}
    foreach ($part in Get-Chunks @($sums | Where-Object { $_ } | Select-Object -Unique) 200) {
        foreach ($v in (Invoke-Web "$modrinth/version_files" @{ hashes = $part; algorithm = 'sha1' }).PSObject.Properties) { $found[$v.Name] = $v.Value }
    }
    $links = @(); $own = @()
    for ($i = 0; $i -lt $mods.Count; $i++) {
        $f = if ($sums[$i] -and $found[$sums[$i]]) { @($found[$sums[$i]].files | Where-Object { $_.hashes.sha1 -eq $sums[$i] -and $_.hashes.sha512 -and $_.url -like 'https://cdn.modrinth.com/*' })[0] }
        if ($f) { $links += [ordered]@{ path = "mods/$($mods[$i].Name)"; hashes = [ordered]@{ sha1 = $f.hashes.sha1; sha512 = $f.hashes.sha512 }; downloads = [object[]]@([string]$f.url); fileSize = [long]$f.size } }
        else { $own += $mods[$i] }
    }
    $needs = [ordered]@{ minecraft = $p.minecraft }
    if ($p.loader -ne 'vanilla') { $needs[$(if ($p.loader -in 'fabric', 'quilt') { "$($p.loader)-loader" } else { $p.loader })] = [string]$version }
    $index = [ordered]@{ formatVersion = 1; game = 'minecraft'; versionId = '1.0.0'; name = $p.name; files = [object[]]$links; dependencies = $needs }
    # najpierw obok, żeby przerwany zapis nie zostawił zepsutej paczki
    $draft = "$target.tmp"
    if (Test-Path -LiteralPath $draft) { Remove-Item -LiteralPath $draft }
    $zip = [IO.Compression.ZipFile]::Open($draft, 'Create')
    try {
        $writer = New-Object IO.StreamWriter $zip.CreateEntry('modrinth.index.json').Open(), $utf8
        try { $writer.Write((ConvertTo-Json $index -Depth 6)) } finally { $writer.Dispose() }
        foreach ($f in $own) {
            Update-Window
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, "overrides/mods/$($f.Name)", 'NoCompression')
        }
    } finally { $zip.Dispose() }
    Move-Item -LiteralPath $draft -Destination $target -Force
    return [pscustomobject]@{ links = $links.Count; own = $own.Count }
}

# Kod profilu to spakowany tekst: nazwa, wersja gry, loader, jego wersja, czy z naszymi modami i numery wersji modów z Modrinth.
# Nic nie trafia na żaden serwer, cały profil jest w samym kodzie.
function ConvertTo-ProfileCode($lines) {
    $out = New-Object IO.MemoryStream
    $pack = New-Object IO.Compression.DeflateStream $out, ([IO.Compression.CompressionMode]::Compress)
    $bytes = $utf8.GetBytes(($lines -join "`n"))
    $pack.Write($bytes, 0, $bytes.Length); $pack.Dispose()
    return 'BP1-' + [Convert]::ToBase64String($out.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}
function Read-ProfileCode($code) {
    $wrong = 'To nie jest poprawny kod profilu. Skopiuj go jeszcze raz w całości.'
    $code = $code -replace '\s', ''
    if ($code -notmatch '^BP1-([\w\-]{8,8000})$') { throw $wrong }
    $text = $Matches[1].Replace('-', '+').Replace('_', '/')
    try {
        $in = New-Object IO.MemoryStream (, [Convert]::FromBase64String($text.PadRight([int][Math]::Ceiling($text.Length / 4) * 4, '=')))
        $pack = New-Object IO.Compression.DeflateStream $in, ([IO.Compression.CompressionMode]::Decompress)
        $buffer = New-Object byte[] 20000; $size = 0
        while ($size -lt $buffer.Length -and ($n = $pack.Read($buffer, $size, $buffer.Length - $size)) -gt 0) { $size += $n }
        $lines = @($utf8.GetString($buffer, 0, $size) -split "`n")
    } catch { throw $wrong }
    if ($lines.Count -lt 5 -or -not $lines[0].Trim() -or $lines[0].Length -gt 48 -or $lines[1] -notmatch '^\d+(\.\d+)+$' -or -not $loaderNames.ContainsKey($lines[2]) -or $lines[3] -notmatch '^[\w\.\-\+]*$') { throw $wrong }
    $ids = @($lines | Select-Object -Skip 5 | Where-Object { $_ })
    if ($ids.Count -gt 500 -or @($ids | Where-Object { $_ -notmatch '^[A-Za-z0-9]{8}$' })) { throw $wrong }
    return [pscustomobject]@{ name = $lines[0].Trim(); minecraft = $lines[1]; loader = $lines[2]; loaderVersion = $lines[3]; client = $lines[4] -eq '1'; ids = $ids }
}
function Get-ProfileCode($p) {
    $ours = if ($p.client -and (Test-Path -LiteralPath "$($p.game)\blackpanther-mods.txt")) { @(Get-Content -LiteralPath "$($p.game)\blackpanther-mods.txt" -Encoding UTF8) } else { @() }
    $mods = @(if (Test-Path -LiteralPath "$($p.game)\mods") { Get-ChildItem -LiteralPath "$($p.game)\mods" -File | Where-Object { $_.Name -like '*.jar' -and $ours -notcontains $_.Name } })
    if (-not $mods -and -not $p.client) { throw 'Ten profil nie ma jeszcze modów, więc nie ma czego udostępnić.' }
    $sums = @(if ($mods) { Get-Hashes $mods })
    $found = @{}
    foreach ($part in Get-Chunks @($sums | Where-Object { $_ } | Select-Object -Unique) 200) {
        foreach ($v in (Invoke-Web "$modrinth/version_files" @{ hashes = $part; algorithm = 'sha1' }).PSObject.Properties) { $found[$v.Name] = [string]$v.Value.id }
    }
    $lost = @(for ($i = 0; $i -lt $mods.Count; $i++) { if (-not $sums[$i] -or -not $found[$sums[$i]]) { $mods[$i].Name } })
    $name = $p.name.Trim(); if ($name.Length -gt 48) { $name = $name.Substring(0, 48) }
    $lines = @($name, $p.minecraft, $p.loader, [string]$p.loaderVersion, $(if ($p.client) { '1' } else { '0' })) + @($found.Values | Sort-Object -Unique)
    return [pscustomobject]@{ code = (ConvertTo-ProfileCode $lines); count = $mods.Count - $lost.Count; lost = $lost }
}
# Zamienia kod na taki sam opis jak przy modpacku z pliku
function Get-CodePack($code) {
    $c = Read-ProfileCode $code
    $files = @()
    foreach ($part in Get-Chunks $c.ids 100) {
        foreach ($v in Invoke-Web "$modrinth/versions?ids=$([Uri]::EscapeDataString((ConvertTo-Json -InputObject ([object[]]@($part)) -Compress)))") {
            $f = Get-PrimaryFile $v
            $files += [pscustomobject]@{ path = "mods/$($f.filename)"; hashes = $f.hashes; downloads = @([string]$f.url); fileSize = [long]$f.size }
        }
    }
    return [pscustomobject]@{ file = ''; name = $c.name; number = ''; minecraft = $c.minecraft; loader = $c.loader; loaderVersion = $c.loaderVersion; files = $files; client = $c.client; lost = $c.ids.Count - $files.Count }
}

# Pobiera plik .mrpack wybranej wersji modpacka
function Get-CurseFile($f) {
    if (-not $f.url -or -not $f.sha1) { throw 'Autor tego modpacka pozwala pobierać go tylko ze strony CurseForge. Pobierz stamtąd plik .zip i wczytaj go w zakładce Z pliku.' }
    if ($f.file -notlike '*.zip' -or $curseHosts -notcontains ([Uri]$f.url).Host -or $f.sha1 -notmatch '^[0-9a-fA-F]{40}$') { throw "CurseForge podał nietypowy plik: $($f.file)" }
    $fetch = New-Object BpFetcher "$runtime\modpack"
    $fetch.Add($f.url, "$($f.sha1).zip", $f.sha1, [long]$f.size)
    Wait-Fetch $fetch 'Pobieram modpack'
    return "$runtime\modpack\$($f.sha1).zip"
}
function Get-PackFile($version) {
    $f = @(@($version.files | Where-Object { $_.primary }) + @($version.files))[0]
    if ($f.filename -notmatch '^[^\\/:*?"<>|]+\.mrpack$' -or $f.url -notlike 'https://cdn.modrinth.com/*') { throw "Modrinth podał nietypowy plik: $($f.filename)" }
    $fetch = New-Object BpFetcher "$runtime\modpack"
    $fetch.Add($f.url, "$($f.hashes.sha1).mrpack", $f.hashes.sha1, $f.size)
    Wait-Fetch $fetch 'Pobieram modpack'
    return "$runtime\modpack\$($f.hashes.sha1).mrpack"
}

# ---------------------------------------------------------------- logowanie w grze (In-Game Account Switcher)
# Stan moda w profilu: 'on', 'off' (wyłączony w zakładce Mody), 'missing' albo 'none' (czysty Minecraft)
function Get-SwitcherState {
    if ($current.loader -eq 'vanilla') { return 'none' }
    $names = @((Get-ModFiles).Name)
    if ($names -match '^IAS-.*\.jar$') { return 'on' }
    if ($names -match '^IAS-.*\.jar\.disabled$') { return 'off' }
    return 'missing'
}

# Dokłada mod, jeśli go brakuje. Wyłączonego nie rusza.
function Install-Switcher {
    if ((Get-SwitcherState) -ne 'missing') { return }
    Set-Status 'Dodaję mod do logowania...'
    [void](Update-ModInfo (Get-Hashes (Get-ModFiles)))
    $version = Get-ModVersion 'in-game-account-switcher'
    if (-not $version) { throw "In-Game Account Switcher nie ma wersji dla Minecrafta $($current.minecraft) $(Get-LoaderText $current)." }
    Install-Versions @(Add-Dependencies @($version))
}

function Update-LoginPanel {
    $text, $color = switch (Get-SwitcherState) {
        'on'      { 'Mod do logowania jest gotowy.', $accent }
        'off'     { 'Mod do logowania jest wyłączony. Włączysz go w zakładce Mody.', '#F2A65A' }
        'missing' { 'Mod do logowania zainstaluje się po kliknięciu Graj.', '#8C9198' }
        'none'    { 'Ten profil działa bez konta.', '#F2A65A' }
    }
    $ui.LoginState.Text = $text
    $ui.LoginState.Foreground = $color
    $ui.LoginHelp.Text = if ($current.multi) { 'W każdym koncie wybierz raz inne konto Microsoft. Potem gra sama się na nie zaloguje.' }
        elseif ($current.loader -eq 'vanilla') { 'Czysty Minecraft nie obsługuje moda do logowania, więc zagrasz tylko w trybie jednoosobowym. Do serwerów online wybierz profil z Fabric.' }
        elseif ($current.client) { 'Konto Microsoft wybierzesz w menu gry, ikoną kont pod przyciskami. Następnym razem gra zaloguje się na nie sama.' }
        else { 'Konto Microsoft podłączysz w menu gry przez In-Game Account Switcher. Konta są wspólne dla profili z Minecraftem 1.18.2 i nowszym.' }
    Update-Slots
}

# Skróty i pasek zadań. Okno należy do PowerShella, więc bez tych danych Windows przypiąłby PowerShella zamiast launchera.
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Runtime.InteropServices.ComTypes;
public static class BpShell {
    [StructLayout(LayoutKind.Sequential, Pack = 4)] public struct Key { public Guid Set; public uint Id; }
    [StructLayout(LayoutKind.Sequential)] public struct Value { public ushort Type; public ushort A, B, C; public IntPtr Text; public IntPtr Rest; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IStore {
        void GetCount(out uint count); void GetAt(uint i, out Key key); void GetValue(ref Key key, out Value value); void SetValue(ref Key key, ref Value value); void Commit(); }
    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ILink {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder path, int size, IntPtr data, uint flags); void GetIDList(out IntPtr list); void SetIDList(IntPtr list);
        void GetDescription(IntPtr text, int size); void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text); void GetWorkingDirectory(IntPtr text, int size); void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
        void GetArguments(IntPtr text, int size); void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string text); void GetHotkey(out ushort key); void SetHotkey(ushort key); void GetShowCmd(out int show); void SetShowCmd(int show);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] System.Text.StringBuilder path, int size, out int index); void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index); void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
        void Resolve(IntPtr window, uint flags); void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path); }
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class Link { }
    [DllImport("shell32.dll", PreserveSig = false)] static extern void SHGetPropertyStoreForWindow(IntPtr window, ref Guid id, out IStore store);
    static void Set(IStore store, uint id, string text) {
        var key = new Key { Set = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), Id = id };
        var value = new Value { Type = 31, Text = Marshal.StringToCoTaskMemUni(text) };
        try { store.SetValue(ref key, ref value); } finally { Marshal.FreeCoTaskMem(value.Text); }
    }
    public static void Window(IntPtr window, string app, string command, string name, string icon) {
        var id = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IStore store;
        SHGetPropertyStoreForWindow(window, ref id, out store);
        Set(store, 5, app); Set(store, 2, command); Set(store, 4, name); Set(store, 3, icon);
        store.Commit(); Marshal.ReleaseComObject(store);
    }
    public static void Shortcut(string file, string target, string folder, string icon, string app, string text) {
        var link = (ILink)new Link();
        link.SetPath(target); link.SetWorkingDirectory(folder); link.SetIconLocation(icon, 0); link.SetDescription(text);
        var store = (IStore)link; Set(store, 5, app); store.Commit();
        ((IPersistFile)link).Save(file, true); Marshal.ReleaseComObject(link);
    }
    public static string Target(string file) {
        var link = (ILink)new Link(); ((IPersistFile)link).Load(file, 0);
        var path = new System.Text.StringBuilder(1024); link.GetPath(path, path.Capacity, IntPtr.Zero, 4); Marshal.ReleaseComObject(link); return path.ToString();
    }
    public static string Icon(string file) {
        var link = (ILink)new Link(); ((IPersistFile)link).Load(file, 0); int index;
        var path = new System.Text.StringBuilder(1024); link.GetIconLocation(path, path.Capacity, out index); Marshal.ReleaseComObject(link); return path.ToString();
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern void SHChangeNotify(int what, uint flags, string item, IntPtr other);
    // Plik się zmienił, więc pulpit i pasek zadań mają wczytać jego ikonę od nowa
    public static void Changed(string file) { SHChangeNotify(0x2000, 0x1005, file, IntPtr.Zero); }
}
"@
$appId = 'BlackPanther.Launcher'
$exe = "$root\Black Panther.exe"
# Windows zapamiętuje ikonę po nazwie pliku, więc nowe logo musi dostać nową nazwę
$iconFile = if (Test-Path -LiteralPath "$root\tlo\ikona-fiolet.ico") { "$root\tlo\ikona-fiolet.ico" } else { $exe }
$desktopLink = "$([Environment]::GetFolderPath('DesktopDirectory'))\Black Panther.lnk"
$menuLink = "$([Environment]::GetFolderPath('Programs'))\Black Panther.lnk"
function Save-Shortcut($file) { [BpShell]::Shortcut($file, $exe, $root, $iconFile, $appId, 'Black Panther Client') }
# Po przeniesieniu folderu launchera jego skróty prowadzą donikąd, a po zmianie logo mają starą ikonę, więc je poprawiamy.
# Na pasku zadań ruszamy tylko skróty do tego launchera.
$pinned = "$([Environment]::GetFolderPath('ApplicationData'))\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
function Repair-Shortcuts {
    $pins = @(Get-ChildItem -LiteralPath $pinned -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    foreach ($file in @($desktopLink, $menuLink) + $pins) {
        try {
            if (-not (Test-Path -LiteralPath $file)) { continue }
            $target = [BpShell]::Target($file)
            $lost = $pins -notcontains $file -and -not (Test-Path -LiteralPath $target)
            if ($lost -or ($target -eq $exe -and [BpShell]::Icon($file) -ne $iconFile)) { Save-Shortcut $file; [BpShell]::Changed($file) }
        } catch { }
    }
}

# ---------------------------------------------------------------- okno
# Własny identyfikator na pasku zadań, żeby Windows nie pokazywał ikony PowerShella
$shell = Add-Type -Name Shell -Namespace BlackPanther -PassThru -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);'
[void]$shell::SetCurrentProcessExplicitAppUserModelID($appId)
# Zaokrąglone rogi okna w Windows 11; w Windows 10 zostają proste
$dwm = Add-Type -Name Dwm -Namespace BlackPanther -PassThru -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);'
# Kolory z futra pantery: czerń #060708, grafit #101214, dym #8C9198, srebro #D5DAE0, oczy #C6D478, po zmianie koloru na fioletowy #A17CF3
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Black Panther" Width="1260" Height="760" WindowStyle="None" Background="#060708" UseLayoutRounding="True"
        ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen" FontWeight="Medium" FontSize="15" Foreground="#ECEEF1">
  <Window.Resources>
    <Style x:Key="Focus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
      <Border BorderBrush="#D5DAE0" BorderThickness="2" CornerRadius="6" Margin="-3"/>
    </ControlTemplate></Setter.Value></Setter></Style>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="Background" Value="#CC141618"/><Setter Property="BorderBrush" Value="#30FFFFFF"/>
      <Setter Property="Padding" Value="18,10"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="b">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4"/>
            <Border x:Name="hover" Background="#F01E2124" BorderBrush="#D5DAE0" BorderThickness="1" CornerRadius="4" Opacity="0"/>
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hover" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.12"/></Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hover" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2"/></Storyboard></BeginStoryboard></Trigger.ExitActions></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="ToggleButton">
      <Setter Property="Width" Value="30"/><Setter Property="Height" Value="28"/><Setter Property="Margin" Value="0,0,6,6"/><Setter Property="Foreground" Value="#ECEEF1"/>
      <Setter Property="FontSize" Value="13"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ToggleButton">
          <Border x:Name="b" Background="#CC141618" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/></Trigger>
            <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#C6D478"/><Setter TargetName="b" Property="BorderBrush" Value="#C6D478"/><Setter Property="Foreground" Value="#060708"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <!-- gotowy obraz zamiast rysowania cienia w każdej klatce filmu; ostrość ustawia kod -->
    <BitmapCache x:Key="Still"/>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="#08090A"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,10"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="g" ClipToBounds="True">
            <Border CornerRadius="4"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#F4F6F8" Offset="0"/><GradientStop Color="#C3C9D0" Offset="1"/></LinearGradientBrush></Border.Background></Border>
            <Border x:Name="lime" CornerRadius="4" Opacity="0"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#E2EBA6" Offset="0"/><GradientStop Color="#B9C862" Offset="1"/></LinearGradientBrush></Border.Background></Border>
            <Rectangle x:Name="shine" Width="90" HorizontalAlignment="Left" IsHitTestVisible="False" Opacity="0.9">
              <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.15"><GradientStop Color="#00FFFFFF" Offset="0"/><GradientStop Color="#FFFFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
              <Rectangle.RenderTransform><TranslateTransform X="-100"/></Rectangle.RenderTransform>
            </Rectangle>
            <!-- ślad pazurów, tylko na przycisku z Tag="claws" -->
            <Canvas x:Name="claws" Width="230" HorizontalAlignment="Right" IsHitTestVisible="False" Visibility="Collapsed">
              <Path x:Name="claw1" Data="M186.1,-4.0 L180.6,3.2 L175.4,10.4 L169.1,17.6 L165.3,24.8 L160.7,32.0 L158.8,39.2 L157.9,46.4 L156.0,53.6 L156.6,60.8 L155.8,68.0 L162.0,68.0 L163.6,60.8 L166.4,53.6 L168.3,46.4 L171.5,39.2 L175.0,32.0 L177.8,24.8 L181.8,17.6 L185.0,10.4 L189.3,3.2 L193.6,-4.0 Z" Fill="#08090A" Stroke="#B3FFFFFF" StrokeThickness="0.8"><Path.RenderTransform><ScaleTransform ScaleY="0"/></Path.RenderTransform></Path>
              <Path x:Name="claw2" Data="M203.8,-4.0 L198.3,3.2 L191.3,10.4 L186.8,17.6 L181.3,24.8 L178.4,32.0 L176.5,39.2 L173.8,46.4 L173.7,53.6 L172.5,60.8 L173.5,68.0 L178.6,68.0 L181.2,60.8 L183.0,53.6 L185.9,46.4 L188.1,39.2 L191.6,32.0 L195.4,24.8 L198.4,17.6 L202.6,10.4 L205.9,3.2 L210.2,-4.0 Z" Fill="#08090A" Stroke="#B3FFFFFF" StrokeThickness="0.8"><Path.RenderTransform><ScaleTransform ScaleY="0"/></Path.RenderTransform></Path>
              <Path x:Name="claw3" Data="M221.5,-4.0 L214.2,3.2 L209.0,10.4 L202.7,17.6 L199.0,24.8 L196.1,32.0 L192.5,39.2 L191.5,46.4 L189.7,53.6 L190.2,60.8 L191.2,68.0 L195.1,68.0 L197.8,60.8 L200.6,53.6 L202.5,46.4 L205.7,39.2 L208.2,32.0 L212.0,24.8 L216.0,17.6 L219.2,10.4 L223.5,3.2 L226.8,-4.0 Z" Fill="#08090A" Stroke="#B3FFFFFF" StrokeThickness="0.8"><Path.RenderTransform><ScaleTransform ScaleY="0"/></Path.RenderTransform></Path>
            </Canvas>
            <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Trigger.EnterActions><BeginStoryboard><Storyboard>
              <DoubleAnimation Storyboard.TargetName="lime" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.16"/>
              <DoubleAnimation Storyboard.TargetName="shine" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="-100" To="320" Duration="0:0:0.65"/>
              <DoubleAnimation Storyboard.TargetName="claw1" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" BeginTime="0:0:0.0" Duration="0:0:0.22"/>
              <DoubleAnimation Storyboard.TargetName="claw2" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" BeginTime="0:0:0.07" Duration="0:0:0.22"/>
              <DoubleAnimation Storyboard.TargetName="claw3" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="1" BeginTime="0:0:0.14" Duration="0:0:0.22"/>
            </Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard>
              <DoubleAnimation Storyboard.TargetName="lime" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.16"/>
              <DoubleAnimation Storyboard.TargetName="claw1" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="0" BeginTime="0:0:0" Duration="0:0:0.15"/>
              <DoubleAnimation Storyboard.TargetName="claw2" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="0" BeginTime="0:0:0" Duration="0:0:0.15"/>
              <DoubleAnimation Storyboard.TargetName="claw3" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" To="0" BeginTime="0:0:0" Duration="0:0:0.15"/>
            </Storyboard></BeginStoryboard></Trigger.ExitActions></Trigger>
            <Trigger Property="Tag" Value="claws"><Setter TargetName="claws" Property="Visibility" Value="Visible"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="g" Property="Opacity" Value="0.75"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="g" Property="Opacity" Value="0.35"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Plain" TargetType="Button">
      <Setter Property="Foreground" Value="#8C9198"/><Setter Property="Width" Value="40"/><Setter Property="Height" Value="32"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="FontFamily" Value="Segoe UI"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#26FFFFFF"/><Setter Property="Foreground" Value="#ECEEF1"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Chip" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#A3A9B0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="b" Background="#14FFFFFF" BorderBrush="#26FFFFFF" BorderThickness="1" CornerRadius="4" Padding="14,6"><ContentPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#ECEEF1"/></Trigger>
            <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="#FFFFFF"/><Setter TargetName="b" Property="BorderBrush" Value="#C6D478"/><Setter TargetName="b" Property="Background" Value="#24C6D478"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#8C9198"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="16"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Grid Background="Transparent">
            <ContentPresenter Margin="16,9"/>
            <Rectangle x:Name="lamp" Height="2" VerticalAlignment="Bottom" Margin="16,0" Fill="#C6D478" RenderTransformOrigin="0.5,0.5"><Rectangle.RenderTransform><ScaleTransform ScaleX="0"/></Rectangle.RenderTransform></Rectangle>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="Tag" Value="top"><Setter TargetName="lamp" Property="Visibility" Value="Collapsed"/></Trigger>
            <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#ECEEF1"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter Property="Foreground" Value="#FFFFFF"/>
              <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="lamp" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="1" Duration="0:0:0.16"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
              <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="lamp" Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" To="0" Duration="0:0:0.12"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Border x:Name="track" Width="38" Height="22" CornerRadius="11" Background="#2C3035">
              <Ellipse x:Name="dot" Width="16" Height="16" Fill="#8C9198" HorizontalAlignment="Left" Margin="3,0"><Ellipse.RenderTransform><TranslateTransform/></Ellipse.RenderTransform></Ellipse>
            </Border>
            <ContentPresenter Margin="12,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="track" Property="Background" Value="#C6D478"/>
              <Setter TargetName="dot" Property="Fill" Value="#08090A"/>
              <Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="dot" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" To="16" Duration="0:0:0.14"/></Storyboard></BeginStoryboard></Trigger.EnterActions>
              <Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="dot" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" To="0" Duration="0:0:0.14"/></Storyboard></BeginStoryboard></Trigger.ExitActions>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="CaretBrush" Value="#C6D478"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="b" Background="#99000000" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4" Padding="9,7">
            <Border Background="{TemplateBinding Background}"><ScrollViewer x:Name="PART_ContentHost"/></Border>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#C6D478"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Blank" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Rectangle Fill="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Slider">
          <Grid Height="24" Background="Transparent">
            <Border Height="4" CornerRadius="2" Background="#2C3035"/>
            <Track x:Name="PART_Track">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource Blank}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource Blank}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
              <Track.Thumb><Thumb Cursor="Hand"><Thumb.Template><ControlTemplate TargetType="Thumb"><Ellipse Width="18" Height="18" Fill="#ECEEF1"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/><Setter Property="MinWidth" Value="6"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Track x:Name="PART_Track" IsDirectionReversed="True">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource Blank}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource Blank}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
            <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#4A4F55"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
          </Track>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ProgressBar">
          <Grid><Border x:Name="PART_Track" Background="#2C3035" CornerRadius="2"/><Border x:Name="PART_Indicator" Background="#C6D478" CornerRadius="2" HorizontalAlignment="Left"/></Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToolTip"><Border Background="#F5101214" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4" Padding="10,6"><ContentPresenter/></Border></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="b" Background="Transparent" CornerRadius="3" Padding="10,7" Margin="4,1"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="b" Property="Background" Value="#26FFFFFF"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#C6D478"/><Setter Property="Foreground" Value="#08090A"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Width="Auto" Height="Auto" Margin="0" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
            <ToggleButton.Template><ControlTemplate TargetType="ToggleButton">
              <Border x:Name="b" Background="#99000000" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4">
                <Path Data="M0,0 L5,5 L10,0" Stroke="#8C9198" StrokeThickness="1.6" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,13,0"/>
              </Border>
              <ControlTemplate.Triggers>
                <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/></Trigger>
                <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#C6D478"/></Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate></ToggleButton.Template>
          </ToggleButton>
          <ContentPresenter IsHitTestVisible="False" Margin="11,8,32,8" VerticalAlignment="Center" Content="{TemplateBinding SelectionBoxItem}"/>
          <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade" VerticalOffset="4">
            <Border Background="#F5101214" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4" Padding="0,4" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="250" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>

    <DataTemplate x:Key="ModRow">
      <Border Background="#14FFFFFF" CornerRadius="4" Padding="12,5" Margin="0,0,8,4">
        <DockPanel>
          <CheckBox x:Name="toggle" VerticalAlignment="Center" Margin="0,0,2,0"/>
          <Grid Width="32" Height="32" Margin="0,0,12,0" VerticalAlignment="Center">
            <Border CornerRadius="4" Background="#1FFFFFFF"/>
            <TextBlock x:Name="letter" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="16" FontWeight="SemiBold" Foreground="#8C9198"/>
            <Image x:Name="icon" RenderOptions.BitmapScalingMode="HighQuality"/>
          </Grid>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,0,0">
            <Button x:Name="main" Padding="13,4" FontSize="14"/>
            <Button x:Name="remove" Padding="13,4" FontSize="14" Margin="8,0,0,0" Content="Usuń"/>
          </StackPanel>
          <StackPanel VerticalAlignment="Center">
            <TextBlock TextTrimming="CharacterEllipsis"><Run x:Name="title" FontWeight="SemiBold"/><Run Text="   "/><Run x:Name="number" FontSize="13" Foreground="#8C9198"/></TextBlock>
            <TextBlock x:Name="text" FontSize="13" Foreground="#A3A9B0" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </DockPanel>
      </Border>
    </DataTemplate>
    <DataTemplate x:Key="ChangeRow">
      <DockPanel Margin="0,0,12,10">
        <Grid Width="30" Height="30" Margin="0,0,12,0" VerticalAlignment="Center">
          <Border CornerRadius="4" Background="#1FFFFFFF"/>
          <TextBlock x:Name="letter" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="15" FontWeight="SemiBold" Foreground="#8C9198"/>
          <Image x:Name="icon" RenderOptions.BitmapScalingMode="HighQuality"/>
        </Grid>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="title" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock FontSize="13" Foreground="#8C9198" TextTrimming="CharacterEllipsis"><Run x:Name="from"/><Run Text=" → "/><Run x:Name="to" Foreground="#C6D478"/></TextBlock>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
    <DataTemplate x:Key="FriendChip">
      <Border Background="#B3101214" BorderBrush="#26FFFFFF" BorderThickness="1" CornerRadius="4" Padding="9,4,10,5" Margin="0,6,6,0">
        <StackPanel Orientation="Horizontal">
          <Ellipse x:Name="dot" Width="7" Height="7" Fill="#C6D478" Margin="0,1,7,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="nick" FontSize="14" MaxWidth="150" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </Border>
    </DataTemplate>
    <DataTemplate x:Key="NewsRow">
      <StackPanel Margin="0,0,12,14">
        <TextBlock x:Name="title" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="text" FontSize="14" Foreground="#8C9198" LineHeight="19" TextWrapping="Wrap" Margin="0,2,0,0"/>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="ServerRow">
      <Button Height="42" Cursor="Hand" FocusVisualStyle="{StaticResource Focus}">
        <Button.Template><ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="Transparent" BorderBrush="#1FFFFFFF" BorderThickness="0,1,0,0"><ContentPresenter VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/></Trigger>
            <MultiTrigger><MultiTrigger.Conditions><Condition Property="IsEnabled" Value="False"/><Condition Property="Tag" Value="{x:Null}"/></MultiTrigger.Conditions><Setter TargetName="b" Property="Opacity" Value="0.4"/></MultiTrigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Button.Template>
        <DockPanel Width="230">
          <Ellipse x:Name="dot" Width="6" Height="6" Fill="#6B7178" Margin="0,1,10,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="side" DockPanel.Dock="Right" FontSize="14" Foreground="#B4BAC1" VerticalAlignment="Center" Margin="10,0,0,0"/>
          <TextBlock x:Name="ping" DockPanel.Dock="Right" FontSize="13" Foreground="#8C9198" VerticalAlignment="Center" Margin="10,0,0,0"/>
          <TextBlock x:Name="title" FontSize="16" FontWeight="SemiBold" Foreground="#ECEEF1" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
        </DockPanel>
      </Button>
    </DataTemplate>
    <DataTemplate x:Key="ServerForm">
      <StackPanel Margin="0,0,12,0">
        <StackPanel x:Name="saved" Margin="0,0,0,8"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition Width="1.3*"/></Grid.ColumnDefinitions>
          <StackPanel><TextBlock Text="Nazwa" FontSize="13" Foreground="#8C9198" Margin="0,0,0,4"/><TextBox x:Name="name" MaxLength="40"/></StackPanel>
          <StackPanel Grid.Column="2"><TextBlock Text="Adres serwera" FontSize="13" Foreground="#8C9198" Margin="0,0,0,4"/><TextBox x:Name="address" MaxLength="260"/></StackPanel>
        </Grid>
        <TextBlock x:Name="error" FontSize="13" Foreground="#F2A65A" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
        <StackPanel x:Name="known" Margin="0,14,0,0">
          <TextBlock Text="Albo wybierz z zapisanych w grze:" FontSize="13" Foreground="#8C9198"/>
          <WrapPanel x:Name="picks" Margin="0,2,0,0"/>
        </StackPanel>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="GroupForm">
      <StackPanel Margin="0,0,12,0">
        <TextBlock Text="Nazwa" FontSize="13" Foreground="#8C9198" Margin="0,0,0,4"/>
        <TextBox x:Name="name" MaxLength="24"/>
        <TextBlock Text="Konta w grupie" FontSize="13" Foreground="#8C9198" Margin="0,14,0,6"/>
        <WrapPanel x:Name="picks" MaxWidth="290" HorizontalAlignment="Left"/>
        <TextBlock x:Name="error" FontSize="13" Foreground="#F2A65A" TextWrapping="Wrap" Margin="0,4,0,0" Visibility="Collapsed"/>
        <Button x:Name="drop" Content="Usuń grupę" Padding="12,6" FontSize="13" HorizontalAlignment="Left" Margin="0,8,0,0"/>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="SavedServer">
      <DockPanel Margin="0,0,0,8">
        <Button x:Name="remove" DockPanel.Dock="Right" Padding="12,6" FontSize="13" Content="Usuń" Margin="12,0,0,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="title" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="text" FontSize="13" Foreground="#8C9198" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
    <DataTemplate x:Key="SlotTile">
      <Button Width="116" Height="60" Margin="8,6,0,0" Cursor="Hand" FocusVisualStyle="{StaticResource Focus}">
        <Button.Template><ControlTemplate TargetType="Button">
          <Grid x:Name="b">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4"/>
            <Border x:Name="hover" Background="#F01E2124" BorderBrush="#D5DAE0" BorderThickness="1" CornerRadius="4" Opacity="0"/>
            <ContentPresenter/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Trigger.EnterActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hover" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.12"/></Storyboard></BeginStoryboard></Trigger.EnterActions><Trigger.ExitActions><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetName="hover" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.2"/></Storyboard></BeginStoryboard></Trigger.ExitActions></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Button.Template>
        <Grid Width="114" Height="58">
          <TextBlock x:Name="number" FontSize="13" Foreground="#8C9198" Margin="10,4,0,0"/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,5,9,0">
            <Ellipse x:Name="dot" Width="6" Height="6" VerticalAlignment="Center" Margin="0,1,5,0"/>
            <TextBlock x:Name="state" FontSize="12"/>
          </StackPanel>
          <TextBlock x:Name="nick" FontSize="14" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" VerticalAlignment="Bottom" Margin="10,0,24,4"/>
          <TextBlock x:Name="use" FontSize="12" VerticalAlignment="Bottom" Margin="10,0,20,4"/>
          <Button x:Name="close" Width="22" Height="22" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,1,1" Cursor="Hand" ToolTip="Zamknij to konto" Visibility="Collapsed" FocusVisualStyle="{StaticResource Focus}">
            <Button.Template><ControlTemplate TargetType="Button">
              <Border Background="Transparent"><Path x:Name="x" Data="M0,0 L8,8 M8,0 L0,8" Stroke="#8C9198" StrokeThickness="1.4" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="x" Property="Stroke" Value="#E5736B"/></Trigger></ControlTemplate.Triggers>
            </ControlTemplate></Button.Template>
          </Button>
        </Grid>
      </Button>
    </DataTemplate>
    <DataTemplate x:Key="ShotCard">
      <StackPanel Width="250" Margin="0,0,12,16">
        <Button x:Name="open" Cursor="Hand" ToolTip="Otwórz" FocusVisualStyle="{StaticResource Focus}">
          <Button.Template><ControlTemplate TargetType="Button">
            <Border x:Name="b" Height="141" Background="#101214" BorderBrush="#30FFFFFF" BorderThickness="1"><ContentPresenter/></Border>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Button.Template>
          <Image x:Name="picture" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
        </Button>
        <DockPanel Margin="0,8,0,0">
          <Button x:Name="copy" DockPanel.Dock="Right" Padding="12,6" FontSize="13" Content="Kopiuj"/>
          <TextBlock x:Name="time" FontSize="13" Foreground="#B4BAC1" VerticalAlignment="Center"/>
        </DockPanel>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="SkinCard">
      <StackPanel Width="148" Margin="0,0,14,18">
        <Border Height="186" CornerRadius="5" BorderThickness="1" BorderBrush="#26FFFFFF" Background="#14FFFFFF"><ContentControl x:Name="view" Focusable="False" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <TextBlock x:Name="title" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="0,8,0,8"/>
        <DockPanel>
          <Button x:Name="remove" DockPanel.Dock="Right" Padding="9,6" FontSize="13" Content="&#x2715;" ToolTip="Usuń" Margin="6,0,0,0"/>
          <Button x:Name="wear" Padding="10,6" FontSize="13" Content="Załóż"/>
        </DockPanel>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="BackupRow">
      <DockPanel Margin="0,0,12,12">
        <Button x:Name="pick" DockPanel.Dock="Right" Padding="12,6" FontSize="13" Content="Przywróć" Margin="12,0,0,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="title" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="text" FontSize="13" Foreground="#8C9198" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
    <DataTemplate x:Key="ConsoleRow">
      <Button Margin="0,0,8,6" Padding="0" HorizontalContentAlignment="Stretch" ToolTip="Wpisz ponownie">
        <DockPanel Width="620" Margin="14,8">
          <TextBlock x:Name="time" Width="92" FontSize="13" Foreground="#8C9198" VerticalAlignment="Center"/>
          <TextBlock x:Name="kind" DockPanel.Dock="Right" FontSize="13" Foreground="#8C9198" VerticalAlignment="Center" Margin="12,0,0,0"/>
          <TextBlock x:Name="title" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
        </DockPanel>
      </Button>
    </DataTemplate>
    <DataTemplate x:Key="LauncherRow">
      <Button Margin="0,0,12,8" Padding="0">
        <DockPanel Width="334" Margin="14,10">
          <TextBlock DockPanel.Dock="Right" Text="&#x2192;" Foreground="#8C9198" VerticalAlignment="Center" Margin="10,0,0,0"/>
          <StackPanel>
            <TextBlock x:Name="title" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="text" FontSize="13" Foreground="#8C9198" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </DockPanel>
      </Button>
    </DataTemplate>
    <DataTemplate x:Key="MoveForm">
      <StackPanel Margin="0,0,12,0">
        <TextBlock Text="Profil" FontSize="13" Foreground="#8C9198" Margin="0,0,0,4"/>
        <ComboBox x:Name="from"/>
        <CheckBox x:Name="worlds" Margin="0,14,0,0"/>
        <CheckBox x:Name="mods" Margin="0,10,0,0"/>
        <CheckBox x:Name="packs" Margin="0,10,0,0"/>
        <CheckBox x:Name="servers" Margin="0,10,0,0"/>
        <CheckBox x:Name="options" Margin="0,10,0,0"/>
        <TextBlock x:Name="note" FontSize="13" Foreground="#F2A65A" TextWrapping="Wrap" Margin="0,12,0,0" Visibility="Collapsed"/>
      </StackPanel>
    </DataTemplate>
    <DataTemplate x:Key="ProfileRow">
      <Border x:Name="frame" CornerRadius="5" BorderThickness="1" BorderBrush="#26FFFFFF" Background="#14FFFFFF" Margin="0,0,8,8" Padding="16,13">
        <DockPanel>
          <Grid Width="50" Height="50" Margin="0,0,16,0">
            <Border CornerRadius="5" Background="#1FFFFFFF"/>
            <TextBlock x:Name="letter" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="23" FontWeight="SemiBold" Foreground="#8C9198"/>
            <Image x:Name="icon" RenderOptions.BitmapScalingMode="HighQuality"/>
          </Grid>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,0,0">
            <Button x:Name="main" Padding="15,8" FontSize="14"/>
            <Button x:Name="folder" Padding="13,8" FontSize="14" Margin="8,0,0,0" Content="Folder"/>
            <Button x:Name="export" Padding="13,8" FontSize="14" Margin="8,0,0,0" Content="Eksport" ToolTip="Zapisz mody profilu jako .mrpack"/>
            <Button x:Name="share" Padding="13,8" FontSize="14" Margin="8,0,0,0" Content="Kod" ToolTip="Skopiuj kod, z którego znajomy zrobi taki sam profil"/>
            <Button x:Name="remove" Padding="13,8" FontSize="14" Margin="8,0,0,0" Content="Usuń"/>
          </StackPanel>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="title" FontSize="18" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="text" FontSize="13.5" Foreground="#A3A9B0" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
          </StackPanel>
        </DockPanel>
      </Border>
    </DataTemplate>
  </Window.Resources>

  <Grid>
    <!-- pantera na całe okno: zdjęcie od razu, film po chwili -->
    <Grid x:Name="Scene" RenderTransformOrigin="0.5,0.5" IsHitTestVisible="False">
    <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="SceneZoom"/><TranslateTransform x:Name="SceneDrift"/><TranslateTransform x:Name="SceneLook"/></TransformGroup></Grid.RenderTransform>
    <Border x:Name="Hero"/>
    <MediaElement x:Name="Film" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center" LoadedBehavior="Manual" UnloadedBehavior="Close" IsMuted="True" Opacity="0" IsHitTestVisible="False"/>
    <!-- oczy na zdjęciu, we współrzędnych pantera.jpg (1920x1080); skalę ustawia kod, bo na małym ekranie okno jest węższe -->
    <Canvas x:Name="Eyes" IsHitTestVisible="False" Visibility="Collapsed">
      <Canvas x:Name="EyesPhoto">
        <Canvas x:Name="EyesFrames"/>
        <Image x:Name="EyesDark" Width="1920" Height="1080" Stretch="Fill" Opacity="0"/>
        <Canvas x:Name="EyesGlow">
          <Canvas.Resources><RadialGradientBrush x:Key="glow"><GradientStop Color="#70C6D478" Offset="0"/><GradientStop Color="#2CC6D478" Offset="0.35"/><GradientStop Color="#00C6D478" Offset="1"/></RadialGradientBrush></Canvas.Resources>
          <Ellipse Canvas.Left="891" Canvas.Top="296" Width="380" Height="380" Fill="{StaticResource glow}"/>
          <Ellipse Canvas.Left="1213" Canvas.Top="302" Width="380" Height="380" Fill="{StaticResource glow}"/>
        </Canvas>
      </Canvas>
    </Canvas>
    </Grid>
    <Rectangle Width="640" HorizontalAlignment="Left" IsHitTestVisible="False">
      <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
        <GradientStop Color="#F2050607" Offset="0"/><GradientStop Color="#B8050607" Offset="0.45"/><GradientStop Color="#00050607" Offset="1"/>
      </LinearGradientBrush></Rectangle.Fill>
    </Rectangle>
    <Rectangle Height="260" VerticalAlignment="Bottom" IsHitTestVisible="False">
      <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#00050607" Offset="0"/><GradientStop Color="#F5050607" Offset="0.85"/></LinearGradientBrush></Rectangle.Fill>
    </Rectangle>
    <Rectangle x:Name="Shade" Fill="#73050607" IsHitTestVisible="False" Visibility="Collapsed"/>

    <Border x:Name="TitleBar" Height="76" VerticalAlignment="Top">
      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#CC050607" Offset="0"/><GradientStop Color="#00050607" Offset="1"/></LinearGradientBrush></Border.Background>
      <DockPanel Margin="32,0,18,0">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="Camera" Style="{StaticResource Plain}" Margin="0,0,6,0" ToolTip="Wyłącz animację tła">
            <Canvas Width="22" Height="16">
              <Path Data="M1.5,4 Q1.5,2 3.5,2 L12.5,2 Q14.5,2 14.5,4 L14.5,12 Q14.5,14 12.5,14 L3.5,14 Q1.5,14 1.5,12 Z M14.5,7 L20.5,3.5 L20.5,12.5 L14.5,9" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.5" StrokeLineJoin="Round"/>
              <Path x:Name="CameraOff" Data="M2,16 L19,0" Stroke="#C6D478" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Visibility="Collapsed"/>
            </Canvas>
          </Button>
          <Button x:Name="Min" Style="{StaticResource Plain}" Content="&#x2013;" ToolTip="Minimalizuj"/>
          <Button x:Name="Close" Style="{StaticResource Plain}" Content="&#x2715;" ToolTip="Zamknij"/>
        </StackPanel>
        <Image x:Name="Logo" Width="44" Height="44" Margin="0,0,20,0" IsHitTestVisible="False" RenderOptions.BitmapScalingMode="HighQuality"/>
        <Grid VerticalAlignment="Center" HorizontalAlignment="Left">
          <StackPanel Orientation="Horizontal">
            <RadioButton x:Name="NavPlay" Style="{StaticResource Nav}" Tag="top" Content="Start" IsChecked="True"/>
            <RadioButton x:Name="NavProfiles" Style="{StaticResource Nav}" Tag="top" Content="Profile"/>
            <RadioButton x:Name="NavMods" Style="{StaticResource Nav}" Tag="top" Content="Mody"/>
            <RadioButton x:Name="NavShots" Style="{StaticResource Nav}" Tag="top" Content="Zrzuty"/>
            <RadioButton x:Name="NavSkins" Style="{StaticResource Nav}" Tag="top" Content="Skiny"/>
            <RadioButton x:Name="NavConsole" Style="{StaticResource Nav}" Tag="top" Content="Konsola"/>
            <RadioButton x:Name="NavSettings" Style="{StaticResource Nav}" Tag="top" Content="Ustawienia"/>
            <RadioButton x:Name="NavRepair" Style="{StaticResource Nav}" Tag="top" Content="Naprawa"/>
          </StackPanel>
          <Rectangle x:Name="NavLamp" Width="1" Height="2" Fill="#C6D478" HorizontalAlignment="Left" VerticalAlignment="Bottom" IsHitTestVisible="False" Visibility="Hidden"/>
        </Grid>
      </DockPanel>
    </Border>

    <Grid x:Name="Body" Margin="36,88,36,118">
      <StackPanel x:Name="PagePlay" VerticalAlignment="Bottom" HorizontalAlignment="Left" Width="450">
        <Border CacheMode="{StaticResource Still}">
          <TextBlock Text="Black&#x0a;Panther" FontWeight="SemiBold" FontSize="86" LineHeight="78" LineStackingStrategy="BlockLineHeight" Margin="-4,0,0,0">
            <TextBlock.Foreground><LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#FFFFFF" Offset="0.08"/><GradientStop Color="#9BA1A9" Offset="0.46"/><GradientStop Color="#F1F3F5" Offset="0.56"/><GradientStop Color="#6D737B" Offset="0.98"/>
            </LinearGradientBrush></TextBlock.Foreground>
            <TextBlock.Effect><DropShadowEffect Color="#000000" BlurRadius="30" ShadowDepth="4" Direction="270" Opacity="0.95"/></TextBlock.Effect>
          </TextBlock>
        </Border>
        <TextBlock x:Name="LoginState" TextWrapping="Wrap" FontSize="14" Margin="0,22,0,0"/>
        <TextBlock x:Name="LoginHelp" TextWrapping="Wrap" Margin="0,4,0,0" FontSize="14" LineHeight="20" Foreground="#8C9198" MaxWidth="400" HorizontalAlignment="Left"/>
        <TextBlock x:Name="PlayTimeRow" FontSize="14" Margin="0,14,0,0"><Hyperlink x:Name="PlayTime" Foreground="#B4BAC1" TextDecorations="{x:Null}" ToolTip="Pokaż czas gry na każdym profilu"><Run x:Name="PlayTimeText"/></Hyperlink></TextBlock>
        <TextBlock x:Name="SessionRow" FontSize="14" Margin="0,8,0,0" Visibility="Collapsed"><Hyperlink x:Name="Session" Foreground="#B4BAC1" TextDecorations="{x:Null}">Podsumowanie sesji</Hyperlink></TextBlock>
        <StackPanel x:Name="Friends" Margin="0,14,0,0" Visibility="Collapsed">
          <TextBlock x:Name="FriendsTitle" FontSize="14" Foreground="#8C9198" TextWrapping="Wrap"/>
          <WrapPanel x:Name="FriendsList" Margin="0,2,0,0"/>
        </StackPanel>
        <TextBlock x:Name="News" TextWrapping="Wrap" Margin="0,12,0,0" FontSize="14" Foreground="#C6D478" Visibility="Collapsed"/>
      </StackPanel>

      <!-- serwery nad przyciskiem Graj, bez ramki; cień pod spodem tylko dla czytelności -->
      <Grid x:Name="Servers" HorizontalAlignment="Right" VerticalAlignment="Bottom" Width="230" Visibility="Collapsed">
        <Rectangle Margin="-130,-50,-36,-30" IsHitTestVisible="False">
          <Rectangle.Fill><RadialGradientBrush Center="0.62,0.55" GradientOrigin="0.62,0.55" RadiusX="0.6" RadiusY="0.6"><GradientStop Color="#C0050607" Offset="0"/><GradientStop Color="#80050607" Offset="0.6"/><GradientStop Color="#00050607" Offset="1"/></RadialGradientBrush></Rectangle.Fill>
        </Rectangle>
        <StackPanel>
          <DockPanel Margin="0,0,0,6">
            <TextBlock DockPanel.Dock="Right" FontSize="13"><Hyperlink x:Name="EditServers" Foreground="#B4BAC1" TextDecorations="{x:Null}"><Run x:Name="EditServersText" Text="Dodaj"/></Hyperlink></TextBlock>
            <TextBlock x:Name="ServerChartPart" DockPanel.Dock="Right" FontSize="13" Margin="0,0,12,0" Visibility="Collapsed"><Hyperlink x:Name="ServerChart" Foreground="#B4BAC1" TextDecorations="{x:Null}">Wykres</Hyperlink></TextBlock>
            <TextBlock Text="Serwery" FontSize="13" Foreground="#A3A9B0"/>
          </DockPanel>
          <TextBlock x:Name="ServersEmpty" Text="Dodaj ulubiony serwer, a wejdziesz na niego jednym kliknięciem." FontSize="13" Foreground="#8C9198" TextWrapping="Wrap" LineHeight="18"/>
          <ScrollViewer MaxHeight="126" VerticalScrollBarVisibility="Hidden" Focusable="False"><StackPanel x:Name="ServerList"/></ScrollViewer>
        </StackPanel>
      </Grid>

      <!-- kafelki i kolejka multikont nad przyciskiem, w miejscu serwerów -->
      <StackPanel x:Name="QueueBox" HorizontalAlignment="Right" VerticalAlignment="Bottom" Width="496" Visibility="Collapsed">
        <DockPanel Margin="8,0,0,2">
          <ToggleButton x:Name="Eco" DockPanel.Dock="Right" Width="NaN" Margin="0" VerticalAlignment="Top" ToolTip="Konta w tle nic nie rysują, a dalej grają i kopią. Najedź na okno konta myszą, żeby je zobaczyć."><TextBlock Text="Tryb oszczędny" Margin="12,0"/></ToggleButton>
          <WrapPanel x:Name="GroupRow"/>
        </DockPanel>
        <UniformGrid x:Name="SlotTiles" Columns="4"/>
        <DockPanel Margin="0,14,0,0">
          <Grid DockPanel.Dock="Right" Width="230">
            <Grid x:Name="QueuePick">
              <Button x:Name="QueueLess" Content="&#x2212;" Width="52" HorizontalAlignment="Left" ToolTip="Mniej"/>
              <TextBlock x:Name="QueueCount" Text="1" FontSize="24" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              <Button x:Name="QueueMore" Content="+" Width="52" HorizontalAlignment="Right" ToolTip="Więcej"/>
            </Grid>
            <Button x:Name="QueueStop" Content="Zatrzymaj kolejkę" Visibility="Collapsed"/>
          </Grid>
          <TextBlock x:Name="QueueText" Text="Ile kont włączyć?" FontSize="14" Foreground="#B4BAC1" TextAlignment="Right" VerticalAlignment="Center" Margin="0,0,16,0"/>
        </DockPanel>
      </StackPanel>

      <Border x:Name="Sheet" HorizontalAlignment="Left" Width="860" Background="#D9060708" BorderBrush="#26FFFFFF" BorderThickness="1" CornerRadius="6" Padding="24,20" Visibility="Collapsed">
        <Grid>
          <DockPanel x:Name="PageProfiles" Visibility="Collapsed">
            <DockPanel DockPanel.Dock="Top" Margin="0,0,8,14" LastChildFill="False">
              <StackPanel>
                <TextBlock Text="Profile" FontWeight="SemiBold" FontSize="24"/>
                <TextBlock Text="Każdy ma własną wersję gry, mody, światy i ustawienia." FontSize="14" Foreground="#8C9198" MaxWidth="250" TextWrapping="Wrap"/>
              </StackPanel>
              <Button x:Name="AddProfile" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Nowy profil" VerticalAlignment="Center"/>
              <Button x:Name="AddTiers" DockPanel.Dock="Right" Content="Profil Tiery" VerticalAlignment="Center" Margin="0,0,10,0" ToolTip="Do testów i dueli: bez autoclickera, kopacza i farmienia"/>
              <Button x:Name="MoveIn" DockPanel.Dock="Right" Content="Przenieś z innego launchera" VerticalAlignment="Center" Margin="0,0,10,0"/>
            </DockPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="ProfileList"/></ScrollViewer>
          </DockPanel>

          <DockPanel x:Name="PageNew" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="-14,-8,0,12">
              <RadioButton x:Name="NewCustom" Style="{StaticResource Nav}" GroupName="new" Content="Własny profil" IsChecked="True"/>
              <RadioButton x:Name="NewPack" Style="{StaticResource Nav}" GroupName="new" Content="Modpack z Modrinth"/>
              <RadioButton x:Name="NewCurse" Style="{StaticResource Nav}" GroupName="new" Content="Z CurseForge" Visibility="Collapsed"/>
              <RadioButton x:Name="NewFile" Style="{StaticResource Nav}" GroupName="new" Content="Z pliku lub kodu"/>
            </StackPanel>
            <Grid>
              <DockPanel x:Name="PackSearch" Visibility="Collapsed">
                <TextBox x:Name="PackQuery" DockPanel.Dock="Top" Margin="0,0,8,12" Tag="Szukaj modpacka"/>
                <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PackList"/></ScrollViewer>
              </DockPanel>
              <StackPanel x:Name="FilePick" Visibility="Collapsed" VerticalAlignment="Center" HorizontalAlignment="Center">
                <TextBlock x:Name="FileText" Text="Plik .mrpack to modpack zapisany z Modrinth albo z innego launchera." Foreground="#A3A9B0" Margin="0,0,0,16"/>
                <Button x:Name="ChooseFile" Style="{StaticResource Primary}" Content="Wybierz plik" HorizontalAlignment="Center"/>
                <TextBlock Text="Albo wklej kod profilu od znajomego" Foreground="#A3A9B0" Margin="0,30,0,8"/>
                <DockPanel Width="440">
                  <Button x:Name="ReadCode" DockPanel.Dock="Right" Content="Wczytaj kod" Margin="10,0,0,0"/>
                  <TextBox x:Name="CodeText" MaxLength="9000"/>
                </DockPanel>
              </StackPanel>
              <DockPanel x:Name="NewForm" Margin="0,0,8,0">
                <Border x:Name="Banner" DockPanel.Dock="Top" Height="84" CornerRadius="5" Margin="0,0,0,14">
                  <Border CornerRadius="5" Padding="20,0">
                    <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#F2050607" Offset="0"/><GradientStop Color="#99050607" Offset="0.5"/><GradientStop Color="#00050607" Offset="0.85"/></LinearGradientBrush></Border.Background>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock x:Name="BannerTitle" FontSize="28" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                      <TextBlock x:Name="BannerText" FontSize="14" Foreground="#B4BAC1" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                  </Border>
                </Border>
                <DockPanel DockPanel.Dock="Bottom" LastChildFill="False">
                  <Button x:Name="Create" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Utwórz profil"/>
                  <Button x:Name="CancelNew" DockPanel.Dock="Right" Content="Anuluj" Margin="0,0,10,0"/>
                </DockPanel>
                <StackPanel>
                  <DockPanel Margin="0,0,0,8"><TextBlock Text="Nazwa" Width="130" VerticalAlignment="Center"/><TextBox x:Name="NewName" MaxLength="48"/></DockPanel>
                  <DockPanel x:Name="VersionRow" Margin="0,0,0,8"><TextBlock x:Name="VersionLabel" Text="Wersja gry" Width="130" VerticalAlignment="Center"/><ComboBox x:Name="NewVersion"/></DockPanel>
                  <DockPanel x:Name="LoaderRow" Margin="0,0,0,8"><TextBlock Text="Mod loader" Width="130" VerticalAlignment="Center"/><ComboBox x:Name="NewLoader"/></DockPanel>
                  <DockPanel Margin="0,4,0,8"><TextBlock Text="Pamięć RAM" Width="130" VerticalAlignment="Center"/><TextBlock x:Name="NewRamText" DockPanel.Dock="Right" Width="80" TextAlignment="Right" VerticalAlignment="Center"/>
                    <Slider x:Name="NewRam" Minimum="2048" Maximum="16384" TickFrequency="256" IsSnapToTickEnabled="True" SmallChange="256" LargeChange="1024"/></DockPanel>
                  <CheckBox x:Name="NewClient" Content="Dodaj mody Black Panther Client (radar, HUD, tła)" Margin="0,4,0,0"/>
                  <CheckBox x:Name="NewFps" Content="Dodaj mody na więcej FPS (Sodium, Lithium i inne)" Margin="0,4,0,0"/>
                  <TextBlock x:Name="NewNote" TextWrapping="Wrap" FontSize="14" Foreground="#8C9198" Margin="0,4,0,0"/>
                </StackPanel>
              </DockPanel>
            </Grid>
          </DockPanel>

          <DockPanel x:Name="PageMods" Visibility="Collapsed">
            <StackPanel x:Name="KindRow" DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,6">
              <RadioButton x:Name="KindMod" Style="{StaticResource Chip}" GroupName="kind" Content="Mody" Tag="mod" IsChecked="True"/>
              <RadioButton x:Name="KindPack" Style="{StaticResource Chip}" GroupName="kind" Content="Paczki zasobów" Tag="resourcepack"/>
              <RadioButton x:Name="KindShader" Style="{StaticResource Chip}" GroupName="kind" Content="Shadery" Tag="shader"/>
            </StackPanel>
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="-14,-4,0,10">
              <RadioButton x:Name="TabUser" Style="{StaticResource Nav}" GroupName="mods" Content="Twoje mody" IsChecked="True"/>
              <RadioButton x:Name="TabBuiltIn" Style="{StaticResource Nav}" GroupName="mods" Content="Mody Black Panther Client"/>
              <RadioButton x:Name="TabSearch" Style="{StaticResource Nav}" GroupName="mods" Content="Dodaj z Modrinth"/>
            </StackPanel>
            <DockPanel x:Name="ModBar" DockPanel.Dock="Top" Margin="0,0,8,12">
              <Button x:Name="UpdateAll" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Aktualizuj wszystkie" Padding="16,8" Margin="14,0,0,0"/>
              <TextBlock x:Name="ModBarText" VerticalAlignment="Center" TextWrapping="Wrap" FontSize="14" Foreground="#B4BAC1"/>
            </DockPanel>
            <TextBox x:Name="ModQuery" DockPanel.Dock="Top" Margin="0,0,8,12" Tag="Szukaj na Modrinth" Visibility="Collapsed"/>
            <DockPanel x:Name="ModButtons" DockPanel.Dock="Bottom" LastChildFill="False" Margin="0,14,8,0">
              <Button x:Name="CheckMods" DockPanel.Dock="Right" Content="Sprawdź wersje"/>
              <Button x:Name="AddMods" DockPanel.Dock="Right" Content="Dodaj z pliku" Margin="0,0,10,0"/>
              <Button x:Name="OpenFolder" Content="Otwórz folder"/>
            </DockPanel>
            <ScrollViewer x:Name="ModScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="ModList"/></ScrollViewer>
          </DockPanel>

          <DockPanel x:Name="PageShots" Visibility="Collapsed">
            <DockPanel DockPanel.Dock="Top" Margin="0,0,8,14" LastChildFill="False">
              <StackPanel>
                <TextBlock Text="Zrzuty ekranu" FontWeight="SemiBold" FontSize="24"/>
                <TextBlock x:Name="ShotsText" FontSize="14" Foreground="#8C9198"/>
              </StackPanel>
              <Button x:Name="OpenShots" DockPanel.Dock="Right" Content="Otwórz folder" VerticalAlignment="Center"/>
            </DockPanel>
            <ScrollViewer x:Name="ShotScroll" VerticalScrollBarVisibility="Auto"><StackPanel>
              <WrapPanel x:Name="ShotList"/>
              <Button x:Name="MoreShots" Content="Pokaż starsze" HorizontalAlignment="Center" Margin="0,6,0,6" Visibility="Collapsed"/>
            </StackPanel></ScrollViewer>
          </DockPanel>

          <DockPanel x:Name="PageSkins" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Margin="0,0,8,14">
              <TextBlock Text="Skiny" FontWeight="SemiBold" FontSize="24"/>
              <TextBlock Text="Zapisz tu swoje skiny. Wybrany założy sama gra, na koncie, na którym w niej jesteś." FontSize="14" Foreground="#8C9198" TextWrapping="Wrap"/>
              <DockPanel Margin="0,14,0,0">
                <Button x:Name="SkinFile" DockPanel.Dock="Right" Content="Dodaj z pliku" Margin="10,0,0,0"/>
                <Button x:Name="SkinAdd" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Zapisz skin gracza" Margin="10,0,0,0"/>
                <TextBox x:Name="SkinNick" MaxLength="16" Tag="Nick gracza"/>
              </DockPanel>
              <TextBlock x:Name="SkinNote" FontSize="14" Foreground="#C6D478" TextWrapping="Wrap" Margin="0,10,0,0" Visibility="Collapsed"/>
            </StackPanel>
            <ScrollViewer x:Name="SkinScroll" VerticalScrollBarVisibility="Auto"><WrapPanel x:Name="SkinList"/></ScrollViewer>
          </DockPanel>

          <DockPanel x:Name="PageSettings" Visibility="Collapsed">
            <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0" LastChildFill="False">
              <Button x:Name="Save" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Zapisz ustawienia"/>
            </DockPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Margin="0,0,14,0">
            <DockPanel x:Name="FpsPart" Margin="0,0,0,18">
              <Button x:Name="FpsUndo" DockPanel.Dock="Right" Content="Cofnij" VerticalAlignment="Center" Margin="16,0,0,0"/>
              <Button x:Name="FpsBoost" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Zwiększ FPS" VerticalAlignment="Center" Margin="16,0,0,0"/>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Więcej FPS" FontSize="17" FontWeight="SemiBold"/>
                <TextBlock x:Name="FpsText" FontSize="14" Foreground="#8C9198" TextWrapping="Wrap"/>
              </StackPanel>
            </DockPanel>
            <TextBlock x:Name="RamText" Margin="0,0,0,4" TextTrimming="CharacterEllipsis"/>
            <Slider x:Name="Ram" Minimum="2048" Maximum="16384" TickFrequency="256" IsSnapToTickEnabled="True" SmallChange="256" LargeChange="1024"/>
            <DockPanel Margin="0,14,0,0" LastChildFill="False">
              <StackPanel>
                <TextBlock Text="Rozdzielczość okna gry" Margin="0,0,0,6"/>
                <StackPanel Orientation="Horizontal">
                  <TextBox x:Name="Width" Width="100"/><TextBlock Text="×" Margin="12,8"/><TextBox x:Name="Height" Width="100"/>
                </StackPanel>
              </StackPanel>
              <StackPanel DockPanel.Dock="Right">
                <TextBlock Text="Launcher pod ręką" Margin="0,0,0,6"/>
                <Button x:Name="Shortcut" Content="Skrót na pulpicie i w menu Start" Padding="16,8"/>
              </StackPanel>
            </DockPanel>
            <TextBlock Text="Język launchera i gry" Margin="0,14,0,6"/>
            <ComboBox x:Name="Lang" Width="230" HorizontalAlignment="Left"/>
            <TextBlock Text="Kolor launchera" Margin="0,14,0,6"/>
            <ComboBox x:Name="Color" Width="230" HorizontalAlignment="Left"/>
            <TextBlock Text="Argumenty JVM" Margin="0,14,0,6"/>
            <TextBox x:Name="Jvm"/>
            <TextBlock Text="Komenda przed uruchomieniem" Margin="0,14,0,6"/>
            <TextBox x:Name="PreLaunch"/>
            <StackPanel x:Name="GridBox" Margin="0,16,0,0">
              <CheckBox x:Name="OneWindow" Content="Łącz wybrane konta w jednym oknie"/>
              <WrapPanel x:Name="GridPick" Margin="0,8,-6,0"/>
              <CheckBox x:Name="Revive" Content="Włączaj od nowa konta, które się wywalą albo zawieszą" Margin="0,12,0,0"/>
            </StackPanel>
            <StackPanel x:Name="WebhookBox" Margin="0,18,0,0">
              <TextBlock Text="Powiadomienia na Discordzie (adres webhooka)" Margin="0,0,0,6"/>
              <DockPanel>
                <Button x:Name="WebhookTest" DockPanel.Dock="Right" Content="Wyślij próbę" Padding="16,8" Margin="10,0,0,0"/>
                <TextBox x:Name="Webhook" MaxLength="300"/>
              </DockPanel>
              <TextBlock Text="Launcher napisze na Twoim kanale, gdy konto wypadnie z serwera. Musi być wtedy otwarty." FontSize="14" Foreground="#8C9198" TextWrapping="Wrap" Margin="0,4,0,0"/>
            </StackPanel>
            <CheckBox x:Name="Gpu" Content="Preferuj dedykowaną kartę graficzną" Margin="0,18,0,0"/>
            <CheckBox x:Name="Discord" Content="Pokazuj na Discordzie, że grasz" Margin="0,12,0,0"/>
            <TextBlock Text="Na własną odpowiedzialność" FontSize="17" FontWeight="SemiBold" Margin="0,22,0,0"/>
            <TextBlock Text="Te funkcje są na wielu serwerach zabronione. Włączasz je sam i sam odpowiadasz za skutki, np. bana." FontSize="14" Foreground="#8C9198" TextWrapping="Wrap" Margin="0,0,0,10"/>
            <CheckBox x:Name="RiskConsole" Content="Konsola wszystkich kont"/>
            <CheckBox x:Name="RiskFarm" Content="Farmienie" Margin="0,12,0,0"/>
            <CheckBox x:Name="RiskClicker" Content="Autoclicker" Margin="0,12,0,4"/>
            </StackPanel></ScrollViewer>
          </DockPanel>

          <DockPanel x:Name="PageConsole" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Margin="0,0,8,0">
              <TextBlock Text="Konsola kont" FontWeight="SemiBold" FontSize="24"/>
              <WrapPanel x:Name="ConsoleGroups" Margin="0,8,0,2"/>
              <StackPanel x:Name="ConsolePart">
              <TextBlock x:Name="ConsoleHint" FontSize="14" Foreground="#8C9198" TextWrapping="Wrap" Margin="0,0,0,10"/>
              <TextBox x:Name="ConsoleText" MaxLength="256"/>
              <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                <Button x:Name="ConsoleSend" Style="{StaticResource Primary}" Content="Wyślij"/>
                <Button x:Name="ConsoleJoin" Content="Wejdź na serwer" Margin="10,0,0,0" ToolTip="Konta, które są już na serwerze, zostają tam, gdzie są."/>
                <Button x:Name="ConsoleQuit" Content="Wyjdź z serwera" Margin="10,0,0,0" ToolTip="Wszystkie konta naraz wychodzą do menu gry."/>
              </StackPanel>
              <TextBlock x:Name="ConsoleNote" FontSize="14" Foreground="#C6D478" TextWrapping="Wrap" Margin="0,6,0,0"/>
              </StackPanel>
              <StackPanel x:Name="FarmPart">
              <TextBlock Text="Farmienie" FontSize="17" FontWeight="SemiBold" Margin="0,8,0,0"/>
              <TextBlock x:Name="FarmHint" FontSize="14" Foreground="#8C9198" TextWrapping="Wrap" Margin="0,0,0,8"/>
              <StackPanel x:Name="FarmBox" Orientation="Horizontal">
                <TextBox x:Name="FarmPlant" Text="nether_wart" Width="220" MaxLength="40" VerticalAlignment="Center"/>
                <Button x:Name="FarmStart" Content="Zbieraj i sadź" Margin="10,0,0,0"/>
                <Button x:Name="FarmStop" Content="Zatrzymaj" Margin="10,0,0,0"/>
              </StackPanel>
              <TextBlock x:Name="FarmNote" FontSize="14" Foreground="#C6D478" TextWrapping="Wrap" Margin="0,8,0,0"/>
              </StackPanel>
              <DockPanel x:Name="HistoryPart" Margin="0,14,0,8">
                <TextBlock DockPanel.Dock="Right" FontSize="13" VerticalAlignment="Bottom"><Hyperlink x:Name="ConsoleClear" Foreground="#B4BAC1" TextDecorations="{x:Null}">Wyczyść</Hyperlink></TextBlock>
                <TextBlock Text="Historia" FontSize="17" FontWeight="SemiBold"/>
              </DockPanel>
            </StackPanel>
            <ScrollViewer x:Name="HistoryScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="ConsoleHistory"/></ScrollViewer>
          </DockPanel>

          <StackPanel x:Name="PageRepair" Visibility="Collapsed">
            <TextBlock Text="Co naprawić?" FontWeight="SemiBold" FontSize="24"/>
            <TextBlock x:Name="RepairText" FontSize="14" Foreground="#8C9198" Margin="0,0,0,12"/>
            <CheckBox x:Name="FixGame" Content="Sprawdź i pobierz ponownie pliki Minecrafta" Margin="0,9"/>
            <CheckBox x:Name="FixMods" Content="Zainstaluj ponownie mody Black Panther Client" Margin="0,9"/>
            <CheckBox x:Name="FixOptions" Content="Zresetuj ustawienia gry (powstanie kopia)" Margin="0,9"/>
            <CheckBox x:Name="FixTemp" Content="Usuń pliki tymczasowe i logi" Margin="0,9"/>
            <CheckBox x:Name="FixPacks" Content="Wyłącz paczki zasobów" Margin="0,9"/>
            <StackPanel Orientation="Horizontal" Margin="0,24,0,0">
              <Button x:Name="Repair" Style="{StaticResource Primary}" Content="Napraw"/>
              <Button x:Name="Logs" Content="Kopiuj logi" Margin="10,0,0,0"/>
              <Button x:Name="Report" Content="Coś nie działa" Margin="10,0,0,0" ToolTip="Skopiuj raport do wysłania nam"/>
              <Button x:Name="Explain" Content="Wyjaśnij ostatni crash" Margin="10,0,0,0"/>
              <Button x:Name="ShowNews" Content="Co nowego" Margin="10,0,0,0"/>
            </StackPanel>
            <DockPanel x:Name="BackupPart" Margin="0,24,0,0">
              <Button x:Name="Restore" DockPanel.Dock="Right" Content="Przywróć" VerticalAlignment="Center" Margin="10,0,0,0"/>
              <Button x:Name="Backup" DockPanel.Dock="Right" Content="Zrób kopię" VerticalAlignment="Center" Margin="16,0,0,0"/>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Kopia zapasowa" FontSize="17" FontWeight="SemiBold"/>
                <TextBlock Text="Światy i ustawienia tego profilu w jednym pliku, bez zapisanych kont." FontSize="14" Foreground="#8C9198" TextWrapping="Wrap"/>
              </StackPanel>
            </DockPanel>
          </StackPanel>
        </Grid>
      </Border>
    </Grid>

    <DockPanel x:Name="Bottom" VerticalAlignment="Bottom" Margin="36,0,36,30">
      <Grid DockPanel.Dock="Right">
        <Border CacheMode="{StaticResource Still}" IsHitTestVisible="False"><Border Background="#101214" CornerRadius="4" Margin="1">
          <Border.Effect><DropShadowEffect Color="#C6D478" BlurRadius="38" ShadowDepth="0" Opacity="0.28"/></Border.Effect>
        </Border></Border>
        <Button x:Name="Play" Style="{StaticResource Primary}" Content="Graj" Tag="claws" Width="230" Height="64" FontSize="27"/>
        <Button x:Name="Cancel" Content="Anuluj" Width="230" Height="64" FontSize="20" Visibility="Collapsed"/>
      </Grid>
      <Button x:Name="PickProfile" DockPanel.Dock="Right" Width="230" Height="64" Margin="0,0,14,0" Padding="16,0" ToolTip="Zmień profil">
        <StackPanel Width="196">
          <TextBlock x:Name="PickName" FontSize="17" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="PickText" FontSize="13" Foreground="#8C9198" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </Button>
      <StackPanel VerticalAlignment="Center" Margin="0,0,40,0">
        <TextBlock x:Name="Status" Text="Gotowe do startu" Foreground="#B4BAC1" FontSize="14" MaxHeight="40" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"/>
        <Grid Height="4" Margin="0,10,0,0"><ProgressBar x:Name="Progress" Visibility="Collapsed"/></Grid>
      </StackPanel>
    </DockPanel>

    <Border x:Name="Toast" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,84,36,0" MaxWidth="380" Background="#F5101214" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="6" Padding="14,12" Visibility="Collapsed" Cursor="Hand">
      <DockPanel>
        <Image x:Name="ToastLogo" Width="30" Height="30" Margin="0,0,12,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
        <TextBlock x:Name="ToastText" FontSize="14" TextWrapping="Wrap" VerticalAlignment="Center"/>
      </DockPanel>
    </Border>

    <Grid x:Name="Dialog" Background="#C7050607" Visibility="Collapsed" Focusable="True" FocusVisualStyle="{x:Null}" KeyboardNavigation.TabNavigation="Cycle" KeyboardNavigation.DirectionalNavigation="Cycle">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,22,18,0">
        <Button x:Name="DialogMin" Style="{StaticResource Plain}" Content="&#x2013;" ToolTip="Minimalizuj" IsTabStop="False"/>
        <Button x:Name="DialogClose" Style="{StaticResource Plain}" Content="&#x2715;" ToolTip="Zamknij launcher" IsTabStop="False"/>
      </StackPanel>
      <Border x:Name="DialogBox" Width="500" HorizontalAlignment="Center" VerticalAlignment="Center" Background="#0E1012" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="8" Padding="28,26,28,24">
        <DockPanel>
          <Image x:Name="DialogLogo" Width="46" Height="46" Margin="0,0,20,0" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel>
            <TextBlock x:Name="DialogTitle" FontSize="22" FontWeight="SemiBold" TextWrapping="Wrap" MinHeight="30"/>
            <TextBlock x:Name="DialogText" Foreground="#B4BAC1" LineHeight="21" TextWrapping="Wrap" MaxHeight="300" TextTrimming="CharacterEllipsis" Margin="0,8,0,0"/>
            <ScrollViewer x:Name="DialogScroll" MaxHeight="250" VerticalScrollBarVisibility="Auto" Margin="0,18,0,0" Focusable="False"><StackPanel x:Name="DialogList"/></ScrollViewer>
            <StackPanel x:Name="DialogWork" Margin="0,18,0,2">
              <ProgressBar Height="6" Value="{Binding Value, ElementName=Progress, Mode=OneWay}"/>
              <TextBlock Text="{Binding Text, ElementName=Status}" Foreground="#8C9198" FontSize="14" TextWrapping="Wrap" Margin="0,10,0,0"/>
            </StackPanel>
            <StackPanel x:Name="DialogButtons" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
              <Button x:Name="DialogNo" Margin="0,0,10,0"/>
              <Button x:Name="DialogYes" Style="{StaticResource Primary}" MinWidth="104"/>
            </StackPanel>
          </StackPanel>
        </DockPanel>
      </Border>
    </Grid>
    <!-- maska składana z płytek przy starcie -->
    <Grid x:Name="Mask" Background="#060708" IsHitTestVisible="False" Visibility="Collapsed" RenderTransformOrigin="0.5,0.47">
      <Grid.RenderTransform><ScaleTransform x:Name="MaskZoom"/></Grid.RenderTransform>
      <Viewbox Width="330" Height="330"><Canvas x:Name="MaskPlates" Width="512" Height="512">
        <Canvas.Resources><LinearGradientBrush x:Key="plate" MappingMode="Absolute" StartPoint="0,60" EndPoint="0,460"><GradientStop Color="#9A72F0" Offset="0"/><GradientStop Color="#7A4FD6" Offset="0.45"/><GradientStop Color="#43248A" Offset="1"/></LinearGradientBrush></Canvas.Resources>
        <Path x:Name="MaskEyes" Opacity="0" Fill="#F3ECFF" Data="M140 222 L196 246 L226 284 L182 276 L154 254 Z M372 222 L316 246 L286 284 L330 276 L358 254 Z"><Path.Effect><DropShadowEffect Color="#A783FF" BlurRadius="46" ShadowDepth="0"/></Path.Effect></Path>
      </Canvas></Viewbox>
    </Grid>
  </Grid>
</Window>
'@

if (-not $lime) { $xaml = $xaml.Replace('C6D478', 'A17CF3').Replace('E2EBA6', 'CDB9FF').Replace('B9C862', '8A60E6') }
try { $win = [Windows.Markup.XamlReader]::Parse($xaml) }
catch { [Windows.MessageBox]::Show($_.Exception.Message, 'Black Panther') | Out-Null; exit 1 }
[BpLang]::Attach($win)
$ui = @{}
foreach ($m in [regex]::Matches($xaml, 'x:Name="([A-Z][a-z]\w*)"')) { $n = $m.Groups[1].Value; $ui[$n] = $win.FindName($n) }

# Obrazy, czcionka i film leżą w folderze "tlo". Bez nich (świeża aktualizacja) okno jest po prostu czarne.
$art = "$root\tlo"
$eyeColor = if ($lime -or -not (Test-Path -LiteralPath "$art\pantera-fiolet.jpg")) { '' } else { '-fiolet' }
function Get-Picture($path) {
    # OnLoad nie blokuje pliku, więc aktualizacja może go podmienić
    $image = New-Object Windows.Media.Imaging.BitmapImage
    $image.BeginInit(); $image.CacheOption = 'OnLoad'; $image.UriSource = [Uri]$path; $image.EndInit()
    return $image
}
$win.FontFamily = if (Test-Path -LiteralPath "$art\ChakraPetch-Medium.ttf") {
    New-Object Windows.Media.FontFamily ([Uri]"$art\"), './#Chakra Petch, Segoe UI'
} else { New-Object Windows.Media.FontFamily 'Bahnschrift, Segoe UI' }
if (Test-Path -LiteralPath "$art\ikona-fiolet.ico") { $win.Icon = Get-Picture "$art\ikona-fiolet.ico" }
if (Test-Path -LiteralPath "$art\logo.png") { $ui.Logo.Source = $ui.DialogLogo.Source = $ui.ToastLogo.Source = Get-Picture "$art\logo.png" }
if (Test-Path -LiteralPath "$art\pantera$eyeColor.jpg") {
    $ui.Hero.Background = New-Object Windows.Media.ImageBrush (Get-Picture "$art\pantera$eyeColor.jpg") -Property @{ Stretch = 'UniformToFill' }
}
# Animowane tło wyłącza przycisk kamery; dopóki gracz go nie kliknie, decyduje ustawienie animacji w Windows
$script:motion = if ($null -ne $settings.animation) { [bool]$settings.animation } else { [Windows.SystemParameters]::ClientAreaAnimation }
# Oczy pantery: na starcie otwierają się w ciemności, a po kliknięciu Graj mruży je i powoli rozświetla.
# oczy.jpg to 48 klatek w ośmiu kolumnach: 0-19 otwieranie, 20-47 od zmrużonych do pełnego blasku.
# $script:load to postęp od 0 do 1 albo $null, gdy nic się nie ładuje.
$script:load = $null
$script:eyes = $false
$eyeFrames = @()
# to tylko ozdoba: gdy coś się w niej nie uda, launcher i gra mają działać bez niej
function Disable-Eyes {
    $script:eyes = $false
    $script:load = $null
    $ui.Eyes.Visibility = 'Collapsed'
}
function Initialize-Eyes {
    if ($script:eyeFrames.Count) { $script:eyes = $true; return }
    foreach ($file in "oczy$eyeColor.jpg", 'mrok.png', "pantera$eyeColor.jpg") { if (-not (Test-Path -LiteralPath "$art\$file")) { return } }
    try {
        $ui.EyesDark.Source = Get-Picture "$art\mrok.png"
        $sheet = Get-Picture "$art\oczy$eyeColor.jpg"
        $all = foreach ($k in 0..47) {
            $image = New-Object Windows.Controls.Image -Property @{ Width = 510; Height = 220; Opacity = [int](-not $k) }
            $image.Source = New-Object Windows.Media.Imaging.CroppedBitmap $sheet, (New-Object Windows.Int32Rect (510 * ($k % 8)), (220 * [Math]::Floor($k / 8)), 510, 220)
            [Windows.Controls.Canvas]::SetLeft($image, 990); [Windows.Controls.Canvas]::SetTop($image, 370)
            [void]$ui.EyesFrames.Children.Add($image)
            $image
        }
        # to samo dopasowanie co UniformToFill zdjęcia
        $fit = {
            $w = $ui.Hero.ActualWidth; $h = $ui.Hero.ActualHeight
            $scale = [Math]::Max($w / 1920, $h / 1080)
            $ui.EyesPhoto.RenderTransform = New-Object Windows.Media.MatrixTransform $scale, 0, 0, $scale, (($w - 1920 * $scale) / 2), (($h - 1080 * $scale) / 2)
        }
        $ui.Hero.Add_SizeChanged($fit)
        if ($ui.Hero.ActualWidth) { & $fit }
        $script:eyeFrames = @($all)
        $script:eyes = $true
    } catch { Disable-Eyes }
}
if ($script:motion) { Initialize-Eyes }
# $steps: pary czas w sekundach, wartość. Z $release właściwość wraca na końcu do wartości z okna.
function Start-Motion($target, $property, [double[]]$steps, [switch]$release) {
    $motion = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    if ($release) { $motion.FillBehavior = 'Stop' }
    for ($i = 0; $i -lt $steps.Count; $i += 2) {
        $frame = New-Object Windows.Media.Animation.EasingDoubleKeyFrame
        $frame.KeyTime = [Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($steps[$i]))
        $frame.Value = $steps[$i + 1]
        $frame.EasingFunction = New-Object Windows.Media.Animation.SineEase -Property @{ EasingMode = 'EaseInOut' }
        [void]$motion.KeyFrames.Add($frame)
    }
    $target.BeginAnimation($property, $motion)
}
# Od wartości do wartości: szybki początek, miękki koniec. Po animacji zostaje wartość końcowa.
function Start-Glide($target, $property, $from, [double]$to, [double]$seconds, [double]$delay = 0) {
    $motion = New-Object Windows.Media.Animation.DoubleAnimation $to, ([Windows.Duration][TimeSpan]::FromSeconds($seconds))
    if ($null -ne $from) { $motion.From = $from }
    $motion.EasingFunction = New-Object Windows.Media.Animation.QuinticEase -Property @{ EasingMode = 'EaseOut' }
    if ($delay) {
        $motion.BeginTime = [TimeSpan]::FromSeconds($delay)
        # przed swoją kolejką element czeka już w pozycji początkowej
        $target.BeginAnimation($property, $null)
        $target.SetValue($property, [double]$from)
    }
    $target.BeginAnimation($property, $motion)
}
# Łagodne wejście: element pojawia się i dojeżdża na miejsce. Bez animacji w Windows pokazuje się od razu.
function Show-Smooth($target, [double]$shift = 14, [double]$delay = 0) {
    if (-not [Windows.SystemParameters]::ClientAreaAnimation) { return }
    $move = New-Object Windows.Media.TranslateTransform
    $target.RenderTransform = $move
    Start-Glide $target ([Windows.UIElement]::OpacityProperty) 0 1 0.3 $delay
    Start-Glide $move ([Windows.Media.TranslateTransform]::YProperty) $shift 0 0.45 $delay
}
# Pasek pod wybraną zakładką; pierwsze ustawienie bez ruchu
$script:lamp = $null
function Move-Lamp($nav) {
    if (-not $nav.ActualWidth) { return }
    $x = $nav.TranslatePoint((New-Object Windows.Point 0, 0), $ui.NavLamp.Parent).X + 16
    $width = $nav.ActualWidth - 32
    if (-not $script:lamp) {
        $size = New-Object Windows.Media.ScaleTransform $width, 1
        $place = New-Object Windows.Media.TranslateTransform $x, 0
        $group = New-Object Windows.Media.TransformGroup
        $group.Children.Add($size); $group.Children.Add($place)
        $ui.NavLamp.RenderTransform = $group
        $ui.NavLamp.Visibility = 'Visible'
        $script:lamp = @{ size = $size; place = $place }
        return
    }
    $seconds = if ([Windows.SystemParameters]::ClientAreaAnimation) { 0.35 } else { 0 }
    Start-Glide $script:lamp.size ([Windows.Media.ScaleTransform]::ScaleXProperty) $null $width $seconds
    Start-Glide $script:lamp.place ([Windows.Media.TranslateTransform]::XProperty) $null $x $seconds
}
$fade = [Windows.UIElement]::OpacityProperty
$moveX = [Windows.Media.TranslateTransform]::XProperty; $moveY = [Windows.Media.TranslateTransform]::YProperty
# Prowadzi oczy przez klatki: pary czas, numer klatki. Każda klatka przykrywa poprzednią, więc wystarczy ją łagodnie odsłonić albo schować.
function Move-Frames([double[]]$path) {
    foreach ($k in 1..($script:eyeFrames.Count - 1)) {
        $steps = @()
        for ($i = 0; $i + 3 -lt $path.Count; $i += 2) {
            $t0, $a, $t1, $b = $path[$i..($i + 3)]
            $before = [Math]::Max(0.0, [Math]::Min(1.0, $a - $k + 1)); $after = [Math]::Max(0.0, [Math]::Min(1.0, $b - $k + 1))
            if ($before -eq $after) { continue }
            $in, $out = if ($b -gt $a) { ($k - 1), $k } else { $k, ($k - 1) }
            foreach ($point in @($in, $before), @($out, $after)) {
                $part = [Math]::Max(0.0, [Math]::Min(1.0, ($point[0] - $a) / ($b - $a)))
                $steps += ($t0 + ($t1 - $t0) * [Math]::Acos(1 - 2 * $part) / [Math]::PI), $point[1]
            }
        }
        if ($steps) { Start-Motion $script:eyeFrames[$k] $fade $steps }
    }
    $script:frame = $path[-1]
}
# Maska z logo: płytki zlatują się z boków, zapalają się oczy, a potem widać już panterę
$maskPlates = @(
    'M110 78 L152 108 L172 172 L222 206 L246 262 L204 232 L138 198 L122 236 L106 206 Z'
    'M402 78 L360 108 L340 172 L290 206 L266 262 L308 232 L374 198 L390 236 L406 206 Z'
    'M108 238 L136 268 L174 294 L226 302 L210 326 L166 322 L182 356 L142 342 L114 300 Z'
    'M404 238 L376 268 L338 294 L286 302 L302 326 L346 322 L330 356 L370 342 L398 300 Z'
    'M132 354 L186 372 L192 424 L158 400 Z'
    'M380 354 L326 372 L320 424 L354 400 Z'
    'M204 340 L226 344 L249 366 L249 398 L228 390 L212 442 L198 392 Z'
    'M308 340 L286 344 L263 366 L263 398 L284 390 L300 442 L314 392 Z'
    'M256 98 L216 116 L168 112 L186 164 L236 198 L256 240 L276 198 L326 164 L344 112 L296 116 Z'
    'M256 414 L234 404 L226 440 L256 458 L286 440 L278 404 Z'
    'M256 258 L240 290 L226 328 L256 354 L286 328 L272 290 Z'
)
function Start-Mask {
    $ui.Mask.Visibility = 'Visible'
    $n = 0
    foreach ($data in $maskPlates) {
        $plate = New-Object Windows.Shapes.Path -Property @{ Data = [Windows.Media.Geometry]::Parse($data); Fill = $ui.MaskPlates.FindResource('plate') }
        $box = $plate.Data.Bounds
        $move = New-Object Windows.Media.TranslateTransform
        $plate.RenderTransform = $move
        # pary płytek po obu stronach lecą razem
        $delay = 0.05 + 0.09 * [Math]::Floor($n / 2)
        Start-Glide $move $moveX (1.3 * ($box.X + $box.Width / 2 - 256)) 0 0.55 $delay
        Start-Glide $move $moveY (1.3 * ($box.Y + $box.Height / 2 - 262)) 0 0.55 $delay
        Start-Glide $plate $fade 0 1 0.35 $delay
        $ui.MaskPlates.Children.Insert($n, $plate)
        $n++
    }
    Start-Motion $ui.MaskEyes $fade (0, 0, 0.8, 0, 0.92, 1, 1.0, 0.35, 1.12, 1)
    Start-Motion $ui.Mask $fade (0, 1, 1.35, 1, 1.7, 0)
    foreach ($p in [Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty) { Start-Motion $ui.MaskZoom $p (0, 1, 1.3, 1.03, 1.7, 1.3) }
    $script:maskTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromSeconds(2.5) }
    $script:maskTimer.Add_Tick({ $script:maskTimer.Stop(); $ui.Mask.Visibility = 'Collapsed'; $ui.MaskPlates.Children.Clear() })
    $script:maskTimer.Start()
}
function Start-Intro {
    if (-not $script:eyes) { return }
    Start-Mask
    $ui.Eyes.Visibility = 'Visible'
    # powolne otwarcie, a potem na futro pada światło
    Move-Frames (0, 0, 1.35, 0, 2.2, 19)
    Start-Motion $ui.EyesGlow $fade (0, 0, 1.4, 0, 2.2, 0.5)
    Start-Motion $ui.EyesDark $fade (0, 1, 1.9, 1, 2.8, 0) -release
    foreach ($part in 'TitleBar', 'Body', 'Bottom') { Start-Motion $ui[$part] $fade (0, 0, 1.9, 0, 2.5, 1) -release }
    Start-Motion $ui.Eyes $fade (0, 1, 2.7, 1, 3.5, 0)
}
function Start-Eyes {
    if (-not $script:eyes -or $current.multi) { return }
    $script:load = 0.0
    $ui.Eyes.Visibility = 'Visible'
    foreach ($k in 0..($script:eyeFrames.Count - 1)) { $script:eyeFrames[$k].BeginAnimation($fade, $null); $script:eyeFrames[$k].Opacity = [int]($k -le 19) }
    # film rusza głową pantery, więc na czas ładowania zostaje zdjęcie
    Start-Motion $ui.Film $fade (0.4, 0)
    Start-Motion $ui.Eyes $fade (0.25, 1)
    Move-Frames (0, 19, 0.25, 19, 0.7, 10, 0.7, 20)
    Start-Motion $ui.EyesGlow $fade (0.7, 0.05)
}
function Set-Eyes([double]$value, $seconds = 0.4) {
    if ($null -eq $script:load) { return }
    $value = [Math]::Min(1.0, $value)
    if ($value -lt 1 -and $value - $script:load -lt 0.01) { return }
    $script:load = $value
    try {
        Move-Frames (0, $script:frame, $seconds, (20 + 27 * $value))
        Start-Motion $ui.EyesGlow $fade ($seconds, $(if ($value -eq 1) { 1 } else { 0.05 + 0.6 * $value }))
    } catch { Disable-Eyes }
}
function Stop-Eyes {
    if ($null -eq $script:load) { return }
    $script:load = $null
    if ($script:closed) { return }
    Start-Motion $ui.Eyes $fade (0.6, 0)
    if ($script:film) { Start-Motion $ui.Film $fade (0.6, 1) }
    Update-Film
}
# Ruch kamery: tło powoli płynie i lekko odsuwa się od myszy. Powiększenie daje zapas na krawędziach.
function Start-Sway($target, $property, [double]$size, [double]$seconds) {
    $motion = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $motion.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    foreach ($step in @(0.25, 1, 'EaseOut'), @(0.75, -1, 'EaseInOut'), @(1, 0, 'EaseIn')) {
        $ease = New-Object Windows.Media.Animation.SineEase -Property @{ EasingMode = $step[2] }
        [void]$motion.KeyFrames.Add((New-Object Windows.Media.Animation.EasingDoubleKeyFrame ($size * $step[1]), ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($seconds * $step[0]))), $ease))
    }
    $target.BeginAnimation($property, $motion)
}
$script:sway = $false
function Set-Sway([bool]$on) {
    if ($on -eq $script:sway) { return }
    $script:sway = $on
    foreach ($p in [Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty) { Start-Glide $ui.SceneZoom $p $null $(if ($on) { 1.065 } else { 1 }) 1.6 }
    if ($on) { Start-Sway $ui.SceneDrift $moveX 11 19; Start-Sway $ui.SceneDrift $moveY 6 13; return }
    foreach ($part in $ui.SceneDrift, $ui.SceneLook) { Start-Glide $part $moveX $null 0 0.9; Start-Glide $part $moveY $null 0 0.9 }
}
$script:looked = [Diagnostics.Stopwatch]::StartNew()
$win.Add_MouseMove({ param($sender, $e)
    if (-not $script:sway -or $script:looked.ElapsedMilliseconds -lt 60) { return }
    $script:looked.Restart()
    $at = $e.GetPosition($win)
    Start-Glide $ui.SceneLook $moveX $null (-26 * ($at.X / $win.ActualWidth - 0.5)) 1.3
    Start-Glide $ui.SceneLook $moveY $null (-16 * ($at.Y / $win.ActualHeight - 0.5)) 1.3
})
# Gdy karta albo system nie odtworzy filmu, zostaje zdjęcie.
$script:film = $script:filmOpen = $false
$ui.Film.Add_MediaOpened({
    $script:filmOpen = $true
    # film pojawia się dopiero, gdy pantera otworzy oczy
    if ($script:film -and $null -eq $script:load) { $wait = if ($script:eyes -and -not $script:ready) { 2.7 } else { 0 }; Start-Motion $ui.Film $fade ($wait, 0, ($wait + 0.8), 1) }
})
$ui.Film.Add_MediaEnded({ $ui.Film.Position = [TimeSpan]::FromMilliseconds(1); $ui.Film.Play() })
$ui.Film.Add_MediaFailed({ $ui.Film.Visibility = 'Collapsed' })
function Start-Film {
    if (-not (Test-Path -LiteralPath "$art\pantera$eyeColor.mp4")) { return }
    $script:film = $true
    if (-not $ui.Film.Source) { $ui.Film.Source = [Uri]"$art\pantera$eyeColor.mp4" }
    $ui.Film.Play()
    if ($script:filmOpen) { Start-Motion $ui.Film $fade (0.8, 1) }
}
if ($script:motion) { Start-Film }
# zminimalizowane okno nie zużywa karty graficznej
$win.Add_StateChanged({ Update-Film })
function Update-Camera {
    $ui.CameraOff.Visibility = if ($script:motion) { 'Collapsed' } else { 'Visible' }
    $ui.Camera.ToolTip = if ($script:motion) { 'Wyłącz animację tła' } else { 'Włącz animację tła' }
}
function Set-Animation([bool]$on) {
    $settings.animation = $script:motion = $on
    if ($on) {
        Initialize-Eyes
        Start-Film
    } else {
        # zostaje nieruchome zdjęcie pantery, także podczas włączania gry
        $script:eyes = $script:film = $false
        $script:load = $null
        Start-Motion $ui.Film $fade (0.4, 0)
        Start-Motion $ui.Eyes $fade (0.4, 0)
        $ui.Film.Pause()
    }
    Update-Film
    Update-Camera
    Write-Settings
}
$ui.Camera.Add_Click({ Invoke-Safe { Set-Animation (-not $script:motion) } })
Update-Camera
$win.Add_SourceInitialized({
    $round = 2
    $handle = (New-Object Windows.Interop.WindowInteropHelper $win).Handle
    try { [void]$dwm::DwmSetWindowAttribute($handle, 33, [ref]$round, 4) } catch { }
    # dzięki temu "Przypnij do paska zadań" przypina launcher
    try { [BpShell]::Window($handle, $appId, "`"$exe`"", 'Black Panther', "$iconFile,0") } catch { }
})
# Pantera na pasku nowego profilu: wycinek z oczami
if (Test-Path -LiteralPath "$art\pantera$eyeColor.jpg") {
    $ui.Banner.Background = New-Object Windows.Media.ImageBrush (Get-Picture "$art\pantera$eyeColor.jpg") -Property @{ Stretch = 'UniformToFill'; Viewbox = '0.3,0.3,0.6,0.32'; AlignmentY = 'Center' }
}
$ui.Width.Text = "$($settings.width)"; $ui.Height.Text = "$($settings.height)"
$ui.Webhook.Text = $settings.webhook; $ui.Jvm.Text = $settings.jvm; $ui.PreLaunch.Text = $settings.prelaunch
$ui.Gpu.IsChecked = [bool]$settings.gpu
$ui.OneWindow.IsChecked = [bool]$settings.oneWindow
$ui.Revive.IsChecked = [bool]$settings.revive
# numery kont, które trafiają do wspólnego okna; pozostałe mają własne okna
foreach ($n in 1..$multiMax) {
    [void]$ui.GridPick.Children.Add((New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Content = "$n"; Tag = $n; IsChecked = @($settings.gridSlots) -contains $n; ToolTip = "Konto $n" }))
}
$all = New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Content = 'Wszystkie' ; Width = 86 }
$all.Add_Click({ param($sender) $sender.IsChecked = $false; $picks = @($ui.GridPick.Children | Where-Object { $_.Tag }); $on = [bool]($picks | Where-Object { -not $_.IsChecked }); foreach ($b in $picks) { $b.IsChecked = $on } })
[void]$ui.GridPick.Children.Add($all)
$ui.OneWindow.Add_Click({ $ui.GridPick.Visibility = if ($ui.OneWindow.IsChecked) { 'Visible' } else { 'Collapsed' } })
$ui.GridPick.Visibility = if ($settings.oneWindow) { 'Visible' } else { 'Collapsed' }
$ui.Discord.IsChecked = [bool]$settings.discord
foreach ($l in $languages.Keys) { [void]$ui.Lang.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Content = $languages[$l]; Tag = $l; IsSelected = $l -eq $settings.lang })) }
foreach ($c in @('', 'Fioletowy'), @('limonka', 'Limonkowy')) { [void]$ui.Color.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Content = $c[1]; Tag = $c[0]; IsSelected = $lime -eq [bool]$c[0] })) }
if ($cfg.discordId -notmatch '^\d{15,22}$') { $ui.Discord.Visibility = 'Collapsed' }

# Uruchamia akcję i pokazuje błąd w okienku
function Invoke-Safe([scriptblock]$action) {
    try { & $action } catch {
        if ($script:closed -or $script:cancel) { return }
        # błąd z kodu C# ma dookoła angielski opis PowerShella
        $problem = if ($_.Exception -is [Management.Automation.MethodInvocationException]) { $_.Exception.GetBaseException().Message } else { $_.Exception.Message }
        Set-Status "Błąd: $problem"
        # przy samoczynnym włączaniu konta nikt nie siedzi przed komputerem, żeby zamknąć okienko
        if (-not $script:reviving) { Show-Info $problem 'Nie udało się' }
    }
}

function Update-Film {
    $still = $win.WindowState -eq 'Minimized' -or $slots.Count
    Set-Sway ($script:motion -and -not $still)
    if (-not $script:film) { return }
    if ($still -or $null -ne $script:load) { $ui.Film.Pause() } else { $ui.Film.Play() }
}
# ---------------------------------------------------------------- serwery na stronie startowej
$serverRule = '^[A-Za-z0-9._\-]{1,253}(:\d{1,5})?\z'
$serverInfo = @{}
$serverCheck = @{ next = [datetime]::MinValue; tasks = @{} }
$script:join = $null
function Get-Servers { @($settings.servers | Where-Object { $_ -and $_.address -match $serverRule }) }
function Test-ServersShown { $current.client -and -not $current.multi -and $ui.PagePlay.Visibility -eq 'Visible' }
function Update-ServerRow($row) {
    $server = $row.DataContext
    $state = $serverInfo[$server.address]
    $side = $row.FindName('side'); $title = $row.FindName('title')
    $title.Text = $server.name
    $title.Foreground = if ($state -and -not $state.on) { '#8C9198' } else { '#ECEEF1' }
    $row.FindName('ping').Text = if ($state.on -and -not ($script:join -and $script:join.address -eq $server.address)) { "$($state.ms) ms" } else { '' }
    $row.FindName('dot').Fill = if ($state.on) { $accent } else { '#6B7178' }
    $row.Tag = if ($script:join -and $script:join.address -eq $server.address) { 'join' } else { $null }
    $side.Foreground = if ($row.Tag) { $accent } elseif ($row.IsMouseOver) { '#FFFFFF' } else { '#B4BAC1' }
    $side.Text = if ($row.Tag) { 'Łączę...' } elseif ($row.IsMouseOver) { "Dołącz $([char]0x2192)" }
        elseif (-not $state) { '...' } elseif (-not $state.on) { 'nie działa' } elseif ($state.players -eq 1) { '1 gracz' } else { "$($state.players) graczy" }
}
function Update-ServerRows { foreach ($row in $ui.ServerList.Children) { Update-ServerRow $row } }
function Update-Servers {
    $ui.QueueBox.Visibility = if ($current.multi -and $ui.PagePlay.Visibility -eq 'Visible') { 'Visible' } else { 'Collapsed' }
    $ui.Servers.Visibility = if (Test-ServersShown) { 'Visible' } else { 'Collapsed' }
    $servers = @(Get-Servers)
    $ui.ServersEmpty.Visibility = if ($servers) { 'Collapsed' } else { 'Visible' }
    $ui.EditServersText.Text = if ($servers) { 'Edytuj' } else { 'Dodaj' }
    $ui.ServerChartPart.Visibility = if ($servers) { 'Visible' } else { 'Collapsed' }
    $ui.ServerList.Children.Clear()
    foreach ($server in $servers) {
        $row = New-Row 'ServerRow'
        $row.DataContext = $server
        $row.Add_MouseEnter({ param($sender) Update-ServerRow $sender })
        $row.Add_MouseLeave({ param($sender) Update-ServerRow $sender })
        $row.Add_Click({ param($sender) Join-Server $sender.DataContext })
        [void]$ui.ServerList.Children.Add($row)
        Update-ServerRow $row
    }
}
# Dołącz to zwykłe Graj z zapamiętanym serwerem
function Join-Server($server) {
    if ($script:busy) { return }
    $script:join = $server
    Update-ServerRows
    try { $ui.Play.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } finally {
        $script:join = $null
        if (-not $script:closed) { Update-ServerRows }
    }
}
# serwery-historia.json: adres -> godzina "yyyy-MM-dd HH" -> najwięcej graczy. Zbiera ją tylko otwarty launcher, przez 14 dni.
$serverFile = "$root\serwery-historia.json"
$serverLog = @{ data = $null; saved = [datetime]::MinValue }
function Read-ServerLog {
    if ($serverLog.data) { return $serverLog.data }
    $data = @{}
    if (Test-Path -LiteralPath $serverFile) {
        try {
            foreach ($a in ([IO.File]::ReadAllText($serverFile) | ConvertFrom-Json).PSObject.Properties) {
                $data[$a.Name] = @{}
                foreach ($h in $a.Value.PSObject.Properties) { $data[$a.Name][$h.Name] = [int]$h.Value }
            }
        } catch { $data = @{} }
    }
    $serverLog.data = $data
    return $data
}
function Add-ServerLog($address, [int]$players) {
    $data = Read-ServerLog
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $hour = (Get-Date).ToString('yyyy-MM-dd HH', $culture)
    if (-not $data[$address]) { $data[$address] = @{} }
    $data[$address][$hour] = [Math]::Max([int]$data[$address][$hour], $players)
    if ((Get-Date) -lt $serverLog.saved.AddMinutes(1)) { return }
    $serverLog.saved = Get-Date
    $old = (Get-Date).AddDays(-14).ToString('yyyy-MM-dd HH', $culture)
    foreach ($a in @($data.Keys)) { foreach ($h in @($data[$a].Keys)) { if ($h -lt $old) { $data[$a].Remove($h) } }; if (-not $data[$a].Count) { $data.Remove($a) } }
    try { [IO.File]::WriteAllText($serverFile, (ConvertTo-Json $data -Depth 3 -Compress), $utf8) } catch { }
}
# Średnia z każdej godziny doby
function Get-HourBars($hours) {
    for ($h = 0; $h -lt 24; $h++) {
        $end = ' {0:00}' -f $h
        $found = @($hours.Keys | Where-Object { $_.EndsWith($end) } | ForEach-Object { $hours[$_] })
        $mean = if ($found) { [int]($found | Measure-Object -Average).Average } else { 0 }
        @{ value = $mean; label = $(if ($h % 3 -eq 0) { "$h" } else { '' }); tip = $(if ($found) { "${h}:00, średnio $mean graczy" } else { "${h}:00, brak danych" }) }
    }
}
function Show-ServerLog {
    $data = Read-ServerLog
    $charts = @(foreach ($server in Get-Servers) { if ($data[$server.address]) { New-Bars $server.name @(Get-HourBars $data[$server.address]) } })
    if (-not $charts) { Show-Info 'Zostaw launcher otwarty na stronie Start, a zacznie zapisywać, ile osób gra na Twoich serwerach.' 'Nie ma jeszcze danych'; return }
    [void](Show-Dialog 'Średnia liczba graczy o każdej godzinie z ostatnich 14 dni. Launcher liczy ją tylko wtedy, gdy jest otwarty na stronie Start.' 'Gracze na serwerach' $charts 'OK' '')
}
function Update-ServerCheck {
    foreach ($address in @($serverCheck.tasks.Keys)) {
        $task = $serverCheck.tasks[$address]
        if (-not $task.IsCompleted) { continue }
        $serverCheck.tasks.Remove($address)
        $state = @{ on = $false; players = 0; max = 0; ms = 0 }
        try {
            $ms, $text = $task.Result -split "`n", 2
            if ($text) {
                $answer = $text | ConvertFrom-Json
                $state = @{ on = $true; players = [int]$answer.players.online; max = [int]$answer.players.max; ms = [int]$ms }
            }
        } catch { }
        $serverInfo[$address] = $state
        if ($state.on) { Add-ServerLog $address $state.players }
        Update-ServerRows
    }
    if ($serverCheck.tasks.Count -or (Get-Date) -lt $serverCheck.next -or $script:busy -or $win.WindowState -eq 'Minimized' -or -not (Test-ServersShown)) { return }
    $serverCheck.next = (Get-Date).AddSeconds(30)
    foreach ($address in Get-Servers | ForEach-Object { $_.address } | Select-Object -Unique) { $serverCheck.tasks[$address] = [BpServers]::Ask($address) }
}
function Show-SavedServers {
    $saved = $script:serverForm.FindName('saved')
    $saved.Children.Clear()
    foreach ($server in $script:serverDraft) {
        $row = New-Row 'SavedServer'
        $row.FindName('title').Text = $server.name
        $row.FindName('text').Text = $server.address
        $remove = $row.FindName('remove')
        $remove.Tag = $server
        $remove.Add_Click({ param($sender) $script:serverDraft = @($script:serverDraft | Where-Object { $_ -ne $sender.Tag }); Show-SavedServers })
        [void]$saved.Children.Add($row)
    }
}
function Edit-Servers {
    if ($script:busy) { return }
    $script:serverForm = New-Row 'ServerForm'
    $script:serverDraft = @(Get-Servers)
    Show-SavedServers
    $picks = $script:serverForm.FindName('picks')
    foreach ($line in [BpServers]::Saved("$game\servers.dat")) {
        $name, $address = $line -split "`t", 2
        if ($address -notmatch $serverRule -or $script:serverDraft.address -contains $address -or $picks.Children.Count -ge 8) { continue }
        $name = ($name -replace "$([char]0xA7).", '').Trim()
        $pick = New-Object Windows.Controls.Button -Property @{ Content = (New-Object Windows.Controls.TextBlock -Property @{ Text = $name; MaxWidth = 170; TextTrimming = 'CharacterEllipsis' }); Tag = @($name, $address); FontSize = 13; Padding = '11,6'; Margin = '0,6,6,0'; ToolTip = $address }
        $pick.Add_Click({ param($sender) $script:serverForm.FindName('name').Text = $sender.Tag[0]; $script:serverForm.FindName('address').Text = $sender.Tag[1] })
        [void]$picks.Children.Add($pick)
    }
    if (-not $picks.Children.Count) { $script:serverForm.FindName('known').Visibility = 'Collapsed' }
    while (Show-Dialog '' 'Serwery' @($script:serverForm) 'Zapisz' 'Anuluj') {
        $address = $script:serverForm.FindName('address').Text.Trim().ToLowerInvariant()
        $name = $script:serverForm.FindName('name').Text.Trim()
        $problem = if ($address -and $address -notmatch $serverRule) { 'To nie jest poprawny adres. Wpisz np. mc.serwer.pl albo mc.serwer.pl:25566.' }
            elseif ($address -match ':(\d+)\z' -and ([int]$Matches[1] -lt 1 -or [int]$Matches[1] -gt 65535)) { 'Port musi być liczbą od 1 do 65535.' }
            elseif ($name -and -not $address) { 'Wpisz jeszcze adres serwera.' }
        if ($problem) {
            $note = $script:serverForm.FindName('error')
            $note.Text = $problem; $note.Visibility = 'Visible'
            continue
        }
        if ($address) { $script:serverDraft = @($script:serverDraft | Where-Object { $_.address -ne $address }) + [pscustomobject]@{ name = $(if ($name) { $name } else { $address }); address = $address } }
        $settings.servers = [object[]]@($script:serverDraft | Select-Object name, address)
        Write-Settings
        $serverCheck.next = [datetime]::MinValue
        Update-Servers
        break
    }
}

function Show-Page($name) {
    $new = $ui["Page$name"].Visibility -ne 'Visible'
    $opened = $name -ne 'Play' -and $ui.Sheet.Visibility -ne 'Visible'
    $ui.Shade.Visibility = $ui.Sheet.Visibility = if ($name -eq 'Play') { 'Collapsed' } else { 'Visible' }
    foreach ($p in 'Play', 'Profiles', 'New', 'Mods', 'Shots', 'Skins', 'Console', 'Settings', 'Repair') { $ui["Page$p"].Visibility = if ($p -eq $name) { 'Visible' } else { 'Collapsed' } }
    $nav = if ($name -eq 'New') { 'Profiles' } else { $name }
    $ui["Nav$nav"].IsChecked = $true
    Move-Lamp $ui["Nav$nav"]
    Update-LoginPanel
    Update-Servers
    if ($new) {
        Show-Smooth $(if ($opened) { $ui.Sheet } else { $ui["Page$name"] })
        if ($name -eq 'Play' -and $current.multi) { foreach ($n in 1..$multiMax) { if ($slotTiles[$n]) { Show-Smooth $slotTiles[$n] 10 (0.02 * $n) } } }
    }
}

# Podpowiedź w pustym polu wyszukiwania
foreach ($box in $ui.PackQuery, $ui.ModQuery, $ui.SkinNick) {
    $hint = New-Object Windows.Controls.TextBlock -Property @{ FontFamily = $win.FontFamily; FontSize = 15; Text = [BpLang]::T($box.Tag); Foreground = '#8C9198'; Margin = '2,0,0,0' }
    $brush = New-Object Windows.Media.VisualBrush $hint -Property @{ Stretch = 'None'; AlignmentX = 'Left' }
    $box.Tag = $brush
    $box.Background = $brush
}

# Ikony pobiera i rozpakowuje osobny wątek, a gotowe leżą na dysku. Formatu nieznanego Windowsowi po prostu nie widać.
Add-Type -ReferencedAssemblies PresentationCore, PresentationFramework, WindowsBase, System.Xaml, System.Net.Http -TypeDefinition @"
using System; using System.Collections.Concurrent; using System.IO; using System.Net.Http; using System.Security.Cryptography; using System.Text; using System.Threading; using System.Threading.Tasks;
using System.Windows; using System.Windows.Controls; using System.Windows.Media.Imaging; using System.Windows.Threading;
public static class BpIcons {
    static readonly ConcurrentDictionary<string, Lazy<Task<BitmapSource>>> all = new ConcurrentDictionary<string, Lazy<Task<BitmapSource>>>();
    static readonly SemaphoreSlim slots = new SemaphoreSlim(6);
    static readonly HttpClient http = new HttpClient { Timeout = TimeSpan.FromSeconds(20), MaxResponseContentBufferSize = 4 << 20 };
    public static void Show(string url, string folder, Image picture, TextBlock letter) {
        var task = all.GetOrAdd(url, u => new Lazy<Task<BitmapSource>>(() => Load(u, folder))).Value;
        if (task.IsCompleted) { Put(task, picture, letter); return; }
        task.ContinueWith(t => picture.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => Put(t, picture, letter))));
    }
    // zegar spoza okna: na komputerach bez karty graficznej DispatcherTimer potrafi stanąć, gdy widać dymek i film w tle
    public static void Pause(int time) {
        var frame = new DispatcherFrame();
        using (new System.Threading.Timer(a => { frame.Continue = false; }, null, time, System.Threading.Timeout.Infinite)) Dispatcher.PushFrame(frame);
    }
    static void Put(Task<BitmapSource> task, Image picture, TextBlock letter) {
        if (task.Result == null) return;
        picture.Source = task.Result; letter.Visibility = Visibility.Hidden;
    }
    public static void Thumb(string file, Image picture) {
        string key = file + "|" + File.GetLastWriteTimeUtc(file).Ticks;
        var task = all.GetOrAdd(key, k => new Lazy<Task<BitmapSource>>(() => Small(k, file))).Value;
        if (task.IsCompleted) { picture.Source = task.Result; return; }
        task.ContinueWith(t => picture.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => { picture.Source = t.Result; })));
    }
    static async Task<BitmapSource> Small(string key, string file) {
        await slots.WaitAsync().ConfigureAwait(false);
        try {
            return await Task.Run(() => {
                using (var data = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                    var image = new BitmapImage(); image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.DecodePixelWidth = 400; image.StreamSource = data; image.EndInit(); image.Freeze();
                    return (BitmapSource)image;
                }
            }).ConfigureAwait(false);
        } catch (Exception) { Lazy<Task<BitmapSource>> gone; all.TryRemove(key, out gone); return null; } finally { slots.Release(); }
    }
    static async Task<BitmapSource> Load(string url, string folder) {
        await slots.WaitAsync().ConfigureAwait(false);
        try {
            return await Task.Run(async () => {
                string file; using (var sha = SHA1.Create()) file = Path.Combine(folder, BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(url))).Replace("-", ""));
                byte[] data;
                // regulamin CurseForge nie pozwala zapisywać danych z ich serwisu
                if (url.Contains(".forgecdn.net/")) data = await http.GetByteArrayAsync(url).ConfigureAwait(false);
                else if (File.Exists(file)) data = File.ReadAllBytes(file);
                else { data = await http.GetByteArrayAsync(url).ConfigureAwait(false); Directory.CreateDirectory(folder); string tmp = file + "." + Guid.NewGuid().ToString("N"); File.WriteAllBytes(tmp, data); try { File.Move(tmp, file); } catch (IOException) { File.Delete(tmp); } }
                var image = new BitmapImage(); image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.DecodePixelWidth = 100; image.StreamSource = new MemoryStream(data); image.EndInit(); image.Freeze();
                return (BitmapSource)image;
            }).ConfigureAwait(false);
        } catch (Exception) { Lazy<Task<BitmapSource>> gone; all.TryRemove(url, out gone); return null; } finally { slots.Release(); }
    }
}
"@
function Set-RowIcon($row, $url, $title) {
    $row.FindName('letter').Text = if ($title) { $title.Substring(0, 1).ToUpper() } else { '' }
    if ($url -like 'https://*') { [BpIcons]::Show($url, "$runtime\ikony", $row.FindName('icon'), $row.FindName('letter')) }
}function New-Row($template) { $win.FindResource($template).LoadContent() }
function Add-Message($list, $text) {
    [void]$list.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $text; Margin = '4,20'; Foreground = '#8C9198'; TextWrapping = 'Wrap' }))
}

# ---------------------------------------------------------------- wybór profilu
function Update-ProfileUi {
    $ui.PickName.Text = $current.name
    $ui.PickText.Text = "Minecraft $($current.minecraft) $(Get-LoaderText $current)"
    $ram = Get-Ram
    $ui.Ram.Minimum = if ($current.multi) { 1024 } else { 2048 }
    $ui.Ram.Value = $ram
    Update-RamText
    Show-Fps
    # przy multikontach Discord nie pokazuje gry, więc przełącznik byłby mylący
    $ui.Discord.Visibility = if ($current.multi -or $cfg.discordId -notmatch '^\d{15,22}$') { 'Collapsed' } else { 'Visible' }
    $ui.GridBox.Visibility = $ui.WebhookBox.Visibility = $ui.SessionRow.Visibility = if ($current.multi) { 'Visible' } else { 'Collapsed' }
    $ui.FixMods.Visibility = if ($current.client) { 'Visible' } else { 'Collapsed' }
    $ui.RiskClicker.Visibility = if ($current.tiers) { 'Collapsed' } else { 'Visible' }
    # multikonta mają być jak najlżejsze i każde konto ma osobne ustawienia, więc bez paczek i shaderów
    $ui.KindRow.Visibility = if ($current.multi) { 'Collapsed' } else { 'Visible' }
    if ($current.multi) { $script:addKind = 'mod'; $ui.KindMod.IsChecked = $true }
    $ui.BackupPart.Visibility = if ($current.multi) { 'Collapsed' } else { 'Visible' }
    $ui.RepairText.Text = "Dotyczy profilu $($current.name)."
    if (-not $current.client -and $ui.TabBuiltIn.IsChecked) { $ui.TabUser.IsChecked = $true }
    if ($current.multi) { Read-Slots } else { $slots.Clear(); $revive.Clear() }
    Update-LoginPanel
    Update-ModBar
    Update-Servers
}
function Update-RamText { $ui.RamText.Text = "Pamięć RAM $(if ($current.multi) { 'na jedno konto' } else { "dla profilu $($current.name)" }): $([int]$ui.Ram.Value) MB" }
function Switch-Profile($p) {
    if ($script:busy) { throw 'Poczekaj, aż launcher skończy.' }
    Select-Profile $p
    Sync-Shared
    Update-ProfileUi
    $ui.Status.Text = "Wybrano profil $($p.name)."
}
function Update-ProfileList {
    $ui.ProfileList.Children.Clear()
    foreach ($p in Get-Profiles) {
        $row = New-Row 'ProfileRow'
        $row.FindName('title').Text = $p.name
        $row.FindName('text').Text = "Minecraft $($p.minecraft) $(Get-LoaderText $p)$(if ($p.modpack) { ", modpack $($p.modpack)" } elseif ($p.multi) { ', kilka kont naraz' } elseif ($p.tiers) { ', bez autoclickera' } elseif ($p.builtIn) { ', radar, HUD i tła' })"
        if ($p.builtIn) { $row.FindName('icon').Source = $ui.Logo.Source } else { Set-RowIcon $row $p.icon $p.name }
        $main = $row.FindName('main'); $folder = $row.FindName('folder'); $export = $row.FindName('export'); $remove = $row.FindName('remove')
        $share = $row.FindName('share')
        $main.Tag = $folder.Tag = $export.Tag = $remove.Tag = $share.Tag = $p
        if ($p.id -eq $current.id) {
            $main.Content = 'Wybrany'; $main.IsEnabled = $false
            $row.BorderBrush = $accent
        } else { $main.Content = 'Wybierz' }
        if ($p.builtIn) { $remove.Visibility = 'Collapsed' }
        if ($p.multi) { $export.Visibility = $share.Visibility = 'Collapsed' }
        $main.Add_Click({ param($sender) Invoke-Safe { Switch-Profile $sender.Tag; Update-ProfileList; Start-ModCheck } })
        $folder.Add_Click({ param($sender) Invoke-Safe {
            if (-not (Test-Path -LiteralPath $sender.Tag.game)) { throw 'Najpierw uruchom grę przyciskiem Graj.' }
            Start-Process explorer.exe "`"$($sender.Tag.game)`""
        } })
        $export.Add_Click({ param($sender) Invoke-Safe {
            if ($script:busy) { throw 'Poczekaj, aż launcher skończy.' }
            $p = $sender.Tag
            $dialog = New-Object Windows.Forms.SaveFileDialog -Property @{ Title = [BpLang]::T('Zapisz modpack'); Filter = 'Modpack (*.mrpack)|*.mrpack'; FileName = "$($p.name -replace '[\\/:*?"<>|]', '_').mrpack" }
            if ($dialog.ShowDialog() -ne 'OK') { return }
            Show-Work 'Pakuję profil'
            try { $done = Export-Profile $p $dialog.FileName } finally { Hide-Work }
            Set-Status 'Zapisano modpack.'
            Show-Info "Mody z Modrinth: $($done.links). Dołączone jako pliki: $($done.own).`n`nW paczce nie ma kont, światów ani ustawień. Kumpel wczyta ją w zakładce Profile: Nowy profil, Z pliku." 'Modpack gotowy'
        } })
        $share.Add_Click({ param($sender) Invoke-Safe {
            if ($script:busy) { throw 'Poczekaj, aż launcher skończy.' }
            Show-Work 'Przygotowuję kod'
            try { $done = Get-ProfileCode $sender.Tag } finally { Hide-Work }
            [Windows.Clipboard]::SetText($done.code)
            Set-Status 'Skopiowano kod profilu.'
            $text = "Wyślij go znajomemu. Wklei go w zakładce Profile: Nowy profil, Z pliku lub kodu. Mody w kodzie: $($done.count)."
            if ($done.lost) { $text += "`n`nTych modów nie ma na Modrinth, więc kod ich nie zawiera: $(($done.lost | Select-Object -First 8) -join ', ')$(if ($done.lost.Count -gt 8) { '...' })" }
            Show-Info $text 'Kod profilu jest w schowku'
        } })
        $remove.Add_Click({ param($sender) Invoke-Safe { Remove-Profile $sender.Tag } })
        [void]$ui.ProfileList.Children.Add($row)
    }
}
# Osobny profil do testów na tiery i dueli. Zaczyna z ustawieniami gry i serwerami z głównego profilu.
function Select-Tiers {
    if ($script:busy) { throw 'Poczekaj, aż launcher skończy.' }
    $p = @(Get-Profiles | Where-Object { $_.tiers })[0]
    $new = -not $p
    if ($new) {
        $p = New-Profile @{ name = 'Tiery'; minecraft = $cfg.minecraft; loader = 'fabric'; client = $true; tiers = $true } { param($target)
            New-Item -ItemType Directory -Force "$target\config" | Out-Null
            foreach ($f in 'options.txt', 'servers.dat', 'config\friendradar.json') {
                if (Test-Path -LiteralPath "$root\game\$f") { Copy-Item -LiteralPath "$root\game\$f" -Destination "$target\$f" }
            }
        }
    }
    if ($p.id -ne $current.id) { Switch-Profile $p }
    if ($new) { Show-Info "Nie ma w nim autoclickera, kopacza ani farmienia. Ustawienia gry, HUD, serwery, konta i paczki zasobów są wspólne z głównym profilem.`n`nPrzed testem sprawdź jeszcze, co dopuszcza regulamin tierlisty." 'Profil Tiery jest gotowy' }
}
function Remove-Profile($p) {
    if ($p.builtIn) { throw 'Wbudowanego profilu nie da się usunąć.' }
    Assert-Closed
    if (-not (Confirm-Action 'Jego mody, światy i ustawienia trafią do Kosza.' 'Usuń' 'Anuluj' "Usunąć profil $($p.name)?")) { return }
    Sync-Shared
    if ($p.id -eq $current.id) { Switch-Profile @(Get-Profiles)[0] }
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p.dir, 'OnlyErrorDialogs', 'SendToRecycleBin')
    Set-Done "Profil $($p.name) jest w Koszu."
    Update-ProfileList
}

# ---------------------------------------------------------------- okienko przenosin
function Update-MoveForm {
    $form = $script:moveForm
    $pick = $form.FindName('from').SelectedItem

    $data = if ($pick) { $pick.Tag.data }
    $newer = @($data.Worlds | Where-Object { $_ -and (Test-Newer $_) })
    $fit = @($data.Worlds | Where-Object { $_ -and -not (Test-Newer $_) })
    $has = Test-Path -LiteralPath "$game\options.txt"
    $rows = @{
        worlds = @($fit.Count, "Światy: $($fit.Count) ($(Format-Size ($fit | Measure-Object Size -Sum).Sum))", $true)
        packs = @([int]$data.Packs.Count, "Paczki zasobów i shadery: $($data.Packs.Count) ($(Format-Size $data.PackSize))", $true)
        mods = @($(if ($current.loader -eq 'vanilla') { 0 } else { [int]$data.Mods }), "Mody: $($data.Mods) ($(Format-Size $data.ModSize))", $true)
        servers = @([int]$data.Servers, "Serwery z listy w grze: $($data.Servers)", $true)
        # obecnych ustawień nie zamieniamy bez wyraźnej zgody
        options = @([int]$data.Options, "Ustawienia i sterowanie$(if ($has) { ' (zastąpią obecne)' })", (-not $has))
    }
    foreach ($k in $rows.Keys) {
        $box = $form.FindName($k)
        $box.Visibility = if ($rows[$k][0]) { 'Visible' } else { 'Collapsed' }
        $box.Content = $rows[$k][1]
        $box.IsChecked = [bool]$rows[$k][0] -and $rows[$k][2]
    }
    $note = $form.FindName('note')
    $note.Text = if ($newer) { "Bez światów z nowszej wersji gry, bo Minecraft $($current.minecraft) ich nie otworzy: $(@($newer | Select-Object -First 4 | ForEach-Object { "$($_.Name) ($($_.Version))" }) -join ', ')$(if ($newer.Count -gt 4) { " i $($newer.Count - 4) więcej" })." } elseif ($data.Mods -and $current.loader -eq 'vanilla') { 'Bez modów, bo ten profil to czysty Minecraft.' } else { '' }
    $note.Visibility = if ($note.Text) { 'Visible' } else { 'Collapsed' }
}
# Krok 1: lista launcherów. Zwraca ich profile albo nic, gdy gracz zrezygnuje.
function Select-Launcher($found) {
    $groups = @($found | Group-Object launcher)
    $rows = @(foreach ($g in $groups) {
        $row = New-Row 'LauncherRow'
        $row.Tag = $g.Group
        $row.FindName('title').Text = $g.Name
        $worlds = ($g.Group | ForEach-Object { $_.data.Worlds.Count } | Measure-Object -Sum).Sum
        $packs = ($g.Group | ForEach-Object { $_.data.Packs.Count } | Measure-Object -Sum).Sum
        $mods = ($g.Group | ForEach-Object { $_.data.Mods } | Measure-Object -Sum).Sum
        $row.FindName('text').Text = "Profile: $($g.Count), światy: $worlds, mody: $mods, paczki: $packs"
        $row.Add_Click({ param($sender) $script:movePick = $sender.Tag; Close-Dialog $true })
        $row
    })
    $text = if ($rows) { 'Wybierz launcher albo wskaż folder gry na dysku.' } else { 'Nie widzę tu innych launcherów z danymi. Możesz wskazać folder gry na dysku.' }
    while ($true) {
        $script:movePick = $null
        if (-not (Show-Dialog $text 'Z którego launchera?' $rows 'Wskaż folder' 'Anuluj')) { return }
        if ($script:movePick) { return $script:movePick }
        $dialog = New-Object Windows.Forms.FolderBrowserDialog -Property @{ Description = [BpLang]::T('Wskaż folder gry (.minecraft), profil albo folder z profilami'); ShowNewFolderButton = $false }
        if ($dialog.ShowDialog() -ne 'OK') { continue }
        $more = Search-Games { Find-GamesIn $dialog.SelectedPath }
        if ($more) { return $more }
        $text = 'W tym folderze nie ma światów, modów, paczek, serwerów ani ustawień gry. Wskaż inny.'
    }
}
function Search-Games([scriptblock]$places) {
    Set-Status 'Sprawdzam światy i paczki...'
    Show-Work 'Szukam danych do przeniesienia'
    try { return @(Invoke-Busy { Read-Games (& $places) }) } finally { Hide-Work; if (-not $script:closed) { Set-Status 'Gotowe do startu' } }
}
# Krok 2: profil i to, co z niego skopiować. Zwraca $true, gdy gracz chce wrócić do listy launcherów.
function Show-MoveForm($sources) {
    $script:moveForm = New-Row 'MoveForm'
    $from = $script:moveForm.FindName('from')
    foreach ($s in $sources) {
        $label = if ($s.name.Length -gt 44) { $s.name.Substring(0, 43) + [char]0x2026 } else { $s.name }
        [void]$from.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Content = $label; Tag = $s; ToolTip = $s.data.Path }))
    }
    $from.Add_SelectionChanged({ Update-MoveForm })
    $from.SelectedIndex = 0
    while (Show-Dialog "Trafi do profilu $($current.name). Mody launcher dobierze do Minecrafta $($current.minecraft). Oryginały zostaną na swoim miejscu, a kont launcher nie rusza." "Przenieś z: $(@($sources)[0].launcher)" @($script:moveForm) 'Przenieś' 'Wstecz') {
        $want = @{}
        foreach ($k in 'worlds', 'mods', 'packs', 'servers', 'options') { $want[$k] = [bool]$script:moveForm.FindName($k).IsChecked }
        if (-not ($want.Values -contains $true)) {
            $note = $script:moveForm.FindName('note')
            $note.Text = 'Zaznacz przynajmniej jedną rzecz do przeniesienia.'; $note.Visibility = 'Visible'
            continue
        }
        $source = $from.SelectedItem.Tag
        Show-Work "Przenoszę: $($source.name)"
        try { $done = Invoke-Busy { Copy-Game $source $want } } finally { Hide-Work }
        Set-Status 'Dane są przeniesione.'
        Update-Servers
        $lines = @()
        if ($want.worlds) { $lines += "Światy: $($done.worlds.Count)" + $(if ($done.worlds) { " ($(@($done.worlds | Select-Object -First 5) -join ', ')$(if ($done.worlds.Count -gt 5) { '...' }))" }) }
        if ($want.mods) { $lines += "Mody: $($done.mods)" + $(if ($done.swapped) { ", w tym $($done.swapped) pobrane w wersji dla $($current.minecraft)" }) + $(if ($done.here) { ". Już tu było: $($done.here)" }) }
        if ($want.packs) { $lines += "Paczki: $($done.packs)" + $(if ($done.same) { ", $($done.same) już tu było" }) }
        if ($want.servers -and -not ($done.problems -match 'serwerów')) { $lines += if ($done.servers) { "Nowe serwery: $($done.servers)" } else { 'Serwery: wszystkie już tu były' } }
        if ($done.options) { $lines += 'Ustawienia i sterowanie: przeniesione' }
        $left = if ($done.missing) { , @{ title = "Mody, które zostały ($($done.missing.Count))"; text = "Nie mają pewnej wersji dla Minecrafta $($current.minecraft) $(Get-LoaderText $current) albo brakuje im biblioteki: $($done.missing -join ', ')." } }
        [void](Show-Dialog ((@($lines) + @($done.problems)) -join "`n") 'Dane są w profilu' $left 'OK' '')
        if ($want.mods -and -not $script:closed) { Start-ModCheck }
        return $false
    }
    return -not $script:closed
}
function Show-Move {
    if ($current.multi) { throw 'Multikonta mają własne ustawienia. Wybierz najpierw inny profil i spróbuj ponownie.' }
    Assert-Closed
    # pierwszy start może najpierw zaproponować dane z MultiMC, tak jak przy Graj
    Initialize-GameDir
    $found = @(Search-Games { Find-Games })
    do {
        $sources = @(Select-Launcher $found)
        if (-not $sources) { return }
    } while (Show-MoveForm $sources)
}
# ---------------------------------------------------------------- nowy profil
$newMode = 'custom'     # custom, pack albo file
$picked = $null         # wybrany modpack: @{ title, text, icon, versions } albo @{ title, pack }

# Wersje gry i loadery, które mają mod do logowania; bez internetu lista zostaje pusta i nie ostrzegamy
$loginFor = @{}
function Read-LoginSupport {
    if ($loginFor.Count) { return }
    try {
        foreach ($v in Invoke-Web "$modrinth/project/in-game-account-switcher/version?include_changelog=false" | Where-Object { $_.version_type -eq 'release' }) {
            foreach ($mc in $v.game_versions) { foreach ($l in $v.loaders) { $loginFor["$mc $l"] = $true } }
        }
    } catch { if ($script:closed) { throw } }
}
function Test-ClientFits($mc, $loader) { $mc -eq $cfg.minecraft -and $loader -eq 'fabric' }
function Show-NewPage($mode) {
    $script:newMode = $mode
    $script:picked = $null
    $ui.NewCurse.Visibility = if ($curse) { 'Visible' } else { 'Collapsed' }
    if ($curse) { $ui.FileText.Text = 'Plik .mrpack z Modrinth albo innego launchera lub .zip z CurseForge.' }
    $ui[@{ custom = 'NewCustom'; pack = 'NewPack'; curse = 'NewCurse'; file = 'NewFile' }[$mode]].IsChecked = $true
    $ui.NewName.Text = ''
    $ui.NewRam.Value = [Math]::Max(4096, $settings.ram)
    $ui.NewClient.IsChecked = $ui.NewFps.IsChecked = $true
    $ui.PackSearch.Visibility = if ($mode -in 'pack', 'curse') { 'Visible' } else { 'Collapsed' }
    $ui.FilePick.Visibility = if ($mode -eq 'file') { 'Visible' } else { 'Collapsed' }
    $ui.NewForm.Visibility = if ($mode -eq 'custom') { 'Visible' } else { 'Collapsed' }
    if ($mode -in 'pack', 'curse') { Search-Projects $(if ($mode -eq 'pack') { 'modpack' } else { 'curse' }) $ui.PackList $ui.PackQuery.Text 0 }
    if ($mode -eq 'custom') {
        $script:wanted = 'fabric'
        $ui.VersionLabel.Text = 'Wersja gry'
        $ui.VersionRow.Visibility = $ui.LoaderRow.Visibility = 'Visible'
        $ui.NewVersion.Items.Clear(); $ui.NewLoader.Items.Clear()
        $ui.BannerTitle.Text = 'Minecraft'; $ui.BannerText.Text = 'Wczytuję listę wersji...'
        $releases = @(Get-Releases)
        Read-LoginSupport
        # ktoś mógł w tym czasie przejść do innej zakładki albo kliknąć jeszcze raz
        if ($newMode -ne 'custom' -or $ui.NewVersion.Items.Count) { return }
        foreach ($v in $releases) { [void]$ui.NewVersion.Items.Add($v) }
        $ui.NewVersion.SelectedIndex = 0
    }
}
# Formularz dla wybranego modpacka
function Show-PickedPack {
    $ui.PackSearch.Visibility = $ui.FilePick.Visibility = $ui.LoaderRow.Visibility = 'Collapsed'
    $ui.NewForm.Visibility = 'Visible'
    $ui.NewName.Text = $picked.title
    $ui.VersionLabel.Text = 'Wersja modpacka'
    $ui.VersionRow.Visibility = if ($picked.versions) { 'Visible' } else { 'Collapsed' }
    $ui.NewVersion.Items.Clear()
    foreach ($v in $picked.versions) { [void]$ui.NewVersion.Items.Add($v.label) }
    if ($picked.versions) { $ui.NewVersion.SelectedIndex = 0 } else { Update-NewForm }
}
function Get-PickedVersion { if ($ui.NewVersion.SelectedIndex -ge 0) { @($picked.versions)[$ui.NewVersion.SelectedIndex] } }
# Pasek, podpowiedź i mody klienta zależą od tego, co jest wybrane
function Update-NewForm {
    $mc = ''; $loader = ''
    if ($newMode -eq 'custom') {
        $mc = [string]$ui.NewVersion.SelectedItem
        $loader = if ($ui.NewLoader.SelectedItem) { [string]$ui.NewLoader.SelectedItem.Tag } else { 'vanilla' }
        $ui.BannerTitle.Text = "Minecraft $mc"
        $ui.BannerText.Text = if ($loader -eq 'vanilla') { 'Czysta gra bez modów' } else { "Z $($loaderNames[$loader])" }
    } else {
        $from = if ($picked.pack) { $picked.pack } else { Get-PickedVersion }
        if (-not $from) { return }
        $mc = $from.minecraft; $loader = $from.loader
        $ui.BannerTitle.Text = $picked.title
        $ui.BannerText.Text = "Minecraft $mc $(Get-LoaderText $from)"
    }
    $fits = Test-ClientFits $mc $loader
    $ui.NewClient.Visibility = if ($fits) { 'Visible' } else { 'Collapsed' }
    $ui.NewFps.Visibility = if ($newMode -eq 'custom' -and -not $fits -and $loader -ne 'vanilla') { 'Visible' } else { 'Collapsed' }
    $ui.NewNote.Text = if ($loader -eq 'vanilla') { 'Do gry na serwerach online wybierz wersję z Fabric: czysty Minecraft nie obsługuje moda do logowania, więc zagrasz tylko w trybie jednoosobowym.' }
        elseif ($fits) { '' }
        elseif ($loginFor.Count -and -not $loginFor["$mc $loader"]) { "Mod do logowania nie ma jeszcze wydania dla Minecrafta $mc z $($loaderNames[$loader]), więc zagrasz tylko w trybie jednoosobowym. Do gry na serwerach wybierz inną wersję." }
        else { "Mody Black Panther Client działają na Minecrafcie $($cfg.minecraft) z Fabric, więc ten profil ich nie dostanie." }
}
$wanted = 'fabric'     # loader wybrany przez gracza; stara wersja bez niego nie zmienia wyboru
function Update-NewLoaders {
    $mc = [string]$ui.NewVersion.SelectedItem
    if (-not $mc) { return }
    Update-NewForm
    $list = @(Get-Loaders $mc)
    if ($newMode -ne 'custom' -or $mc -ne [string]$ui.NewVersion.SelectedItem) { return }
    $script:filling = $true
    $ui.NewLoader.Items.Clear()
    foreach ($l in $list) { [void]$ui.NewLoader.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Content = $(if ($l -eq 'vanilla') { 'Vanilla (bez modów)' } else { $loaderNames[$l] }); Tag = $l })) }
    $ui.NewLoader.SelectedIndex = [Math]::Max(0, [Array]::IndexOf($list, $wanted))
    $script:filling = $false
}
function Select-Pack($hit) {
    Set-Status "Sprawdzam wersje $($hit.title)..."
    Read-LoginSupport
    if ($hit.curse) {
        $versions = @(Invoke-Web "$curse/wersje?id=$([int]$hit.project_id)" | Where-Object { $loaderNames.ContainsKey([string]$_.loader) } | ForEach-Object {
            [pscustomobject]@{ label = "$($_.name), Minecraft $($_.minecraft) z $($loaderNames[$_.loader])"; minecraft = $_.minecraft; loader = $_.loader; source = $_ } })
        if (-not $versions) { throw "$($hit.title) nie ma wersji, którą launcher umie zainstalować." }
        Set-Status 'Gotowe do startu'
        if ($newMode -ne 'curse') { return }
        $script:picked = [pscustomobject]@{ title = $hit.title; icon = $hit.icon_url; versions = $versions; pack = $null }
        Show-PickedPack
        return
    }
    $all = @(Invoke-Web "$modrinth/project/$($hit.project_id)/version" | Where-Object { @($_.loaders | Where-Object { $loaderNames.ContainsKey($_) }).Count })
    $stable = @($all | Where-Object { $_.version_type -eq 'release' })
    if (-not $stable) { $stable = $all }
    if (-not $stable) { throw "$($hit.title) nie ma wersji, którą launcher umie zainstalować." }
    $versions = foreach ($v in $stable | Sort-Object { [DateTime]$_.date_published } -Descending) {
        $loader = @($v.loaders | Where-Object { $loaderNames.ContainsKey($_) })[0]
        $mc = @($v.game_versions)[-1]
        [pscustomobject]@{ label = "$($v.version_number), Minecraft $mc z $($loaderNames[$loader])"; minecraft = $mc; loader = $loader; source = $v }
    }
    $script:picked = [pscustomobject]@{ title = $hit.title; icon = $hit.icon_url; versions = @($versions); pack = $null }
    Set-Status 'Gotowe do startu'
    if ($newMode -eq 'pack') { Show-PickedPack }
}
# Mody na FPS z Modrinth dla wybranego profilu. Te bez stabilnego wydania dla jego wersji gry są pomijane.
$fpsMods = 'sodium', 'lithium', 'ferrite-core', 'immediatelyfast', 'entityculling', 'badoptimizations', 'moreculling', 'modernfix', 'ixeris'
function Add-FpsMods {
    Set-Status 'Szukam modów na FPS...'
    $list = @(foreach ($id in $fpsMods) { $v = Get-ModVersion $id; if ($v) { $v } })
    if ($list) { Install-Versions @(Add-Dependencies $list) }
    return $list.Count
}
function New-ProfileFromForm {
    $name = $ui.NewName.Text.Trim()
    if (-not $name) { $name = $ui.BannerTitle.Text }
    $script:made = $null
    Show-Work "Tworzę profil $name"
    try { Invoke-Busy {
        $ui.Create.IsEnabled = $false
        try {
            $ram = [int]$ui.NewRam.Value
            if ($newMode -eq 'custom') {
                if (-not $ui.NewVersion.SelectedItem -or -not $ui.NewLoader.SelectedItem) { throw 'Poczekaj, aż wczytają się wersje, i wybierz jedną z nich.' }
                $mc = [string]$ui.NewVersion.SelectedItem; $loader = [string]$ui.NewLoader.SelectedItem.Tag
                $script:made = New-Profile @{ name = $name; minecraft = $mc; loader = $loader; ram = $ram; client = ($ui.NewClient.IsChecked -and (Test-ClientFits $mc $loader)) }
            } else {
                $download = if ($picked.pack) { '' } elseif ($newMode -eq 'curse') { Get-CurseFile (Get-PickedVersion).source } else { Get-PackFile (Get-PickedVersion).source }
                $pack = if ($download) { Read-Pack $download } else { $picked.pack }
                if (-not (Complete-CursePack $pack "Tworzę profil $name")) { Set-Status 'Nie utworzono profilu.'; return }
                $script:made = New-Profile @{ name = $name; minecraft = $pack.minecraft; loader = $pack.loader; loaderVersion = $pack.loaderVersion; ram = $ram; icon = $picked.icon
                    modpack = $(if ($null -ne $pack.client) { '' } else { "$($pack.name) $($pack.number)".Trim() }); client = ($ui.NewClient.IsChecked -and (Test-ClientFits $pack.minecraft $pack.loader)) } { param($target) Install-PackFiles $pack $target }
                if ($download) { Remove-Item -LiteralPath $download }
            }
        } finally { $ui.Create.IsEnabled = $true }
    } } finally { Hide-Work }
    if (-not $script:made) { return }
    Switch-Profile $script:made
    if ($ui.NewFps.Visibility -eq 'Visible' -and $ui.NewFps.IsChecked) {
        Show-Work "Dodaję mody do profilu $name"
        $problem = ''
        try { Invoke-Busy { [void](Add-FpsMods) } } catch { if ($script:closed) { throw }; $problem = $_.Exception.Message } finally { Hide-Work }
        if ($problem) { Show-Info "Profil jest gotowy, ale bez nich. Dodasz je w zakładce Mody.`n`n$problem" 'Nie udało się dodać modów na FPS' }
    }
    Show-Page 'Play'
    Set-Done "Profil $name jest gotowy. Kliknij Graj, a gra sama się pobierze."
}

# ---------------------------------------------------------------- mody
$modRun = 0
$modMeta = @{}
# Nazwa i opis z samego pliku, dla modów spoza Modrinth
function Get-ModMeta($file, $sum) {
    if ($modMeta[$sum]) { return $modMeta[$sum] }
    $meta = [pscustomobject]@{ id = ''; title = ($file.Name -replace '\.jar(\.disabled)?$', ''); text = '' }
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
        try {
            foreach ($name in 'fabric.mod.json', 'quilt.mod.json', 'META-INF/neoforge.mods.toml', 'META-INF/mods.toml') {
                $entry = $zip.GetEntry($name)
                if (-not $entry) { continue }
                $reader = New-Object IO.StreamReader $entry.Open()
                try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
                if ($name -like '*.toml') {
                    if ($text -match '(?m)^\s*modId\s*=\s*"([^"]+)"') { $meta.id = $Matches[1] }
                    if ($text -match '(?m)^\s*displayName\s*=\s*"([^"]+)"') { $meta.title = $Matches[1] }
                    if ($text -match "(?s)description\s*=\s*'''(.*?)'''") { $meta.text = ($Matches[1] -replace '\s+', ' ').Trim() }
                } else {
                    $meta.id = Get-ModId $file.FullName
                    if ($text -match '(?m)^\s{0,4}"name"\s*:\s*"((?:[^"\\]|\\.)+)"') { $meta.title = [regex]::Unescape($Matches[1]) }
                    if ($text -match '(?m)^\s{0,4}"description"\s*:\s*"((?:[^"\\]|\\.)+)"') { $meta.text = ([regex]::Unescape($Matches[1]) -replace '\s+', ' ').Trim() }
                }
                break
            }
        } finally { $zip.Dispose() }
    } catch { }
    $modMeta[$sum] = $meta
    return $meta
}
function Get-TabMods {
    $ours = Get-ClientMods
    $builtIn = [bool]$ui.TabBuiltIn.IsChecked
    @(Get-ModFiles | Where-Object { ($ours -contains ($_.Name -replace '\.disabled$', '')) -eq $builtIn })
}
$modRows = @{}       # gotowe wiersze listy, żeby kolejne wejście w zakładkę niczego nie budowało od nowa
$modShown = ''      # co jest teraz na liście
function Show-ModList {
    $script:modRun = $script:modRun + 1
    $run = $script:modRun
    $builtIn = [bool]$ui.TabBuiltIn.IsChecked
    if ($builtIn) { Add-RiskMod }
    $files = Get-TabMods
    $sums = @(Get-Hashes $files)
    if ($run -ne $script:modRun) { return }
    $found = Get-Updates
    $items = for ($i = 0; $i -lt $files.Count; $i++) {
        $info = $known[$sums[$i]]
        $meta = if (-not $info) {
            if (-not $modMeta[$sums[$i]]) { Update-Window; if ($run -ne $script:modRun) { return } }
            Get-ModMeta $files[$i] $sums[$i]
        }
        $title = if ($info) { $info.title } else { $meta.title }
        $text = if ($info -and $plain[$info.slug]) { $plain[$info.slug] } elseif ($info) { $info.text } elseif ($plain[$meta.id]) { $plain[$meta.id] } else { $meta.text }
        [pscustomobject]@{ key = "$($files[$i].FullName)|$($sums[$i])|$title|$($info.number)|$(if (-not $builtIn) { $found[$sums[$i]].version_number })"; file = $files[$i]; sum = $sums[$i]; title = $title; text = $text; icon = $info.icon; number = $info.number; new = $(if (-not $builtIn) { $found[$sums[$i]] }) }
    }
    $items = @($items | Sort-Object { -not $_.new }, title)
    $shown = "$game|$builtIn|$($current.loader)|$($items.key -join '|')"
    if ($shown -eq $script:modShown) { return }
    $script:modShown = ''
    $offset = $ui.ModScroll.VerticalOffset
    $ui.ModList.Children.Clear()
    if ($modRows.Count -gt 600) { $modRows.Clear() }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    if ($current.loader -eq 'vanilla') { Add-Message $ui.ModList 'Ten profil to czysty Minecraft, więc nie przyjmie modów. Utwórz profil z Fabric, żeby je dodawać.'; return }
    if (-not $files) { Add-Message $ui.ModList $(if ($builtIn) { 'Te mody pojawią się po pierwszym uruchomieniu gry.' } else { 'Nie masz jeszcze własnych modów. Znajdziesz je w zakładce Dodaj z Modrinth.' }) }
    $count = 0
    foreach ($item in $items) {
        # po kilku wierszach oddajemy czas oknu, żeby animacje i kliknięcia się nie zacinały
        if ($watch.ElapsedMilliseconds -gt 10 -or $count -ge 8) { Update-Window; if ($run -ne $script:modRun) { return }; $watch.Restart(); $count = 0 }
        $count++
        $row = $modRows[$item.key]
        if ($row) {
            $row.FindName('toggle').IsChecked = $item.file.Extension -eq '.jar'
            [void]$ui.ModList.Children.Add($row)
            continue
        }
        $row = $modRows[$item.key] = New-Row 'ModRow'
        $row.FindName('title').Text = $item.title
        $row.FindName('text').Text = if ($item.text) { $item.text } else { 'Autor nie dodał opisu.' }
        $row.FindName('number').Text = if ($item.new) { "$($item.number) → $($item.new.version_number)" } else { [string]$item.number }
        # w wierszu mieści się początek opisu, reszta jest w dymku
        $row.ToolTip = New-Object Windows.Controls.TextBlock -Property @{ Text = "$($row.FindName('text').Text)`n$($item.file.Name)"; TextWrapping = 'Wrap'; MaxWidth = 420 }
        if ($builtIn -and -not $item.icon) { $row.FindName('icon').Source = $ui.Logo.Source } else { Set-RowIcon $row $item.icon $item.title }
        $main = $row.FindName('main'); $remove = $row.FindName('remove'); $toggle = $row.FindName('toggle')
        if ($item.new) {
            $row.FindName('number').Foreground = $accent
            $main.Content = 'Aktualizuj'; $main.Tag = $item.sum
            $main.Add_Click({ param($sender) Invoke-Safe { Update-UserMods @($sender.Tag); Update-ModList } })
        } else { $main.Visibility = 'Collapsed' }
        if ($builtIn) { $remove.Visibility = 'Collapsed' }
        $remove.Tag = $toggle.Tag = $item.file.FullName
        $remove.Add_Click({ param($sender) Invoke-Safe {
            Assert-Closed
            if (Confirm-Action (Split-Path $sender.Tag -Leaf) 'Usuń' 'Anuluj' 'Usunąć ten mod?') { Remove-Item -LiteralPath $sender.Tag; Update-ModList }
        } })
        $toggle.IsChecked = $item.file.Extension -eq '.jar'
        $toggle.Add_Click({ param($sender) Invoke-Safe {
            try {
                Assert-Closed
                $path = [string]$sender.Tag
                $key = Get-RiskKey (Split-Path $path -Leaf)
                if ($key) {
                    if (-not (Switch-Risk $key $sender.IsChecked)) { $sender.IsChecked = -not $sender.IsChecked; return }
                    Update-ModList
                    return
                }
                $target = if ($sender.IsChecked) { $path -replace '\.disabled$', '' } else { "$path.disabled" }
                Move-Item -LiteralPath $path -Destination $target -ErrorAction Stop
            } catch { $sender.IsChecked = -not $sender.IsChecked; throw }
            Update-ModList
        } })
        [void]$ui.ModList.Children.Add($row)
    }
    $script:modShown = $shown
    $ui.ModScroll.ScrollToVerticalOffset($offset)
}
# Lista paczek zasobów albo shaderów z folderu gry
function Show-PackList {
    $script:modRun = $script:modRun + 1
    $run = $script:modRun; $kind = $addKind; $folder = $kinds[$kind].folder
    $files = @(Get-Packs $kind)
    $zips = @($files | Where-Object { -not $_.PSIsContainer })
    $sums = @{}; $list = @(Get-Hashes $zips)
    for ($i = 0; $i -lt $zips.Count; $i++) { $sums[$zips[$i].Name] = $list[$i] }
    if ($run -ne $script:modRun) { return }
    $found = Get-PackUpdates
    $active = @(Get-ActivePacks $kind)
    $items = foreach ($f in $files) {
        $sum = $sums[$f.Name]; $info = if ($sum) { $known[$sum] }
        [pscustomobject]@{ file = $f; sum = $sum; info = $info; on = $active -contains $f.Name; new = $(if ($sum) { $found[$sum] })
            # w nazwach plików bywają kody kolorów z gry
            title = $(if ($info) { $info.title } else { (($f.Name -replace '\.zip$', '') -replace "$([char]0xA7).", '').Trim(' ', '!') }) }
    }
    $offset = $ui.ModScroll.VerticalOffset
    $script:modShown = ''
    $ui.ModList.Children.Clear()
    if (-not $items) { Add-Message $ui.ModList $kinds[$kind].none; return }
    $count = 0
    foreach ($item in $items | Sort-Object { -not $_.new }, { -not $_.on }, title) {
        if (++$count % 8 -eq 0) { Update-Window; if ($run -ne $script:modRun) { return } }
        $row = New-Row 'ModRow'
        $row.FindName('title').Text = if ($item.title) { $item.title } else { $item.file.Name }
        $row.FindName('text').Text = if ($item.info) { $item.info.text } else { 'Dodane z pliku, spoza Modrinth.' }
        $row.FindName('number').Text = if ($item.new) { "$($item.info.number) → $($item.new.version_number)" } else { [string]$item.info.number }
        # w wierszu mieści się początek opisu, reszta jest w dymku
        $row.ToolTip = New-Object Windows.Controls.TextBlock -Property @{ Text = "$($row.FindName('text').Text)`n$($item.file.Name)"; TextWrapping = 'Wrap'; MaxWidth = 420 }
        Set-RowIcon $row $item.info.icon $item.title
        $main = $row.FindName('main'); $remove = $row.FindName('remove'); $toggle = $row.FindName('toggle')
        if ($item.new) {
            $row.FindName('number').Foreground = $accent
            $main.Content = 'Aktualizuj'; $main.Tag = $item.sum
            $main.Add_Click({ param($sender) Invoke-Safe { Update-UserPacks $addKind @($sender.Tag); Update-ModList } })
        } else { $main.Visibility = 'Collapsed' }
        $remove.Tag = $toggle.Tag = $item.file.Name
        $remove.Add_Click({ param($sender) Invoke-Safe {
            Assert-Closed
            if (-not (Confirm-Action $sender.Tag 'Usuń' 'Anuluj' $(if ($addKind -eq 'shader') { 'Usunąć ten shader?' } else { 'Usunąć tę paczkę?' }))) { return }
            $name = $sender.Tag; $path = "$(Get-PackDir $addKind)\$name"
            if ((Get-ActivePacks $addKind) -contains $name) { [void](Set-Pack $addKind $name $false) }
            Add-Type -AssemblyName Microsoft.VisualBasic
            if (Test-Path -LiteralPath $path -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            Update-ModList
            Set-Done "$name jest w Koszu."
        } })
        $toggle.IsChecked = $item.on
        $toggle.Add_Click({ param($sender) Invoke-Safe {
            $want = [bool]$sender.IsChecked
            try {
                Assert-Closed
                if ($addKind -eq 'shader' -and $want -and -not (Add-Iris)) { $sender.IsChecked = $false; return }
                if (-not (Set-Pack $addKind $sender.Tag $want)) { throw 'Uruchom najpierw grę raz, żeby zapisała swoje ustawienia.' }
            } catch { $sender.IsChecked = -not $want; throw }
            # naraz działa tylko jeden shader
            if ($addKind -eq 'shader') { Update-ModList }
        } })
        [void]$ui.ModList.Children.Add($row)
    }
    $ui.ModScroll.ScrollToVerticalOffset($offset)
}
function Update-PackBar {
    $count = (Get-PackUpdates).Count; $search = [bool]$ui.TabSearch.IsChecked
    $ui.ModQuery.Visibility = if ($search) { 'Visible' } else { 'Collapsed' }
    $ui.ModBar.Visibility = $ui.ModButtons.Visibility = if ($search) { 'Collapsed' } else { 'Visible' }
    $ui.CheckMods.Visibility = $ui.AddMods.Visibility = 'Visible'
    $ui.UpdateAll.Visibility = if ($count -gt 1) { 'Visible' } else { 'Collapsed' }
    $ui.ModBarText.Text = if ($script:checking) { 'Sprawdzam na Modrinth, czy są nowe wersje...' }
        elseif ($count) { "Nowe wersje na Modrinth: $count. Nic się nie zmieni, dopóki nie klikniesz Aktualizuj." }
        elseif ($updates["$game|$addKind"]) { 'Wszystko, co jest na Modrinth, ma najnowszą wersję.' }
        elseif ($addKind -eq 'shader') { 'Naraz działa jeden shader. Mocno obciążają kartę graficzną.' }
        else { 'Włączone paczki zobaczysz w grze przy następnym uruchomieniu.' }
}
function Update-ModBar {
    $count = (Get-Updates).Count
    $ui.NavMods.Content = if ($count) { "Mody ($count)" } else { 'Mody' }
    $ui.TabBuiltIn.Visibility = if ($current.client -and $addKind -eq 'mod') { 'Visible' } else { 'Collapsed' }
    $ui.TabUser.Content = if ($addKind -eq 'mod') { 'Twoje mody' } else { $kinds[$addKind].yours }
    if ($addKind -ne 'mod') { Update-PackBar; return }
    $search = [bool]$ui.TabSearch.IsChecked; $builtIn = [bool]$ui.TabBuiltIn.IsChecked
    $ui.ModQuery.Visibility = if ($search) { 'Visible' } else { 'Collapsed' }
    $ui.ModBar.Visibility = if ($search -or $current.loader -eq 'vanilla') { 'Collapsed' } else { 'Visible' }
    $ui.ModButtons.Visibility = if ($search -or $current.loader -eq 'vanilla') { 'Collapsed' } else { 'Visible' }
    $ui.CheckMods.Visibility = $ui.AddMods.Visibility = if ($builtIn) { 'Collapsed' } else { 'Visible' }
    $ui.UpdateAll.Visibility = if ($count -gt 1 -and -not $builtIn) { 'Visible' } else { 'Collapsed' }
    $ui.ModBarText.Text = if ($builtIn) { 'Te mody tworzą Black Panther Client i aktualizują się same razem z launcherem.' }
        elseif ($script:checking) { 'Sprawdzam na Modrinth, czy są nowe wersje...' }
        elseif ($count) { "Nowe stabilne wersje na Modrinth: $count. Nic się nie zmieni, dopóki nie klikniesz Aktualizuj." }
        elseif ($updates[$game]) { 'Twoje mody mają najnowsze stabilne wersje.' }
        else { 'Kliknij Sprawdź wersje, żeby porównać mody z Modrinth.' }
}
function Update-ModList {
    Update-ModBar
    if ($ui.TabSearch.IsChecked) { return }
    $kind = $addKind
    if ($kind -eq 'mod') { Show-ModList } else { Show-PackList }
    # opisy i ikony przychodzą z Modrinth; bez internetu zostają nazwy z plików
    try {
        $files = if ($kind -eq 'mod') { Get-TabMods } else { @(Get-Packs $kind | Where-Object { -not $_.PSIsContainer }) }
        if ((Update-ModInfo (Get-Hashes $files)) -and $kind -eq $addKind -and -not $ui.TabSearch.IsChecked) { if ($kind -eq 'mod') { Show-ModList } else { Show-PackList } }
    } catch { if ($script:closed) { throw } }
}
# Sprawdza wersje w tle: po starcie launchera i po zmianie profilu
function Start-ModCheck([switch]$loud) {
    if ($script:checking) { return }
    $script:checking = $true
    try { Update-ModBar; Update-ModUpdates } catch { if ($loud) { throw } } finally { $script:checking = $false; if (-not $script:closed) { Update-ModBar } }
    # także przy zamkniętej zakładce: lista czeka gotowa, zanim ktoś ją otworzy
    if (-not $script:closed) { Update-ModList }
}

# ---------------------------------------------------------------- wyszukiwarka Modrinth
$searchRun = 0
function Search-Projects($type, $list, $query, $offset) {
    $script:searchRun = $script:searchRun + 1
    $run = $script:searchRun
    if ($type -notin 'modpack', 'curse') { $script:modShown = ''; $script:modRun = $script:modRun + 1 }
    if (-not $offset) { $list.Children.Clear(); Add-Message $list 'Szukam...' }
    if ($type -eq 'mod') {
        if ($current.loader -eq 'vanilla') { $list.Children.Clear(); Add-Message $list 'Ten profil to czysty Minecraft, więc nie przyjmie modów. Utwórz profil z Fabric, żeby je dodawać.'; return }
        $sums = @(Get-Hashes (Get-ModFiles))
        [void](Update-ModInfo $sums)
        $mine = @($sums | ForEach-Object { if ($known[$_]) { $known[$_].project } })
    } elseif ($kinds[$type]) {
        if ($type -eq 'shader' -and $current.loader -eq 'vanilla') { $list.Children.Clear(); Add-Message $list 'Ten profil to czysty Minecraft, a shadery potrzebują moda. Utwórz profil z Fabric, żeby je dodawać.'; return }
        $sums = @(Get-Hashes @(Get-Packs $type | Where-Object { -not $_.PSIsContainer }))
        [void](Update-ModInfo $sums)
        $mine = @($sums | ForEach-Object { if ($known[$_]) { $known[$_].project } })
    }
    $answer = Find-Project $type $query.Trim() $offset
    if ($run -ne $script:searchRun) { return }
    if ($offset) { $list.Children.RemoveAt($list.Children.Count - 1) } else { $list.Children.Clear() }
    if (-not $answer.total_hits) { Add-Message $list 'Nic nie znaleziono. Spróbuj krótszej nazwy, najlepiej po angielsku.' }
    foreach ($hit in $answer.hits) {
        Update-Window
        if ($run -ne $script:searchRun) { return }
        $row = New-Row 'ModRow'
        $row.FindName('toggle').Visibility = $row.FindName('remove').Visibility = 'Collapsed'
        $row.FindName('title').Text = $hit.title
        $row.FindName('number').Text = 'pobrań: ' + $(if ($hit.downloads -ge 1000000) { '{0:0.#} mln' -f ($hit.downloads / 1000000) } elseif ($hit.downloads -ge 1000) { '{0:0} tys.' -f ($hit.downloads / 1000) } else { $hit.downloads })
        $row.FindName('text').Text = if ($plain[$hit.slug]) { $plain[$hit.slug] } else { $hit.description }
        Set-RowIcon $row $hit.icon_url $hit.title
        $main = $row.FindName('main')
        $main.Tag = $hit
        if ($type -in 'modpack', 'curse') {
            $main.Content = 'Wybierz'
            $main.Add_Click({ param($sender) Invoke-Safe { Select-Pack $sender.Tag } })
        } elseif ($mine -contains $hit.project_id) { $main.Content = 'Dodano'; $main.IsEnabled = $false }
        else {
            $main.Content = 'Dodaj'
            $main.Add_Click({ param($sender) Invoke-Safe {
                Assert-Prepared
                $sender.IsEnabled = $false; $sender.Content = 'Dodaję...'
                try {
                    if ($addKind -eq 'mod') { Add-Mod $sender.Tag.project_id $sender.Tag.title }
                    elseif (-not (Add-Pack $addKind $sender.Tag)) { $sender.IsEnabled = $true; $sender.Content = 'Dodaj'; return }
                    $sender.Content = 'Dodano'
                } catch { $sender.IsEnabled = $true; $sender.Content = 'Dodaj'; throw }
            } })
        }
        [void]$list.Children.Add($row)
    }
    $next = $offset + @($answer.hits).Count
    if ($next -lt $answer.total_hits) {
        $more = New-Object Windows.Controls.Button -Property @{ Content = 'Pokaż więcej'; Margin = '0,4,8,6'; Tag = @($type, $list, $query, $next) }
        $more.Add_Click({ param($sender) Invoke-Safe { $sender.IsEnabled = $false; $a = $sender.Tag; Search-Projects $a[0] $a[1] $a[2] $a[3] } })
        [void]$list.Children.Add($more)
    }
}
# Szukamy chwilę po ostatnim naciśniętym klawiszu
$typing = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromMilliseconds(450) }
$typing.Add_Tick({
    $typing.Stop()
    Invoke-Safe {
        if ($ui.PageNew.Visibility -eq 'Visible') { Search-Projects $(if ($newMode -eq 'curse') { 'curse' } else { 'modpack' }) $ui.PackList $ui.PackQuery.Text 0 }
        else { Search-Projects $addKind $ui.ModList $ui.ModQuery.Text 0 }
    }
})

# ---------------------------------------------------------------- naprawa
function Invoke-Repair {
    Assert-Closed
    if (-not ($ui.FixGame.IsChecked -or $ui.FixMods.IsChecked -or $ui.FixOptions.IsChecked -or $ui.FixTemp.IsChecked -or $ui.FixPacks.IsChecked)) { throw 'Zaznacz przynajmniej jedną opcję.' }
    if (-not (Confirm-Action "Dotyczy profilu $($current.name). Światy zostaną nietknięte." 'Napraw' 'Anuluj' 'Wykonać zaznaczone naprawy?')) { return }
    $dirs = @(Get-GameDirs)
    # bez launch.json następny start sprawdzi sumy wszystkich plików i pobierze tylko uszkodzone
    if ($ui.FixGame.IsChecked -and (Test-Path -LiteralPath $launchFile)) { Remove-Item -LiteralPath $launchFile }
    if ($ui.FixMods.IsChecked -and (Test-Path -LiteralPath "$game\blackpanther-mods.txt")) {
        foreach ($name in Get-Content -LiteralPath "$game\blackpanther-mods.txt" -Encoding UTF8) {
            if ($name -and (Test-Path -LiteralPath "$game\mods\$name")) { Remove-Item -LiteralPath "$game\mods\$name" }
        }
    }
    if ($ui.FixPacks.IsChecked) { foreach ($options in $dirs | ForEach-Object { "$_\options.txt" } | Where-Object { Test-Path -LiteralPath $_ }) {
        $lines = @(Get-Content -LiteralPath $options -Encoding UTF8) -replace '^resourcePacks:.*', 'resourcePacks:["vanilla"]'
        [IO.File]::WriteAllLines($options, [string[]]$lines, $utf8)
    } }
    if ($ui.FixOptions.IsChecked) { foreach ($options in $dirs | ForEach-Object { "$_\options.txt" } | Where-Object { Test-Path -LiteralPath $_ }) { Move-Item -LiteralPath $options -Destination "$options.bak" -Force } }
    if ($ui.FixTemp.IsChecked) {
        foreach ($p in $dirs | ForEach-Object { "$_\logs", "$_\crash-reports" }) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
        if (Test-Path -LiteralPath "$game\mods") { Get-ChildItem -LiteralPath "$game\mods" -Filter *.tmp | ForEach-Object { Remove-Item -LiteralPath $_.FullName } }
    }
    Set-Done 'Naprawione. Brakujące pliki pobiorą się przy następnym uruchomieniu.'
}

# ---------------------------------------------------------------- kopia zapasowa
# Kopie leżą w folderze "kopie" obok launchera, więc da się je też przenieść na inny komputer.
$backupDir = "$root\kopie"
$backupCode = @'
using System; using System.Collections.Generic; using System.IO; using System.IO.Compression; using System.Linq; using System.Text; using System.Threading.Tasks;
public static class BpBackup {
    public static volatile int Percent; public static volatile bool Stop;
    // tylko to, co wymienione: konta gracza leżą w innych folderach gry albo w plikach config\ias*
    static bool Allowed(string path) {
        var parts = path.Split('/');
        foreach (var p in parts) if (p.Trim().Length == 0 || p.EndsWith(".") || p.EndsWith(" ") || p.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return false;
        if (parts.Length == 1) return new[] { "options.txt", "optionsof.txt", "optionsshaders.txt", "servers.dat", "crosshair_config.ccmcfg" }.Contains(path.ToLowerInvariant());
        if (parts[0] == "config") return !parts[1].StartsWith("ias", StringComparison.OrdinalIgnoreCase);
        return parts[0] == "saves" && parts.Length > 2 && parts[parts.Length - 1] != "session.lock";
    }
    static void Find(string dir, string name, List<string> list) {
        foreach (var f in Directory.GetFiles(dir)) { string n = name + Path.GetFileName(f); if (Allowed(n)) list.Add(n); }
        foreach (var d in Directory.GetDirectories(dir)) {
            if ((File.GetAttributes(d) & FileAttributes.ReparsePoint) != 0) continue;
            string n = name + Path.GetFileName(d) + "/";
            if (name.Length > 0 || n == "saves/" || n == "config/") Find(d, n, list);
        }
    }
    static void Copy(Stream from, Stream to, byte[] part, ref long done, long total) {
        int n;
        while ((n = from.Read(part, 0, part.Length)) > 0) { if (Stop) throw new OperationCanceledException(); to.Write(part, 0, n); done += n; Percent = (int)(100 * done / Math.Max(1, total)); }
    }
    static void NeedSpace(string folder, long size) {
        var drive = new DriveInfo(Path.GetPathRoot(Path.GetFullPath(folder)));
        if (drive.AvailableFreeSpace < size + (200L << 20)) throw new IOException("Na dysku " + drive.Name + " jest za mało miejsca. Zwolnij około " + (size + (200L << 20) - drive.AvailableFreeSpace + (1 << 20) - 1) / (1 << 20) + " MB i spróbuj ponownie.");
    }
    public static Task<bool> Save(string game, string file, string minecraft) {
        Percent = 0; Stop = false;
        return Task.Run(() => {
            var list = new List<string>(); Find(game, "", list);
            long total = 0, done = 0; foreach (var n in list) total += new FileInfo(game + "\\" + n).Length;
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            NeedSpace(file, total);
            string tmp = file + ".tmp"; var part = new byte[1 << 17];
            try {
                using (var data = File.Create(tmp)) using (var zip = new ZipArchive(data, ZipArchiveMode.Create)) {
                    using (var w = new StreamWriter(zip.CreateEntry("kopia.txt").Open(), new UTF8Encoding(false))) w.Write(minecraft);
                    foreach (var n in list) {
                        var entry = zip.CreateEntry(n, CompressionLevel.Fastest);
                        var time = File.GetLastWriteTime(game + "\\" + n); if (time.Year >= 1980 && time.Year < 2108) entry.LastWriteTime = time;
                        using (var from = new FileStream(game + "\\" + n, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) using (var to = entry.Open()) Copy(from, to, part, ref done, total);
                    }
                }
                File.Move(tmp, file);
            } catch { File.Delete(tmp); throw; }
            return true;
        });
    }
    // wersja Minecrafta i nazwy światów
    public static object[] Read(string file) {
        try {
            using (var zip = ZipFile.OpenRead(file)) {
                var note = zip.GetEntry("kopia.txt"); if (note == null) throw new InvalidDataException();
                using (var r = new StreamReader(note.Open(), Encoding.UTF8)) return new object[] { r.ReadToEnd().Trim(), zip.Entries.Select(e => e.FullName).Where(n => n.StartsWith("saves/") && Allowed(n)).Select(n => n.Split('/')[1]).Distinct().ToArray() };
            }
        } catch (InvalidDataException) { throw new InvalidDataException("Ten plik nie jest kopią zapasową z Black Panther albo jest uszkodzony."); }
    }
    static bool Exists(string p) { return File.Exists(p) || Directory.Exists(p); }
    static void Move(string from, string to) { Directory.CreateDirectory(Path.GetDirectoryName(to)); if (Directory.Exists(from)) Directory.Move(from, to); else File.Move(from, to); }
    // Najpierw rozpakowuje wszystko obok, dopiero potem podmienia. Przy błędzie wraca to, co było.
    public static Task<bool> Restore(string file, string game, string old) {
        Percent = 0; Stop = false;
        return Task.Run(() => {
            string stage = game + "\\.kopia"; if (Directory.Exists(stage)) Directory.Delete(stage, true);
            var units = new List<string>(); var part = new byte[1 << 17];
            try {
                using (var zip = ZipFile.OpenRead(file)) {
                    var list = zip.Entries.Where(e => Allowed(e.FullName)).ToList();
                    long total = list.Sum(e => e.Length), done = 0; NeedSpace(game, total);
                    foreach (var e in list) {
                        string to = stage + "\\" + e.FullName.Replace('/', '\\'); Directory.CreateDirectory(Path.GetDirectoryName(to));
                        using (var from = e.Open()) using (var data = File.Create(to)) Copy(from, data, part, ref done, total);
                        File.SetLastWriteTime(to, e.LastWriteTime.LocalDateTime);
                        // świat podmieniany jest w całości, ustawienia plik po pliku
                        string unit = e.FullName.StartsWith("saves/") ? "saves\\" + e.FullName.Split('/')[1] : e.FullName.Replace('/', '\\');
                        if (!units.Contains(unit, StringComparer.OrdinalIgnoreCase)) units.Add(unit);
                    }
                }
                var undo = new Stack<string[]>();
                try {
                    foreach (var u in units) {
                        if (Exists(game + "\\" + u)) { Move(game + "\\" + u, old + "\\" + u); undo.Push(new[] { old + "\\" + u, game + "\\" + u }); }
                        Move(stage + "\\" + u, game + "\\" + u); undo.Push(new[] { game + "\\" + u, stage + "\\" + u });
                    }
                } catch { while (undo.Count > 0) { var m = undo.Pop(); Move(m[0], m[1]); } throw; }
            } finally { try { if (Directory.Exists(stage)) Directory.Delete(stage, true); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
            return true;
        });
    }
}
'@
function Initialize-Backup {
    if (-not ('BpBackup' -as [type])) { Add-Type -ReferencedAssemblies System.IO.Compression, System.IO.Compression.FileSystem, System.Core -TypeDefinition $backupCode }
    foreach ($world in Get-SubFolders "$game\saves") { if ([BpServers]::InUse($world.FullName)) { throw "Świat $($world.Name) jest teraz otwarty w innej grze. Wyjdź z niego i spróbuj ponownie." } }
}
function Wait-Backup($task, $label) {
    $ui.Progress.Value = 0; $ui.Progress.Visibility = 'Visible'
    try {
        Set-Status $label
        Wait-Until { $task.IsCompleted } { $ui.Progress.Value = [BpBackup]::Percent }
    } catch { [BpBackup]::Stop = $true; try { $task.Wait() } catch { }; throw } finally { $ui.Progress.Visibility = 'Collapsed' }
    if ($task.IsFaulted) { throw $task.Exception.Flatten().InnerExceptions[0].GetBaseException().Message }
    $task.Result
}
function New-Backup {
    Invoke-Busy {
        if (-not (Test-GameFolder $game)) { throw 'Najpierw uruchom grę przyciskiem Graj.' }
        Initialize-Backup
        $name = "$(($current.name -replace '[\\/:*?"<>|]', '_').Trim()) $((Get-Date).ToString('yyyy-MM-dd HH.mm.ss')).zip"
        [void](Wait-Backup ([BpBackup]::Save($game, "$backupDir\$name", $current.minecraft)) 'Robię kopię zapasową...')
        Set-Done "Kopia zapasowa gotowa ($(Format-Size (Get-Item -LiteralPath "$backupDir\$name").Length))."
    }
}
function Restore-Backup {
    Assert-Closed
    $files = @(if (Test-Path -LiteralPath $backupDir) { Get-ChildItem -LiteralPath $backupDir -Filter *.zip | Sort-Object LastWriteTime -Descending })
    if (-not $files) { throw 'Nie ma jeszcze żadnej kopii. Zrób ją przyciskiem Zrób kopię.' }
    $script:backupPick = $null
    $rows = foreach ($file in $files) {
        $row = New-Row 'BackupRow'
        $row.FindName('title').Text = $file.BaseName -replace ' \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d$'
        $row.FindName('text').Text = "$($file.LastWriteTime.ToString('dd.MM.yyyy, HH:mm')), $(Format-Size $file.Length)"
        $pick = $row.FindName('pick')
        $pick.Tag = $file.FullName
        $pick.Add_Click({ param($sender) $script:backupPick = $sender.Tag; Close-Dialog $true })
        $row
    }
    $folder = Show-Dialog '' 'Którą kopię przywrócić?' @($rows) 'Otwórz folder' 'Zamknij'
    if (-not $script:backupPick) { if ($folder) { Start-Process explorer.exe "`"$backupDir`"" }; return }
    Initialize-Backup
    $minecraft, $worlds = [BpBackup]::Read($script:backupPick)
    if (Test-Newer @{ Version = $minecraft }) { throw "Ta kopia jest z Minecrafta $minecraft, a profil $($current.name) ma starszą wersję. Świat mógłby się zepsuć. Wybierz profil z taką samą albo nowszą wersją." }
    $list = @(if ($worlds) { @{ title = 'Światy'; text = $worlds -join ', ' } }) + @{ title = 'Ustawienia'; text = 'Gra, mody i lista serwerów.' }
    if (-not (Confirm-Action 'Obecne światy i ustawienia, które kopia zastąpi, trafią do folderu przed-przywroceniem w folderze gry. Reszta zostanie bez zmian.' 'Przywróć' 'Anuluj' "Przywrócić do profilu $($current.name)?" $list)) { return }
    Invoke-Busy {
        [void](Wait-Backup ([BpBackup]::Restore($script:backupPick, $game, "$game\przed-przywroceniem\$((Get-Date).ToString('yyyy-MM-dd HH.mm.ss'))")) 'Przywracam kopię zapasową...')
        Set-Done 'Kopia przywrócona.'
    }
}

# ---------------------------------------------------------------- zrzuty ekranu
function Show-Shots([switch]$more) {
    if (-not $more) { $script:shotCount = 30; $ui.ShotScroll.ScrollToTop() } else { $script:shotCount += 30 }
    $files = @(Get-GameDirs | ForEach-Object { "$_\screenshots" } | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter *.png -File } | Sort-Object LastWriteTime -Descending)
    $ui.ShotsText.Text = if ($files) { "Profil $($current.name). Skopiowany zrzut wkleisz na Discordzie przez Ctrl+V." } else { '' }
    $ui.ShotList.Children.Clear()
    $ui.MoreShots.Visibility = if ($files.Count -gt $script:shotCount) { 'Visible' } else { 'Collapsed' }
    if (-not $files) { Add-Message $ui.ShotList 'Nie ma jeszcze zrzutów. W grze zrobisz je klawiszem F2.'; return }
    foreach ($file in $files | Select-Object -First $script:shotCount) {
        $card = New-Row 'ShotCard'
        $card.FindName('time').Text = $file.LastWriteTime.ToString('dd.MM.yyyy, HH:mm')
        $open = $card.FindName('open'); $copy = $card.FindName('copy')
        $open.Tag = $copy.Tag = $file.FullName
        $open.Add_Click({ param($sender) Invoke-Safe { Start-Process -FilePath $sender.Tag } })
        $copy.Add_Click({ param($sender) Invoke-Safe {
            # bez przezroczystości, bo część programów wkleiłaby czarny obraz
            $image = New-Object Windows.Media.Imaging.FormatConvertedBitmap (Get-Picture $sender.Tag), ([Windows.Media.PixelFormats]::Bgr24), $null, 0
            [Windows.Clipboard]::SetImage($image)
            Set-Done 'Skopiowano zrzut. Wklej go przez Ctrl+V.'
        } })
        [BpIcons]::Thumb($file.FullName, $card.FindName('picture'))
        [void]$ui.ShotList.Children.Add($card)
    }
}

# ---------------------------------------------------------------- skiny
# Zapisane skiny to pliki w folderze "skiny": nazwa.png, a z wąskimi rękami nazwa.slim.png.
# Launcher nie zna logowania gracza, więc wybrany skin zostawia w folderze gry, a zakłada go mod klienta.
$skinDir = "$root\skiny"
# Z pamięci, nie ze ścieżki: Windows pamięta obraz po ścieżce i pod tą samą nazwą pokazałby stary skin
function Read-Skin([byte[]]$data) {
    $image = New-Object Windows.Media.Imaging.BitmapImage
    try { $image.BeginInit(); $image.CacheOption = 'OnLoad'; $image.StreamSource = New-Object IO.MemoryStream (, $data); $image.EndInit() } catch { throw 'To nie jest skin. Plik musi mieć 64 na 64 piksele.' }
    return $image
}
function Test-SlimSkin([byte[]]$data) {
    $image = Read-Skin $data
    if ($image.PixelWidth -ne 64 -or $image.PixelHeight -notin 64, 32) { throw 'To nie jest skin. Plik musi mieć 64 na 64 piksele.' }
    if ($image.PixelHeight -eq 32) { return $false }
    # przy wąskich rękach czwarta kolumna ręki jest pusta
    $pixel = New-Object byte[] 4
    (New-Object Windows.Media.Imaging.FormatConvertedBitmap $image, ([Windows.Media.PixelFormats]::Bgra32), $null, 0).CopyPixels((New-Object Windows.Int32Rect 54, 20, 1, 1), $pixel, 4, 0)
    return $pixel[3] -eq 0
}
# Postać od przodu, złożona z kawałków obrazu skina
function New-SkinView($path, [bool]$slim, $size = 5) {
    $image = Read-Skin ([IO.File]::ReadAllBytes($path))
    $old = $image.PixelHeight -eq 32
    $arm = if ($slim) { 3 } else { 4 }
    # x i y na obrazie, szerokość, wysokość, miejsce na podglądzie, odbicie
    $parts = @(@(4, 20, 4, 12, 4, 20), @(20, 20, 8, 12, 4, 8), @(44, 20, $arm, 12, (4 - $arm), 8), @(8, 8, 8, 8, 4, 0))
    $parts += if ($old) { @(4, 20, 4, 12, 8, 20, 1), @(44, 20, 4, 12, 12, 8, 1) } else {
        @(20, 52, 4, 12, 8, 20), @(36, 52, $arm, 12, 12, 8), @(4, 36, 4, 12, 4, 20), @(4, 52, 4, 12, 8, 20), @(20, 36, 8, 12, 4, 8), @(44, 36, $arm, 12, (4 - $arm), 8), @(52, 52, $arm, 12, 12, 8)
    }
    $parts += , @(40, 8, 8, 8, 4, 0)
    $view = New-Object Windows.Controls.Canvas -Property @{ Width = 16 * $size; Height = 32 * $size }
    foreach ($p in $parts) {
        $piece = New-Object Windows.Controls.Image -Property @{ Width = $p[2] * $size; Height = $p[3] * $size; Stretch = 'Fill' }
        $piece.Source = New-Object Windows.Media.Imaging.CroppedBitmap $image, (New-Object Windows.Int32Rect $p[0], $p[1], $p[2], $p[3])
        [Windows.Media.RenderOptions]::SetBitmapScalingMode($piece, 'NearestNeighbor')
        if ($p.Count -gt 6) { $piece.RenderTransformOrigin = '0.5,0.5'; $piece.RenderTransform = New-Object Windows.Media.ScaleTransform -1, 1 }
        [Windows.Controls.Canvas]::SetLeft($piece, $p[4] * $size); [Windows.Controls.Canvas]::SetTop($piece, $p[5] * $size)
        [void]$view.Children.Add($piece)
    }
    return $view
}
function Get-SkinName($path) { [IO.Path]::GetFileName($path) -replace '(\.slim)?\.png$', '' }
function Get-SkinFiles { if (Test-Path -LiteralPath $skinDir) { Get-ChildItem -LiteralPath $skinDir -Filter *.png -File | Sort-Object CreationTime -Descending } }
function Save-Skin([byte[]]$data, $name) {
    [void][IO.Directory]::CreateDirectory($skinDir)
    $end = if (Test-SlimSkin $data) { '.slim.png' } else { '.png' }
    $name = ($name -replace '[^\p{L}\p{N} _\-]', '').Trim()
    if (-not $name) { $name = 'Skin' }
    if ($name.Length -gt 40) { $name = $name.Substring(0, 40) }
    $used = @(Get-SkinFiles | ForEach-Object { Get-SkinName $_.FullName })
    $free = $name
    for ($n = 2; $used -contains $free; $n++) { $free = "$name $n" }
    [IO.File]::WriteAllBytes("$skinDir\$free$end", $data)
}
# Publiczny skin dowolnego gracza prosto od Mojang
function Add-PlayerSkin($nick) {
    if ($nick -notmatch '^[A-Za-z0-9_]{2,16}\z') { throw 'Wpisz nick gracza.' }
    $ui.SkinAdd.IsEnabled = $false
    try {
        Set-Status "Szukam skina gracza $nick..."
        $player = try { Invoke-Web "https://api.mojang.com/users/profiles/minecraft/$nick" } catch { if ($_.Exception.Message -notmatch ' 404\.$') { throw }; $null }
        if (-not $player.id) { throw "Nie ma konta $nick." }
        $profile = Invoke-Web "https://sessionserver.mojang.com/session/minecraft/profile/$($player.id)"
        $value = @($profile.properties | Where-Object { $_.name -eq 'textures' })[0].value
        $skin = ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($value)) | ConvertFrom-Json).textures.SKIN
        if ($skin.url -notmatch '^https?://textures\.minecraft\.net/texture/[0-9a-f]+\z') { throw "Gracz $nick ma zwykły skin z gry." }
        $task = $web.GetByteArrayAsync($skin.url -replace '^http:', 'https:')
        Wait-Until { $task.IsCompleted }
        if ($task.Status -ne 'RanToCompletion') { throw 'Nie udało się pobrać skina. Spróbuj ponownie.' }
        Save-Skin $task.Result ([string]$player.name)
        $ui.SkinNick.Text = ''
        Show-Skins
        Set-Done "Zapisano skin gracza $($player.name)."
    } finally { $ui.SkinAdd.IsEnabled = $true }
}
function Set-Skin($path) {
    if ($current.multi) { throw 'Skin zmienisz na zwykłym profilu, nie na multikontach.' }
    if (-not $current.client) { throw 'Skin zakłada mod Black Panther Client, a ten profil go nie ma. Wybierz inny profil.' }
    $config = "$game\config"
    [void][IO.Directory]::CreateDirectory($config)
    Remove-Item -LiteralPath "$config\blackpanther-skin-wynik.json", "$config\blackpanther-skin.json" -ErrorAction SilentlyContinue
    [IO.File]::Copy($path, "$config\blackpanther-skin.png", $true)
    [IO.File]::WriteAllText("$config\blackpanther-skin.json", (@{ slim = $path -like '*.slim.png'; name = (Get-SkinName $path) } | ConvertTo-Json), $utf8)
    Update-SkinNote
}
function Update-SkinNote {
    $text = ''
    try {
        $config = "$game\config"
        if (Test-Path -LiteralPath "$config\blackpanther-skin.json") {
            $text = "Skin $(([IO.File]::ReadAllText("$config\blackpanther-skin.json") | ConvertFrom-Json).name) założy się, gdy wejdziesz do gry na swoim koncie."
        } elseif (Test-Path -LiteralPath "$config\blackpanther-skin-wynik.json") {
            $answer = [IO.File]::ReadAllText("$config\blackpanther-skin-wynik.json") | ConvertFrom-Json
            $text = if ($answer.ok) { "Skin zmieniony na koncie $($answer.nick)." } else { "Nie udało się zmienić skina na koncie $($answer.nick). Spróbuj ponownie." }
        }
    } catch { }
    if ($ui.SkinNote.Text -ne $text) { $ui.SkinNote.Text = $text }
    $ui.SkinNote.Visibility = if ($text) { 'Visible' } else { 'Collapsed' }
}
function Show-Skins {
    Update-SkinNote
    $ui.SkinList.Children.Clear()
    $files = @(Get-SkinFiles)
    if (-not $files) { Add-Message $ui.SkinList 'Nie masz jeszcze zapisanych skinów. Wpisz swój nick, żeby zapisać obecny.'; return }
    foreach ($file in $files) {
        $card = New-Row 'SkinCard'
        $card.FindName('title').Text = Get-SkinName $file.FullName
        try { $card.FindName('view').Content = New-SkinView $file.FullName ($file.Name -like '*.slim.png') } catch { continue }
        $wear = $card.FindName('wear'); $remove = $card.FindName('remove')
        $wear.Tag = $remove.Tag = $file.FullName
        $wear.Add_Click({ param($sender) Invoke-Safe { Set-Skin $sender.Tag } })
        $remove.Add_Click({ param($sender) Invoke-Safe {
            if (-not (Confirm-Action "Usunąć skin $(Get-SkinName $sender.Tag)?" 'Usuń')) { return }
            Remove-Item -LiteralPath $sender.Tag
            Show-Skins
        } })
        [void]$ui.SkinList.Children.Add($card)
    }
}

# ---------------------------------------------------------------- zdarzenia
$ui.TitleBar.Add_MouseLeftButtonDown({ $win.DragMove() })
$ui.Min.Add_Click({ $win.WindowState = 'Minimized' })
$ui.Close.Add_Click({ $win.Close() })
$win.Add_Closed({ $script:closed = $true; Close-Dialog $false })
$ui.DialogYes.Add_Click({ Close-Dialog $true })
$ui.DialogNo.Add_Click({ Close-Dialog $false })
$ui.DialogMin.Add_Click({ $win.WindowState = 'Minimized' })
$ui.DialogClose.Add_Click({ $win.Close() })
$ui.Dialog.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Escape' -and $script:asking) { $e.Handled = $true; Close-Dialog $false } })
# przyciemniony pasek tytułu nadal przesuwa okno
$ui.Dialog.Add_MouseLeftButtonDown({ param($sender, $e) if ($e.GetPosition($sender).Y -lt 76) { $win.DragMove() } })
$toastTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromSeconds(5) }
$toastTimer.Add_Tick({ $toastTimer.Stop(); $ui.Toast.Visibility = 'Collapsed' })
$ui.Toast.Add_MouseLeftButtonDown({ $toastTimer.Stop(); $ui.Toast.Visibility = 'Collapsed' })
$ui.NavPlay.Add_Click({ Show-Page 'Play' })
$ui.NavSettings.Add_Click({ Show-Page 'Settings'; Show-Fps })
$ui.NavRepair.Add_Click({ Show-Page 'Repair' })
$ui.NavShots.Add_Click({ Show-Page 'Shots'; Invoke-Safe { Show-Shots } })
$ui.NavSkins.Add_Click({ Show-Page 'Skins'; Invoke-Safe { Show-Skins } })
$ui.SkinAdd.Add_Click({ Invoke-Safe { Add-PlayerSkin $ui.SkinNick.Text.Trim() } })
$ui.SkinNick.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Return' -and $ui.SkinAdd.IsEnabled) { $e.Handled = $true; Invoke-Safe { Add-PlayerSkin $ui.SkinNick.Text.Trim() } } })
$ui.SkinFile.Add_Click({ Invoke-Safe {
    $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = [BpLang]::T('Wybierz skin'); Filter = 'Skin (*.png)|*.png'; Multiselect = $true }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    foreach ($file in $dialog.FileNames) { Save-Skin ([IO.File]::ReadAllBytes($file)) ([IO.Path]::GetFileNameWithoutExtension($file)) }
    Show-Skins
} })
$ui.MoreShots.Add_Click({ Invoke-Safe { Show-Shots -more } })
$ui.OpenShots.Add_Click({ Invoke-Safe {
    # przy multikontach folder konta, z którego jest najnowszy zrzut
    $newest = @($ui.ShotList.Children | Where-Object { $_ -is [Windows.Controls.StackPanel] })[0]
    $folder = if ($newest) { Split-Path -Parent $newest.FindName('open').Tag } else { "$game\screenshots" }
    if (-not $newest) { Assert-Prepared; [void][IO.Directory]::CreateDirectory($folder) }
    Start-Process explorer.exe "`"$folder`""
} })
$ui.Backup.Add_Click({ Invoke-Safe { New-Backup } })
$ui.Restore.Add_Click({ Invoke-Safe { Restore-Backup } })
$ui.NavConsole.Add_Click({ Show-Page 'Console'; Invoke-Safe { Show-History; Show-Farm }; [void]$ui.ConsoleText.Focus() })
$ui.NavProfiles.Add_Click({ Show-Page 'Profiles'; Invoke-Safe { Update-ProfileList } })
$ui.PickProfile.Add_Click({ Show-Page 'Profiles'; Invoke-Safe { Update-ProfileList } })
$ui.NavMods.Add_Click({ Show-Page 'Mods'; Invoke-Safe { Show-ModsTab } })

function Show-ModsTab {
    $script:searchRun = $script:searchRun + 1
    $script:modRun = $script:modRun + 1
    Update-ModList
    if ($ui.TabSearch.IsChecked) { Search-Projects $addKind $ui.ModList $ui.ModQuery.Text 0 }
}
foreach ($tab in 'TabUser', 'TabBuiltIn', 'TabSearch') { $ui[$tab].Add_Click({ Invoke-Safe { Show-ModsTab } }) }
foreach ($k in 'KindMod', 'KindPack', 'KindShader') { $ui[$k].Add_Click({ param($sender)
    $script:addKind = [string]$sender.Tag
    if ($ui.TabBuiltIn.IsChecked -and $addKind -ne 'mod') { $ui.TabUser.IsChecked = $true }
    $ui.ModScroll.ScrollToTop()
    Invoke-Safe { Show-ModsTab }
}) }
$ui.CheckMods.Add_Click({ Invoke-Safe {
    Assert-Prepared
    if ($addKind -eq 'mod') { Start-ModCheck -loud; return }
    if ($script:checking) { return }
    $script:checking = $true
    try { Update-ModBar; Update-PackUpdates $addKind } finally { $script:checking = $false }
    Update-ModList
} })
$ui.UpdateAll.Add_Click({ Invoke-Safe { if ($addKind -eq 'mod') { Update-UserMods @((Get-Updates).Keys) } else { Update-UserPacks $addKind @((Get-PackUpdates).Keys) }; Update-ModList } })

$ui.AddTiers.Add_Click({ Invoke-Safe { Select-Tiers; Update-ProfileList; Start-ModCheck } })
$ui.AddProfile.Add_Click({ Show-Page 'New'; Invoke-Safe { Show-NewPage 'custom' } })
$ui.MoveIn.Add_Click({ Invoke-Safe { Show-Move } })
$ui.NewCustom.Add_Click({ Invoke-Safe { Show-NewPage 'custom' } })
$ui.NewPack.Add_Click({ Invoke-Safe { Show-NewPage 'pack' } })
$ui.NewCurse.Add_Click({ Invoke-Safe { Show-NewPage 'curse' } })
$ui.NewFile.Add_Click({ Invoke-Safe { Show-NewPage 'file' } })
$ui.CancelNew.Add_Click({ Invoke-Safe {
    if ($picked) { Show-NewPage $newMode } else { Show-Page 'Profiles'; Update-ProfileList }
} })
$ui.NewVersion.Add_SelectionChanged({ Invoke-Safe { if ($newMode -eq 'custom') { Update-NewLoaders } else { Update-NewForm } } })
$ui.NewLoader.Add_SelectionChanged({
    if (-not $ui.NewLoader.SelectedItem) { return }
    if (-not $script:filling) { $script:wanted = [string]$ui.NewLoader.SelectedItem.Tag }
    Update-NewForm
})
$ui.NewRam.Add_ValueChanged({ $ui.NewRamText.Text = "$([int]$ui.NewRam.Value) MB" })
$ui.ChooseFile.Add_Click({ Invoke-Safe {
    $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = [BpLang]::T('Wybierz modpack'); Filter = $(if ($curse) { 'Modpack (*.mrpack, *.zip)|*.mrpack;*.zip' } else { 'Modpack (*.mrpack)|*.mrpack' }) }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    $pack = Read-Pack $dialog.FileName
    Read-LoginSupport
    $script:picked = [pscustomobject]@{ title = $pack.name; icon = ''; versions = @(); pack = $pack }
    Show-PickedPack
} })
$ui.ReadCode.Add_Click({ Invoke-Safe {
    if ($script:busy) { return }
    if (-not $ui.CodeText.Text.Trim()) { throw 'Najpierw wklej kod profilu.' }
    Set-Status 'Sprawdzam kod profilu...'
    $pack = Get-CodePack $ui.CodeText.Text
    if (@(Get-Releases) -notcontains $pack.minecraft) { throw "Launcher nie zna Minecrafta $($pack.minecraft) z tego kodu." }
    Read-LoginSupport
    Set-Status 'Gotowe do startu'
    $script:picked = [pscustomobject]@{ title = $pack.name; icon = ''; versions = @(); pack = $pack }
    $ui.CodeText.Text = ''
    Show-PickedPack
    $ui.NewClient.IsChecked = $pack.client
    if ($pack.lost -gt 0) { Show-Info "Autorzy usunęli je z Modrinth. Reszta profilu się pobierze." "Nie ma już części modów: $($pack.lost)" }
} })
$ui.Create.Add_Click({ Invoke-Safe { New-ProfileFromForm; Start-ModCheck } })
foreach ($box in 'PackQuery', 'ModQuery') {
    $ui[$box].Add_TextChanged({
        param($sender)
        $sender.Background = if ($sender.Text) { $null } else { $sender.Tag }
        $typing.Stop(); $typing.Start()
    })
}

$ui.Ram.Add_ValueChanged({ Update-RamText })
$ui.Save.Add_Click({ Invoke-Safe { Save-Settings; if ($current.multi -and -not $script:busy) { Update-Slots }; Set-Done 'Zapisano. Ustawienia zadziałają przy następnym uruchomieniu.' } })
$ui.Repair.Add_Click({ Invoke-Safe { Invoke-Repair } })
$ui.Shortcut.Add_Click({ Invoke-Safe {
    if (-not (Test-Path -LiteralPath $exe)) { throw 'Brakuje pliku Black Panther.exe obok launchera.' }
    foreach ($file in $desktopLink, $menuLink) { Save-Shortcut $file }
    Set-Status 'Skrót Black Panther jest na pulpicie i w menu Start.'
    Show-Info "Launcher włączysz teraz z pulpitu albo z menu Start, a jego folder może zostać tam, gdzie jest.`n`nŻeby przypiąć go do paska zadań, kliknij ikonę Black Panther na pasku prawym przyciskiem i wybierz Przypnij do paska zadań. Windows nie pozwala programom robić tego samodzielnie." 'Skrót jest na pulpicie'
} })

# Folder gry powstaje przy pierwszym Graj, bo wtedy można też skopiować dane z MultiMC
function Assert-Prepared { if (-not (Test-Path -LiteralPath "$game\mods")) { throw 'Najpierw uruchom grę przyciskiem Graj.' } }

$ui.OpenFolder.Add_Click({ Invoke-Safe {
    Assert-Prepared
    $folder = if ($addKind -eq 'mod') { "$game\mods" } else { Get-PackDir $addKind }
    [void][IO.Directory]::CreateDirectory($folder)
    Start-Process explorer.exe "`"$folder`""
} })

$ui.AddMods.Add_Click({ Invoke-Safe {
    Assert-Closed; Assert-Prepared
    if ($addKind -ne 'mod') {
        $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = [BpLang]::T("Wybierz $($kinds[$addKind].what.ToLower())"); Filter = 'Paczki (*.zip)|*.zip'; Multiselect = $true }
        if ($dialog.ShowDialog() -ne 'OK') { return }
        $folder = Get-PackDir $addKind
        [void][IO.Directory]::CreateDirectory($folder)
        foreach ($f in $dialog.FileNames) { Copy-Item -LiteralPath $f -Destination $folder -Force }
        Update-ModList
        return
    }
    $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = [BpLang]::T('Wybierz mody'); Filter = 'Mody (*.jar)|*.jar'; Multiselect = $true }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    foreach ($f in $dialog.FileNames) { Copy-Item -LiteralPath $f -Destination "$game\mods" -Force }
    $ui.TabUser.IsChecked = $true
    Update-ModList
} })

$ui.Logs.Add_Click({ Invoke-Safe {
    # przy multikontach log ostatnio włączonego konta
    $log = @(Get-GameDirs | ForEach-Object { "$_\logs\latest.log" } | Where-Object { Test-Path -LiteralPath $_ } | Sort-Object { (Get-Item -LiteralPath $_).LastWriteTime } -Descending)[0]
    if (-not $log) { throw 'Nie ma jeszcze logów. Uruchom najpierw grę.' }
    [Windows.Clipboard]::SetText((Get-Content -LiteralPath $log -Raw -Encoding UTF8))
    Set-Done 'Skopiowano logi do schowka.'
} })

# Raport o problemie bez awarii: komputer, profil, mody i koniec logu, bez prywatnych danych
function Get-ProblemReport {
    $lines = @('Black Panther Client: raport o problemie')
    $version = try { @([IO.File]::ReadAllText("$root\zmiany.json") | ConvertFrom-Json)[0] } catch { }
    if ($version -is [array]) { $version = $version[0] }
    $lines += "Launcher $($version.wersja), $((Get-Date).ToString('yyyy-MM-dd HH:mm'))"
    $lines += "Profil: $($current.name), Minecraft $($current.minecraft) ($($current.loader) $($current.loaderVersion)), RAM $(Get-Ram) MB"
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os) { $lines += "System: $($os.Caption) $($os.Version), pamięć $([Math]::Round($os.TotalVisibleMemorySize / 1MB)) GB, wolne $([Math]::Round($os.FreePhysicalMemory / 1MB, 1)) GB" }
    $lines += "Procesor: $(@(Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue)[0].Name)"
    foreach ($g in Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue) { $lines += "Karta: $($g.Name), sterownik $($g.DriverVersion)" }
    try { $clash = @(Get-Clashes) } catch { $clash = @() }
    if ($clash) { $lines += '', '===== mody, które się gryzą ====='; $lines += $clash | ForEach-Object { $_.title } }
    $files = @(if (Test-Path -LiteralPath "$game\mods") { Get-ChildItem -LiteralPath "$game\mods" -File | Sort-Object Name | ForEach-Object { $_.Name } })
    $lines += '', "===== mody ($($files.Count)) ====="; $lines += $files
    foreach ($kind in 'resourcepack', 'shader') { $active = @(Get-ActivePacks $kind); if ($active) { $lines += "$($kinds[$kind].what): $($active -join ', ')" } }
    $log = @(Get-GameDirs | ForEach-Object { "$_\logs\latest.log" } | Where-Object { Test-Path -LiteralPath $_ } | Sort-Object { (Get-Item -LiteralPath $_).LastWriteTime } -Descending)[0]
    $all = if ($log) { Read-Tail $log 400000 }
    if ($all) {
        $rows = @($all -split '\r?\n' | Where-Object { $_ -notmatch '\[CHAT\]' })
        $lines += '', '===== błędy z logu ====='; $lines += $rows | Where-Object { $_ -match '/(ERROR|FATAL)\]' } | Select-Object -Last 40
        $lines += '', '===== koniec logu ====='; $lines += $rows | Select-Object -Last 120
    }
    return Hide-Private ($lines -join "`r`n") @(Get-Nicks "$all" | Select-Object -Unique)
}
$ui.Report.Add_Click({ Invoke-Safe {
    if (-not (Test-Path -LiteralPath "$root\awarie.ps1")) { throw 'Brakuje pliku awarie.ps1. Włącz launcher ponownie z internetem, a sam go pobierze.' }
    . "$root\awarie.ps1"
    Set-Status 'Zbieram raport...'
    [Windows.Clipboard]::SetText((Get-ProblemReport))
    Set-Status 'Skopiowano raport.'
    Show-Info "Wklej go nam i dopisz, co nie działa. Jest w nim opis komputera, lista modów i koniec logu gry. Nie ma nicków, czatu, serwerów ani koordynatów." 'Raport jest w schowku'
} })

# Najnowsza awaria z ostatnich 30 dni, także taka, której okienko gracz zamknął
$ui.Explain.Add_Click({ Invoke-Safe {
    if (-not (Test-Path -LiteralPath "$root\awarie.ps1")) { throw 'Brakuje pliku awarie.ps1. Włącz launcher ponownie z internetem, a sam go pobierze.' }
    $info = Get-GameDirs | ForEach-Object { Get-Crash $_ (Get-Date).AddDays(-30) 0 (Get-About) } | Sort-Object { $_.crash.time } -Descending | Select-Object -First 1
    if (-not $info) { Show-Info "W profilu $($current.name) nie ma śladu po awarii z ostatnich 30 dni." 'Nic się nie wywaliło'; return }
    $info.text = "$($info.crash.time.ToString('dd.MM.yyyy, HH:mm')). $($info.text)"
    Show-Crash $info
} })
$ui.Session.Add_Click({ Invoke-Safe { Show-Session } })
$ui.WebhookTest.Add_Click({ Invoke-Safe { Test-Webhook } })
$ui.PlayTime.Add_Click({ Invoke-Safe { Show-PlayTime } })
$ui.Eco.IsChecked = [IO.File]::Exists($ecoFile)
$ui.Eco.Add_Click({ $on = [bool]$ui.Eco.IsChecked; Invoke-Safe { Set-Eco $on } })
Show-Groups
$ui.QueueLess.Add_Click({ Invoke-Safe { Set-Queue ((Get-QueueSize) - 1) } })
$ui.QueueMore.Add_Click({ Invoke-Safe { Set-Queue ((Get-QueueSize) + 1) } })
$ui.QueueStop.Add_Click({ $script:queueOn = $false; $ui.QueueText.Text = 'Kończę na tym koncie' })
$ui.ConsoleClear.Add_Click({ Invoke-Safe { [BpMulti]::Forget($multiDir); Show-History } })
$ui.ConsoleSend.Add_Click({ Invoke-Safe { Send-Console $false } })
$ui.ConsoleJoin.Add_Click({ Invoke-Safe { Send-Console $true } })
$ui.ConsoleQuit.Add_Click({ Invoke-Safe { $ui.ConsoleNote.Text = ''; $script:consoleWatch = $null; $ui.ConsoleNote.Text = [BpMulti]::Quit($multiDir) } })
$ui.FpsBoost.Add_Click({ Invoke-Safe { Start-FpsBoost } })
$ui.FpsUndo.Add_Click({ Invoke-Safe { Undo-FpsBoost } })
$ui.RiskConsole.Add_Click({ param($sender) Invoke-Safe { try { [void](Switch-Risk 'console' $sender.IsChecked) } finally { Update-Risk } } })
$ui.RiskFarm.Add_Click({ param($sender) Invoke-Safe { try { [void](Switch-Risk 'farm' $sender.IsChecked) } finally { Update-Risk } } })
$ui.RiskClicker.Add_Click({ param($sender) Invoke-Safe { try { [void](Switch-Risk 'clicker' $sender.IsChecked) } finally { Update-Risk } } })
# napisy podmieniają się tylko w jedną stronę, więc nowy język wczytuje ponownie włączony launcher
$ui.Lang.Add_SelectionChanged({ Invoke-Safe {
    $new = [string]$ui.Lang.SelectedItem.Tag
    if ($new -eq $settings.lang) { return }
    if ($script:busy) { $ui.Lang.SelectedItem = @($ui.Lang.Items | Where-Object { $_.Tag -eq $settings.lang })[0]; throw 'Poczekaj, aż launcher skończy.' }
    $settings.lang = $new
    Write-Settings
    Start-Process "$root\Black Panther.exe" -WorkingDirectory $root
    $win.Close()
} })
# kolory też są ustalane przy budowaniu okna
$ui.Color.Add_SelectionChanged({ Invoke-Safe {
    $new = [string]$ui.Color.SelectedItem.Tag
    if ([bool]$new -eq $lime) { return }
    if ($script:busy) { $ui.Color.SelectedItem = @($ui.Color.Items | Where-Object { [bool]$_.Tag -eq $lime })[0]; throw 'Poczekaj, aż launcher skończy.' }
    $settings.color = $new
    Write-Settings
    Start-Process "$root\Black Panther.exe" -WorkingDirectory $root
    $win.Close()
} })
$ui.FarmStart.Add_Click({ Invoke-Safe { Send-Farm $false } })
$ui.FarmStop.Add_Click({ Invoke-Safe { Send-Farm $true } })
$ui.FarmPlant.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safe { Send-Farm $false } } })
$ui.ConsoleText.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safe { Send-Console $false } } })
$ui.EditServers.Add_Click({ Invoke-Safe { Edit-Servers } })
$ui.ServerChart.Add_Click({ Invoke-Safe { Show-ServerLog } })
$ui.Play.Add_IsEnabledChanged({ $ui.Servers.IsEnabled = $ui.Play.IsEnabled })
$ui.ShowNews.Add_Click({ Invoke-Safe {
    $all = @(Get-News)
    if (-not $all) { throw 'Nie ma jeszcze listy zmian.' }
    Show-NewsList @($all | Select-Object -First 3)
} })

$ui.Cancel.Add_Click({ $script:cancel = $true; $ui.Cancel.IsEnabled = $false })
# drugie kliknięcie z dwukliku w Graj nie może od razu anulować
$ui.Cancel.Add_PreviewMouseLeftButtonDown({ param($sender, $e) if ($e.ClickCount -gt 1) { $e.Handled = $true } })
$ui.Play.Add_Click({
    Invoke-Safe {
        Assert-CanPlay
        $script:busy = $true
        $ui.Play.IsEnabled = $false
        $script:cancel = $false
        $ui.Cancel.IsEnabled = $true
        $ui.Play.Visibility = 'Collapsed'; $ui.Cancel.Visibility = 'Visible'
        Set-GridNote 'Przygotowuję następne konto...'
        try {
            try { Start-Eyes } catch { Disable-Eyes }
            Save-Settings
            Initialize-GameDir
            $info = Get-LaunchInfo
            if ($current.multi) { Read-Slots }
            # działające konta trzymają pliki modów, więc zmiany w modach czekają, aż wszystkie się zamkną
            $ready = $current.multi -and $slots.Count
            if ($current.client -and -not $ready) { Update-Mods }
            # brak internetu lub awaria Modrinth nie może blokować gry
            try { if (-not $ready) { Install-Switcher } } catch {
                if ($script:closed -or $script:cancel) { throw }
                # przy profilu bez takiej wersji moda mówimy o tym tylko raz
                if (-not $current.warned) { Show-Info "Zagrasz bez konta, tylko w trybie jednoosobowym.`n`n$($_.Exception.Message)" 'Nie udało się dodać moda do logowania' }
                if (-not $current.builtIn) { $current.warned = $true; Save-Profile $current }
            }
            Update-LoginPanel
            if (-not $ready -and -not (Confirm-Mods)) { Set-Status 'Gotowe do startu'; return }
            Assert-Going
            Set-GpuPreference
            Invoke-PreLaunch
            if ($current.multi) { Start-Queue $info; return }
            Set-Status $(if ($script:join) { "Uruchamiam grę. Zaloguj się w niej, a sama wejdzie na $($script:join.name)." } else { 'Uruchamiam grę...' })
            Set-Eyes 0.95 12
            Assert-Going
            $since = Get-Date
            $process = Start-Game $info
            Wait-GameWindow $process
            $ui.Cancel.IsEnabled = $false
            if ($process.HasExited) {
                $crash = Get-Crash $game $since $process.Id (Get-About)
                if ($crash) { Show-Crash $crash; return }
                throw "Gra zamknęła się podczas startu (kod $($process.ExitCode)). Przyczynę znajdziesz w zakładce Naprawa, pod przyciskiem Kopiuj logi."
            }
            Save-Session $process $since
            Start-Companion $process
            if ($null -ne $script:load) { Set-Eyes 1 0.25; [BpIcons]::Pause(500) }
            $win.Close()  # po starcie gry launcher nie musi działać
        } catch {
            if (-not $script:cancel) { throw }
            if ($script:reviving) { $revive.Remove($script:reviving) }
            Set-Status 'Anulowano uruchamianie gry.'
        } finally {
            Stop-Eyes
            $script:busy = $false
            $script:cancel = $false
            $ui.Cancel.Visibility = 'Collapsed'; $ui.Play.Visibility = 'Visible'
            $ui.Play.IsEnabled = $true
            Set-GridNote ''
            if ($current.multi -and -not $script:closed) { Update-Slots }
        }
    }
})
$slotTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromSeconds(3) }
$slotTimer.Add_Tick({
    if ($slots.Count) { Update-Usage }
    if ($slots.Count -and -not $script:busy) { Update-Slots }
    if (-not $script:closed) { Update-Revive }
    if (-not $script:closed) { Update-Drops }
    if ($ui.PageConsole.Visibility -eq 'Visible' -and $script:historyAt -ne [BpMulti]::HistoryTime($multiDir)) { Show-History }
    if ($ui.PageConsole.Visibility -eq 'Visible') { Show-Farm }
    if ($ui.PageSkins.Visibility -eq 'Visible') { Update-SkinNote }
    if ($script:consoleWatch) {
        $note = [BpMulti]::Report($multiDir)
        if ($note) { $ui.ConsoleNote.Text = $note }
        if ((Get-Date) -gt $script:consoleWatch) { $script:consoleWatch = $null }
    }
    # launcher otwarty w trakcie gry sam zauważy jej awarię
    if ($script:ready -and -not $script:busy -and -not $script:asking) { Invoke-Safe { Show-LastCrash } }
    if ($script:ready -and -not $script:closed) { Update-Friends }
})
$slotTimer.Start()
$serverTimer = New-Object Windows.Threading.DispatcherTimer -Property @{ Interval = [TimeSpan]::FromMilliseconds(500) }
$serverTimer.Add_Tick({ if ($script:ready -and -not $script:closed) { Update-ServerCheck; Update-Tiles } })
$serverTimer.Start()

$win.Add_Loaded({
    $win.FindResource('Still').RenderAtScale = [Windows.PresentationSource]::FromVisual($win).CompositionTarget.TransformToDevice.M11
    foreach ($p in 'Play', 'Profiles', 'Mods', 'Shots', 'Skins', 'Console', 'Settings', 'Repair') {
        $ui["Nav$p"].Add_SizeChanged({ foreach ($q in 'Play', 'Profiles', 'Mods', 'Shots', 'Skins', 'Console', 'Settings', 'Repair') { if ($ui["Nav$q"].IsChecked) { Move-Lamp $ui["Nav$q"] } } })
        if ($ui["Nav$p"].IsChecked) { Move-Lamp $ui["Nav$p"] }
    }
    try { Start-Intro } catch { $ui.Mask.Visibility = 'Collapsed'; Disable-Eyes }
    Update-Film
})
$win.Add_ContentRendered({
    Invoke-Update
    if ($script:closed) { return }
    Repair-Shortcuts
    Invoke-Safe { Show-LastCrash }
    Invoke-Safe { Show-News }
    if ($script:closed) { return }
    $script:ready = $true
    Update-Friends
    Start-ModCheck
})
# ostatnio wybrany profil; usunięty ręcznie z dysku zastępuje główny
$list = @(Get-Profiles)
Select-Profile @(@($list | Where-Object { $_.id -eq $settings.profile }) + $list)[0]
Sync-Shared
Update-ProfileUi
Update-Risk
Update-PlayTime
# po tej nazwie discord.ps1 poznaje, że launcher jest już otwarty
$mark = New-Object Threading.Mutex $false, ('BlackPanther.' + ($root.ToLowerInvariant() -replace '[^a-z0-9]', '_'))
# na małym ekranie okno ma się zmieścić nad paskiem zadań
$area = [Windows.SystemParameters]::WorkArea
if ($win.Width -gt $area.Width) { $win.Width = $area.Width }
if ($win.Height -gt $area.Height) { $win.Height = $area.Height }
[void]$win.ShowDialog()
$mark.Dispose()
# okno z kontami działa dalej bez launchera
if ($script:grid) { [BpGrid]::Leave() }
