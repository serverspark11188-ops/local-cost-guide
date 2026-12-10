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

# ---------------------------------------------------------------- FBI crime (every city)
# FBI Crime Data Explorer. Uses $env:FBI_API_KEY (free from api.data.gov) or the shared DEMO_KEY.
# The newest ~3 months are still being reported, so the 12-month window ends 3 months back.
# Refreshed weekly; on any failure the previous numbers are kept.
function Get-FbiSeries([string]$ori, [string]$offense, [string]$from, [string]$to) {
    $key = if ($env:FBI_API_KEY) { $env:FBI_API_KEY } else { 'DEMO_KEY' }
    $u = "https://api.usa.gov/crime/fbi/cde/summarized/agency/$ori/$offense`?from=$from&to=$to&API_KEY=$key"
    for ($i = 0; $i -lt 3; $i++) {
        try { return Invoke-RestMethod -Uri $u -UserAgent $UA -TimeoutSec 60 }
        catch {
            Write-Host "    FBI $ori $offense attempt $($i+1): $($_.Exception.Message)"
            if ($_.Exception.Message -match '429') { $script:fbiLimited = $true; return $null }
            Start-Sleep -Seconds (5 * ($i + 1))
        }
    }
    return $null
}
function Sum-Months($series, [string[]]$months) {
    if (-not $series) { return $null }
    $s = 0.0; $n = 0
    foreach ($m in $months) { $v = $series.$m; if ($null -ne $v) { $s += [double]$v; $n++ } }
    if ($n -lt $months.Count) { return $null }
    return $s
}
# Like Sum-Months, but tolerates gaps: some departments skip reporting a month.
# Returns @{ value = 12-month equivalent; months = months reported } or $null if fewer than 6.
function Get-Annual($series, [string[]]$months) {
    if (-not $series) { return $null }
    $s = 0.0; $n = 0
    foreach ($m in $months) { $v = $series.$m; if ($null -ne $v) { $s += [double]$v; $n++ } }
    if ($n -lt 6) { return $null }
    return @{ value = $s * $months.Count / $n; months = $n }
}

