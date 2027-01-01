function Get-SteamDownloadInfo {
    <#
    .SYNOPSIS
        Reads the Steam downloads on this PC and returns them as plain values.

    .DESCRIPTION
        Steam keeps one appmanifest file per game, in every Steam library. It has the name,
        the total size and whether the download is paused, but it only changes when a
        download starts, pauses or ends. The live progress has to come from the number of
        bytes steam.exe has written, which Windows keeps per process.

        Returns one object with:

        - Installed       false when Steam is not on this PC, the rest is empty then
        - ProcessStarted  when steam.exe started, in Unix seconds, or $null when it isn't running
        - Written         bytes steam.exe has written since it started
        - Apps            only the games with a download that was started, or that were
                          updated since Steam started or in the last day. AppId, Readable, Name,
                          StateFlags, UpdateResult, BytesToStage, BytesStaged, Drive, and Updated and
                          Changed in Unix seconds. A file that can't be read right now has
                          Readable false

        Only reads, and only returns plain values (text and numbers). The Steam folder comes from
        the registry of the PC, not of the user, so this also works for a PC where someone
        else is signed in. Written for Windows PowerShell 5.1, so it can run on the other PCs.

    .EXAMPLE
        Get-SteamDownloadInfo
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $updateStarted = 1024
    $info = [pscustomobject]@{ Installed = $false; ProcessStarted = $null; Written = [long]0; Apps = @() }

    $steam = $null
    foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        $path = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).InstallPath
        # The key can stay behind when Steam is removed
        if ($path -and [IO.Directory]::Exists("$path\steamapps")) { $steam = $path.TrimEnd('\'); break }
    }
    if (-not $steam) { return $info }
    $info.Installed = $true

    $process = Get-CimInstance -ClassName Win32_Process -Filter "Name='steam.exe'" -ErrorAction Stop |
        Sort-Object -Property CreationDate | Select-Object -First 1
    if ($process) {
        $info.ProcessStarted = ([DateTimeOffset]$process.CreationDate).ToUnixTimeSeconds()
        $info.Written = [long]$process.WriteTransferCount
    }
    $since = [DateTimeOffset]::UtcNow.AddDays(-1).ToUnixTimeSeconds()
    if ($process -and $info.ProcessStarted -lt $since) { $since = $info.ProcessStarted }

    function Read-SteamFile([string]$Path) {
        # Steam can be writing the file at this moment
        $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
        try { (New-Object -TypeName IO.StreamReader -ArgumentList $stream).ReadToEnd() }
        finally { $stream.Dispose() }
    }
    function Get-SteamValue([string]$Text, [string]$Key) {
        # The first one: the values of the game itself come before the nested ones
        $match = [regex]::Match($Text, '(?im)^\s*"' + $Key + '"\s+"((?:[^"\\]|\\.)*)"')
        if ($match.Success) { $match.Groups[1].Value -replace '\\(.)', '$1' }
    }
    function Get-SteamNumber([string]$Text, [string]$Key) {
        $number = [long]0
        [void][long]::TryParse((Get-SteamValue -Text $Text -Key $Key), [ref]$number)
        $number
    }

    $libraries = @($steam)
    try {
        $list = Read-SteamFile -Path "$steam\steamapps\libraryfolders.vdf"
        $libraries += @([regex]::Matches($list, '(?im)^\s*"path"\s+"((?:[^"\\]|\\.)*)"') |
                ForEach-Object { ($_.Groups[1].Value -replace '\\(.)', '$1').TrimEnd('\') })
    }
    catch {
        Write-Verbose "Only the main Steam library: $($_.Exception.Message)"
    }

    $info.Apps = @(foreach ($library in ($libraries | Sort-Object -Unique)) {
            # A library can be on a drive that isn't connected now
            if (-not [IO.Directory]::Exists("$library\steamapps")) { continue }
            foreach ($file in [IO.Directory]::GetFiles("$library\steamapps", 'appmanifest_*.acf')) {
                $app = [pscustomobject]@{
                    AppId = [IO.Path]::GetFileNameWithoutExtension($file) -replace '^appmanifest_'
                    Readable = $false; Name = ''; StateFlags = 0; UpdateResult = 0
                    BytesToStage = [long]0; BytesStaged = [long]0; Updated = [long]0; Changed = [long]0
                    Drive = $(if ($library -match '^[A-Za-z]:') { $Matches[0].ToUpperInvariant() })
                }
                $text = ''
                try { $text = Read-SteamFile -Path $file }
                catch { Write-Verbose "Can't read $file now: $($_.Exception.Message)" }

                if (-not (Get-SteamValue -Text $text -Key 'StateFlags')) {
                    $app
                    continue
                }
                $app.Readable = $true
                $app.Name = [string](Get-SteamValue -Text $text -Key 'name')
                $app.StateFlags = Get-SteamNumber -Text $text -Key 'StateFlags'
                $app.UpdateResult = Get-SteamNumber -Text $text -Key 'UpdateResult'
                $app.BytesToStage = Get-SteamNumber -Text $text -Key 'BytesToStage'
                $app.BytesStaged = Get-SteamNumber -Text $text -Key 'BytesStaged'
                $app.Updated = Get-SteamNumber -Text $text -Key 'LastUpdated'
                $app.Changed = ([DateTimeOffset][IO.File]::GetLastWriteTimeUtc($file)).ToUnixTimeSeconds()
                if (($app.StateFlags -band $updateStarted) -or $app.Updated -ge $since) { $app }
            }
        })
    $info
}
