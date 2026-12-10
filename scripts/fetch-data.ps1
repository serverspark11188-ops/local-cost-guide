<#
  Downloads fresh public data and writes JSON files into /data.
  Works in Windows PowerShell 5.1 and PowerShell 7 (GitHub Actions).

  Sources (all free, no account needed):
    - Zillow Research: home values (ZHVI) and rents (ZORI) by city
    - City of Phoenix Open Data: reported crimes by ZIP
    - OpenStreetMap (Overpass API): grocery stores, gas, pharmacies, mechanics
    - Google News RSS: local money news and news mentions of local businesses

  Usage:  ./scripts/fetch-data.ps1 [-Skip housing,crime,places,news]
#>
param([string[]]$Skip = @(), [string[]]$OnlyCities = @())

$Skip   = @($Skip   | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$OnlyCities = @($OnlyCities | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root     = Split-Path $PSScriptRoot -Parent
$dataDir  = Join-Path $root 'data'
$cacheDir = Join-Path $root '.cache'
New-Item -ItemType Directory -Force $dataDir, $cacheDir | Out-Null

$UA     = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Safari/537.36'
$utf8   = New-Object System.Text.UTF8Encoding($false)
$config = Get-Content (Join-Path $root 'config/cities.json') -Raw | ConvertFrom-Json
$chains = Get-Content (Join-Path $root 'config/chains.json') -Raw | ConvertFrom-Json
$cities = $config.cities
$state  = $config.region.stateAbbr
$now    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

function Save-Json($obj, [string]$name) {
    $path = Join-Path $dataDir $name
    [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 12), $utf8)
    Write-Host "  wrote data/$name"
}
function Read-Json([string]$name) {
    $path = Join-Path $dataDir $name
    if (Test-Path $path) { return (Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    return $null
}
function Get-RemoteFile([string]$url, [string]$dest) {
    Invoke-WebRequest -UseBasicParsing -Uri $url -UserAgent $UA -OutFile $dest -TimeoutSec 900
}

# ---------------------------------------------------------------- housing
function Get-ZillowCityValues([string]$url, [string]$cacheName) {
    $file = Join-Path $cacheDir $cacheName
    Write-Host "  downloading $cacheName ..."
    Get-RemoteFile $url $file
    $reader = [IO.File]::OpenText($file)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($reader.ReadLine())
    while ($null -ne ($line = $reader.ReadLine())) {
        if ($line.Contains($config.region.zillowMetro)) { $lines.Add($line) }
    }
    $reader.Close()
    Remove-Item $file -ErrorAction SilentlyContinue
    $rows = $lines | ConvertFrom-Csv
    if (-not $rows) { return @{} }
    $dateCols = @($rows[0].PSObject.Properties.Name | Where-Object { $_ -match '^\d{4}-\d{2}-\d{2}$' } | Sort-Object)
    $result = @{}
    foreach ($c in $cities) {
        $row = $rows | Where-Object { $_.RegionName -eq $c.name -and $_.State -eq $state } | Select-Object -First 1
        if (-not $row) { continue }
        $series = New-Object System.Collections.Generic.List[object]
        foreach ($d in $dateCols) {
            $v = $row.$d
            if ($v) { $series.Add([pscustomobject]@{ d = $d.Substring(0, 7); v = [math]::Round([double]$v) }) }
        }
        if ($series.Count -eq 0) { continue }
        $last = $series[$series.Count - 1]
        $yoy = $null
        if ($series.Count -ge 13) {
            $prev = $series[$series.Count - 13].v
            if ($prev -gt 0) { $yoy = [math]::Round((($last.v - $prev) / $prev) * 100, 1) }
        }
        $start = [math]::Max(0, $series.Count - 36)
        $result[$c.slug] = [pscustomobject]@{
            value   = $last.v
            asOf    = $last.d
            yoy     = $yoy
            history = @($series.GetRange($start, $series.Count - $start) | ForEach-Object { $_.v })
            histStart = $series[$start].d
        }
    }
    return $result
}

if ($Skip -notcontains 'housing') {
    Write-Host 'Housing (Zillow)...'
    $homeVals = Get-ZillowCityValues 'https://files.zillowstatic.com/research/public_csvs/zhvi/City_zhvi_uc_sfrcondo_tier_0.33_0.67_sm_sa_month.csv' 'zhvi.csv'
    $rentVals = Get-ZillowCityValues 'https://files.zillowstatic.com/research/public_csvs/zori/City_zori_uc_sfrcondomfr_sm_month.csv' 'zori.csv'
    $out = [ordered]@{ updated = $now; cities = [ordered]@{} }
    foreach ($c in $cities) {
        $out.cities[$c.slug] = [ordered]@{ home = $homeVals[$c.slug]; rent = $rentVals[$c.slug] }
    }
    Save-Json $out 'housing.json'
}

# ---------------------------------------------------------------- crime
$violentCats = @('MURDER AND NON-NEGLIGENT MANSLAUGHTER', 'RAPE', 'ROBBERY', 'AGGRAVATED ASSAULT')

function Get-PhoenixCrime {
    $file = Join-Path $cacheDir 'phx-crime.csv'
    Write-Host '  downloading Phoenix crime data (~75 MB) ...'
    Get-RemoteFile 'https://www.phoenixopendata.com/dataset/cc08aace-9ca9-467f-b6c1-f0879ab1a358/resource/0ce3411a-2fc6-4302-a33f-167f68608a20/download/crime-data_crime-data_crimestat.csv' $file
    Add-Type -AssemblyName Microsoft.VisualBasic
    $p = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($file)
    $p.TextFieldType = 'Delimited'; $p.SetDelimiters(','); $p.HasFieldsEnclosedInQuotes = $true
    $hdr = $p.ReadFields()
    $iOn = [array]::IndexOf($hdr, 'OCCURRED ON'); $iTo = [array]::IndexOf($hdr, 'OCCURRED TO')
    $iCat = [array]::IndexOf($hdr, 'UCR CRIME CATEGORY'); $iZip = [array]::IndexOf($hdr, 'ZIP')
    $dates = New-Object System.Collections.Generic.List[int]
    $cats  = New-Object System.Collections.Generic.List[string]
    $zips  = New-Object System.Collections.Generic.List[string]
    $dateRx = New-Object System.Text.RegularExpressions.Regex '^(\d{1,2})/(\d{1,2})/(\d{4})'
    while (-not $p.EndOfData) {
        $f = $p.ReadFields()
        $s = $f[$iOn]; if (-not $s) { $s = $f[$iTo] }
        $m = $dateRx.Match([string]$s)
        if (-not $m.Success) { continue }
        $dates.Add([int]$m.Groups[3].Value * 10000 + [int]$m.Groups[1].Value * 100 + [int]$m.Groups[2].Value)
        $cats.Add($f[$iCat]); $zips.Add($f[$iZip])
    }
    $p.Close(); Remove-Item $file -ErrorAction SilentlyContinue

    $max = 0; foreach ($d in $dates) { if ($d -gt $max) { $max = $d } }
    $from = $max - 10000; $prevFrom = $max - 20000
    $byCat = @{}; $byZip = @{}; $total = 0; $prevTotal = 0
    for ($i = 0; $i -lt $dates.Count; $i++) {
        $d = $dates[$i]
        if ($d -gt $from) {
            $total++
            $byCat[$cats[$i]] = 1 + [int]$byCat[$cats[$i]]
            $z = $zips[$i]
            if ($z -match '^\d{5}$') {
                if (-not $byZip.ContainsKey($z)) { $byZip[$z] = @{ total = 0; violent = 0; prev = 0 } }
                $byZip[$z].total++
                if ($violentCats -contains $cats[$i]) { $byZip[$z].violent++ }
            }
        } elseif ($d -gt $prevFrom) {
            $prevTotal++
            $z = $zips[$i]
            if ($z -match '^\d{5}$') {
                if (-not $byZip.ContainsKey($z)) { $byZip[$z] = @{ total = 0; violent = 0; prev = 0 } }
                $byZip[$z].prev++
            }
        }
    }
    $fmt = { param($n) $s = "$n"; "$($s.Substring(0,4))-$($s.Substring(4,2))-$($s.Substring(6,2))" }
    return [ordered]@{
        source    = 'City of Phoenix Open Data'
        sourceUrl = 'https://www.phoenixopendata.com/dataset/crime-data'
        from      = [datetime]::ParseExact("$max", 'yyyyMMdd', $null).AddYears(-1).AddDays(1).ToString('yyyy-MM-dd')
        to        = (& $fmt $max)
        total     = $total
        prevTotal = $prevTotal
        violent   = ($violentCats | ForEach-Object { [int]$byCat[$_] } | Measure-Object -Sum).Sum
        byCategory = @($byCat.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [ordered]@{ name = $_.Key; count = $_.Value } })
        byZip     = @($byZip.GetEnumerator() | Where-Object { $_.Value.total -ge 25 } | Sort-Object Name | ForEach-Object {
                        [ordered]@{ zip = $_.Key; total = $_.Value.total; violent = $_.Value.violent; prev = $_.Value.prev } })
    }
}

if ($Skip -notcontains 'crime') {
    Write-Host 'Crime...'
    $out = [ordered]@{ updated = $now; cities = [ordered]@{} }
    foreach ($c in $cities) {
        if ($c.crime -eq 'phoenix') { $out.cities[$c.slug] = Get-PhoenixCrime }
    }
    Save-Json $out 'crime.json'
}

# ---------------------------------------------------------------- places
function Invoke-Overpass([string]$query) {
    $endpoints = @('https://overpass-api.de/api/interpreter', 'https://overpass.private.coffee/api/interpreter')
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        $ep = $endpoints[$attempt % $endpoints.Count]
        try {
            $r = Invoke-RestMethod -Uri $ep -Method Post -Body @{ data = $query } -UserAgent 'LocalCostGuide/0.1 (open-data city guide)' -TimeoutSec 240
            if ($r -isnot [string] -and $r.elements -and $r.elements.Count -gt 0) { return $r }
            throw "empty result $($r.remark)"
        } catch {
            Write-Host "    overpass retry ($($_.Exception.Message))"
            Start-Sleep -Seconds (10 * ($attempt + 1))
        }
    }
    return $null
}

function Find-Chain($list, [string]$text) {
    foreach ($ch in $list) { if ($text -match $ch.match) { return $ch } }
    return $null
}

if ($Skip -notcontains 'places') {
    Write-Host 'Places (OpenStreetMap)...'
    $previous = Read-Json 'places.json'
    $out = [ordered]@{ updated = $now; cities = [ordered]@{} }
    foreach ($c in $cities) {
        if ($OnlyCities.Count -and $OnlyCities -notcontains $c.slug) {
            if ($previous -and $previous.cities.($c.slug)) { $out.cities[$c.slug] = @($previous.cities.($c.slug)) }
            continue
        }
        Write-Host "  $($c.name)"
        $q = @"
[out:json][timeout:180];
area["name"="$($config.region.state)"]["admin_level"="4"]->.st;
rel(area.st)["boundary"="administrative"]["admin_level"="8"]["name"="$($c.name)"];
map_to_area->.c;
(
  nwr["shop"="supermarket"](area.c);
  nwr["shop"="wholesale"](area.c);
  nwr["shop"="department_store"]["brand"~"Walmart|Target"](area.c);
  nwr["amenity"="fuel"](area.c);
  nwr["amenity"="pharmacy"](area.c);
  nwr["shop"="car_repair"](area.c);
  nwr["shop"="tyres"](area.c);
);
out center tags;
"@
        $res = Invoke-Overpass $q
        if (-not $res) {
            # keep yesterday's data for this city rather than publishing an empty page
            if ($previous -and $previous.cities.($c.slug)) { $out.cities[$c.slug] = @($previous.cities.($c.slug)); Write-Host '    failed; kept previous data' }
            else { $out.cities[$c.slug] = @(); Write-Host '    failed; no previous data' }
            continue
        }
        $places = New-Object System.Collections.Generic.List[object]
        $seen = @{}
        foreach ($e in $res.elements) {
            $t = $e.tags
            $name = $t.name; if (-not $name) { $name = $t.brand }
            if (-not $name) { continue }
            $lat = $e.lat; $lon = $e.lon
            if (-not $lat -and $e.center) { $lat = $e.center.lat; $lon = $e.center.lon }
            if (-not $lat) { continue }
            $type = $null
            if ($t.shop -in @('supermarket', 'wholesale', 'department_store')) { $type = 'grocery' }
            elseif ($t.amenity -eq 'fuel') { $type = 'gas' }
            elseif ($t.amenity -eq 'pharmacy') { $type = 'pharmacy' }
            elseif ($t.shop -in @('car_repair', 'tyres')) { $type = 'mechanic' }
            if (-not $type) { continue }
            # drop duplicates (same name tagged as both building and point)
            $key = "$type|$name|$([math]::Round($lat,3))|$([math]::Round($lon,3))"
            if ($seen.ContainsKey($key)) { continue }; $seen[$key] = 1

            $addr = (@($t.'addr:housenumber', $t.'addr:street') | Where-Object { $_ }) -join ' '
            $text = "$($t.brand) $name"
            $chainName = $null; $tier = $null; $ad = $null; $note = $null
            if ($type -eq 'grocery') {
                $ch = Find-Chain $chains.grocery $text
                if ($ch) { $chainName = $ch.name; $tier = $ch.tier; $ad = $ch.ad } else { $tier = 'unknown' }
            } elseif ($type -eq 'gas') {
                $ch = Find-Chain $chains.gas $text
                if ($ch) { $note = $ch.note }
                if ($t.brand) { $chainName = $t.brand }
            } elseif ($type -eq 'pharmacy') {
                $ch = Find-Chain $chains.pharmacy $text
                if ($ch) { $note = $ch.note }
                if ($t.brand) { $chainName = $t.brand }
            } elseif ($type -eq 'mechanic') {
                if ($text -match $chains.mechanicChains) { $chainName = $t.brand; if (-not $chainName) { $chainName = $name } }
            }
            $places.Add([ordered]@{
                id = "$($e.type.Substring(0,1))$($e.id)"; type = $type; name = $name
                chain = $chainName; tier = $tier; ad = $ad; note = $note
                lat = [math]::Round([double]$lat, 5); lon = [math]::Round([double]$lon, 5)
                addr = $addr; zip = $t.'addr:postcode'; phone = $t.phone; web = $t.website; hours = $t.opening_hours
            })
        }
        $out.cities[$c.slug] = $places.ToArray()
        Write-Host "    $($places.Count) places"
        Start-Sleep -Seconds 5
    }
    Save-Json $out 'places.json'
}

# ---------------------------------------------------------------- news
function Get-NewsItems([string]$query, [int]$max = 8) {
    $url = 'https://news.google.com/rss/search?q=' + [uri]::EscapeDataString($query) + '&hl=en-US&gl=US&ceid=US:en'
    try {
        $raw = (Invoke-WebRequest -UseBasicParsing -Uri $url -UserAgent $UA -TimeoutSec 30).Content
        [xml]$x = $raw
    } catch { Write-Host "    news fetch failed: $query"; return @() }
    $items = @()
    foreach ($it in @($x.rss.channel.item)) {
        if (-not $it -or -not $it.title -or -not $it.link) { continue }
        $src = $it.source.'#text'; if (-not $src) { $src = '' }
        $title = [string]$it.title
        if ($src -and $title.EndsWith(" - $src")) { $title = $title.Substring(0, $title.Length - $src.Length - 3) }
        $date = $null
        try { $date = ([datetime]::Parse($it.pubDate)).ToUniversalTime().ToString('yyyy-MM-dd') } catch { }
        $items += [ordered]@{ title = $title; url = [string]$it.link; source = $src; date = $date }
        if ($items.Count -ge $max) { break }
    }
    return $items
}

if ($Skip -notcontains 'news') {
    Write-Host 'News...'
    $stateName = $config.region.state
    $money = '(tax OR taxes OR rent OR "utility rates" OR "electric rates" OR "water rates" OR rebate OR "cost of living" OR "gas prices" OR "grocery prices" OR assistance OR "property tax" OR "sales tax")'
    $out = [ordered]@{ updated = $now; region = @(); cities = [ordered]@{} }
    $out.region = @(Get-NewsItems "$stateName $money when:7d" 12 | Where-Object { $_.title -match "$stateName|\bAZ\b|Valley|Phoenix" })
    foreach ($c in $cities) {
        $items = Get-NewsItems "`"$($c.name)`" $stateName $money when:21d" 15
        $out.cities[$c.slug] = @($items | Where-Object { $_.title -match [regex]::Escape($c.name) } | Select-Object -First 6)
        Start-Sleep -Milliseconds 800
    }
    Save-Json $out 'news.json'

    # News mentions of independent mechanics. Cached; each business is re-checked every 14 days,
    # at most 120 lookups per run so the job stays polite and fast.
    Write-Host 'Business mentions...'
    $places = Read-Json 'places.json'
    $mentions = Read-Json 'mentions.json'
    $cache = @{}
    if ($mentions) { foreach ($p in $mentions.items.PSObject.Properties) { $cache[$p.Name] = $p.Value } }
    $generic = '^(auto|car|tire|tires|repair|service|automotive|auto repair|auto service|car care|garage|smog|transmission|brakes?|mechanic|the)( (auto|car|tire|tires|repair|service|shop|center|automotive|care|garage|&|and|llc|inc))*$'
    $lookups = 0; $cutoff = (Get-Date).AddDays(-14).ToString('yyyy-MM-dd')
    foreach ($c in $cities) {
        foreach ($pl in @($places.cities.($c.slug))) {
            if ($pl.type -ne 'mechanic' -or $pl.chain) { continue }
            if ($pl.name.ToLower() -match $generic -or $pl.name.Length -lt 5) { continue }
            $key = $pl.id
            if ($cache.ContainsKey($key) -and $cache[$key].checked -ge $cutoff) { continue }
            if ($lookups -ge 120) { break }
            $lookups++
            $found = Get-NewsItems "`"$($pl.name)`" `"$($c.name)`"" 5
            $minDate = (Get-Date).AddYears(-3).ToString('yyyy-MM-dd')
            $found = @($found | Where-Object { -not $_.date -or $_.date -ge $minDate } | Select-Object -First 3)
            $cache[$key] = [ordered]@{ checked = (Get-Date).ToString('yyyy-MM-dd'); items = $found }
            Start-Sleep -Milliseconds 900
        }
    }
    $ordered = [ordered]@{}
    foreach ($k in ($cache.Keys | Sort-Object)) { $ordered[$k] = $cache[$k] }
    Save-Json ([ordered]@{ updated = $now; items = $ordered }) 'mentions.json'
    Write-Host "  $lookups business lookups this run"
}

Write-Host 'Done.'
