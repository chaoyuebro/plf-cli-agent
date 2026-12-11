param(
    [ValidateSet('Ensure', 'Resolve')]
    [string]$Action = 'Ensure',
    [string]$Query = '',
    [string]$OutFile = '',
    [ValidateSet('', 'option', 'arbitrage', 'index')][string]$AssetType = '',
    [string]$Exchange = '',
    [string]$Commodity = '',
    [string]$Month = '',
    [ValidateSet('', 'C', 'P')][string]$CallPut = '',
    [string]$StrikePrice = '',
    [ValidateRange(0, 2147483647)][int]$ClientPid = 0,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$SkillDirectory = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $SkillDirectory 'paths.ps1')
. (Join-Path $PSScriptRoot 'trade-day.ps1')

# Every skill-side catalog cache is keyed by trade day, not calendar day: a new
# trading day starts at 21:00 and runs through 15:00 next afternoon. One fetch
# per trade day is therefore enough for futures/stocks and for options.
$TradeDay = Get-PlfTradeDayKey

function Write-JsonResult([object]$Value) {
    $json = $Value | ConvertTo-Json -Depth 8 -Compress
    if ($OutFile) {
        $fullOutFile = [IO.Path]::GetFullPath($OutFile)
        if (Test-Path -LiteralPath $fullOutFile) {
            throw 'OutFile must be a new path.'
        }
        [IO.File]::WriteAllText($fullOutFile, $json,
            (New-Object Text.UTF8Encoding($false)))
    }
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
    [Console]::WriteLine($json)
}

if (-not $RootReady) {
    Write-JsonResult ([ordered]@{
        status = 'error'
        code = 'ROOT_NOT_READY'
        message = 'The confirmed Panlifang installation is not ready.'
    })
    exit 31
}

# Arbitrage discovery is on demand, uses loaded_contracts scope, and never
# enters the daily future/stock cache.
function Resolve-ArbitrageCatalog {
    function Invoke-ArbitrageCli([object[]]$Arguments) {
        $temporary = Join-Path ([IO.Path]::GetTempPath()) ('plf-arb-' + [Guid]::NewGuid().ToString('N') + '.json')
        try {
            $stdout = & $Cli @Arguments --out $temporary
            if (-not [IO.File]::Exists($temporary)) {
                if ($stdout) { return (($stdout -join "`n") | ConvertFrom-Json) }
                throw 'CLI did not return a response.'
            }
            return ([IO.File]::ReadAllText($temporary, [Text.Encoding]::UTF8) | ConvertFrom-Json)
        } finally {
            if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
        }
    }
    $arbitrageQuery = $Query.Trim()
    try {
        # Reject option-specific parameters mixed into arbitrage resolution.
        if ($Exchange -or $Commodity -or $Month -or $CallPut -or $StrikePrice) {
            return [ordered]@{status='error'; code='INVALID_INSTRUMENT_REQUEST';
                message='Arbitrage resolution does not accept exchange/commodity/month/call-put/strike filters.'}
        }
        # Capability check: CLI version
        $version = Invoke-ArbitrageCli @('version')
        if (-not $version.success -or $version.data.arbitrage_catalog_implemented -ne $true -or
            $version.data.arbitrage_catalog_version -ne 1) {
            return [ordered]@{status='error'; code='ARBITRAGE_CATALOG_UNSUPPORTED';
                message=([regex]::Unescape('\u5f53\u524d CLI \u4e0d\u652f\u6301\u5957\u5229\u76ee\u5f55\uff0c\u8bf7\u66f4\u65b0 CLI\u3002'))}
        }
        # Capability check: selected client status
        $statusArgs = @('status') + $RootArgs
        if ($ClientPid -gt 0) { $statusArgs += @('--pid', [string]$ClientPid) }
        $state = Invoke-ArbitrageCli $statusArgs
        if ($state.error.code -eq 'PERMISSION_DENIED') {
            return [ordered]@{status='error'; code='PERMISSION_DENIED'; message=[string]$state.error.message}
        }
        if ($state.data.status.arbitrage_catalog_implemented -ne $true -or
            $state.data.status.arbitrage_catalog_version -ne 1) {
            return [ordered]@{status='error'; code='ARBITRAGE_CATALOG_UNSUPPORTED';
                message=([regex]::Unescape('\u5f53\u524d\u5ba2\u6237\u7aef\u4e0d\u652f\u6301\u5957\u5229\u76ee\u5f55\uff0c\u8bf7\u66f4\u65b0\u5ba2\u6237\u7aef\u3002'))}
        }
        $selectedClientPid = [int]$state.data.selected_pid
        if ($selectedClientPid -le 0 -or ($ClientPid -gt 0 -and $selectedClientPid -ne $ClientPid)) {
            throw 'No uniquely selected EJClient process.'
        }
        # Fetch arbitrage catalog (single page, no pagination).
        $catalogArgs = @('instrument-list') + $RootArgs + @('--pid', [string]$selectedClientPid, '--asset-type', 'arbitrage')
        $page = Invoke-ArbitrageCli $catalogArgs
        if (-not $page.success) {
            return [ordered]@{status='error'; code=[string]$page.error.code; message=[string]$page.error.message}
        }
        $data = $page.data
        if ($data.schema -ne 'plf-instrument-catalog/1' -or $data.asset_type -ne 'arbitrage' -or
            $data.scope -ne 'loaded_contracts' -or [int]$data.selected_pid -ne $selectedClientPid -or
            $null -eq $data.instruments) { throw 'Invalid arbitrage catalog response.' }
        # Normalize and verify install_root matches the configured Root.
        if (-not $data.install_root -or
            [IO.Path]::GetFullPath([string]$data.install_root) -ne [IO.Path]::GetFullPath($Root)) {
            throw 'Arbitrage catalog install_root does not match configured root.'
        }
        $items = @($data.instruments)
        if ([int]$data.count -ne $items.Count) { throw 'Arbitrage catalog count mismatch.' }
        $keySet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($item in $items) {
            if ($item.asset_type -ne 'arbitrage' -or [string]::IsNullOrWhiteSpace($item.key) -or
                [string]::IsNullOrWhiteSpace($item.name) -or
                [string]::IsNullOrWhiteSpace($item.exchange) -or
                [string]::IsNullOrWhiteSpace($item.commodity) -or
                !$keySet.Add([string]$item.key)) {
                throw 'Invalid or duplicate arbitrage instrument.'
            }
        }
        # Empty query returns the full candidate list.
        if (-not $arbitrageQuery) {
            return [ordered]@{status='candidates'; query=''; asset_type='arbitrage';
                count=$items.Count; candidates=$items; selected_pid=$selectedClientPid; scope='loaded_contracts'}
        }
        # Exact key match first, then exact name match.
        $hits = @($items | Where-Object { [string]$_.key -ceq $arbitrageQuery })
        if ($hits.Count -eq 0) { $hits = @($items | Where-Object { [string]$_.name -ceq $arbitrageQuery }) }
        if ($hits.Count -eq 1) {
            return [ordered]@{status='resolved'; query=$arbitrageQuery; asset_type='arbitrage';
                name=[string]$hits[0].name; key=[string]$hits[0].key;
                selected_pid=$selectedClientPid; scope='loaded_contracts'}
        }
        if ($hits.Count -gt 1) {
            return [ordered]@{status='ambiguous'; code='ARBITRAGE_CONTRACT_REQUIRED'; query=$arbitrageQuery;
                asset_type='arbitrage'; count=$hits.Count; candidates=$hits;
                message=([regex]::Unescape('\u591a\u4e2a\u5957\u5229\u5408\u7ea6\u5339\u914d\uff0c\u8bf7\u4f7f\u7528\u5b8c\u6574 key \u660e\u786e\u552f\u4e00\u5408\u7ea6\u3002'))}
        }
        return [ordered]@{status='not_found'; code='ARBITRAGE_NOT_IN_LOADED_CATALOG'; query=$arbitrageQuery;
            asset_type='arbitrage'; candidates=@();
            message=([regex]::Unescape('\u5df2\u52a0\u8f7d\u5957\u5229\u76ee\u5f55\u672a\u627e\u5230\u5339\u914d\u5408\u7ea6\uff1b\u4ec5\u68c0\u67e5\u4e86\u5f53\u524d\u5ba2\u6237\u7aef\u5df2\u52a0\u8f7d\u7684\u5408\u7ea6\u3002'))}
    } catch {
        return [ordered]@{status='error'; code='ARBITRAGE_CATALOG_QUERY_FAILED'; message=$_.Exception.Message}
    }
}