if ($Skip -notcontains 'fbi') {
    Write-Host 'FBI crime...'
    $prev = Read-Json 'crime-fbi.json'
    # The shared DEMO_KEY allows only a few dozen calls a day, so without a key at most
    # $perRun cities (2 calls each) are refreshed per run: missing first, then oldest.
    $perRun = if ($env:FBI_API_KEY) { 100 } else { 4 }
    $endM  = (Get-Date -Day 1).Date.AddMonths(-3)
    $cur   = @(0..11 | ForEach-Object { $endM.AddMonths(-$_).ToString('MM-yyyy') })
    $prior = @(0..11 | ForEach-Object { $endM.AddMonths(-12 - $_).ToString('MM-yyyy') })
    $from  = $endM.AddMonths(-23).ToString('MM-yyyy'); $to = $endM.ToString('MM-yyyy')
    $out = [ordered]@{ updated = $now; from = $endM.AddMonths(-11).ToString('yyyy-MM'); to = $endM.ToString('yyyy-MM'); state = $null; us = $null; cities = [ordered]@{} }
    $age = @{}
    foreach ($c in $cities) {
        $o = if ($prev -and $prev.cities) { $prev.cities.($c.slug) } else { $null }
        $age[$c.slug] = if ($o -and $o.fetched) { ((Get-Date) - [datetime]$o.fetched).TotalDays } else { 9999 }
    }
    $due = @($cities | Where-Object { $_.fbiOri -and $age[$_.slug] -ge 7 -and (-not $OnlyCities.Count -or $OnlyCities -contains $_.slug) } |
             Sort-Object { -$age[$_.slug] } | Select-Object -First $perRun | ForEach-Object { $_.slug })
    $script:fbiLimited = $false
    Write-Host "  due this run: $($due -join ', ')"
    if ($true) {
        foreach ($c in $cities) {
            $old = if ($prev -and $prev.cities) { $prev.cities.($c.slug) } else { $null }
            if ($due -notcontains $c.slug -or $script:fbiLimited) { if ($old) { $out.cities[$c.slug] = $old }; continue }
            $rec = [ordered]@{ agency = $null; population = $null; from = $out.from; to = $out.to; fetched = $now }
            $ok = $true
            foreach ($off in 'violent-crime', 'property-crime') {
                $r = Get-FbiSeries $c.fbiOri $off $from $to
                Start-Sleep -Seconds 2
                if (-not $r) { $ok = $false; Write-Host "  $($c.name): no response"; break }
                $agName = ($r.offenses.actuals.PSObject.Properties.Name | Where-Object { $_ -like '* Offenses' } | Select-Object -First 1)
                if (-not $agName) { $ok = $false; Write-Host "  $($c.name): no $off data in response ($(@($r.offenses.actuals.PSObject.Properties.Name) -join ', '))"; break }
                $agency = $agName -replace ' Offenses$', ''
                $rec.agency = $agency
                $pop = $r.populations.population.$agency
                if ($pop) { $p0 = $pop.PSObject.Properties | Where-Object { $_.Value } | Select-Object -Last 1; if ($p0) { $rec.population = [int]$p0.Value } }
                $k = if ($off -eq 'violent-crime') { 'violent' } else { 'property' }
                $count = Get-Annual $r.offenses.actuals.$agName $cur
                $pcount = Get-Annual $r.offenses.actuals.$agName $prior
                $rate = Get-Annual $r.offenses.rates.$agName $cur
                if ($null -eq $count -or $null -eq $rate) {
                    $have = @($cur | Where-Object { $null -ne $r.offenses.actuals.$agName.$_ }).Count
                    $ok = $false; Write-Host "  $($c.name): only $have of 12 months of $off reported"; break
                }
                $rec[$k] = [int][math]::Round($count.value)
                $rec["${k}Prev"] = if ($null -ne $pcount) { [int][math]::Round($pcount.value) } else { $null }
                $rec["${k}Rate"] = [math]::Round($rate.value, 1)
                $rec['months'] = if ($rec['months']) { [math]::Min($rec['months'], $count.months) } else { $count.months }
                $sr = Sum-Months $r.offenses.rates.'Arizona Offenses' $cur
                $ur = Sum-Months $r.offenses.rates.'United States Offenses' $cur
                if ($null -ne $sr) { if (-not $out.state) { $out.state = [ordered]@{} }; $out.state["${k}Rate"] = [math]::Round($sr, 1) }
                if ($null -ne $ur) { if (-not $out.us) { $out.us = [ordered]@{} }; $out.us["${k}Rate"] = [math]::Round($ur, 1) }
            }
            if ($ok) { $out.cities[$c.slug] = $rec; Write-Host "  $($c.name): violent $($rec.violent), property $($rec.property)" }
            elseif ($old) { $out.cities[$c.slug] = $old; Write-Host "  $($c.name): kept previous" }
        }
        if (-not $out.state -and $prev) { $out.state = $prev.state; $out.us = $prev.us; $out.from = $prev.from; $out.to = $prev.to }
        if ($out.cities.Count -gt 0) { Save-Json $out 'crime-fbi.json' }
    }
}

