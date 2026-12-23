# Black Panther Launcher - sam pobiera i uruchamia Minecrafta z Fabric (bez MultiMC)
Add-Type -AssemblyName System.Windows.Forms, PresentationFramework, PresentationCore, WindowsBase, System.Net.Http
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
        Update-Window
        if ($script:closed) { throw 'Zamknięto launcher.' }
        Start-Sleep -Milliseconds 40
    }
}
function Show-Info($text) { [Windows.MessageBox]::Show($win, $text, 'Black Panther') | Out-Null }
function Confirm-Action($text) { [Windows.MessageBox]::Show($win, $text, 'Black Panther', 'YesNo', 'Question') -eq 'Yes' }
function Assert-Closed {
    if ($script:busy) { throw 'Poczekaj, aż launcher skończy przygotowywać grę.' }
    if (Get-Process javaw -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $java }) { throw 'Najpierw zamknij grę.' }
}
# ---------------------------------------------------------------- ustawienia
$settingsFile = "$root\settings.json"
$settings = @{ ram = 4096; width = 1280; height = 720; jvm = ''; prelaunch = ''; gpu = $false }
if (Test-Path -LiteralPath "$root\ram.txt") { $settings.ram = [int](Get-Content -LiteralPath "$root\ram.txt") }
if (Test-Path -LiteralPath $settingsFile) {
    try {
        $saved = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($settings.Keys)) { if ($null -ne $saved.$k) { $settings[$k] = $saved.$k } }
    } catch { }
}

function Save-Settings {
    $w = 0; $h = 0
    if (-not [int]::TryParse($ui.Width.Text, [ref]$w) -or -not [int]::TryParse($ui.Height.Text, [ref]$h) -or $w -lt 320 -or $h -lt 240) {
        throw 'Podaj poprawną rozdzielczość (minimum 320 x 240).'
    }
    $script:gpuBefore = $settings.gpu
    $settings.ram = [int]$ui.Ram.Value
    $settings.width = $w; $settings.height = $h
    $settings.jvm = $ui.Jvm.Text.Trim()
    $settings.prelaunch = $ui.PreLaunch.Text.Trim()
    $settings.gpu = [bool]$ui.Gpu.IsChecked
    [IO.File]::WriteAllText($settingsFile, ($settings | ConvertTo-Json), $utf8)
}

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
        if (!path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new IOException("Niedozwolona sciezka: " + relative);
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
    try {
        Wait-Until { $task.IsCompleted } {
            $ui.Progress.Value = 100 * $fetch.Done / [Math]::Max(1, $fetch.Total)
            $ui.Status.Text = "${label}: {0:N1} z {1:N1} MB" -f ($fetch.Done / 1MB), ($fetch.Total / 1MB)
        }
    } catch { $fetch.Cancel(); throw } finally { $ui.Progress.Visibility = 'Collapsed' }
    if ($task.IsFaulted) { throw "Pobieranie nie powiodło się: $($task.Exception.Flatten().InnerExceptions[0].GetBaseException().Message)" }
}

