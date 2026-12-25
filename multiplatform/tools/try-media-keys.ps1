# Acts like a person with media keys on the keyboard: presses them, and asks Windows what its media panel shows.
# With -Look it only says what is there. Needs the PowerShell that comes with Windows, newer ones cannot ask.
param([string]$App, [string]$Picture, [switch]$Look)
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
Add-Type -Namespace Backwater -Name Keyboard -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);'

$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq "AsTask" -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
$asStream = [System.IO.WindowsRuntimeStreamExtensions].GetMethods() | Where-Object { $_.Name -eq "AsStreamForRead" -and $_.GetParameters().Count -eq 1 } | Select-Object -First 1
function Receive($Operation, [type]$Type) {
    $task = $asTask.MakeGenericMethod($Type).Invoke($null, @($Operation))
    if (-not $task.Wait(10000)) { throw "Windows does not answer" }
    $task.Result
}

$manager = Receive ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
function Session { $manager.GetSessions() | Select-Object -First 1 }
function Song { Receive (Session).TryGetMediaPropertiesAsync() ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]) }
function Status { [string](Session).GetPlaybackInfo().PlaybackStatus }
function Describe {
    $song = Song
    $cover = "no cover"
    if ($song.Thumbnail) {
        $stream = Receive $song.Thumbnail.OpenReadAsync() ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
        # PowerShell does not see what such a stream can do, so this goes through .NET.
        $copy = New-Object IO.MemoryStream
        try { $asStream.Invoke($null, @($stream)).CopyTo($copy) } catch { Write-Output "The cover cannot be read: $_" }
        $cover = "cover $($copy.Length) bytes"
    }
    $line = (Session).GetTimelineProperties()
    "$($song.Title) | $($song.Artist) | $($song.AlbumTitle) | $(Status) | $cover | $([int]$line.EndTime.TotalSeconds) s"
}
function Until([string]$What, [scriptblock]$Condition) {
    foreach ($attempt in 1..100) {
        try { if (& $Condition) { Write-Output "${What}: yes"; return } } catch { $problem = $_ }
        Start-Sleep -Milliseconds 200
    }
    Write-Output "${What}: NO $problem"
    exit 1
}
function Press([byte]$Key) {
    [Backwater.Keyboard]::keybd_event($Key, 0, 1, [UIntPtr]::Zero)
    [Backwater.Keyboard]::keybd_event($Key, 0, 3, [UIntPtr]::Zero)
}

if ($Look) {
    Until "known to Windows" { (Session) -and (Song).Title }
    # Windows passes the picture on a moment after the words.
    Until "with a cover" { (Song).Thumbnail }
    Describe
    exit 0
}

$running = Start-Process $App -ArgumentList "--demo" -PassThru
try {
    Until "known to Windows" { (Session) -and (Song).Title }
    Write-Output "It is called $((Session).SourceAppUserModelId)"
    Describe
    Until "plays" { (Status) -eq "Playing" }
    Press 0xB3
    Until "the play key pauses" { (Status) -eq "Paused" }
    Press 0xB3
    Until "the play key plays" { (Status) -eq "Playing" }
    $first = (Song).Title
    Press 0xB0
    Until "the next key" { (Song).Title -and (Song).Title -ne $first }
    Press 0xB1
    Until "the previous key" { (Song).Title -eq $first }
    $null = Receive (Session).TryChangePlaybackPositionAsync(600000000) ([bool])
    Until "a jump to one minute" { (Session).GetTimelineProperties().Position.TotalSeconds -ge 60 }
    if ($Picture) {
        # The panel is in the quick settings: Windows and A.
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        [Backwater.Keyboard]::keybd_event(0x5B, 0, 1, [UIntPtr]::Zero)
        [Backwater.Keyboard]::keybd_event(0x41, 0, 0, [UIntPtr]::Zero)
        [Backwater.Keyboard]::keybd_event(0x41, 0, 2, [UIntPtr]::Zero)
        [Backwater.Keyboard]::keybd_event(0x5B, 0, 3, [UIntPtr]::Zero)
        Start-Sleep -Seconds 4
        $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
        $image = New-Object Drawing.Bitmap $screen.Width, $screen.Height
        [Drawing.Graphics]::FromImage($image).CopyFromScreen($screen.Location, [Drawing.Point]::Empty, $screen.Size)
        $image.Save($Picture)
    }
} finally {
    if (-not $running.HasExited) { Stop-Process $running -Force }
}