if ($Action -eq 'Resolve' -and $AssetType -eq 'arbitrage') {
    $result = Resolve-ArbitrageCatalog
    Write-JsonResult $result
    if ($result.status -eq 'resolved' -or $result.status -eq 'candidates') { exit 0 }
    if ($result.status -eq 'ambiguous') { exit 2 }
    if ($result.status -eq 'not_found') { exit 3 }
    exit 32
}

# Option discovery is on demand and never enters the daily future/stock cache.
function Invoke-OptionCli([object[]]$Arguments) {
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('plf-option-' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        $stdout = & $Cli @Arguments --out $temporary
        if (-not [IO.File]::Exists($temporary)) {
            # Argument errors from older CLIs may be stdout-only.
            if ($stdout) { return (($stdout -join "`n") | ConvertFrom-Json) }
            throw 'CLI did not return a response.'
        }
        return ([IO.File]::ReadAllText($temporary, [Text.Encoding]::UTF8) | ConvertFrom-Json)
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

function Resolve-OptionCatalog {
    $optionQuery = $Query.Trim()
    try {
        if ($StrikePrice -and $StrikePrice -notmatch '^[0-9]+(?:\.[0-9]+)?$') { throw 'Invalid strike price.' }
        $version = Invoke-OptionCli @('version')
        if (-not $version.success -or $version.data.option_catalog_implemented -ne $true -or
            $version.data.option_catalog_version -ne 1) {
            return [ordered]@{status='error'; code='OPTION_CATALOG_UNSUPPORTED'; message=([regex]::Unescape('\u5f53\u524d CLI \u4e0d\u652f\u6301\u671f\u6743\u76ee\u5f55\uff0c\u8bf7\u66f4\u65b0 CLI\u3002'))}
        }
        $statusArgs = @('status') + $RootArgs
        if ($ClientPid -gt 0) { $statusArgs += @('--pid', [string]$ClientPid) }
        $state = Invoke-OptionCli $statusArgs
        if ($state.error.code -eq 'PERMISSION_DENIED') {
            return [ordered]@{status='error'; code='PERMISSION_DENIED'; message=[string]$state.error.message}
        }
        if ($state.data.status.option_catalog_implemented -ne $true -or
            $state.data.status.option_catalog_version -ne 1) {
            return [ordered]@{status='error'; code='OPTION_CATALOG_UNSUPPORTED'; message=([regex]::Unescape('\u5f53\u524d\u5ba2\u6237\u7aef\u4e0d\u652f\u6301\u671f\u6743\u76ee\u5f55\uff0c\u8bf7\u66f4\u65b0\u5ba2\u6237\u7aef\u3002'))}
        }
        $selectedClientPid = [int]$state.data.selected_pid
        if ($selectedClientPid -le 0 -or ($ClientPid -gt 0 -and $selectedClientPid -ne $ClientPid)) {
            throw 'No uniquely selected EJClient process.'
        }
        $baseArguments = @('instrument-list') + $RootArgs + @('--pid', [string]$selectedClientPid, '--asset-type', 'option', '--limit', '200')
        if ($Exchange) { $baseArguments += @('--exchange', $Exchange) }
        if ($Commodity) { $baseArguments += @('--commodity', $Commodity) }
        if ($Month) { $baseArguments += @('--month', $Month) }
        $offset = 0
        $snapshot = ''
        $total = -1
        $allOptions = New-Object 'System.Collections.Generic.List[object]'
        do {
            $arguments = $baseArguments + @('--offset', [string]$offset)
            if ($snapshot) { $arguments += @('--snapshot', $snapshot) }
            $page = Invoke-OptionCli $arguments
            if (-not $page.success) {
                return [ordered]@{status='error'; code=[string]$page.error.code; message=[string]$page.error.message}
            }
            $data = $page.data
            if ($data.schema -ne 'plf-instrument-catalog/1' -or $data.asset_type -ne 'option' -or
                $data.scope -ne 'currently_listed' -or [int]$data.selected_pid -ne $selectedClientPid -or
                [int]$data.offset -ne $offset -or [int]$data.limit -ne 200 -or
                -not $data.snapshot -or $null -eq $data.total -or $null -eq $data.instruments -or
                $data.PSObject.Properties.Name -notcontains 'next_offset') { throw 'Invalid option catalog page.' }
            if ($snapshot -and ($snapshot -cne [string]$data.snapshot -or $total -ne [int]$data.total)) {
                throw 'Option snapshot changed during pagination.'
            }
            $snapshot = [string]$data.snapshot
            $total = [int]$data.total
            $items = @($data.instruments)
            if ($total -lt 0 -or [int]$data.count -ne $items.Count -or $items.Count -gt 200 -or
                $offset + $items.Count -gt $total) { throw 'Invalid option catalog count.' }
            foreach ($item in $items) {
                if ($item.asset_type -ne 'option' -or -not $item.key) { throw 'Invalid option metadata.' }
                $allOptions.Add($item)
            }
            if ($null -ne $data.next_offset) {
                if ([int]$data.next_offset -ne $offset + $items.Count -or
                    [int]$data.next_offset -le $offset -or [int]$data.next_offset -ge $total) { throw 'Invalid option pagination.' }
                $offset = [int]$data.next_offset
            } elseif ($allOptions.Count -ne $total) { throw 'Incomplete option catalog.' }
        } while ($null -ne $data.next_offset)

        $optionHits = @($allOptions | Where-Object { [string]$_.key -ceq $optionQuery })
        if ($optionHits.Count -eq 0) { $optionHits = @($allOptions | Where-Object { [string]$_.name -ceq $optionQuery }) }
        if ($optionHits.Count -eq 0) {
            $product = ''
            $wantedMonth = $Month
            $wantedSide = $CallPut
            $wantedStrike = $StrikePrice
            $parsed = [regex]::Match($optionQuery, '^(?<product>.+?)\s*(?<month>[0-9]{4}|[0-9]{6})\s*(?<side>\u8ba4\u8d2d|\u8ba4\u6cbd|\u770b\u6da8|\u770b\u8dcc|\u8d2d|\u6cbd|C|P)\s*(?<strike>[0-9]+(?:\.[0-9]+)?)?$', 'IgnoreCase')
            if ($parsed.Success) {
                $product = $parsed.Groups['product'].Value.Trim()
                if ($wantedMonth -and $wantedMonth -cne $parsed.Groups['month'].Value) { throw 'Conflicting option month.' }
                $wantedMonth = $parsed.Groups['month'].Value
                $side = $parsed.Groups['side'].Value
                $parsedSide = if ($side -match '^(\u8ba4\u8d2d|\u770b\u6da8|\u8d2d|C)$') { 'C' } else { 'P' }
                if ($wantedSide -and $wantedSide -ne $parsedSide) { throw 'Conflicting call/put condition.' }
                $wantedSide = $parsedSide
                if ($parsed.Groups['strike'].Success) {
                    if ($wantedStrike -and [decimal]::Parse($wantedStrike, [Globalization.CultureInfo]::InvariantCulture) -ne
                        [decimal]::Parse($parsed.Groups['strike'].Value, [Globalization.CultureInfo]::InvariantCulture)) { throw 'Conflicting strike condition.' }
                    $wantedStrike = $parsed.Groups['strike'].Value
                }
            } elseif ($optionQuery -and $optionQuery -notmatch '\|') {
                $product = $optionQuery -replace '\u671f\u6743$', ''
            }
            if ($wantedStrike -and $wantedStrike -notmatch '^[0-9]+(?:\.[0-9]+)?$') { throw 'Invalid strike price.' }
            $productCodes = @()
            if ($product) {
                $seedFile = Join-Path $SkillDirectory 'references\contracts.seed.json'
                if ([IO.File]::Exists($seedFile)) {
                    $optionSeed = [IO.File]::ReadAllText($seedFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
                    $productCodes = @($optionSeed.products | Where-Object {
                        [string]$_.code -ieq $product -or @($_.names | Where-Object { [string]$_ -ieq $product }).Count -gt 0
                    })
                }
            }
            # Unknown complete keys must never degrade to a guessed contract.
            if ($optionQuery -notmatch '\|') {
                $optionHits = @($allOptions | Where-Object {
                    $item = $_
                    $productMatch = -not $product -or [string]$item.commodity -ieq $product -or
                        [string]$item.commodity_name -eq $product -or
                        @($productCodes | Where-Object { [string]$_.code -ieq [string]$item.commodity -and [string]$_.ex -ieq [string]$item.exchange }).Count -gt 0
                    $productMatch -and (-not $wantedMonth -or [string]$item.month -ceq $wantedMonth) -and
                        (-not $wantedSide -or [string]$item.call_put -eq $wantedSide) -and
                        (-not $wantedStrike -or [decimal]::Parse([string]$item.strike_price, [Globalization.CultureInfo]::InvariantCulture) -eq
                            [decimal]::Parse($wantedStrike, [Globalization.CultureInfo]::InvariantCulture))
                })
            }
        }
        # Explicit conditions also constrain exact key/name matches.
        $optionHits = @($optionHits | Where-Object {
            (-not $CallPut -or [string]$_.call_put -eq $CallPut) -and
            (-not $StrikePrice -or [decimal]::Parse([string]$_.strike_price, [Globalization.CultureInfo]::InvariantCulture) -eq
                [decimal]::Parse($StrikePrice, [Globalization.CultureInfo]::InvariantCulture))
        })
        if ($optionHits.Count -eq 1) {
            return [ordered]@{status='resolved'; query=$optionQuery; asset_type='option'; name=[string]$optionHits[0].name;
                key=[string]$optionHits[0].key; expiry_date=$optionHits[0].expiry_date;
                underlying_key=[string]$optionHits[0].underlying_key;
                selected_pid=$selectedClientPid; scope='currently_listed'}
        }
        if ($optionHits.Count -gt 1) {
            return [ordered]@{status='ambiguous'; code='OPTION_CONTRACT_REQUIRED'; query=$optionQuery; asset_type='option';
                count=$optionHits.Count; candidates=$optionHits; message=([regex]::Unescape('\u8bf7\u8865\u9f50\u54c1\u79cd\u3001\u6708\u4efd\u3001\u8ba4\u8d2d/\u8ba4\u6cbd\u548c\u884c\u6743\u4ef7\uff0c\u660e\u786e\u552f\u4e00\u5408\u7ea6\u3002'))}
        }
        return [ordered]@{status='not_found'; code='OPTION_NOT_IN_CURRENT_CATALOG'; query=$optionQuery; asset_type='option';
            candidates=@(); message=([regex]::Unescape('\u5f53\u524d\u6302\u724c\u671f\u6743\u76ee\u5f55\u672a\u627e\u5230\u5339\u914d\u5408\u7ea6\uff1b\u5df2\u6458\u724c\u5408\u7ea6\u8d85\u51fa\u672c\u671f\u76ee\u5f55\u8303\u56f4\uff0c\u4e0d\u80fd\u636e\u6b64\u5224\u65ad\u5408\u7ea6\u4e0d\u5b58\u5728\u3002'))}
    } catch {
        return [ordered]@{status='error'; code='OPTION_CATALOG_QUERY_FAILED'; message=$_.Exception.Message}
    }
}

# Option resolution cache. A snapshot costs one of the two server-side slots and
# only lives about a minute, so the same question must never be asked twice in
# one trade day: resolved keys (and clean "not listed" verdicts) are cached under
# usr\option-cache.json and reused until the next 21:00 boundary.
$OptionCachePath = Join-Path $UserDataDir 'option-cache.json'

function Get-OptionCacheKey {
    $parts = @('option', $Exchange, $Commodity, $Month, $CallPut, $StrikePrice, $Query)
    return (@($parts | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() }) -join '|')
}

function Read-OptionCache {
    if ($Force) { return $null }
    if (-not [IO.File]::Exists($OptionCachePath)) { return $null }
    try {
        $cache = [IO.File]::ReadAllText($OptionCachePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    } catch { return $null }
    if ([string]$cache.trade_day -ne $TradeDay) { return $null }
    return $cache
}

function Get-CachedOptionResult([object]$Cache) {
    if (-not $Cache -or -not $Cache.entries) { return $null }
    $property = $Cache.entries.PSObject.Properties[(Get-OptionCacheKey)]
    if (-not $property) { return $null }
    $entry = $property.Value
    # An expired contract must never be served from cache even inside one trade day.
    if ([string]$entry.status -eq 'resolved' -and [string]$entry.expiry_date -and
        [int]$entry.expiry_date -lt [int]([DateTime]::Now.ToString('yyyyMMdd'))) { return $null }
    return $entry
}

function Save-OptionCacheEntry([object]$Result) {
    try {
        [IO.Directory]::CreateDirectory($UserDataDir) | Out-Null
        $todayNumber = [int]([DateTime]::Now.ToString('yyyyMMdd'))
        $entries = @{}
        if (-not $Force -and [IO.File]::Exists($OptionCachePath)) {
            try {
                $existing = [IO.File]::ReadAllText($OptionCachePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            } catch { $existing = $null }
            if ($existing -and [string]$existing.trade_day -eq $TradeDay -and $existing.entries) {
                foreach ($property in $existing.entries.PSObject.Properties) {
                    if ([string]$property.Value.status -eq 'resolved' -and
                        [string]$property.Value.expiry_date -and
                        [int]$property.Value.expiry_date -lt $todayNumber) { continue }
                    $entries[$property.Name] = $property.Value
                }
            }
        }
        $entries[(Get-OptionCacheKey)] = [ordered]@{
            status = [string]$Result.status
            key = [string]$Result.key
            name = [string]$Result.name
            expiry_date = $Result.expiry_date
            cached_at = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')
        }
        $payload = [ordered]@{
            schema = 'plf-option-cache/1'
            trade_day = $TradeDay
            updated_at = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')
            entries = $entries
        }
        [IO.File]::WriteAllText($OptionCachePath, ($payload | ConvertTo-Json -Depth 6),
            (New-Object Text.UTF8Encoding($false)))
    } catch {
        # A cache write failure must never fail the resolution itself.
    }
}

function Write-OptionResolution {
    $cached = Get-CachedOptionResult (Read-OptionCache)
    if ($cached) {
        Write-JsonResult ([ordered]@{
            status = [string]$cached.status
            query = $Query
            asset_type = 'option'
            name = [string]$cached.name
            key = [string]$cached.key
            expiry_date = $cached.expiry_date
            cached = $true
            trade_day = $TradeDay
            resolved_at = [string]$cached.cached_at
        })
        if ([string]$cached.status -eq 'resolved') { exit 0 }
        exit 3
    }
    $result = Resolve-OptionCatalog
    Write-JsonResult $result
    if ($result.status -eq 'resolved' -or $result.status -eq 'not_found') {
        Save-OptionCacheEntry $result
    }
    if ($result.status -eq 'resolved') { exit 0 }
    if ($result.status -eq 'ambiguous') { exit 2 }
    if ($result.status -eq 'not_found') { exit 3 }
    exit 32
}

$OptionRequested = $AssetType -eq 'option' -or $Exchange -or $Commodity -or $Month -or $CallPut -or $StrikePrice -or
    $Query -match '\||\u671f\u6743|\u8ba4\u8d2d|\u8ba4\u6cbd|\u770b\u6da8|\u770b\u8dcc|[0-9]\s*[CP\u8d2d\u6cbd]\s*[0-9]'

if ($AssetType -eq 'index') {
    $invalidIndexRequest = if ($Action -ne 'Resolve') {
        'Explicit index resolution requires -Action Resolve.'
    } elseif ($PSBoundParameters.ContainsKey('Exchange') -or $PSBoundParameters.ContainsKey('Commodity') -or
        $PSBoundParameters.ContainsKey('Month') -or $PSBoundParameters.ContainsKey('CallPut') -or
        $PSBoundParameters.ContainsKey('StrikePrice')) {
        'Index resolution does not accept exchange/commodity/month/call-put/strike filters.'
    }
    if ($invalidIndexRequest) {
        Write-JsonResult ([ordered]@{
            status = 'error'; code = 'INVALID_INSTRUMENT_REQUEST'; message = $invalidIndexRequest
        })
        exit 10
    }
}

$Query = $Query.Trim()
$KeyParts = @($Query -split '\s+' | Where-Object { $_ })
$IndexSuffix = -join @([char]0x6307, [char]0x6570)
# Existing option lookups can use filters alone.
if ($Action -eq 'Resolve' -and $Query.Length -eq 0 -and ($AssetType -eq 'index' -or -not $OptionRequested)) {
    Write-JsonResult ([ordered]@{
        status = 'error'; code = 'EMPTY_INSTRUMENT_QUERY'; message = 'Resolve requires a non-empty query.'
    })
    exit 10
}

$IsIndexKey = $KeyParts.Count -eq 3 -and $KeyParts[0] -ieq 'EJIA'
$IndexPrefix = -join @([char]0x76D8, [char]0x7ACB, [char]0x65B9)
$HasIndexPrefix = $Query.StartsWith($IndexPrefix, [StringComparison]::Ordinal)
$HasIndexSuffix = $Query.EndsWith($IndexSuffix, [StringComparison]::Ordinal)

function Find-IndexMatches([object[]]$Instruments, [string]$Name, [string]$NormalizedKey) {
    if ($NormalizedKey) {
        return $Instruments | Where-Object { [string]$_.key -ieq $NormalizedKey }
    }
    $matchesByName = @($Instruments | Where-Object { [string]$_.name -ceq $Name })
    if ($matchesByName.Count -eq 0 -and $Name.EndsWith($IndexSuffix, [StringComparison]::Ordinal)) {
        $indexBaseName = $Name.Substring(0, $Name.Length - $IndexSuffix.Length).Trim()
        $matchesByName = @($Instruments | Where-Object { [string]$_.name -ceq $indexBaseName })
    }
    return $matchesByName
}

function Resolve-IndexCatalog {
    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('plf-index-' + [Guid]::NewGuid().ToString('N') + '.json')
    try {
        $arguments = @('instrument-list') + $RootArgs + @('--asset-type', 'index')
        if ($ClientPid -gt 0) { $arguments += @('--pid', [string]$ClientPid) }
        $stdout = & $Cli @arguments --out $temporary
        $cliExitCode = $LASTEXITCODE
        if ([IO.File]::Exists($temporary)) {
            $reply = [IO.File]::ReadAllText($temporary, [Text.Encoding]::UTF8) | ConvertFrom-Json
        } elseif ($stdout) {
            $reply = ($stdout -join [Environment]::NewLine) | ConvertFrom-Json
        } else {
            throw 'CLI did not return an index catalog response.'
        }
        if (-not $reply.success) {
            if (-not $reply.error.code -or $cliExitCode -eq 0) { throw 'Invalid index catalog error response.' }
            return @{
                exitCode = $cliExitCode
                result = [ordered]@{status='error'; code=[string]$reply.error.code;
                    message=[string]$reply.error.message; retryable=($reply.error.retryable -eq $true);
                    asset_type='index'; query=$Query}
            }
        }

        $catalog = $reply.data
        $selectedPid = 0
        if ($cliExitCode -ne 0 -or $catalog.schema -cne 'plf-instrument-catalog/1' -or
            $catalog.asset_type -cne 'index' -or $catalog.scope -cne 'loaded_contracts' -or
            -not [int]::TryParse([string]$catalog.selected_pid, [ref]$selectedPid) -or
            $selectedPid -le 0 -or ($ClientPid -gt 0 -and $selectedPid -ne $ClientPid) -or
            $catalog.instruments -isnot [array]) { throw 'Invalid index catalog response.' }
        $instruments = @($catalog.instruments)
        if ($catalog.count -isnot [ValueType] -or $catalog.count -ne $instruments.Count -or
            $instruments.Count -eq 0) { throw 'Invalid index catalog count.' }
        foreach ($item in $instruments) {
            if ($item.asset_type -cne 'index' -or $item.name -isnot [string] -or $item.key -isnot [string] -or
                [string]::IsNullOrWhiteSpace($item.name) -or [string]::IsNullOrWhiteSpace($item.key)) {
                throw 'Invalid index instrument.'
            }
        }

        $normalizedKey = if ($IsIndexKey) { $KeyParts -join ' ' }
        $hits = @(Find-IndexMatches $instruments $Query $normalizedKey)
        if ($hits.Count -eq 1) {
            return @{exitCode=0; result=[ordered]@{status='resolved'; asset_type='index';
                query=$Query; name=$hits[0].name; key=$hits[0].key; selected_pid=$selectedPid}}
        }
        if ($hits.Count -gt 1) {
            return @{exitCode=2; result=[ordered]@{status='ambiguous'; asset_type='index';
                query=$Query; count=$hits.Count; candidates=$hits; selected_pid=$selectedPid}}
        }
        return @{exitCode=3; result=[ordered]@{status='not_found'; code='INDEX_NOT_IN_LOADED_CATALOG';
            asset_type='index'; query=$Query; candidates=@(); selected_pid=$selectedPid; retryable=$false;
            message='No matching index was found in the loaded catalog.'}}
    } catch {
        return @{exitCode=32; result=[ordered]@{status='error'; code='INDEX_CATALOG_QUERY_FAILED';
            asset_type='index'; query=$Query; message=$_.Exception.Message}}
    } finally {
        if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
}

if ($Action -eq 'Resolve' -and $AssetType -eq 'index') {
    $indexResolution = Resolve-IndexCatalog
    Write-JsonResult $indexResolution.result
    exit $indexResolution.exitCode
}

if ($Action -eq 'Resolve' -and $OptionRequested -and $AssetType -ne 'arbitrage') { Write-OptionResolution }

[IO.Directory]::CreateDirectory($UserDataDir) | Out-Null
$CachePath = Join-Path $UserDataDir 'instrument-catalog.json'
$Today = [DateTime]::Now.ToString('yyyy-MM-dd')
$Cache = $null
if (Test-Path -LiteralPath $CachePath) {
    try {
        $Cache = [IO.File]::ReadAllText($CachePath, [Text.Encoding]::UTF8) |
            ConvertFrom-Json
    } catch {
        $Cache = $null
    }
}

$NeedsRefresh = -not $Cache -or
    [string]$Cache.trade_day -ne $TradeDay -or
    [string]$Cache.root -ne $Root -or
    -not $Cache.instruments

if ($NeedsRefresh) {
    $OutputPath = Join-Path $UserDataDir ('instrument-list-' + [Guid]::NewGuid().ToString('N') + '.json')
    $response = $null
    try {
        $arguments = @('instrument-list') + $RootArgs + @('--out', $OutputPath)
        $cliStdout = & $Cli @arguments
        if (-not (Test-Path -LiteralPath $OutputPath)) {
            throw 'plf-cli instrument-list did not create its JSON response.'
        }
        $response = [IO.File]::ReadAllText($OutputPath, [Text.Encoding]::UTF8) |
            ConvertFrom-Json
        if (-not $response.success -or
            [string]$response.data.schema -ne 'plf-instrument-catalog/1' -or
            -not $response.data.instruments) {
            throw 'plf-cli returned an invalid instrument catalog.'
        }
        $Cache = [ordered]@{
            schema = 'plf-skill-instrument-cache/2'
            trade_day = $TradeDay
            local_date = $Today
            fetched_at = [DateTimeOffset]::Now.ToString('o')
            root = $Root
            instruments = @($response.data.instruments)
        }
        $cacheJson = $Cache | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($CachePath, $cacheJson,
            (New-Object Text.UTF8Encoding($false)))
        $Cache = $cacheJson | ConvertFrom-Json
    } catch {
        if ($response -and [string]$response.error.code -eq 'PERMISSION_DENIED') {
            Write-JsonResult ([ordered]@{
                status = 'error'
                code = 'PERMISSION_DENIED'
                message = [string]$response.error.message
                retryable = $false
            })
            exit 32
        }
        Write-JsonResult ([ordered]@{
            status = 'error'
            code = 'INSTRUMENT_CATALOG_REFRESH_FAILED'
            message = $_.Exception.Message
        })
        exit 32
    } finally {
        if (Test-Path -LiteralPath $OutputPath) {
            [IO.File]::Delete($OutputPath)
        }
    }
}

if ($Action -eq 'Ensure') {
    Write-JsonResult ([ordered]@{
        status = 'ready'
        trade_day = [string]$Cache.trade_day
        local_date = [string]$Cache.local_date
        fetched_at = [string]$Cache.fetched_at
        count = @($Cache.instruments).Count
        cache = $CachePath
    })
    exit 0
}

$Items = @($Cache.instruments)
$FutureItems = @($Items | Where-Object { [string]$_.asset_type -eq 'future' })
$StockItems = @($Items | Where-Object { [string]$_.asset_type -eq 'stock' })
$Seed = $null
$SeedPath = Join-Path $SkillDirectory 'references\contracts.seed.json'
try {
    $Seed = [IO.File]::ReadAllText($SeedPath, [Text.Encoding]::UTF8) |
        ConvertFrom-Json
} catch {
    $Seed = $null
}

function Find-Future([string]$Name, [object[]]$Futures, [object]$AliasSeed) {
    $hits = @($Futures | Where-Object {
        [string]$_.name -ieq $Name -or [string]$_.key -ieq $Name
    })
    if ($hits.Count -gt 0) { return $hits }
    if (-not $AliasSeed -or -not $AliasSeed.products) { return @() }

    $products = @($AliasSeed.products | Where-Object {
        [string]$_.code -ieq $Name -or
        @($_.names | Where-Object { [string]$_ -ieq $Name }).Count -gt 0
    })
    $resolved = @()
    foreach ($product in $products) {
        $baseKey = ([string]$product.ex + ' ' + [string]$product.code).Trim()
        $resolved += @($Futures | Where-Object { [string]$_.key -ieq $baseKey })
    }
    return @($resolved | Sort-Object -Property key -Unique)
}

# Returns $true if the two-segment base key belongs to a domestic exchange.
$DomesticExchangeSet = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('DCE','ZCE','SHFE','INE','CZCE','CFFEX','SSE','SZSE','GFEX'),
    [StringComparer]::OrdinalIgnoreCase)
if ($Seed -and $Seed.domesticExchanges) {
    $DomesticExchangeSet = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@($Seed.domesticExchanges | ForEach-Object { [string]$_ }),
        [StringComparer]::OrdinalIgnoreCase)
}
function Test-DomesticKey([string]$BaseKey) {
    $ex = ($BaseKey -split '\s+')[0]
    return $DomesticExchangeSet.Contains($ex)
}

function Write-FutureChoices([string]$InputQuery, [object]$Future) {
    $baseKey = [string]$Future.key
    $isDomestic = Test-DomesticKey $baseKey
    $candidates = @()
    if ($isDomestic) {
        $monthFormat = if ($baseKey.StartsWith('ZCE ', [StringComparison]::OrdinalIgnoreCase)) {
            '3_or_4_digits'
        } else {
            '4_digits'
        }
        $candidates += [ordered]@{ name = [string]$Future.name + $IndexSuffix; key = ($baseKey + ' IDX') }
    } else {
        $monthFormat = 'none'
    }
    $candidates += [ordered]@{ name = [string]$Future.name + $MainContinuousSuffix; key = ($baseKey + ' MI') }
    Write-JsonResult ([ordered]@{
        status = 'need_contract'
        code = 'FUTURE_CONTRACT_REQUIRED'
        query = $InputQuery
        asset_type = 'future'
        name = [string]$Future.name
        base_key = $baseKey
        domestic = $isDomestic
        candidates = $candidates
        month_format = $monthFormat
    })
}

$MainContinuousSuffix = -join @([char]0x4E3B, [char]0x8FDE)
$MainForceSuffix = -join @([char]0x4E3B, [char]0x529B)
$ContinuousSuffix = -join @([char]0x8FDE, [char]0x7EED)

$indexResolution = $null
if ($IsIndexKey -or $HasIndexSuffix -or $HasIndexPrefix) {
    $indexResolution = Resolve-IndexCatalog
    if ($indexResolution.exitCode -in @(0, 2) -or
        ($IsIndexKey -and $indexResolution.result.code -in @('INDEX_CATALOG_EMPTY', 'INDEX_NOT_IN_LOADED_CATALOG'))) {
        Write-JsonResult $indexResolution.result
        exit $indexResolution.exitCode
    }
}

# A complete stock ContractID is the only accepted direct stock key.
$ExactStockKey = @($StockItems | Where-Object { [string]$_.key -ieq $Query })
if ($ExactStockKey.Count -eq 1) {
    Write-JsonResult ([ordered]@{
        status = 'resolved'; query = $Query; asset_type = 'stock'
        name = [string]$ExactStockKey[0].name; key = [string]$ExactStockKey[0].key
    })
    exit 0
}

$ExactStockName = @($StockItems | Where-Object { [string]$_.name -eq $Query })
if ($ExactStockName.Count -eq 1) {
    Write-JsonResult ([ordered]@{
        status = 'resolved'; query = $Query; asset_type = 'stock'
        name = [string]$ExactStockName[0].name; key = [string]$ExactStockName[0].key
    })
    exit 0
}

# Validate or normalize an already complete three-part future key.
if ($KeyParts.Count -eq 3) {
    $BaseKey = $KeyParts[0].ToUpperInvariant() + ' ' + $KeyParts[1].ToUpperInvariant()
    $KeyFuture = @(Find-Future $BaseKey $FutureItems $Seed)
    if ($KeyFuture.Count -eq 1) {
        $Third = $KeyParts[2].ToUpperInvariant()
        $isDom = Test-DomesticKey $BaseKey
        if ($Third -eq 'MI') {
            Write-JsonResult ([ordered]@{
                status = 'resolved'; query = $Query; asset_type = 'future'
                name = [string]$KeyFuture[0].name; key = ($BaseKey + ' MI')
            })
            exit 0
        }
        if ($Third -eq 'IDX') {
            if ($isDom) {
                Write-JsonResult ([ordered]@{
                    status = 'resolved'; query = $Query; asset_type = 'future'
                    name = [string]$KeyFuture[0].name; key = ($BaseKey + ' IDX')
                })
                exit 0
            } else {
                Write-JsonResult ([ordered]@{
                    status = 'not_found'; code = 'FOREIGN_NO_IDX'; query = $Query
                    message = 'Foreign futures only support MI (main-continuous).'
                    candidates = @([ordered]@{ name = [string]$KeyFuture[0].name + $MainContinuousSuffix; key = ($BaseKey + ' MI') })
                })
                exit 3
            }
        }
        if ($Third -match '^[0-9]{3,4}$') {
            if (-not $isDom) {
                Write-JsonResult ([ordered]@{
                    status = 'not_found'; code = 'FOREIGN_NO_MONTH'; query = $Query
                    message = 'Foreign futures only support MI (main-continuous).'
                    candidates = @([ordered]@{ name = [string]$KeyFuture[0].name + $MainContinuousSuffix; key = ($BaseKey + ' MI') })
                })
                exit 3
            }
            if ($BaseKey.StartsWith('ZCE ', [StringComparison]::OrdinalIgnoreCase)) {
                if ($Third.Length -eq 4) { $Third = $Third.Substring(1) }
                if ($Third.Length -ne 3) { $Third = '' }
            } elseif ($Third.Length -ne 4) {
                $Third = ''
            }
            if ($Third) {
                Write-JsonResult ([ordered]@{
                    status = 'resolved'; query = $Query; asset_type = 'future'
                    name = [string]$KeyFuture[0].name; key = ($BaseKey + ' ' + $Third)
                })
                exit 0
            }
        }
    }
}

$Leg = ''
$BaseName = $Query
$LegWords = @(
    [pscustomobject]@{ Text = $IndexSuffix; Code = 'IDX' },
    [pscustomobject]@{ Text = $MainContinuousSuffix; Code = 'MI' },
    [pscustomobject]@{ Text = $MainForceSuffix; Code = 'MI' },
    [pscustomobject]@{ Text = $ContinuousSuffix; Code = 'MI' }
)
if ($Seed -and $Seed.legWords) {
    foreach ($word in @($Seed.legWords.IDX)) {
        $LegWords += [pscustomobject]@{ Text = [string]$word; Code = 'IDX' }
    }
    foreach ($word in @($Seed.legWords.MI)) {
        $LegWords += [pscustomobject]@{ Text = [string]$word; Code = 'MI' }
    }
}
$LegWords = @($LegWords | Group-Object -Property Text | ForEach-Object { $_.Group[0] } |
    Sort-Object @{ Expression = { $_.Text.Length }; Descending = $true })
foreach ($candidate in $LegWords) {
    if ($Query.EndsWith($candidate.Text, [StringComparison]::Ordinal)) {
        $Leg = $candidate.Code
        $BaseName = $Query.Substring(0, $Query.Length - $candidate.Text.Length).Trim()
        break
    }
}

if ($Leg) {
    $Futures = @(Find-Future $BaseName $FutureItems $Seed)
    if ($Futures.Count -eq 1) {
        $fBaseKey = [string]$Futures[0].key
        if ($Leg -eq 'IDX' -and -not (Test-DomesticKey $fBaseKey)) {
            Write-JsonResult ([ordered]@{
                status = 'not_found'; code = 'FOREIGN_NO_IDX'; query = $Query
                message = 'Foreign futures only support MI (main-continuous).'
                candidates = @([ordered]@{ name = [string]$Futures[0].name + $MainContinuousSuffix; key = ($fBaseKey + ' MI') })
            })
            exit 3
        }
        Write-JsonResult ([ordered]@{
            status = 'resolved'; query = $Query; asset_type = 'future'
            name = [string]$Futures[0].name; key = ($fBaseKey + ' ' + $Leg)
        })
        exit 0
    }
}

# Natural-language dated futures require an explicit four-digit year/month.
# Foreign futures do not support month contracts.
$MonthMatch = [regex]::Match($Query, '^(?<name>.+?)\s*(?<month>[0-9]{4})$')
if ($MonthMatch.Success) {
    $BaseName = $MonthMatch.Groups['name'].Value.Trim()
    $MonthCode = $MonthMatch.Groups['month'].Value
    $Futures = @(Find-Future $BaseName $FutureItems $Seed)
    if ($Futures.Count -eq 1) {
        $BaseKey = [string]$Futures[0].key
        if (-not (Test-DomesticKey $BaseKey)) {
            Write-JsonResult ([ordered]@{
                status = 'not_found'; code = 'FOREIGN_NO_MONTH'; query = $Query
                message = 'Foreign futures only support MI (main-continuous).'
                candidates = @([ordered]@{ name = [string]$Futures[0].name + $MainContinuousSuffix; key = ($BaseKey + ' MI') })
            })
            exit 3
        }
        $ContractCode = if ($BaseKey.StartsWith('ZCE ', [StringComparison]::OrdinalIgnoreCase)) {
            $MonthCode.Substring(1)
        } else {
            $MonthCode
        }
        Write-JsonResult ([ordered]@{
            status = 'resolved'; query = $Query; asset_type = 'future'
            name = [string]$Futures[0].name; key = ($BaseKey + ' ' + $ContractCode)
        })
        exit 0
    }
}

$ShortMonthMatch = [regex]::Match($Query, '^(?<name>.+?)\s*(?<month>[0-9]{2,3})$')
if ($ShortMonthMatch.Success) {
    $ShortBaseName = $ShortMonthMatch.Groups['name'].Value.Trim()
    $ShortMonthCode = $ShortMonthMatch.Groups['month'].Value
    $ShortFutures = @(Find-Future $ShortBaseName $FutureItems $Seed)
    if ($ShortFutures.Count -eq 1) {
        $ShortBaseKey = [string]$ShortFutures[0].key
        if (-not (Test-DomesticKey $ShortBaseKey)) {
            Write-JsonResult ([ordered]@{
                status = 'not_found'; code = 'FOREIGN_NO_MONTH'; query = $Query
                message = 'Foreign futures only support MI (main-continuous).'
                candidates = @([ordered]@{ name = [string]$ShortFutures[0].name + $MainContinuousSuffix; key = ($ShortBaseKey + ' MI') })
            })
            exit 3
        }
        if ($ShortMonthCode.Length -eq 3 -and
            $ShortBaseKey.StartsWith('ZCE ', [StringComparison]::OrdinalIgnoreCase)) {
            Write-JsonResult ([ordered]@{
                status = 'resolved'; query = $Query; asset_type = 'future'
                name = [string]$ShortFutures[0].name
                key = ($ShortBaseKey + ' ' + $ShortMonthCode)
            })
            exit 0
        }
        Write-JsonResult ([ordered]@{
            status = 'not_found'
            code = 'INVALID_MONTH_FORMAT'
            query = $Query
            candidates = @()
        })
        exit 3
    }
}

$ExactFuture = @(Find-Future $Query $FutureItems $Seed)
if ($ExactFuture.Count -eq 1) {
    Write-FutureChoices $Query $ExactFuture[0]
    exit 2
}

# Exact option names without an obvious option suffix are checked only after
# all established future/stock resolution paths have declined the query.
$optionFallback = Resolve-OptionCatalog
if ($optionFallback.status -eq 'resolved' -or $optionFallback.status -eq 'ambiguous') {
    Write-JsonResult $optionFallback
    exit $(if ($optionFallback.status -eq 'resolved') { 0 } else { 2 })
}

$Candidates = @($Items | Where-Object {
    ([string]$_.name).IndexOf($BaseName, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
    $BaseName.IndexOf([string]$_.name, [StringComparison]::OrdinalIgnoreCase) -ge 0
} | Select-Object -First 10 | ForEach-Object {
    [ordered]@{ asset_type = [string]$_.asset_type; name = [string]$_.name; key = [string]$_.key }
})

if ($indexResolution -and $indexResolution.result.code -eq 'INDEX_CATALOG_EMPTY' -and
    $HasIndexPrefix -and $Candidates.Count -eq 0 -and $ExactStockName.Count -le 1 -and $ExactFuture.Count -le 1) {
    Write-JsonResult $indexResolution.result
    exit $indexResolution.exitCode
}

Write-JsonResult ([ordered]@{
    status = $(if ($ExactStockName.Count -gt 1 -or $ExactFuture.Count -gt 1 -or $Candidates.Count -gt 0) { 'ambiguous' } else { 'not_found' })
    query = $Query
    candidates = $Candidates
})
exit $(if ($Candidates.Count -gt 0) { 2 } else { 3 })
