# Co gra na komputerze: czyta z Windowsa tytuł, wykonawcę i okładkę (Spotify, przeglądarka i inne odtwarzacze) dla modułu Muzyka w grze.
# Startuje tylko przy włączonym module i kończy się razem z nim albo z grą. Zapisuje wynik w folderze gry, nic nie wysyła do internetu.
param([int]$gameId, [string]$folder)
$ErrorActionPreference = 'Stop'
$game = Get-Process -Id $gameId -ErrorAction SilentlyContinue
if (-not $game) { exit }
$utf8 = New-Object Text.UTF8Encoding $false

# Windows od 10 (1809) sam zna aktualny utwór każdego odtwarzacza
$manager = $null
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    Add-Type -AssemblyName System.Drawing
    [void][Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
    [void][Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
    [void][Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $asTask = @([WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    $asStream = [IO.WindowsRuntimeStreamExtensions].GetMethod('AsStream', [type[]]@([Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]))
    function Wait-Windows($operation, [type]$type) {
        $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
        if (-not $task.Wait(3000)) { throw 'Windows nie odpowiada.' }
        $task.Result
    }
    $manager = Wait-Windows ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
} catch { }

# Ustawia czytany plik jednym ruchem, żeby gra nie trafiła na zapisany w połowie
function Save-File($name, [byte[]]$bytes) {
    [IO.File]::WriteAllBytes("$folder\$name.nowy", $bytes)
    Move-Item -LiteralPath "$folder\$name.nowy" -Destination "$folder\$name" -Force
}
$script:number = 0
$script:coverSize = 0
# Zapisuje okładkę jako PNG, bo tylko taki obraz na pewno odczyta gra
function Save-Cover($thumbnail) {
    $source = Wait-Windows ($thumbnail.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
    $stream = $asStream.Invoke($null, @($source))
    $copy = New-Object IO.MemoryStream
    try {
        $stream.CopyTo($copy)
        # ta sama okładka co przed chwilą
        if ($copy.Length -eq $script:coverSize) { return }
        $image = [Drawing.Image]::FromStream($copy)
        try {
            $png = New-Object IO.MemoryStream
            $image.Save($png, [Drawing.Imaging.ImageFormat]::Png)
            Save-File 'okladka.png' $png.ToArray()
        } finally { $image.Dispose() }
        $script:coverSize = $copy.Length
        $script:number++
        $script:cover = $script:number
    } finally { $copy.Dispose(); $stream.Dispose() }
}
function Get-Song {
    $playing = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus, Windows.Media.Control, ContentType = WindowsRuntime]::Playing
    # pierwszeństwo ma to, co naprawdę gra; zatrzymany utwór pokazujemy tylko, gdy nie gra nic innego
    $session = $manager.GetCurrentSession()
    if (-not $session -or $session.GetPlaybackInfo().PlaybackStatus -ne $playing) {
        foreach ($other in $manager.GetSessions()) { if ($other.GetPlaybackInfo().PlaybackStatus -eq $playing) { $session = $other; break } }
    }
    if (-not $session) { return $null }
    $about = Wait-Windows ($session.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
    if (-not $about -or -not $about.Title) { return $null }
    $on = $session.GetPlaybackInfo().PlaybackStatus -eq $playing
    $line = $session.GetTimelineProperties()
    $length = ($line.EndTime - $line.StartTime).TotalMilliseconds
    $position = ($line.Position - $line.StartTime).TotalMilliseconds
    # odtwarzacze podają miejsce w utworze rzadko, więc doliczamy czas od ostatniej wiadomości
    if ($on -and $length -gt 0 -and $line.LastUpdatedTime.Year -gt 2000) { $position += ([DateTimeOffset]::UtcNow - $line.LastUpdatedTime).TotalMilliseconds }
    @{ on = $on; title = $about.Title; artist = $about.Artist; position = [Math]::Max(0, [Math]::Min($length, $position)); length = [Math]::Max(0, $length); thumbnail = $about.Thumbnail }
}
# Gdy Windows nie zna utworu: Spotify ma go w nazwie okna ("Wykonawca - Tytuł")
function Get-Spotify {
    foreach ($window in Get-Process -Name Spotify -ErrorAction SilentlyContinue) {
        $parts = $window.MainWindowTitle -split ' - ', 2
        if ($parts.Count -eq 2) { return @{ on = $true; title = $parts[1]; artist = $parts[0]; position = 0; length = 0; thumbnail = $null } }
    }
    return $null
}

$script:cover = 0
$before = ''
$tries = 0
while (-not $game.HasExited -and (Test-Path -LiteralPath "$folder\wlacz")) {
    $song = $null
    if ($manager) { try { $song = Get-Song } catch { } }
    if (-not $song) { try { $song = Get-Spotify } catch { } }
    try {
        if ($song) {
            $name = "$($song.artist)`n$($song.title)"
            if ($name -ne $before) { $before = $name; $tries = 0; $script:cover = 0; $script:coverSize = 0 }
            # okładka bywa gotowa chwilę po tytule, a na początku potrafi być jeszcze ta poprzednia
            if ($song.thumbnail -and $tries -in 0, 1, 3, 6) { try { Save-Cover $song.thumbnail } catch { } }
            $tries++
            $clean = { param($text) "$text" -replace '[\r\n]+', ' ' }
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $lines = $(if ($song.on) { 'gra' } else { 'pauza' }), (& $clean $song.title), (& $clean $song.artist), [long]$song.position, [long]$song.length, $now, $script:cover
        } else { $lines = @('') }
        Save-File 'stan' $utf8.GetBytes($lines -join "`n")
    } catch { }
    [void]$game.WaitForExit(1000)
}
Remove-Item -LiteralPath "$folder\stan" -ErrorAction SilentlyContinue
