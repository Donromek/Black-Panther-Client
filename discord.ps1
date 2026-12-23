# Aktywność na Discordzie: rozmawia z aplikacją Discord na tym komputerze i kończy się razem z grą.
param([int]$gameId, [string]$client, [string]$details, [string]$state)
$ErrorActionPreference = 'Stop'
$game = Get-Process -Id $gameId -ErrorAction SilentlyContinue
if (-not $game) { exit }
$began = [long]($game.StartTime.ToUniversalTime() - [DateTime]'1970-01-01').TotalSeconds

function Send-Frame($pipe, [int]$kind, $data) {
    $body = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $data -Depth 6 -Compress))
    $frame = [BitConverter]::GetBytes($kind) + [BitConverter]::GetBytes($body.Length) + $body
    $task = $pipe.WriteAsync($frame, 0, $frame.Length)
    # zawieszony Discord nie może nas zatrzymać po zamknięciu gry
    while (-not $task.Wait(2000)) { if ($game.HasExited) { exit } }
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
        if ($game.HasExited) { exit }
    }
    # Discord jest wyłączony: sprawdzamy co jakiś czas, czy się włączył
    [void]$game.WaitForExit(20000)
}