# Pobiera (albo sprawdza i naprawia) Minecrafta, Fabric i Javę, a na końcu zapisuje launch.json
function Install-Game {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Launcher wymaga 64-bitowego Windowsa.' }
    Set-Status 'Sprawdzam wersję gry...'
    $mc = $cfg.minecraft
    $entry = (Invoke-RestMethod 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json').versions | Where-Object { $_.id -eq $mc }
    if (-not $entry) { throw "Nie ma takiej wersji Minecrafta: $mc" }
    $version = Invoke-RestMethod $entry.url
    $loaders = Invoke-RestMethod "https://meta.fabricmc.net/v2/versions/loader/$mc"
    $loader = ($loaders | Where-Object { $_.loader.stable } | Select-Object -First 1).loader.version
    if (-not $loader) { $loader = ($loaders | Select-Object -First 1).loader.version }
    if (-not $loader) { throw "Fabric nie obsługuje Minecrafta $mc." }
    $fabric = Invoke-RestMethod "https://meta.fabricmc.net/v2/versions/loader/$mc/$loader/profile/json"

    $fetch = New-Object BpFetcher $runtime
    $libs = New-Object Collections.Generic.List[string]
    $have = @{}
    # biblioteki Fabric mają pierwszeństwo przed tymi samymi z Minecrafta
    foreach ($lib in $fabric.libraries) {
        $g, $a, $v = $lib.name.Split(':')
        $path = "$($g.Replace('.', '/'))/$a/$v/$a-$v.jar"
        $url = $lib.url.TrimEnd('/') + "/$path"
        $sha1 = $lib.sha1
        if (-not $sha1) { $sha1 = ([string](Invoke-RestMethod "$url.sha1")).Trim() }
        $fetch.Add($url, "libraries/$path", $sha1, [long]$lib.size)
        $have["$g`:$a"] = $true
        $libs.Add("libraries/$path")
    }
    foreach ($lib in $version.libraries) {
        $n = $lib.name.Split(':')
        if (-not (Test-Rules $lib.rules) -or $n[3] -match 'arm64|x86$|aarch' -or $have["$($n[0]):$($n[1])"]) { continue }
        $f = $lib.downloads.artifact
        if (-not $f) { continue }
        $fetch.Add($f.url, "libraries/$($f.path)", $f.sha1, $f.size)
        $libs.Add("libraries/$($f.path)")
    }
    $client = $version.downloads.client
    $fetch.Add($client.url, "versions/$mc.jar", $client.sha1, $client.size)
    $libs.Add("versions/$mc.jar")
    $log = $version.logging.client
    if ($log) { $fetch.Add($log.file.url, "assets/log_configs/$($log.file.id)", $log.file.sha1, $log.file.size) }

    $index = $version.assetIndex
    New-Item -ItemType Directory -Force "$runtime\assets\indexes", "$runtime\natives" | Out-Null
    $indexFile = "$runtime\assets\indexes\$($index.id).json"
    Invoke-WebRequest $index.url -OutFile $indexFile -UseBasicParsing
    if ((Get-FileHash -LiteralPath $indexFile -Algorithm SHA1).Hash -ne $index.sha1) { throw 'Uszkodzona lista zasobów. Spróbuj ponownie.' }
    foreach ($o in ([IO.File]::ReadAllText($indexFile) | ConvertFrom-Json).objects.PSObject.Properties.Value) {
        $part = "$($o.hash.Substring(0, 2))/$($o.hash)"
        $fetch.Add("https://resources.download.minecraft.net/$part", "assets/objects/$part", $o.hash, $o.size)
    }

    $all = Invoke-RestMethod 'https://launchermeta.mojang.com/v1/products/java-runtime/2ec0cc96c44e5a76b9c8b7c39df7210883d12871/all.json'
    $jre = @($all.'windows-x64'.($version.javaVersion.component))[0]
    if (-not $jre) { throw 'Mojang nie udostępnia Javy dla tej wersji gry.' }
    foreach ($p in (Invoke-RestMethod $jre.manifest.url).files.PSObject.Properties) {
        if ($p.Value.type -ne 'file') { continue }
        $raw = $p.Value.downloads.raw
        $fetch.Add($raw.url, "java/$($p.Name)", $raw.sha1, $raw.size)
    }

    Wait-Fetch $fetch 'Pobieram grę'

    $info = [ordered]@{
        minecraft = $mc; loader = $loader; mainClass = $fabric.mainClass; libraries = $libs; assetIndex = $index.id
        jvm = @(Select-Arguments $version.arguments.jvm) + @($fabric.arguments.jvm)
        game = @(Select-Arguments $version.arguments.game) + @($fabric.arguments.game)
        log = $(if ($log) { $log.argument.Replace('${path}', "`${assets_root}\log_configs\$($log.file.id)") } else { '' })
    }
    [IO.File]::WriteAllText($launchFile, ($info | ConvertTo-Json -Depth 5), $utf8)
}

# Zwraca gotowy opis gry, a gdy czegoś brakuje, najpierw ją instaluje
function Get-LaunchInfo {
    foreach ($try in 1, 2) {
        if (Test-Path -LiteralPath $launchFile) {
            $info = [IO.File]::ReadAllText($launchFile) | ConvertFrom-Json
            $missing = $info.libraries | Where-Object { -not [IO.File]::Exists("$runtime\$_") }
            if ($info.minecraft -eq $cfg.minecraft -and -not $missing -and [IO.File]::Exists($java)) { return $info }
        }
        if ($try -eq 1) { Install-Game }
    }
    throw 'Pliki gry są niekompletne. Użyj zakładki Naprawa.'
}

function ConvertTo-Argument($a) {
    if ($a -and $a -notmatch '[\s"]') { return $a }
    return '"' + ($a -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

# Gra startuje bez konta: użytkownik loguje się w menu przez In-Game Account Switcher
function Start-Game($info) {
    $values = @{
        auth_player_name = 'Player'; auth_uuid = '00000000000000000000000000000000'; auth_access_token = '0'
        version_name = "fabric-loader-$($info.loader)-$($info.minecraft)"; version_type = 'release'
        game_directory = $game; assets_root = "$runtime\assets"; assets_index_name = $info.assetIndex
        natives_directory = "$runtime\natives"; launcher_name = 'BlackPanther'; launcher_version = '2'
        classpath = ($info.libraries | ForEach-Object { "$runtime\$($_.Replace('/', '\'))" }) -join ';'
    }
    $fill = { param($a) [regex]::Replace($a, '\$\{(\w+)\}', { param($m) [string]$values[$m.Groups[1].Value] }) }
    $gameArgs = @($info.game)
    # identyfikatory konta są puste do czasu zalogowania w grze
    foreach ($skip in '--clientId', '--xuid') {
        $i = [Array]::IndexOf($gameArgs, $skip)
        if ($i -ge 0) { $gameArgs = @($gameArgs | Select-Object -Index (@(0..($gameArgs.Count - 1)) -ne $i -ne ($i + 1))) }
    }
    $before = @("-Xms1024M", "-Xmx$($settings.ram)M") + @($info.jvm) + @($info.log | Where-Object { $_ })
    $after = @($info.mainClass) + $gameArgs + @('--width', "$($settings.width)", '--height', "$($settings.height)")
    $line = (@($before | ForEach-Object { ConvertTo-Argument (& $fill $_) }) + @($settings.jvm | Where-Object { $_ }) +
        @($after | ForEach-Object { ConvertTo-Argument (& $fill $_) })) -join ' '
    $start = New-Object Diagnostics.ProcessStartInfo $java, $line
    $start.WorkingDirectory = $game
    $start.UseShellExecute = $false
    return [Diagnostics.Process]::Start($start)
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
$updatable = '^(BlackPanther\.ps1|Black Panther\.exe|tlo/[\w\.\-]+\.(mp4|jpg|png|ico|ttf|txt)|config\.json|mods\.json|mods/[\w\.\+\- ]+\.jar)$'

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
    # same mody (i ich lista) nie wymagają włączania launchera od nowa
    return @($changed | Where-Object { $_.path -notmatch '^mods(/|\.json$)' }).Count -gt 0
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
    if (-not (Test-Path -LiteralPath $game)) {
        $source = Get-MultiMCGame
        if ($source -and (Confirm-Action "Skopiować mody, światy, ustawienia i konta zapisane w Account Switcherze z MultiMC?`n`nOryginały zostaną na swoim miejscu. Jeśli wybierzesz Nie, zaczniesz z czystą grą.")) {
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
Add-Type -AssemblyName System.IO.Compression.FileSystem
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

# Dokłada mody z mods.json (pobierane od ich autorów z Modrinth, w sprawdzonych wersjach).
# Zwraca nazwy plików, którymi zarządza launcher. Mody dodane przez gracza mają pierwszeństwo.
function Install-Pack($old) {
    if (-not (Test-Path -LiteralPath "$root\mods.json")) { return }
    $pack = [IO.File]::ReadAllText("$root\mods.json") | ConvertFrom-Json
    $modsDir = "$game\mods"
    $own = @{}
    $ours = @(Get-ChildItem -LiteralPath "$root\mods" -Filter *.jar)
    $replaced = @($pack.replaced) + @($ours | ForEach-Object { Get-ModId $_.FullName })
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
    foreach ($m in $pack.mods) {
        if ($m.name -notmatch '^[\w\.\+\- ]+\.jar$' -or $m.url -notlike 'https://cdn.modrinth.com/*') { throw "Zły wpis w mods.json: $($m.name)" }
        if ($own[$m.id]) { continue }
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
    return $names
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
            # bez internetu gra rusza z tym, co już jest na dysku
            $new += @($old)
            Show-Info "Nie udało się pobrać części modów, gra uruchomi się bez nich.`n`n$($_.Exception.Message)"
        }
        $jars = @(Get-ChildItem "$root\mods" -Filter *.jar)
        # przy błędzie pobierania stare pliki paczki zostają, ale nie obok swoich nowszych wersji
        $ids = @($jars | ForEach-Object { Get-ModId $_.FullName })
        $new = @($new | Where-Object { $_ -and ($jars.Name -contains $_ -or -not (Test-Path -LiteralPath "$modsDir\$_") -or $ids -notcontains (Get-ModId "$modsDir\$_")) })
        foreach ($jar in $jars) {
            $new += $jar.Name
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

# ---------------------------------------------------------------- logowanie w grze (In-Game Account Switcher)
# Stan moda w instancji: 'on', 'off' (wyłączony w zakładce Mody) albo 'missing'
function Get-SwitcherState {
    $modsDir = "$game\mods"
    $names = @(if (Test-Path -LiteralPath $modsDir) { (Get-ChildItem -LiteralPath $modsDir -File).Name })
    if ($names -match '^IAS-.*\.jar$') { return 'on' }
    if ($names -match '^IAS-.*\.jar\.disabled$') { return 'off' }
    return 'missing'
}

# Pobiera z Modrinth najnowsze stabilne wydanie moda dla wersji z config.json i sprawdza sumę SHA1
function Install-ModrinthMod($project) {
    $modsDir = "$game\mods"
    $mc = [Uri]::EscapeDataString("[`"$($cfg.minecraft)`"]")
    $loaders = [Uri]::EscapeDataString('["fabric"]')
    $versions = Invoke-RestMethod "https://api.modrinth.com/v2/project/$project/version?game_versions=$mc&loaders=$loaders" -UserAgent 'minecraft-launcher'
    $version = $versions | Where-Object { $_.version_type -eq 'release' } | Select-Object -First 1
    if (-not $version) { throw "Brak moda $project dla Minecrafta $($cfg.minecraft)." }
    $file = @($version.files | Where-Object { $_.primary }) + @($version.files) | Select-Object -First 1
    if ($file.filename -notmatch '^[\w\.\+\- ]+\.jar$') { throw "Zła nazwa moda: $($file.filename)" }
    $target = Join-Path $modsDir $file.filename
    Set-Status "Pobieram $($file.filename)..."
    try {
        Invoke-WebRequest $file.url -OutFile "$target.tmp" -UseBasicParsing -UserAgent 'minecraft-launcher'
        if ((Get-FileHash -LiteralPath "$target.tmp" -Algorithm SHA1).Hash -ne $file.hashes.sha1) { throw "Uszkodzony plik: $($file.filename)" }
        Move-Item -LiteralPath "$target.tmp" -Destination $target -Force
    } finally {
        if (Test-Path -LiteralPath "$target.tmp") { Remove-Item -LiteralPath "$target.tmp" }
    }
}

# Dokłada mod, jeśli go brakuje. Wyłączonego nie rusza.
function Install-Switcher {
    if ((Get-SwitcherState) -ne 'missing') { return }
    # Fabric API musi być pierwsze: bez niego gra z IAS się nie uruchomi
    $names = @((Get-ChildItem -LiteralPath "$game\mods" -File).Name)
    if (-not ($names -match '^fabric-api-\d.*\.jar$')) { Install-ModrinthMod 'fabric-api' }
    Install-ModrinthMod 'in-game-account-switcher'
}

function Update-LoginPanel {
    $text, $color = switch (Get-SwitcherState) {
        'on'      { 'Mod do logowania jest gotowy.', '#A9CDB0' }
        'off'     { 'Mod do logowania jest wyłączony. Włączysz go w zakładce Mody.', '#F2A65A' }
        'missing' { 'Mod do logowania zainstaluje się po kliknięciu Graj.', '#8C9198' }
    }
    $ui.LoginState.Text = $text
    $ui.LoginState.Foreground = $color
}

# ---------------------------------------------------------------- okno
# Własny identyfikator na pasku zadań, żeby Windows nie pokazywał ikony PowerShella
$shell = Add-Type -Name Shell -Namespace BlackPanther -PassThru -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);'
[void]$shell::SetCurrentProcessExplicitAppUserModelID('BlackPanther.Launcher')
# Zaokrąglone rogi okna w Windows 11; w Windows 10 zostają proste
$dwm = Add-Type -Name Dwm -Namespace BlackPanther -PassThru -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);'
# Kolory z futra pantery: czerń #060708, grafit #101214, dym #8C9198, srebro #D5DAE0, oczy #C6D478
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Black Panther" Width="1120" Height="660" WindowStyle="None" Background="#060708" UseLayoutRounding="True"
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
          <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/><Setter TargetName="b" Property="Background" Value="#F01E2124"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="#08090A"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="20,10"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="g" ClipToBounds="True">
            <Border CornerRadius="4"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#F4F6F8" Offset="0"/><GradientStop Color="#C3C9D0" Offset="1"/></LinearGradientBrush></Border.Background></Border>
            <Rectangle x:Name="shine" Width="90" HorizontalAlignment="Left" IsHitTestVisible="False" Opacity="0.9">
              <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.15"><GradientStop Color="#00FFFFFF" Offset="0"/><GradientStop Color="#FFFFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
              <Rectangle.RenderTransform><TranslateTransform X="-100"/></Rectangle.RenderTransform>
            </Rectangle>
            <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Trigger.EnterActions><BeginStoryboard><Storyboard>
              <DoubleAnimation Storyboard.TargetName="shine" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="-100" To="320" Duration="0:0:0.65"/>
            </Storyboard></BeginStoryboard></Trigger.EnterActions></Trigger>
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
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#8C9198"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="16"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Grid Background="Transparent">
            <ContentPresenter Margin="16,9"/>
            <Rectangle x:Name="lamp" Height="2" VerticalAlignment="Bottom" Margin="16,0" Fill="#D5DAE0" RenderTransformOrigin="0.5,0.5"><Rectangle.RenderTransform><ScaleTransform ScaleX="0"/></Rectangle.RenderTransform></Rectangle>
          </Grid>
          <ControlTemplate.Triggers>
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
              <Ellipse x:Name="dot" Width="16" Height="16" Fill="#8C9198" HorizontalAlignment="Left" Margin="3,0"/>
            </Border>
            <ContentPresenter Margin="12,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="track" Property="Background" Value="#D5DAE0"/><Setter TargetName="dot" Property="HorizontalAlignment" Value="Right"/>
              <Setter TargetName="dot" Property="Fill" Value="#08090A"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#ECEEF1"/><Setter Property="CaretBrush" Value="#D5DAE0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="b" Background="#99000000" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="4" Padding="9,7">
            <ScrollViewer x:Name="PART_ContentHost"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#D5DAE0"/></Trigger>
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
          <Grid><Border x:Name="PART_Track" Background="#2C3035"/><Border x:Name="PART_Indicator" Background="#C6D478" HorizontalAlignment="Left"/></Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Window.Resources>

  <Grid>
    <!-- pantera na całe okno: zdjęcie od razu, film po chwili -->
    <Border x:Name="Hero"/>
    <MediaElement x:Name="Film" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center" LoadedBehavior="Manual" UnloadedBehavior="Close" IsMuted="True" Opacity="0" IsHitTestVisible="False"/>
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
          <Button x:Name="Min" Style="{StaticResource Plain}" Content="&#x2013;" ToolTip="Minimalizuj"/>
          <Button x:Name="Close" Style="{StaticResource Plain}" Content="&#x2715;" ToolTip="Zamknij"/>
        </StackPanel>
        <Image x:Name="Logo" Width="44" Height="44" Margin="0,0,20,0" IsHitTestVisible="False" RenderOptions.BitmapScalingMode="HighQuality"/>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <RadioButton x:Name="NavPlay" Style="{StaticResource Nav}" Content="Start" IsChecked="True"/>
          <RadioButton x:Name="NavMods" Style="{StaticResource Nav}" Content="Mody"/>
          <RadioButton x:Name="NavSettings" Style="{StaticResource Nav}" Content="Ustawienia"/>
          <RadioButton x:Name="NavRepair" Style="{StaticResource Nav}" Content="Naprawa"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <Grid Margin="36,88,36,118">
      <StackPanel x:Name="PagePlay" VerticalAlignment="Bottom" HorizontalAlignment="Left" Width="450">
        <TextBlock Text="Black&#x0a;Panther" FontWeight="SemiBold" FontSize="86" LineHeight="78" LineStackingStrategy="BlockLineHeight" Margin="-4,0,0,0">
          <TextBlock.Foreground><LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#FFFFFF" Offset="0.08"/><GradientStop Color="#9BA1A9" Offset="0.46"/><GradientStop Color="#F1F3F5" Offset="0.56"/><GradientStop Color="#6D737B" Offset="0.98"/>
          </LinearGradientBrush></TextBlock.Foreground>
          <TextBlock.Effect><DropShadowEffect Color="#000000" BlurRadius="30" ShadowDepth="4" Direction="270" Opacity="0.95"/></TextBlock.Effect>
        </TextBlock>
        <TextBlock x:Name="Version" Foreground="#B4BAC1" FontSize="17" Margin="0,14,0,0"/>
        <TextBlock x:Name="LoginState" TextWrapping="Wrap" FontSize="14" Margin="0,22,0,0"/>
        <TextBlock TextWrapping="Wrap" Margin="0,4,0,0" FontSize="14" LineHeight="20" Foreground="#8C9198" MaxWidth="400" HorizontalAlignment="Left"
          Text="Konto Microsoft podłączysz w menu gry, ikoną kont pod przyciskami. Bez niego nie wejdziesz na serwery online."/>
        <TextBlock x:Name="News" TextWrapping="Wrap" Margin="0,12,0,0" FontSize="14" Foreground="#C6D478" Visibility="Collapsed"/>
      </StackPanel>

      <Border x:Name="Sheet" HorizontalAlignment="Left" Width="640" Background="#D9060708" BorderBrush="#26FFFFFF" BorderThickness="1" CornerRadius="6" Padding="24,20" Visibility="Collapsed">
        <Grid>
          <DockPanel x:Name="PageMods" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="-14,-8,0,14">
              <RadioButton x:Name="TabUser" Style="{StaticResource Nav}" GroupName="mods" Content="Twoje mody" IsChecked="True"/>
              <RadioButton x:Name="TabBuiltIn" Style="{StaticResource Nav}" GroupName="mods" Content="Mody paczki"/>
            </StackPanel>
            <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,14,0,0">
              <Button x:Name="OpenFolder" Content="Otwórz folder" Margin="0,0,10,0"/>
              <Button x:Name="AddMods" Style="{StaticResource Primary}" Content="Dodaj mody"/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="ModList"/></ScrollViewer>
          </DockPanel>

          <StackPanel x:Name="PageSettings" Visibility="Collapsed">
            <TextBlock x:Name="RamText" Margin="0,0,0,4"/>
            <Slider x:Name="Ram" Minimum="2048" Maximum="16384" TickFrequency="256" IsSnapToTickEnabled="True" SmallChange="256" LargeChange="1024"/>
            <TextBlock Text="Rozdzielczość okna gry" Margin="0,16,0,6"/>
            <StackPanel Orientation="Horizontal">
              <TextBox x:Name="Width" Width="110"/><TextBlock Text="×" Margin="12,8"/><TextBox x:Name="Height" Width="110"/>
            </StackPanel>
            <TextBlock Text="Argumenty JVM" Margin="0,16,0,6"/>
            <TextBox x:Name="Jvm"/>
            <TextBlock Text="Komenda przed uruchomieniem" Margin="0,16,0,6"/>
            <TextBox x:Name="PreLaunch"/>
            <DockPanel Margin="0,22,0,0" LastChildFill="False">
              <CheckBox x:Name="Gpu" Content="Preferuj dedykowaną kartę graficzną" VerticalAlignment="Center"/>
              <Button x:Name="Save" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Zapisz ustawienia"/>
            </DockPanel>
          </StackPanel>

          <StackPanel x:Name="PageRepair" Visibility="Collapsed">
            <TextBlock Text="Co naprawić?" FontWeight="SemiBold" FontSize="24" Margin="0,0,0,14"/>
            <CheckBox x:Name="FixGame" Content="Sprawdź i pobierz ponownie pliki Minecrafta" Margin="0,9"/>
            <CheckBox x:Name="FixMods" Content="Zainstaluj ponownie mody paczki" Margin="0,9"/>
            <CheckBox x:Name="FixOptions" Content="Zresetuj ustawienia gry (powstanie kopia)" Margin="0,9"/>
            <CheckBox x:Name="FixTemp" Content="Usuń pliki tymczasowe i logi" Margin="0,9"/>
            <CheckBox x:Name="FixPacks" Content="Wyłącz paczki zasobów" Margin="0,9"/>
            <StackPanel Orientation="Horizontal" Margin="0,24,0,0">
              <Button x:Name="Repair" Style="{StaticResource Primary}" Content="Napraw"/>
              <Button x:Name="Logs" Content="Kopiuj logi" Margin="10,0,0,0"/>
            </StackPanel>
          </StackPanel>
        </Grid>
      </Border>
    </Grid>

    <DockPanel VerticalAlignment="Bottom" Margin="36,0,36,30">
      <Button x:Name="Play" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Graj" Width="230" Height="64" FontSize="27">
        <Button.Effect><DropShadowEffect Color="#D5DAE0" BlurRadius="38" ShadowDepth="0" Opacity="0.28"/></Button.Effect>
      </Button>
      <StackPanel VerticalAlignment="Center" Margin="0,0,40,0">
        <TextBlock x:Name="Status" Text="Gotowe do startu" Foreground="#B4BAC1" FontSize="14" MaxHeight="40" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"/>
        <Grid Height="3" Margin="0,10,0,0"><ProgressBar x:Name="Progress" Visibility="Collapsed"/></Grid>
      </StackPanel>
    </DockPanel>
  </Grid>
</Window>
'@

try { $win = [Windows.Markup.XamlReader]::Parse($xaml) }
catch { [Windows.MessageBox]::Show($_.Exception.Message, 'Black Panther') | Out-Null; exit 1 }
$ui = @{}
foreach ($m in [regex]::Matches($xaml, 'x:Name="([A-Z][a-z]\w*)"')) { $n = $m.Groups[1].Value; $ui[$n] = $win.FindName($n) }

# Obrazy, czcionka i film leżą w folderze "tlo". Bez nich (świeża aktualizacja) okno jest po prostu czarne.
$art = "$root\tlo"
function Get-Picture($path) {
    # OnLoad nie blokuje pliku, więc aktualizacja może go podmienić
    $image = New-Object Windows.Media.Imaging.BitmapImage
    $image.BeginInit(); $image.CacheOption = 'OnLoad'; $image.UriSource = [Uri]$path; $image.EndInit()
    return $image
}
$win.FontFamily = if (Test-Path -LiteralPath "$art\ChakraPetch-Medium.ttf") {
    New-Object Windows.Media.FontFamily ([Uri]"$art\"), './#Chakra Petch, Segoe UI'
} else { New-Object Windows.Media.FontFamily 'Bahnschrift, Segoe UI' }
if (Test-Path -LiteralPath "$art\panther.ico") { $win.Icon = Get-Picture "$art\panther.ico" }
if (Test-Path -LiteralPath "$art\logo.png") { $ui.Logo.Source = Get-Picture "$art\logo.png" }
if (Test-Path -LiteralPath "$art\pantera.jpg") {
    $ui.Hero.Background = New-Object Windows.Media.ImageBrush (Get-Picture "$art\pantera.jpg") -Property @{ Stretch = 'UniformToFill' }
}
# Film tylko przy włączonych animacjach w Windows; gdy karta albo system go nie odtworzy, zostaje zdjęcie.
if ((Test-Path -LiteralPath "$art\pantera.mp4") -and [Windows.SystemParameters]::ClientAreaAnimation) {
    $ui.Film.Add_MediaOpened({ $ui.Film.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation 1, ([Windows.Duration][TimeSpan]::FromSeconds(0.8)))) })
    $ui.Film.Add_MediaEnded({ $ui.Film.Position = [TimeSpan]::FromMilliseconds(1); $ui.Film.Play() })
    $ui.Film.Add_MediaFailed({ $ui.Film.Visibility = 'Collapsed' })
    $ui.Film.Source = [Uri]"$art\pantera.mp4"
    $ui.Film.Play()
    # zminimalizowane okno nie zużywa karty graficznej
    $win.Add_StateChanged({ if ($win.WindowState -eq 'Minimized') { $ui.Film.Pause() } else { $ui.Film.Play() } })
}
$win.Add_SourceInitialized({
    $round = 2
    try { [void]$dwm::DwmSetWindowAttribute((New-Object Windows.Interop.WindowInteropHelper $win).Handle, 33, [ref]$round, 4) } catch { }
})
$ui.Version.Text = "Minecraft $($cfg.minecraft) z Fabric"
$ui.Ram.Value = $settings.ram
$ui.RamText.Text = "Pamięć RAM: $([int]$ui.Ram.Value) MB"
$ui.Width.Text = "$($settings.width)"; $ui.Height.Text = "$($settings.height)"
$ui.Jvm.Text = $settings.jvm; $ui.PreLaunch.Text = $settings.prelaunch
$ui.Gpu.IsChecked = [bool]$settings.gpu

# Uruchamia akcję i pokazuje błąd w okienku
function Invoke-Safe([scriptblock]$action) {
    try { & $action } catch {
        if ($script:closed) { return }
        Set-Status "Błąd: $($_.Exception.Message)"
        Show-Info $_.Exception.Message
    }
}

function Show-Page($name) {
    $ui.Shade.Visibility = $ui.Sheet.Visibility = if ($name -eq 'Play') { 'Collapsed' } else { 'Visible' }
    foreach ($p in 'Play','Mods','Settings','Repair') { $ui["Page$p"].Visibility = if ($p -eq $name) { 'Visible' } else { 'Collapsed' } }
    Update-LoginPanel
}

# ---------------------------------------------------------------- mody
function Update-ModList {
    $ui.ModList.Children.Clear()
    $modsDir = "$game\mods"
    $listFile = "$game\blackpanther-mods.txt"
    $pack = if (Test-Path -LiteralPath $listFile) { @(Get-Content -LiteralPath $listFile -Encoding UTF8) } else { @() }
    $builtIn = [bool]$ui.TabBuiltIn.IsChecked
    $files = @(if (Test-Path -LiteralPath $modsDir) {
        Get-ChildItem -LiteralPath $modsDir -File | Where-Object { $_.Name -match '\.jar(\.disabled)?$' -and ($pack -contains ($_.Name -replace '\.disabled$', '')) -eq $builtIn }
    })
    if (-not $files) {
        $empty = New-Object Windows.Controls.TextBlock -Property @{ Margin = '4,20'; Foreground = '#8C9198' }
        $empty.Text = if ($builtIn) { 'Mody paczki pojawią się po pierwszym uruchomieniu.' } else { 'Brak własnych modów. Kliknij "Dodaj mody".' }
        [void]$ui.ModList.Children.Add($empty)
    }
    foreach ($f in $files) {
        $row = New-Object Windows.Controls.Border -Property @{ Background = '#14FFFFFF'; CornerRadius = 4; Padding = '14,9'; Margin = '0,0,8,6' }
        $dock = New-Object Windows.Controls.DockPanel
        $row.Child = $dock
        $label = $f.Name -replace '\.jar(\.disabled)?$', ''
        if (-not $builtIn) {
            $del = New-Object Windows.Controls.Button -Property @{ Content = 'Usuń'; Padding = '12,5'; Tag = $f.FullName }
            [Windows.Controls.DockPanel]::SetDock($del, 'Right')
            $del.Add_Click({
                param($sender)
                Invoke-Safe {
                    Assert-Closed
                    if (Confirm-Action "Usunąć $(Split-Path $sender.Tag -Leaf)?") { Remove-Item -LiteralPath $sender.Tag; Update-ModList }
                }
            })
            [void]$dock.Children.Add($del)
        }
        $toggle = New-Object Windows.Controls.CheckBox -Property @{ Content = $label; IsChecked = ($f.Extension -eq '.jar'); Tag = $f.FullName; VerticalAlignment = 'Center' }
        $toggle.Add_Click({
            param($sender)
            Invoke-Safe {
                try {
                    Assert-Closed
                    $path = [string]$sender.Tag
                    $target = if ($sender.IsChecked) { $path -replace '\.disabled$', '' } else { "$path.disabled" }
                    Move-Item -LiteralPath $path -Destination $target
                } finally { Update-ModList }
            }
        })
        [void]$dock.Children.Add($toggle)
        [void]$ui.ModList.Children.Add($row)
    }
}

# ---------------------------------------------------------------- naprawa
function Invoke-Repair {
    Assert-Closed
    if (-not ($ui.FixGame.IsChecked -or $ui.FixMods.IsChecked -or $ui.FixOptions.IsChecked -or $ui.FixTemp.IsChecked -or $ui.FixPacks.IsChecked)) { throw 'Zaznacz przynajmniej jedną opcję.' }
    if (-not (Confirm-Action 'Wykonać zaznaczone naprawy?')) { return }
    $options = "$game\options.txt"
    # bez launch.json następny start sprawdzi sumy wszystkich plików i pobierze tylko uszkodzone
    if ($ui.FixGame.IsChecked -and (Test-Path -LiteralPath $launchFile)) { Remove-Item -LiteralPath $launchFile }
    if ($ui.FixMods.IsChecked -and (Test-Path -LiteralPath "$game\blackpanther-mods.txt")) {
        foreach ($name in Get-Content -LiteralPath "$game\blackpanther-mods.txt" -Encoding UTF8) {
            if ($name -and (Test-Path -LiteralPath "$game\mods\$name")) { Remove-Item -LiteralPath "$game\mods\$name" }
        }
    }
    if ($ui.FixPacks.IsChecked -and (Test-Path -LiteralPath $options)) {
        $lines = @(Get-Content -LiteralPath $options -Encoding UTF8) -replace '^resourcePacks:.*', 'resourcePacks:["vanilla"]'
        [IO.File]::WriteAllLines($options, [string[]]$lines, $utf8)
    }
    if ($ui.FixOptions.IsChecked -and (Test-Path -LiteralPath $options)) { Move-Item -LiteralPath $options -Destination "$options.bak" -Force }
    if ($ui.FixTemp.IsChecked) {
        foreach ($p in "$game\logs", "$game\crash-reports") { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
        if (Test-Path -LiteralPath "$game\mods") { Get-ChildItem -LiteralPath "$game\mods" -Filter *.tmp | ForEach-Object { Remove-Item -LiteralPath $_.FullName } }
    }
    Set-Status 'Naprawione. Brakujące pliki pobiorą się przy następnym uruchomieniu.'
}

# ---------------------------------------------------------------- zdarzenia
$ui.TitleBar.Add_MouseLeftButtonDown({ $win.DragMove() })
$ui.Min.Add_Click({ $win.WindowState = 'Minimized' })
$ui.Close.Add_Click({ $win.Close() })
$win.Add_Closed({ $script:closed = $true })
$ui.NavPlay.Add_Click({ Show-Page 'Play' })
$ui.NavSettings.Add_Click({ Show-Page 'Settings' })
$ui.NavRepair.Add_Click({ Show-Page 'Repair' })
$ui.NavMods.Add_Click({ Show-Page 'Mods'; Invoke-Safe { Update-ModList } })
$ui.TabUser.Add_Click({ Invoke-Safe { Update-ModList } })
$ui.TabBuiltIn.Add_Click({ Invoke-Safe { Update-ModList } })
$ui.Ram.Add_ValueChanged({ $ui.RamText.Text = "Pamięć RAM: $([int]$ui.Ram.Value) MB" })
$ui.Save.Add_Click({ Invoke-Safe { Save-Settings; Set-Status 'Zapisano. Ustawienia zadziałają przy następnym uruchomieniu.' } })
$ui.Repair.Add_Click({ Invoke-Safe { Invoke-Repair } })

# Folder gry powstaje przy pierwszym Graj, bo wtedy można też skopiować dane z MultiMC
function Assert-Prepared { if (-not (Test-Path -LiteralPath "$game\mods")) { throw 'Najpierw uruchom grę przyciskiem Graj.' } }

$ui.OpenFolder.Add_Click({ Invoke-Safe {
    Assert-Prepared
    Start-Process explorer.exe "`"$game\mods`""
} })

$ui.AddMods.Add_Click({ Invoke-Safe {
    Assert-Closed; Assert-Prepared
    $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Wybierz mody'; Filter = 'Mody (*.jar)|*.jar'; Multiselect = $true }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    foreach ($f in $dialog.FileNames) { Copy-Item -LiteralPath $f -Destination "$game\mods" -Force }
    $ui.TabUser.IsChecked = $true
    Update-ModList
} })

$ui.Logs.Add_Click({ Invoke-Safe {
    $log = "$game\logs\latest.log"
    if (-not (Test-Path -LiteralPath $log)) { throw 'Nie ma jeszcze logów. Uruchom najpierw grę.' }
    [Windows.Clipboard]::SetText((Get-Content -LiteralPath $log -Raw -Encoding UTF8))
    Set-Status 'Skopiowano logi do schowka.'
} })

$ui.Play.Add_Click({
    Invoke-Safe {
        Assert-Closed
        $script:busy = $true
        $ui.Play.IsEnabled = $false
        try {
            Save-Settings
            Initialize-GameDir
            $info = Get-LaunchInfo
            Update-Mods
            # brak internetu lub awaria Modrinth nie może blokować gry
            try { Install-Switcher } catch { Show-Info "Nie udało się zainstalować moda do logowania, gra uruchomi się bez niego.`n`n$($_.Exception.Message)" }
            Update-LoginPanel
            Set-GpuPreference
            Invoke-PreLaunch
            Set-Status 'Uruchamiam grę...'
            $process = Start-Game $info
            # launcher czeka na okno gry, żeby pokazać błąd, jeśli start się nie uda
            $limit = (Get-Date).AddMinutes(3)
            Wait-Until { $process.Refresh(); $process.HasExited -or $process.MainWindowHandle -ne 0 -or (Get-Date) -gt $limit }
            if ($process.HasExited) { throw "Gra zamknęła się podczas startu (kod $($process.ExitCode)). Kliknij Kopiuj logi, żeby sprawdzić przyczynę." }
            $win.Close()  # po starcie gry launcher nie musi działać
        } finally {
            $script:busy = $false
            $ui.Play.IsEnabled = $true
        }
    }
})

$win.Add_ContentRendered({ Invoke-Update })
Update-LoginPanel
[void]$win.ShowDialog()
