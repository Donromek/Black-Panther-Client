# Wyjaśnia, dlaczego gra się wywaliła, i składa raport bez danych gracza. Używają go launcher i discord.ps1.

# Końcówka pliku, także takiego, który gra ma jeszcze otwarty
function Read-Tail($file, [int]$max) {
    try {
        $stream = New-Object IO.FileStream $file, 'Open', 'Read', 'ReadWrite, Delete'
        try {
            if ($stream.Length -gt $max) { [void]$stream.Seek(-$max, 'End') }
            return (New-Object IO.StreamReader $stream, ([Text.Encoding]::UTF8)).ReadToEnd()
        } finally { $stream.Dispose() }
    } catch { return '' }
}

# Ślady awarii z gry włączonej po $since; $null, gdy gra zamknęła się normalnie.
# Java potrafi wywalić się już w trakcie wychodzenia z gry. Tego gracz nie widzi, więc to nie jest awaria.
function Find-Crash($dir, [datetime]$since, [int]$process) {
    $newest = { param($path, $filter) Get-ChildItem -LiteralPath $path -Filter $filter -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since } | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }
    $report = & $newest "$dir\crash-reports" 'crash-*.txt'
    $native = & $newest $dir $(if ($process) { "hs_err_pid$process.log" } else { 'hs_err_pid*.log' })
    $logFile = Get-Item -LiteralPath "$dir\logs\latest.log" -ErrorAction SilentlyContinue
    $log = if ($logFile -and $logFile.LastWriteTime -ge $since) { Read-Tail $logFile.FullName 600KB } else { '' }
    # po ręcznym wyjściu z gry w logu zawsze zostaje ten wpis
    if ($native -and $log -match '(?m)/INFO\]: Stopping!\s*$') { $native = $null }
    # błąd natywny i raport gry z tego samego czasu: ważniejszy jest nowszy
    if ($report -and $native) { if ($report.LastWriteTime -ge $native.LastWriteTime) { $native = $null } else { $report = $null } }
    $start = $log -match 'Incompatible mods found!|Some of your mods are incompatible|Could not execute entrypoint stage|Mixin apply for mod \S+ failed|Mixin transformation of \S+ failed|(?m)^Exception in thread "main"|/FATAL\]'
    if (-not $report -and -not $native -and -not ($start -and $log -notmatch '/INFO\]: Stopping!')) { return }
    [pscustomobject]@{
        dir = $dir; log = $log
        report = if ($report) { Read-Tail $report.FullName 4MB } else { '' }
        native = if ($native) { Read-Tail $native.FullName 4MB } else { '' }
        time = @($report, $native, $logFile | Where-Object { $_ })[0].LastWriteTime
    }
}

# Mody z folderu: nazwa, identyfikator i lista klas, żeby po śladzie błędu trafić na właściwy plik
function Get-JarMods($folder) {
    foreach ($jar in Get-ChildItem -LiteralPath $folder -Filter *.jar -File -ErrorAction SilentlyContinue) {
        try {
            $zip = [IO.Compression.ZipFile]::OpenRead($jar.FullName)
            try {
                $id = ''; $name = $jar.Name
                $entry = $zip.GetEntry('fabric.mod.json')
                if ($entry) {
                    $reader = New-Object IO.StreamReader $entry.Open()
                    $text = $reader.ReadToEnd(); $reader.Dispose()
                    try { $meta = $text | ConvertFrom-Json; $id = [string]$meta.id; if ($meta.name) { $name = [string]$meta.name } }
                    catch { if ($text -match '"id"\s*:\s*"([\w\-]+)"') { $id = $matches[1] } }
                }
                $classes = New-Object 'Collections.Generic.HashSet[string]'
                foreach ($e in $zip.Entries) { if ($e.FullName.EndsWith('.class')) { [void]$classes.Add($e.FullName) } }
                [pscustomobject]@{ id = $id; name = $name; file = $jar.Name; classes = $classes }
            } finally { $zip.Dispose() }
        } catch { }
    }
}
# Pierwszy mod w śladzie błędu. Ślad najgłębszej przyczyny mówi najwięcej, więc idzie pierwszy.
function Find-GuiltyMod($text, $folder) {
    $mods = @(Get-JarMods $folder)
    $part = ($text -split '-- System Details --')[0]
    # dalsze działy raportu to też ślady stosu, ale z miejsca, a nie z przyczyny błędu
    $part = ($part -split '(?m)^A detailed walkthrough')[0]
    $blocks = @($part -split '(?m)^Caused by: ')
    [Array]::Reverse($blocks)
    foreach ($block in $blocks) {
        foreach ($m in [regex]::Matches($block, '(?m)^\s*at (?:[\w\-\.@]*/+)*([\w\.\$]+)\.([\w\$<>\-]+)\(')) {
            # wstrzyknięty kod ma w nazwie identyfikator moda: handler$abc000$idmoda$nazwa
            if ($m.Groups[2].Value -match '^\w+\$[a-z]{3}\d{3}\$([\w\-]+?)\$') { $id = $matches[1]; $mod = $mods | Where-Object { $_.id -and ($_.id -replace '-', '_') -eq ($id -replace '-', '_') } | Select-Object -First 1; if ($mod) { return $mod } }
            $class = $m.Groups[1].Value
            if ($class -match '^(java|javax|jdk|sun|net\.minecraft|com\.mojang|net\.fabricmc|org\.spongepowered|org\.lwjgl|com\.google|it\.unimi|io\.netty|com\.llamalad7)\.') { continue }
            $path = ($class -replace '\$.*$', '').Replace('.', '/') + '.class'
            $mod = $mods | Where-Object { $_.classes.Contains($path) } | Select-Object -First 1
            if ($mod) { return $mod }
        }
    }
}