# ---------------------------------------------------------------- Census (ACS 1-year, no key needed)
# Table-based summary files from www2.census.gov. Checked each run, downloaded only when a newer year appears.
$acsTables = @('b01003', 'b19013', 'b19301', 'b17001', 'b25064', 'b25077', 'b25070', 'b25003')
function Get-AcsTable([int]$year, [string]$table) {
    $u = "https://www2.census.gov/programs-surveys/acs/summary_file/$year/table-based-SF/data/1YRData/acsdt1y$year-$table.dat"
    $dest = Join-Path $cacheDir "acs-$year-$table.dat"
    if (-not (Test-Path $dest)) { Get-RemoteFile $u $dest }
    $rows = @{}
    $lines = [IO.File]::ReadAllLines($dest)
    $hdr = $lines[0].Split('|')
    foreach ($ln in $lines) {
        if ($ln -notmatch '^(1600000US|0400000US|0100000US)') { continue }
        $f = $ln.Split('|'); $o = @{}
        for ($i = 1; $i -lt $hdr.Count; $i++) { $o[$hdr[$i]] = $f[$i] }
        $rows[$f[0]] = $o
    }
    return $rows
}
function Test-AcsYear([int]$year) {
    try { Invoke-WebRequest -UseBasicParsing -Method Head -UserAgent $UA -TimeoutSec 60 -Uri "https://www2.census.gov/programs-surveys/acs/summary_file/$year/table-based-SF/data/1YRData/acsdt1y$year-b19013.dat" | Out-Null; return $true }
    catch { return $false }
}
function Num($v) { $d = 0.0; if ([double]::TryParse([string]$v, [ref]$d) -and $d -ge 0) { return $d }; return $null }
function Get-AcsProfile($t, [string]$geo) {
    $g = { param($tbl, $col) if ($t[$tbl] -and $t[$tbl][$geo]) { Num $t[$tbl][$geo][$col] } else { $null } }
    $pov = & $g 'b17001' 'B17001_E001'; $povN = & $g 'b17001' 'B17001_E002'
    $rb = & $g 'b25070' 'B25070_E001'; $rbNa = & $g 'b25070' 'B25070_E011'
    $rbHi = 0.0; foreach ($c in 'B25070_E007', 'B25070_E008', 'B25070_E009', 'B25070_E010') { $rbHi += [double](& $g 'b25070' $c) }
    $occ = & $g 'b25003' 'B25003_E001'; $rent = & $g 'b25003' 'B25003_E003'
    return [ordered]@{
        population   = & $g 'b01003' 'B01003_E001'
        income       = & $g 'b19013' 'B19013_E001'
        perCapita    = & $g 'b19301' 'B19301_E001'
        poverty      = if ($pov) { [math]::Round(100 * $povN / $pov, 1) } else { $null }
        rent         = & $g 'b25064' 'B25064_E001'
        homeValue    = & $g 'b25077' 'B25077_E001'
        rentBurdened = if ($rb -and ($rb - $rbNa) -gt 0) { [math]::Round(100 * $rbHi / ($rb - $rbNa), 1) } else { $null }
        renters      = if ($occ) { [math]::Round(100 * $rent / $occ, 1) } else { $null }
    }
}

if ($Skip -notcontains 'census') {
    Write-Host 'Census...'
    $prev = Read-Json 'census.json'
    $year = $null
    foreach ($y in ((Get-Date).Year - 1), ((Get-Date).Year - 2), ((Get-Date).Year - 3)) { if (Test-AcsYear $y) { $year = $y; break } }
    if (-not $year) { Write-Host '  Census files not reachable, keeping previous' }
    elseif ($prev -and $prev.year -eq $year) { Write-Host "  ACS $year already loaded" }
    else {
        try {
            $t = @{}; foreach ($tb in $acsTables) { $t[$tb] = Get-AcsTable $year $tb }
            $tPrev = @{ b19013 = (Get-AcsTable ($year - 1) 'b19013') }
            $sf = $config.region.stateFips
            $out = [ordered]@{ updated = $now; year = $year; source = "U.S. Census Bureau, American Community Survey $year 1-year estimates"
                state = (Get-AcsProfile $t "0400000US$sf"); us = (Get-AcsProfile $t '0100000US'); cities = [ordered]@{} }
            foreach ($c in $cities) {
                if (-not $c.fips) { continue }
                $geo = "1600000US$sf$($c.fips)"
                $p = Get-AcsProfile $t $geo
                $p['incomePrev'] = if ($tPrev.b19013[$geo]) { Num $tPrev.b19013[$geo]['B19013_E001'] } else { $null }
                $out.cities[$c.slug] = $p
                Write-Host "  $($c.name): income $($p.income), pop $($p.population)"
            }
            Save-Json $out 'census.json'
        } catch { Write-Host "  Census failed: $($_.Exception.Message); keeping previous" }
    }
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
