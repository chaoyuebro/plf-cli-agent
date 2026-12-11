[CmdletBinding(DefaultParameterSetName = 'Invoke')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Invoke')]
    [ValidateSet('compile', 'run')]
    [string]$Command,

    [Parameter(Mandatory, ParameterSetName = 'Invoke')]
    [ValidateRange(1, 2147483647)]
    [int]$ClientPid,

    [Parameter(Mandatory, ParameterSetName = 'Invoke')]
    [string[]]$CommandArguments,

    [Parameter(Mandatory, ParameterSetName = 'Read')]
    [string]$ReadPath,

    [Parameter(Mandatory, ParameterSetName = 'Cleanup')]
    [string]$CleanupPath
)

$ErrorActionPreference = 'Stop'
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
if ($PSCmdlet.ParameterSetName -ne 'Invoke') {
    $candidate = if ($ReadPath) { $ReadPath } else { $CleanupPath }
    $fullPath = [IO.Path]::GetFullPath($candidate)
    if ([IO.Path]::GetDirectoryName($fullPath) -ine $temp.TrimEnd('\', '/') -or
        [IO.Path]::GetFileName($fullPath) -cnotmatch '^plf-formula-[0-9a-f]{32}\.json$') {
        throw 'Use the output path returned by this helper.'
    }
    if ($ReadPath) {
        $result = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($fullPath, [Text.Encoding]::UTF8))
        if ($null -eq $result.success -or $null -eq $result.exit_code) { throw 'Invalid CLI result envelope.' }
        return $result
    }
    [IO.File]::Delete($fullPath)
    if ([IO.File]::Exists($fullPath)) { throw 'CLI temporary output still exists.' }
    return
}

foreach ($argument in $CommandArguments) {
    if ($argument -match '^--(?:root|pid|out|grid)(?:=|$)') {
        throw 'The helper owns --root, --pid and --out. Grid options are outside this workflow.'
    }
}
. (Join-Path $PSScriptRoot '../paths.ps1')
if (!$RootReady -or !$CliFound) { throw 'Confirm the installation directory before invoking the CLI.' }

$outputPath = Join-Path $temp ('plf-formula-' + [Guid]::NewGuid().ToString('N') + '.json')
$cliArguments = @($Command) + $RootArgs + @('--pid', [string]$ClientPid) +
    $CommandArguments + @('--out', $outputPath)
$stdout = & $Cli @cliArguments
$result = [ordered]@{ output_path = $outputPath; output_exists = [IO.File]::Exists($outputPath) }
if (!$result.output_exists) {
    $text = $stdout -join [Environment]::NewLine
    if ($text) { $result.stdout = $text }
}
[pscustomobject]$result