# Wymagania modów, na których zatrzymał się Fabric, po polsku i bez powtórek
function Get-ModConflicts($log) {
    $found = New-Object Collections.Generic.List[string]
    foreach ($line in $log -split '\r?\n') {
        if ($line -notmatch "^\s*- ?(?:Mod )?'([^']+)' \([\w\-]+\) \S+ (requires|is incompatible with|breaks|conflicts with) (.+)$") { continue }
        $mod = $matches[1]; $how = $matches[2]; $rest = $matches[3]
        $other = if ($rest -match "(?:mod )?'([^']+)' \(") { $matches[1] } elseif ($rest -match ' of (?:mod )?([\w\-]+)') { $matches[1] } else { '' }
        if ($other -match '^(minecraft|Minecraft)$') { $other = 'innej wersji Minecrafta'; $text = "$mod jest do $other." }
        elseif ($how -ne 'requires') { $text = "$mod nie działa razem z $(if ($other) { $other } else { 'innym modem' })." }
        elseif ($rest -match 'missing') { $text = "$mod potrzebuje moda $other, którego nie ma." }
        else { $text = "$mod potrzebuje innej wersji moda $other." }
        if (-not $found.Contains($text)) { $found.Add($text) }
    }
    return , @($found)
}

# Tytuł i wyjaśnienie dla gracza. $ram: limit pamięci gry w MB.
function Get-CrashInfo($crash, [int]$ram, $modsFolder) {
    $say = { param($title, $text) [pscustomobject]@{ title = $title; text = $text; crash = $crash } }
    $main = "$($crash.report)`n$($crash.native)"
    # sam log czytamy tylko wtedy, gdy gra nie zostawiła raportu: są w nim też błędy, które niczego nie zepsuły
    $all = if ($main.Trim()) { $main } else { $crash.log }
    $frame = if ($crash.native -match '(?m)^# Problematic frame:\s*\r?\n#\s*\S+\s+\[([\w\.\-]+)') { $matches[1] } else { '' }

    if ($crash.native -match 'insufficient memory for the Java Runtime|Native memory allocation') {
        return & $say 'Komputerowi zabrakło pamięci' "System nie miał już wolnej pamięci dla gry.`n`nZamknij inne programy, np. przeglądarkę. Jeśli to nie pomoże, zmniejsz pamięć RAM gry w Ustawieniach (teraz $ram MB)."
    }
    if ($all -match 'java\.lang\.OutOfMemoryError') {
        return & $say 'Grze zabrakło pamięci RAM' "Gra wykorzystała cały swój limit, czyli $ram MB.`n`nZwiększ pamięć RAM w Ustawieniach albo zmniejsz zasięg widzenia i wyłącz ciężkie paczki zasobów."
    }
    if ($crash.log -match 'Incompatible mods found!|Some of your mods are incompatible') {
        $list = Get-ModConflicts $crash.log
        $more = if ($list.Count) { "`n`n" + ((@($list | Select-Object -First 5) | ForEach-Object { "• $_" }) -join "`n") + $(if ($list.Count -gt 5) { "`n…i jeszcze $($list.Count - 5)." }) }
        return & $say 'Mody do siebie nie pasują' "Gra nie włączy się, dopóki tego nie zmienisz.$more`n`nBrakującego moda dodasz w zakładce Mody. Tam też wyłączysz albo zaktualizujesz ten, który nie pasuje."
    }
    if ($all -match 'UnsupportedClassVersionError') {
        $mod = Find-GuiltyMod $all $modsFolder
        return & $say 'Mod jest do innej wersji Javy' "$(if ($mod) { "Chodzi o mod $($mod.name). " })Któryś mod jest zrobiony dla nowszej wersji gry niż ten profil.`n`nWyłącz ostatnio dodane mody albo pobierz ich wersje pasujące do profilu."
    }
    if ($frame -match '^(nvoglv|nvwgf|nvd3d|ig\w*icd|ig\d|igxelp|atio|atig|amdvlk|amdxx|amdocl)' -or $all -match 'WGL: The driver does not appear to support OpenGL|GLFW error 6554[23]') {
        return & $say 'Problem ze sterownikiem karty graficznej' "Gra wywaliła się w sterowniku karty graficznej$(if ($frame) { " ($frame)" }).`n`nZaktualizuj sterownik ze strony producenta karty: NVIDIA, AMD albo Intel. Potem uruchom komputer ponownie."
    }
    if ($all -match 'Mixin apply for mod ([\w\-]+) failed|from mod ([\w\-]+) failed injection check|from mod ([\w\-]+)->@') {
        $id = @($matches[1], $matches[2], $matches[3] | Where-Object { $_ })[0]
        $mod = Get-JarMods $modsFolder | Where-Object { $_.id -eq $id } | Select-Object -First 1
        $name = if ($mod) { $mod.name } else { $id }
        return & $say "Zawinił mod $name" "Ten mod nie potrafi się dopasować do tej wersji gry albo gryzie się z innym modem.`n`nZaktualizuj go albo wyłącz w zakładce Mody$(if ($mod) { " (plik $($mod.file))" })."
    }
    if ($crash.native) {
        if ($frame -match '^freetype' -and $crash.native -match 'ResourceReload') {
            return & $say 'Gra wywaliła się przy zmianie paczki zasobów' "Błąd wystąpił podczas ładowania czcionek z paczki zasobów albo modów.`n`nWłącz grę jeszcze raz. Jeśli to się powtarza, wyłącz paczki zasobów w zakładce Naprawa i dodawaj je po jednej."
        }
        return & $say 'Gra nagle się wyłączyła' "Błąd wystąpił poza kodem gry$(if ($frame) { ", w pliku $frame" }). Zwykle powoduje to sterownik, nakładka innego programu albo przegrzany lub podkręcony komputer.`n`nZaktualizuj sterownik karty graficznej i wyłącz nakładki, np. z programów do nagrywania. Jeśli to się powtarza, wyślij nam raport."
    }
    $mod = Find-GuiltyMod $all $modsFolder
    if ($mod -and $mod.file -like 'BlackPanther-*') {
        return & $say 'Gra wywaliła się przez nasz błąd' "Zawinił mod $($mod.name), który jest częścią klienta.`n`nSkopiuj raport i wyślij go nam, żebyśmy mogli to naprawić."
    }
    if ($mod) {
        return & $say "Najpewniej zawinił mod $($mod.name)" "Na niego wskazuje ślad błędu.`n`nZaktualizuj go albo wyłącz w zakładce Mody (plik $($mod.file)) i sprawdź, czy problem zniknął."
    }
    return & $say 'Gra się wywaliła' "Nie udało się ustalić przyczyny.`n`nJeśli ostatnio dodałeś mody albo paczki zasobów, wyłącz je i spróbuj ponownie. Gdy to nie pomoże, wyślij nam raport."
}

# Usuwa nicki, adresy serwerów, czat, koordynaty, identyfikatory i nazwę użytkownika Windows
function Hide-Private($text, $nicks) {
    $lines = foreach ($line in $text -split '\r?\n') {
        if ($line -match '\[CHAT\]|\bIAS\b|(?i)accessToken|authoriz|\btoken\b|\[voicechat\]') { continue }
        # w raporcie gry: pozycje, świat i gracze
        if ($line -match '^\s*(Level name|Level seed|Level spawn location|All players|Player Count|Entity''s \w+ location|Entity Name|Entity''s Momentum|Entity''s Passengers|Entity''s Vehicle|Block location|Block|Section|Region|Command Line|Host|Server brand|Chunk stats|Known server packs|Server Id|Last reload packs?|JVM Flags|Environment variables|USERNAME|PATH|COMPUTERNAME)\b.*?:') { "$($matches[0]) <ukryte>"; continue }
        $line
    }
    $text = $lines -join "`r`n"
    $text = [regex]::Replace($text, '(?i)([A-Z]:[\\/]+(?:Users|Użytkownicy)[\\/]+)[^\\/\r\n]+', '$1<użytkownik>')
    if ($env:USERNAME -and $env:USERNAME.Length -gt 2) { $nicks = @($nicks) + $env:USERNAME }
    foreach ($nick in $nicks | Where-Object { $_ -and $_.Length -gt 2 -and $_ -notin 'Player', 'Render', 'Server' } | Sort-Object Length -Descending -Unique) {
        $text = [regex]::Replace($text, "(?i)(?<![\w])$([regex]::Escape($nick))(?![\w])", '<nick>')
    }
    # adres serwera, a potem sama jego nazwa, bo serwery wpisują ją też do swoich zasobów
    foreach ($address in [regex]::Matches($text, "(?i)(?:Connecting to |Can't ping )([\w\-]+(?:\.[\w\-]+)+)") | ForEach-Object { $_.Groups[1].Value } | Sort-Object Length -Descending -Unique) {
        $text = [regex]::Replace($text, [regex]::Escape($address), '<serwer>', 'IgnoreCase')
        $parts = $address.Split('.')
        $name = $parts[$parts.Count - 2]
        if ($name.Length -gt 3 -and $name -notmatch '^(minecraft|localhost|aternos|server|serwer)$') { $text = [regex]::Replace($text, "(?i)(?<![a-z0-9])$([regex]::Escape($name))(?![a-z0-9])", '<serwer>') }
    }
    $text = [regex]::Replace($text, '(?i)(Connecting to |Disconnected from |server address:? )[^\r\n]+', '$1<serwer>')
    $text = [regex]::Replace($text, '\beyJ[\w\-\.]{10,}', '<token>')
    $text = [regex]::Replace($text, '(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b|\b[0-9a-f]{32,}\b', '<id>')
    $text = [regex]::Replace($text, '\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b', '<ip>')
    return [regex]::Replace($text, '(?i)\b[xyz]=-?\d+(?:[\.,]\d+)?', '<poz>')
}
function Get-Nicks($text) {
    foreach ($p in 'Setting user: (\w+)', 'as [0-9a-f\-]{32,36}/(\w+)', 'MCProfile\[uuid=[^,]+, name=(\w+)', "LoginData\{name='(\w+)", "\w*Player\w*\['(\w+)'/", "class_\d+\['(\w+)'/\d+, uuid", '--username (\w+)') {
        foreach ($m in [regex]::Matches($text, $p)) { $m.Groups[1].Value }
    }
}
function Get-CrashReport($info, $about) {
    $crash = $info.crash
    $nicks = @(Get-Nicks "$($crash.log)`n$($crash.report)`n$($crash.native)" | Select-Object -Unique)
    $parts = @("Black Panther Client: $($info.title)", $about, "Czas: $($crash.time.ToString('yyyy-MM-dd HH:mm'))")
    if ($crash.report) { $parts += '', '===== raport gry =====', $crash.report.Trim() }
    # dalej w pliku Javy są zmienne systemu i lista programów, a przyczynę widać na początku
    if ($crash.native) { $parts += '', '===== raport Javy =====', ((@($crash.native -split '\r?\n') | Select-Object -First 75) -join "`r`n") }
    $parts += '', '===== koniec logu =====', ((@($crash.log -split '\r?\n' | Where-Object { $_ -notmatch '\[CHAT\]' }) | Select-Object -Last 150) -join "`r`n")
    return Hide-Private ($parts -join "`r`n") $nicks
}