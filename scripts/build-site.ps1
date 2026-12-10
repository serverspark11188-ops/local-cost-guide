<#
  Builds the static website into /site from /data and /config.
  Works in Windows PowerShell 5.1 and PowerShell 7.
  Usage: ./scripts/build-site.ps1
#>
$ErrorActionPreference = 'Stop'
$root    = Split-Path $PSScriptRoot -Parent
$out     = Join-Path $root 'site'
$utf8    = New-Object System.Text.UTF8Encoding($false)

function Read-JsonFile([string]$rel) {
    $p = Join-Path $root $rel
    if (Test-Path $p) { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) }
    return $null
}
$site     = Read-JsonFile 'config/site.json'
$config   = Read-JsonFile 'config/cities.json'
$chains   = Read-JsonFile 'config/chains.json'
$housing  = Read-JsonFile 'data/housing.json'
$crime    = Read-JsonFile 'data/crime.json'
$fbi      = Read-JsonFile 'data/crime-fbi.json'
$census   = Read-JsonFile 'data/census.json'
$places   = Read-JsonFile 'data/places.json'
$news     = Read-JsonFile 'data/news.json'
$mentions = Read-JsonFile 'data/mentions.json'
$cities   = @($config.cities)
$st       = $config.region.stateAbbr
$builtAt  = (Get-Date).ToString('MMMM d, yyyy')

# ------------------------------------------------------------------ helpers
function Enc($s) { [System.Net.WebUtility]::HtmlEncode([string]$s) }
function U($s) { [uri]::EscapeDataString([string]$s) }
function N0($n) { if ($null -eq $n) { return '—' } '{0:N0}' -f [double]$n }
function Pct($n) { if ($null -eq $n) { return '—' } "$n%" }
# "12% higher than Arizona" style comparison; $lowerIsBetter colors the phrase
function VsText($v, $ref, [string]$label, [switch]$LowerIsBetter) {
    if ($null -eq $v -or -not $ref) { return '' }
    $d = [math]::Round(($v - $ref) / $ref * 100)
    if ($d -eq 0) { return "About the same as $label" }
    $word = if ($d -gt 0) { 'higher' } else { 'lower' }
    $good = if ($LowerIsBetter) { $d -lt 0 } else { $d -gt 0 }
    $cls = if ($good) { 'chg-down' } else { 'chg-up' }
    "<span class='$cls'>$([math]::Abs($d))% $word</span> than $label"
}
function Money($n) { if ($null -eq $n) { return '—' } '$' + ('{0:N0}' -f [double]$n) }
function Chg($pct, [switch]$Plain) {
    if ($null -eq $pct) { return '' }
    $p = [double]$pct
    $cls = 'muted'; if ($p -gt 0) { $cls = 'chg-up' } elseif ($p -lt 0) { $cls = 'chg-down' }
    $sign = ''; if ($p -gt 0) { $sign = '+' }
    if ($Plain) { return "$sign$p%" }
    "<span class='$cls'>$sign$p%</span>"
}
function MonthName([string]$ym) {
    if (-not $ym) { return '' }
    ([datetime]::ParseExact($ym, 'yyyy-MM', $null)).ToString('MMMM yyyy')
}
function Spark($values) {
    $v = @($values | ForEach-Object { [double]$_ })
    if ($v.Count -lt 2) { return '' }
    $min = ($v | Measure-Object -Minimum).Minimum; $max = ($v | Measure-Object -Maximum).Maximum
    $range = $max - $min; if ($range -eq 0) { $range = 1 }
    $pts = for ($i = 0; $i -lt $v.Count; $i++) {
        $x = [math]::Round($i / ($v.Count - 1) * 100, 2)
        $y = [math]::Round(28 - (($v[$i] - $min) / $range) * 26, 2)
        "$x,$y"
    }
    $line = 'M' + ($pts -join ' L')
    "<svg class='spark' viewBox='0 0 100 30' preserveAspectRatio='none' aria-hidden='true'><path class='area' d='$line L100,30 L0,30 Z'/><path d='$line'/></svg>"
}
function Save-Page([string]$rel, [string]$html) {
    $path = Join-Path $out $rel
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    [IO.File]::WriteAllText($path, $html, $utf8)
}
$pageUrls = New-Object System.Collections.Generic.List[string]
function Layout([string]$title, [string]$desc, [string]$rootRel, [string]$path, [string]$body) {
    $canon = ''
    if ($site.baseUrl) { $canon = "<link rel='canonical' href='$(Enc ($site.baseUrl.TrimEnd('/') + '/' + $path))'>" }
    $pageUrls.Add($path)
@"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>$(Enc $title)</title>
<meta name="description" content="$(Enc $desc)">
$canon
<meta name="theme-color" content="#17694a">
<link rel="manifest" href="${rootRel}manifest.webmanifest">
<link rel="icon" href="${rootRel}icons/icon-192.png" type="image/png">
<link rel="apple-touch-icon" href="${rootRel}icons/apple-touch-icon.png">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="$(Enc $site.shortName)">
<meta property="og:title" content="$(Enc $title)">
<meta property="og:description" content="$(Enc $desc)">
<link rel="stylesheet" href="${rootRel}assets/style.css">
</head>
<body data-root="$rootRel">
<header class="top"><div class="wrap">
  <a class="logo" href="${rootRel}"><img src="${rootRel}icons/icon-192.png" alt="">$(Enc $site.name)</a>
  <nav>
    <a href="${rootRel}#cities">Cities</a>
    <a href="${rootRel}#compare">Compare</a>
    <a href="${rootRel}sources/">Sources</a>
    <button id="install" class="btn sm">Install app</button>
  </nav>
</div></header>
<main class="wrap">
$body
</main>
<footer><div class="wrap">
  <p><strong>$(Enc $site.name)</strong> &middot; $(Enc $site.tagline)</p>
  <p>Pages rebuild automatically from public data. Last built $builtAt. Store price tiers are general guides, not price guarantees. Nothing here is financial or legal advice. <a href="${rootRel}sources/">Data sources</a>.</p>
</div></footer>
<script src="${rootRel}assets/app.js" defer></script>
</body>
</html>
"@
}

# ------------------------------------------------------------------ per-city facts
$tierInfo = $chains.tiers
function TierBadge([string]$t) { if (-not $t) { return '' }; "<span class='tier tier-$t'>$(Enc $tierInfo.$t.label)</span>" }

$facts = @{}
foreach ($c in $cities) {
    $pl = @(); if ($places) { $pl = @($places.cities.($c.slug)) }
    $g = @($pl | Where-Object { $_.type -eq 'grocery' })
    $facts[$c.slug] = [pscustomobject]@{
        home      = $housing.cities.($c.slug).home
        rent      = $housing.cities.($c.slug).rent
        places    = $pl
        grocery   = $g.Count
        budget    = @($g | Where-Object { $_.tier -eq 'budget' }).Count
        warehouse = @($g | Where-Object { $_.tier -eq 'warehouse' }).Count
        gas       = @($pl | Where-Object { $_.type -eq 'gas' }).Count
        pharmacy  = @($pl | Where-Object { $_.type -eq 'pharmacy' }).Count
        mechanic  = @($pl | Where-Object { $_.type -eq 'mechanic' }).Count
        crime     = $crime.cities.($c.slug)
        fbi       = if ($fbi) { $fbi.cities.($c.slug) } else { $null }
        census    = if ($census) { $census.cities.($c.slug) } else { $null }
    }
    $fc = $facts[$c.slug]
    $fc | Add-Member rentShare $(if ($fc.census.income -and $fc.rent.value) { [math]::Round($fc.rent.value * 12 / $fc.census.income * 100, 1) } else { $null })
    $fc | Add-Member violentChg $(if ($fc.fbi.violentPrev -gt 0) { [math]::Round(($fc.fbi.violent - $fc.fbi.violentPrev) / $fc.fbi.violentPrev * 100, 1) } else { $null })
    $fc | Add-Member propertyChg $(if ($fc.fbi.propertyPrev -gt 0) { [math]::Round(($fc.fbi.property - $fc.fbi.propertyPrev) / $fc.fbi.propertyPrev * 100, 1) } else { $null })
    $fc | Add-Member incomeChg $(if ($fc.census.incomePrev -gt 0) { [math]::Round(($fc.census.income - $fc.census.incomePrev) / $fc.census.incomePrev * 100, 1) } else { $null })
}
$homeVals = @($cities | ForEach-Object { $facts[$_.slug].home.value } | Where-Object { $_ })
$rentVals = @($cities | ForEach-Object { $facts[$_.slug].rent.value } | Where-Object { $_ })
$avgHome = if ($homeVals.Count) { ($homeVals | Measure-Object -Average).Average } else { $null }
$avgRent = if ($rentVals.Count) { ($rentVals | Measure-Object -Average).Average } else { $null }
$homeAsOf = ($cities | ForEach-Object { $facts[$_.slug].home.asOf } | Where-Object { $_ } | Select-Object -First 1)

# ------------------------------------------------------------------ place rendering
function Norm([string]$s) { ($s.ToLower() -replace '[^a-z0-9]+', ' ').Trim() }
# Only news whose headline actually names the business counts as a mention.
# It must also be local: an Arizona outlet, or a headline naming the city or state.
$localSources = 'azcentral|arizona|12news|abc15|azfamily|kjzz|ktar|fox 10|phoenix|valley|cronkite|tribune|peoria|glendale|gilbert|scottsdale|chandler|tempe|mesa|surprise|goodyear|avondale|kold|kvoa|knxv|kpnx|ktvk'
function Get-Mentions($p, [string]$cityName) {
    if (-not $mentions) { return @() }
    $m = $mentions.items.($p.id)
    if (-not $m) { return @() }
    $n = Norm $p.name
    if ($n.Split(' ').Count -lt 2) { return @() }   # one-word names match too much unrelated news
    $needle = " $n "
    $localTitle = "\b($([regex]::Escape($cityName))|arizona|az)\b"
    @(@($m.items) | Where-Object {
        $_ -and $_.title -and $_.url -and
        ((' ' + (Norm $_.title) + ' ').Contains($needle)) -and
        (($_.source -match $localSources) -or ($_.title -match $localTitle))
    })
}
function MapsUrl($p, $cityName) {
    'https://www.google.com/maps/search/?api=1&query=' + (U "$($p.name) $($p.addr) $cityName $st")
}
function PlaceItem($p, $cityName, [string]$mode) {
    $text = ("$($p.name) $($p.addr) $($p.zip)").ToLower()
    $meta = @()
    if ($p.addr) { $meta += (Enc $p.addr) + $(if ($p.zip) { ", $(Enc $p.zip)" } else { '' }) }
    if ($p.hours) { $meta += 'Hours: ' + (Enc $p.hours) }
    $actions = @("<a class='btn ghost sm' href='$(Enc (MapsUrl $p $cityName))' target='_blank' rel='noopener'>Directions</a>")
    if ($p.phone) { $actions += "<a class='btn ghost sm' href='tel:$(Enc ($p.phone -replace '[^\d+]',''))'>Call</a>" }
    if ($p.web)   { $actions += "<a class='btn ghost sm' href='$(Enc $p.web)' target='_blank' rel='noopener nofollow'>Website</a>" }
    $extra = ''
    if ($mode -eq 'reviews') {
        $actions += "<a class='btn ghost sm' href='https://www.google.com/search?q=$(U "`"$($p.name)`" $($p.addr) $cityName $st reviews")' target='_blank' rel='noopener'>Reviews</a>"
    }
    if ($mode -eq 'locals') {
        $q = "`"$($p.name)`" $cityName"
        $extra = "<div class='locals'><span class='lbl'>See what locals say</span><div class='pl-actions'>" +
            "<a class='btn ghost sm' href='https://www.google.com/search?q=$(U "$q $st reviews")' target='_blank' rel='noopener'>Google reviews</a>" +
            "<a class='btn ghost sm' href='https://www.reddit.com/search/?q=$(U $q)' target='_blank' rel='noopener'>Reddit</a>" +
            "<a class='btn ghost sm' href='https://news.google.com/search?q=$(U $q)' target='_blank' rel='noopener'>Local news</a></div>"
        $found = @(Get-Mentions $p $cityName)
        if ($found.Count -gt 0) {
            $extra += "<div class='lbl' style='margin-top:8px'>In the news</div><ul class='inthenews'>"
            foreach ($n in $found) {
                $extra += "<li><a href='$(Enc $n.url)' target='_blank' rel='noopener nofollow'>$(Enc $n.title)</a> <span class='muted'>&middot; $(Enc $n.source) $(Enc $n.date)</span></li>"
            }
            $extra += '</ul>'
        }
        $extra += '</div>'
    }
    $badge = ''
    if ($p.type -eq 'mechanic' -and $p.chain) { $badge = "<span class='tier tier-unknown'>Chain</span>" }
    $metaHtml = ''; if ($meta.Count) { $metaHtml = "<div class='pl-meta'>$($meta -join ' &middot; ')</div>" }
    "<li data-lat='$($p.lat)' data-lon='$($p.lon)' data-text='$(Enc $text)'><div class='pl-top'><span class='pl-name'>$(Enc $p.name)</span>$badge<span class='dist'></span></div>$metaHtml<div class='pl-actions'>$($actions -join '')</div>$extra</li>"
}
function GroupBlock([string]$title, [string]$badge, [int]$count, [string]$adUrl, [string]$noteText, [string]$itemsHtml, [string]$textKey) {
    $ad = ''; if ($adUrl) { $ad = "<a class='btn sm' href='$(Enc $adUrl)' target='_blank' rel='noopener'>Weekly ad &amp; deals</a>" }
    $note = ''; if ($noteText) { $note = "<p class='note'>$(Enc $noteText)</p>" }
    $plural = if ($count -eq 1) { 'location' } else { 'locations' }
    "<details class='group' data-text='$(Enc $textKey.ToLower())'><summary><span class='name'>$(Enc $title)</span>$badge<span class='count'>$count $plural</span><span class='count nearest'></span><span class='grow'></span>$ad</summary><div class='body'>$note<ul class='places'>$itemsHtml</ul></div></details>"
}

# ------------------------------------------------------------------ city page
function NewsList($items) {
    $li = foreach ($n in @($items)) {
        if (-not $n) { continue }
        "<li><a href='$(Enc $n.url)' target='_blank' rel='noopener nofollow'>$(Enc $n.title)</a><div class='src'>$(Enc $n.source) &middot; $(Enc $n.date)</div></li>"
    }
    if (-not $li) { return '' }
    "<div class='card'><ul class='news'>$($li -join '')</ul></div>"
}

foreach ($c in $cities) {
    $f = $facts[$c.slug]; $name = $c.name
    $b = New-Object System.Collections.Generic.List[string]
    $b.Add("<section class='hero'><div class='crumbs'><a href='../'>$(Enc $config.region.name)</a> &rsaquo; $(Enc $name)</div>")
    $b.Add("<h1>Cost of living in $(Enc $name), $st</h1>")
    $b.Add("<p class='lead'>Housing, groceries, gas, safety and local money news for $(Enc $name), updated automatically from public data.</p>")
    $b.Add("<div class='jump'><a href='#housing'>Housing</a><a href='#income'>Income</a><a href='#news'>Money news</a><a href='#groceries'>Groceries</a><a href='#gas'>Gas</a><a href='#pharmacy'>Pharmacies</a><a href='#mechanics'>Mechanics</a><a href='#safety'>Safety</a><a href='#save'>Ways to save</a></div></section>")

    # stats
    $b.Add("<div class='stats'>")
    $b.Add("<div class='stat'><div class='k'>Typical home value</div><div class='v'>$(Money $f.home.value)</div><div class='s'>$(Chg $f.home.yoy) past year</div></div>")
    $b.Add("<div class='stat'><div class='k'>Typical rent</div><div class='v'>$(Money $f.rent.value)<small>/mo</small></div><div class='s'>$(Chg $f.rent.yoy) past year</div></div>")
    $b.Add("<div class='stat'><div class='k'>Grocery stores</div><div class='v'>$($f.grocery)</div><div class='s'>$($f.budget) budget-priced</div></div>")
    $b.Add("<div class='stat'><div class='k'>Gas stations</div><div class='v'>$($f.gas)</div><div class='s'>$($f.mechanic) mechanics &amp; tire shops</div></div>")
    $b.Add("</div>")

    # housing
    $b.Add("<h2 id='housing'>Housing</h2><div class='grid'>")
    if ($f.home) {
        $diff = ''; if ($avgHome) { $d = [math]::Round(($f.home.value - $avgHome) / $avgHome * 100); $word = if ($d -ge 0) { 'above' } else { 'below' }; $diff = "$([math]::Abs($d))% $word the metro average of $(Money $avgHome)." }
        $b.Add("<div class='card'><h3>Home values</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$(Money $f.home.value)</div></div><p class='note'>Typical (middle-tier) home value in $(MonthName $f.home.asOf). $diff</p>$(Spark $f.home.history)<p class='note'>Last 3 years</p></div>")
    }
    if ($f.rent) {
        $diff = ''; if ($avgRent) { $d = [math]::Round(($f.rent.value - $avgRent) / $avgRent * 100); $word = if ($d -ge 0) { 'above' } else { 'below' }; $diff = "$([math]::Abs($d))% $word the metro average of $(Money $avgRent)/mo." }
        $b.Add("<div class='card'><h3>Rent</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$(Money $f.rent.value)<small>/mo</small></div></div><p class='note'>Typical asking rent in $(MonthName $f.rent.asOf). $diff</p>$(Spark $f.rent.history)<p class='note'>Last 3 years</p></div>")
    }
    $b.Add("</div>")

    # income & affordability (Census)
    $cs = $f.census
    if ($cs) {
        $stc = $census.state; $usc = $census.us
        $b.Add("<h2 id='income'>Income &amp; affordability</h2><div class='grid'>")
        $incNote = @(); if ($null -ne $f.incomeChg) { $incNote += "$(Chg $f.incomeChg) from the year before." }
        $vs = VsText $cs.income $stc.income 'the Arizona median'; if ($vs) { $incNote += "$vs ($(Money $stc.income))." }
        $b.Add("<div class='card'><h3>Median household income</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$(Money $cs.income)<small>/yr</small></div></div><p class='note'>$($incNote -join ' ')</p><p class='note'>Per person: $(Money $cs.perCapita) a year.</p></div>")
        if ($null -ne $f.rentShare) {
            $verdict = if ($f.rentShare -le 30) { "Under the common 30% guideline, so rent is <strong>within reach</strong> for a median household." } else { "Over the common 30% guideline, so rent is a <strong>stretch</strong> for a median household." }
            $b.Add("<div class='card'><h3>Rent vs. income</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$($f.rentShare)%</div></div><p class='note'>Share of the median household income that today's typical rent ($(Money $f.rent.value)/mo) would take. $verdict</p></div>")
        }
        $b.Add("<div class='card'><h3>Renters under pressure</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$(Pct $cs.rentBurdened)</div></div><p class='note'>Renter households paying 30% or more of income on rent and utilities. $(VsText $cs.rentBurdened $stc.rentBurdened "Arizona ($(Pct $stc.rentBurdened))" -LowerIsBetter).</p></div>")
        $b.Add("<div class='card'><h3>Poverty rate</h3><div class='stat' style='border:0;padding:0;box-shadow:none'><div class='v'>$(Pct $cs.poverty)</div></div><p class='note'>Residents below the federal poverty line. Arizona: $(Pct $stc.poverty). U.S.: $(Pct $usc.poverty).</p></div>")
        $b.Add("</div>")
        $b.Add("<p class='note'>Population $(N0 $cs.population). $(Pct $cs.renters) of households rent. Median home value reported by owners: $(Money $cs.homeValue). Source: $(Enc $census.source).</p>")
    }

    # news
    $b.Add("<h2 id='news'>Local money news</h2><p class='note'>Recent local stories about taxes, rent, utility rates, prices and assistance programs.</p>")
    $cityNews = $null; if ($news) { $cityNews = $news.cities.($c.slug) }
    $nl = NewsList $cityNews
    if (-not $nl -and $news) { $nl = NewsList $news.region }
    if ($nl) { $b.Add($nl) } else { $b.Add("<div class='card note'>No new local money stories in the last few weeks.</div>") }

    # groceries
    $b.Add("<h2 id='groceries'>Grocery stores by price range</h2>")
    $b.Add("<div class='tier-legend'>" + (($tierInfo.PSObject.Properties | Sort-Object { $_.Value.order } | ForEach-Object { "<span>$(TierBadge $_.Name) $(Enc $_.Value.note)</span>" }) -join '') + "</div>")
    $b.Add("<div class='tools'><button class='btn' data-nearme='#groceries-list'>Sort by distance from me</button><input type='search' placeholder='Search stores or street…' data-filter='#groceries-list'></div><div id='groceries-list' class='groups'>")
    $gr = @($f.places | Where-Object { $_.type -eq 'grocery' })
    $chainGroups = $gr | Where-Object { $_.chain } | Group-Object chain |
        Sort-Object @{ e = { $tierInfo.($_.Group[0].tier).order } }, @{ e = { $_.Count }; Descending = $true }
    foreach ($grp in $chainGroups) {
        $first = $grp.Group[0]
        $items = ($grp.Group | Sort-Object addr | ForEach-Object { PlaceItem $_ $name 'reviews' }) -join ''
        $b.Add((GroupBlock $grp.Name (TierBadge $first.tier) $grp.Count $first.ad $tierInfo.($first.tier).note $items $grp.Name))
    }
    $indep = @($gr | Where-Object { -not $_.chain } | Sort-Object name)
    if ($indep.Count) {
        $items = ($indep | ForEach-Object { PlaceItem $_ $name 'locals' }) -join ''
        $b.Add((GroupBlock 'Independent & other stores' (TierBadge 'unknown') $indep.Count '' 'Local markets and smaller chains. Prices vary, so check reviews and compare.' $items 'independent other'))
    }
    $b.Add("</div>")

    # gas & pharmacy (grouped by brand)
    foreach ($sec in @(@{ id = 'gas'; type = 'gas'; title = 'Gas stations'; intro = 'Warehouse clubs and grocery-rewards stations are usually the cheapest. Prices change daily, so check before you fill up.' },
                       @{ id = 'pharmacy'; type = 'pharmacy'; title = 'Pharmacies'; intro = 'Prescription prices can vary a lot between pharmacies. Always ask for the cash price and compare.' })) {
        $b.Add("<h2 id='$($sec.id)'>$($sec.title)</h2><p class='note'>$($sec.intro)</p>")
        $b.Add("<div class='tools'><button class='btn' data-nearme='#$($sec.id)-list'>Sort by distance from me</button><input type='search' placeholder='Search brand or street…' data-filter='#$($sec.id)-list'></div><div id='$($sec.id)-list' class='groups'>")
        $list = @($f.places | Where-Object { $_.type -eq $sec.type })
        $groups = $list | Group-Object { if ($_.chain) { $_.chain } else { $_.name } } |
            Sort-Object @{ e = { if ($_.Group[0].note) { 0 } else { 1 } } }, @{ e = { $_.Count }; Descending = $true }, Name
        foreach ($grp in $groups) {
            $items = ($grp.Group | Sort-Object addr | ForEach-Object { PlaceItem $_ $name 'reviews' }) -join ''
            $badge = ''; if ($grp.Group[0].note) { $badge = "<span class='tier tier-budget'>Save</span>" }
            $b.Add((GroupBlock $grp.Name $badge $grp.Count '' $grp.Group[0].note $items $grp.Name))
        }
        if (-not $list.Count) { $b.Add("<div class='card note'>No listings yet.</div>") }
        $b.Add("</div>")
    }

    # mechanics
    $mech = @($f.places | Where-Object { $_.type -eq 'mechanic' })
    $withNews = { param($p) if (@(Get-Mentions $p $name).Count) { 0 } else { 1 } }
    $mech = @($mech | Sort-Object @{ e = { & $withNews $_ } }, @{ e = { if ($_.chain) { 1 } else { 0 } } }, name)
    $b.Add("<h2 id='mechanics'>Mechanics &amp; tire shops</h2><p class='note'>Tap <strong>See what locals say</strong> to read real reviews and local discussion before you go. Shops that appear in local news are listed first.</p>")
    $b.Add("<div class='tools'><button class='btn' data-nearme='#mechanics-list'>Sort by distance from me</button><input type='search' placeholder='Search shop or street…' data-filter='#mechanics-list'></div>")
    $b.Add("<div id='mechanics-list' class='card'><ul class='places'>" + (($mech | ForEach-Object { PlaceItem $_ $name 'locals' }) -join '') + "</ul></div>")

    # safety
    $b.Add("<h2 id='safety'>Safety</h2>")
    $fb = $f.fbi
    if ($fb) {
        $win = "$(MonthName $fb.from) to $(MonthName $fb.to)"
        $b.Add("<p class='note'>Crime rates per 100,000 residents, $win, as reported by $(Enc $fb.agency) to the FBI. Rates make cities of different sizes comparable.$(if ($fb.months -and $fb.months -lt 12) { " The department reported $($fb.months) of those 12 months, so totals are scaled up to a full year." })</p>")
        $b.Add("<div class='stats'>")
        $b.Add("<div class='stat'><div class='k'>Violent crime rate</div><div class='v'>$(N0 $fb.violentRate)</div><div class='s'>$(VsText $fb.violentRate $fbi.state.violentRate 'Arizona' -LowerIsBetter)</div></div>")
        $b.Add("<div class='stat'><div class='k'>Property crime rate</div><div class='v'>$(N0 $fb.propertyRate)</div><div class='s'>$(VsText $fb.propertyRate $fbi.state.propertyRate 'Arizona' -LowerIsBetter)</div></div>")
        $b.Add("<div class='stat'><div class='k'>Violent crimes</div><div class='v'>$(N0 $fb.violent)</div><div class='s'>$(Chg $f.violentChg) vs prior 12 months</div></div>")
        $b.Add("<div class='stat'><div class='k'>Property crimes</div><div class='v'>$(N0 $fb.property)</div><div class='s'>$(Chg $f.propertyChg) vs prior 12 months</div></div>")
        $b.Add("</div>")
        $b.Add("<p class='note'>Per 100,000 residents: Arizona $(N0 $fbi.state.violentRate) violent and $(N0 $fbi.state.propertyRate) property; U.S. $(N0 $fbi.us.violentRate) violent and $(N0 $fbi.us.propertyRate) property. Violent crime is murder, rape, robbery and aggravated assault. Source: <a href='https://cde.ucr.cjis.gov/' target='_blank' rel='noopener'>FBI Crime Data Explorer</a>.</p>")
    }
    $cr = $f.crime
    if ($cr) {
        $chgPct = $null; if ($cr.prevTotal -gt 0) { $chgPct = [math]::Round(($cr.total - $cr.prevTotal) / $cr.prevTotal * 100, 1) }
        $b.Add("<h3>Crime by ZIP code</h3><p class='note'>Crimes reported to police from $(Enc $cr.from) to $(Enc $cr.to). Counts are not adjusted for population, so busy and populous ZIP codes show more.</p>")
        $b.Add("<div class='stats'><div class='stat'><div class='k'>Reported crimes (12 mo)</div><div class='v'>$('{0:N0}' -f $cr.total)</div><div class='s'>$(Chg $chgPct) vs prior year</div></div><div class='stat'><div class='k'>Violent crimes (12 mo)</div><div class='v'>$('{0:N0}' -f $cr.violent)</div><div class='s'>Murder, rape, robbery, aggravated assault</div></div></div>")
        $rows = foreach ($z in @($cr.byZip)) {
            $zc = $null; if ($z.prev -gt 0) { $zc = [math]::Round(($z.total - $z.prev) / $z.prev * 100, 1) }
            "<tr data-text='$($z.zip)'><td>$($z.zip)</td><td data-v='$($z.total)'>$('{0:N0}' -f $z.total)</td><td data-v='$($z.violent)'>$('{0:N0}' -f $z.violent)</td><td data-v='$zc'>$(Chg $zc)</td></tr>"
        }
        $b.Add("<div class='tools'><input type='search' placeholder='Find your ZIP code…' data-filter='#zip-table'></div><div class='tbl-wrap'><table class='sortable' id='zip-table'><thead><tr><th data-sort>ZIP</th><th data-sort>Reported crimes</th><th data-sort>Violent</th><th data-sort>vs prior year</th></tr></thead><tbody>$($rows -join '')</tbody></table></div>")
        $cats = foreach ($k in @($cr.byCategory)) { "<tr><td>$(Enc ((Get-Culture).TextInfo.ToTitleCase($k.name.ToLower())))</td><td>$('{0:N0}' -f $k.count)</td></tr>" }
        $b.Add("<details class='group'><summary><span class='name'>By type of crime</span><span class='grow'></span></summary><div class='body'><table>$($cats -join '')</table></div></details>")
        $b.Add("<p class='note'>Source: <a href='$(Enc $cr.sourceUrl)' target='_blank' rel='noopener'>$(Enc $cr.source)</a>.</p>")
    }
    if ($fb -and -not $cr) {
        $b.Add("<p class='note'>For street-level detail, the free <a href='https://communitycrimemap.com/' target='_blank' rel='noopener'>Community Crime Map</a> shows recent incidents reported by many Valley police departments.</p>")
    }
    if (-not $fb -and -not $cr) {
        $b.Add("<div class='card'><p>Crime rates for $(Enc $name) from FBI data are loading and will appear here within a few days. Meanwhile, the free <a href='https://communitycrimemap.com/' target='_blank' rel='noopener'>Community Crime Map</a> shows recent incidents reported by many Valley police departments.</p></div>")
    }

    # save
    $b.Add("<h2 id='save'>Ways to save in $(Enc $name)</h2><div class='grid'>")
    foreach ($t in @($site.saveTips)) {
        $title = if ($t.url) { "<a href='$(Enc $t.url)' target='_blank' rel='noopener'>$(Enc $t.title)</a>" } else { Enc $t.title }
        $b.Add("<div class='card'><h3>$title</h3><p class='note'>$(Enc $t.text)</p></div>")
    }
    $b.Add("</div>")

    # compare links
    $others = $cities | Where-Object { $_.slug -ne $c.slug } | ForEach-Object {
        $pair = (@($c.slug, $_.slug) | Sort-Object) -join '-vs-'
        "<a href='../compare/$pair/'>$(Enc $name) vs $(Enc $_.name)</a>"
    }
    $b.Add("<h2>Compare $(Enc $name) with</h2><div class='jump' style='flex-wrap:wrap'>$($others -join '')</div>")

    $desc = "Cost of living in $name, $st" + $(if ($f.rent) { ": typical rent $(Money $f.rent.value)/mo" } else { '' }) + $(if ($f.home) { ", homes $(Money $f.home.value)" } else { '' }) + ". Cheapest grocery stores, gas, mechanics, safety and local money news."
    Save-Page "$($c.slug)/index.html" (Layout "$name, $st Cost of Living: Rent, Groceries, Gas & Safety" $desc '../' "$($c.slug)/" ($b -join "`n"))
}

# ------------------------------------------------------------------ compare pages
function Better($a, $b) { if ($null -eq $a -or $null -eq $b) { return @('', '') }; if ($a -lt $b) { return @(' class=''best''', '') }; if ($b -lt $a) { return @('', ' class=''best''') }; @('', '') }
function BetterHigh($a, $b) { if ($null -eq $a -or $null -eq $b) { return @('', '') }; if ($a -gt $b) { return @(' class=''best''', '') }; if ($b -gt $a) { return @('', ' class=''best''') }; @('', '') }
for ($i = 0; $i -lt $cities.Count; $i++) {
    for ($j = $i + 1; $j -lt $cities.Count; $j++) {
        $pairSorted = @($cities[$i], $cities[$j]) | Sort-Object slug
        $A = $pairSorted[0]; $B = $pairSorted[1]; $fa = $facts[$A.slug]; $fb = $facts[$B.slug]
        $rows = @()
        $x = Better $fa.home.value $fb.home.value; $rows += "<tr><td>Typical home value</td><td$($x[0])>$(Money $fa.home.value)</td><td$($x[1])>$(Money $fb.home.value)</td></tr>"
        $rows += "<tr><td>Home value, past year</td><td>$(Chg $fa.home.yoy)</td><td>$(Chg $fb.home.yoy)</td></tr>"
        $x = Better $fa.rent.value $fb.rent.value; $rows += "<tr><td>Typical rent</td><td$($x[0])>$(Money $fa.rent.value)/mo</td><td$($x[1])>$(Money $fb.rent.value)/mo</td></tr>"
        $rows += "<tr><td>Rent, past year</td><td>$(Chg $fa.rent.yoy)</td><td>$(Chg $fb.rent.yoy)</td></tr>"
        if ($fa.census -or $fb.census) {
            $x = BetterHigh $fa.census.income $fb.census.income; $rows += "<tr><td>Median household income</td><td$($x[0])>$(Money $fa.census.income)</td><td$($x[1])>$(Money $fb.census.income)</td></tr>"
            $x = Better $fa.rentShare $fb.rentShare; $rows += "<tr><td>Typical rent as share of income</td><td$($x[0])>$(Pct $fa.rentShare)</td><td$($x[1])>$(Pct $fb.rentShare)</td></tr>"
            $x = Better $fa.census.rentBurdened $fb.census.rentBurdened; $rows += "<tr><td>Renters paying 30%+ of income</td><td$($x[0])>$(Pct $fa.census.rentBurdened)</td><td$($x[1])>$(Pct $fb.census.rentBurdened)</td></tr>"
            $x = Better $fa.census.poverty $fb.census.poverty; $rows += "<tr><td>Poverty rate</td><td$($x[0])>$(Pct $fa.census.poverty)</td><td$($x[1])>$(Pct $fb.census.poverty)</td></tr>"
        }
        if ($fa.fbi -or $fb.fbi) {
            $x = Better $fa.fbi.violentRate $fb.fbi.violentRate; $rows += "<tr><td>Violent crime per 100k</td><td$($x[0])>$(N0 $fa.fbi.violentRate)</td><td$($x[1])>$(N0 $fb.fbi.violentRate)</td></tr>"
            $x = Better $fa.fbi.propertyRate $fb.fbi.propertyRate; $rows += "<tr><td>Property crime per 100k</td><td$($x[0])>$(N0 $fa.fbi.propertyRate)</td><td$($x[1])>$(N0 $fb.fbi.propertyRate)</td></tr>"
        }
        $x = BetterHigh $fa.grocery $fb.grocery; $rows += "<tr><td>Grocery stores</td><td$($x[0])>$($fa.grocery)</td><td$($x[1])>$($fb.grocery)</td></tr>"
        $x = BetterHigh $fa.budget $fb.budget; $rows += "<tr><td>Budget-priced grocery stores</td><td$($x[0])>$($fa.budget)</td><td$($x[1])>$($fb.budget)</td></tr>"
        $x = BetterHigh $fa.warehouse $fb.warehouse; $rows += "<tr><td>Warehouse clubs</td><td$($x[0])>$($fa.warehouse)</td><td$($x[1])>$($fb.warehouse)</td></tr>"
        $x = BetterHigh $fa.gas $fb.gas; $rows += "<tr><td>Gas stations</td><td$($x[0])>$($fa.gas)</td><td$($x[1])>$($fb.gas)</td></tr>"
        $x = BetterHigh $fa.pharmacy $fb.pharmacy; $rows += "<tr><td>Pharmacies</td><td$($x[0])>$($fa.pharmacy)</td><td$($x[1])>$($fb.pharmacy)</td></tr>"
        $x = BetterHigh $fa.mechanic $fb.mechanic; $rows += "<tr><td>Mechanics &amp; tire shops</td><td$($x[0])>$($fa.mechanic)</td><td$($x[1])>$($fb.mechanic)</td></tr>"

        $summary = @()
        if ($fa.rent -and $fb.rent) {
            $lo = if ($fa.rent.value -le $fb.rent.value) { $A, $fa, $B, $fb } else { $B, $fb, $A, $fa }
            $d = $lo[3].rent.value - $lo[1].rent.value
            if ($d -gt 0) { $summary += "Rent in <strong>$(Enc $lo[0].name)</strong> is about <strong>$(Money $d) a month</strong> ($([math]::Round($d / $lo[3].rent.value * 100))%) cheaper than in $(Enc $lo[2].name), or about $(Money ($d * 12)) a year." }
        }
        if ($fa.home -and $fb.home) {
            $lo = if ($fa.home.value -le $fb.home.value) { $A, $fa, $B, $fb } else { $B, $fb, $A, $fa }
            $d = $lo[3].home.value - $lo[1].home.value
            if ($d -gt 0) { $summary += "A typical home in <strong>$(Enc $lo[0].name)</strong> costs about <strong>$(Money $d) less</strong> than in $(Enc $lo[2].name)." }
        }
        $body = @"
<section class='hero'><div class='crumbs'><a href='../../'>$(Enc $config.region.name)</a> &rsaquo; Compare</div>
<h1>$(Enc $A.name) vs $(Enc $B.name): cost of living</h1>
<p class='lead'>$($summary -join ' ')</p></section>
<div class='tbl-wrap'><table><thead><tr><th></th><th><a href='../../$($A.slug)/'>$(Enc $A.name)</a></th><th><a href='../../$($B.slug)/'>$(Enc $B.name)</a></th></tr></thead><tbody>$($rows -join '')</tbody></table></div>
<p class='note'>Green marks the cheaper or better-served city. Housing data is from $(MonthName $homeAsOf). Store counts are from OpenStreetMap and may miss some businesses.</p>
<div class='grid'><a class='card city-card' href='../../$($A.slug)/'><h3>$(Enc $A.name) guide &rarr;</h3><p class='note'>Groceries by price range, gas, mechanics, safety and money news.</p></a><a class='card city-card' href='../../$($B.slug)/'><h3>$(Enc $B.name) guide &rarr;</h3><p class='note'>Groceries by price range, gas, mechanics, safety and money news.</p></a></div>
"@
        $desc = "$($A.name) vs $($B.name), $st cost of living compared: rent, home prices, grocery stores by price range, gas stations and more."
        Save-Page "compare/$($A.slug)-vs-$($B.slug)/index.html" (Layout "$($A.name) vs $($B.name), ${st}: Cost of Living Compared" $desc '../../' "compare/$($A.slug)-vs-$($B.slug)/" $body)
    }
}

# ------------------------------------------------------------------ home page
$b = New-Object System.Collections.Generic.List[string]
$b.Add("<section class='hero'><h1>What it really costs to live in the $(Enc $config.region.name)</h1><p class='lead'>Compare rent and home prices, find the cheapest grocery stores and gas, check safety, and catch local tax and price changes before they hit your wallet. Updated automatically.</p>")
$b.Add("<div class='stats'><div class='stat'><div class='k'>Average typical rent</div><div class='v'>$(Money $avgRent)<small>/mo</small></div><div class='s'>Across $($cities.Count) Valley cities</div></div><div class='stat'><div class='k'>Average typical home</div><div class='v'>$(Money $avgHome)</div><div class='s'>$(MonthName $homeAsOf)</div></div></div></section>")

$opts = ($cities | ForEach-Object { "<option value='$($_.slug)'>$(Enc $_.name)</option>" }) -join ''
$opts2 = ($cities | Select-Object -Skip 1 | ForEach-Object { "<option value='$($_.slug)'>$(Enc $_.name)</option>" }) + ($cities | Select-Object -First 1 | ForEach-Object { "<option value='$($_.slug)'>$(Enc $_.name)</option>" })
$b.Add("<h2 id='compare'>Compare two cities</h2><div class='card cmp-pick'><select id='cmp-a' aria-label='First city'>$opts</select><span>vs</span><select id='cmp-b' aria-label='Second city'>$($opts2 -join '')</select><button class='btn' id='cmp-go'>Compare</button></div>")

$b.Add("<h2 id='cities'>Cities</h2><div class='grid'>")
foreach ($c in ($cities | Sort-Object { $facts[$_.slug].rent.value })) {
    $f = $facts[$c.slug]
    $b.Add("<a class='card city-card' href='$($c.slug)/'><h3>$(Enc $c.name)</h3><div class='row'><span>Typical rent</span><span>$(Money $f.rent.value)/mo $(Chg $f.rent.yoy)</span></div><div class='row'><span>Typical home</span><span>$(Money $f.home.value) $(Chg $f.home.yoy)</span></div><div class='row'><span>Budget grocery stores</span><span>$($f.budget)</span></div><div class='row'><span>Gas stations</span><span>$($f.gas)</span></div></a>")
}
$b.Add("</div>")

$rows = foreach ($c in $cities) {
    $f = $facts[$c.slug]
    "<tr><td><a href='$($c.slug)/'>$(Enc $c.name)</a></td><td data-v='$($f.rent.value)'>$(Money $f.rent.value)</td><td data-v='$($f.rent.yoy)'>$(Chg $f.rent.yoy)</td><td data-v='$($f.home.value)'>$(Money $f.home.value)</td><td data-v='$($f.home.yoy)'>$(Chg $f.home.yoy)</td><td>$($f.budget)</td><td>$($f.grocery)</td><td>$($f.gas)</td></tr>"
}
$b.Add("<h2>Side by side</h2><p class='note'>Tap a column to sort.</p><div class='tbl-wrap'><table class='sortable'><thead><tr><th data-sort>City</th><th data-sort>Rent</th><th data-sort>1 yr</th><th data-sort>Home value</th><th data-sort>1 yr</th><th data-sort>Budget stores</th><th data-sort>All grocery</th><th data-sort>Gas</th></tr></thead><tbody>$($rows -join '')</tbody></table></div>")

if ($news -and @($news.region).Count) { $b.Add("<h2>Arizona money news</h2>"); $b.Add((NewsList $news.region)) }

$b.Add("<h2>Ways to save in Arizona</h2><div class='grid'>")
foreach ($t in @($site.saveTips)) {
    $title = if ($t.url) { "<a href='$(Enc $t.url)' target='_blank' rel='noopener'>$(Enc $t.title)</a>" } else { Enc $t.title }
    $b.Add("<div class='card'><h3>$title</h3><p class='note'>$(Enc $t.text)</p></div>")
}
$b.Add("</div>")
$b.Add("<h2>Coming soon</h2><div class='card'><p class='note'>Next: $(Enc ($site.comingSoon -join ', ')). Install the app to get new areas as they launch.</p></div>")
Save-Page 'index.html' (Layout "$($config.region.name) Cost of Living: Rent, Groceries, Gas & Safety by City | $($site.name)" "Compare cost of living across the $($config.region.name): rent, home prices, cheapest grocery stores, gas, mechanics, crime and local money news." './' '' ($b -join "`n"))

# ------------------------------------------------------------------ sources page
$fmtU = { param($s) if ($s) { ([datetime]$s).ToString('MMMM d, yyyy') } else { 'not yet' } }
$body = @"
<section class='hero'><h1>Where our data comes from</h1><p class='lead'>Everything on this site is built automatically from free public sources.</p></section>
<div class='card'><h3>Home values and rent</h3><p class='note'><a href='https://www.zillow.com/research/data/' target='_blank' rel='noopener'>Zillow Research</a> Home Value Index (middle tier) and Observed Rent Index. Updated $(& $fmtU $housing.updated).</p></div>
<div class='card'><h3>Stores, gas, pharmacies and mechanics</h3><p class='note'><a href='https://www.openstreetmap.org/' target='_blank' rel='noopener'>OpenStreetMap</a> contributors (ODbL). Updated $(& $fmtU $places.updated). Missing a business? Anyone can add it on OpenStreetMap and it will appear here after the next update.</p></div>
<div class='card'><h3>Store price tiers</h3><p class='note'>Our general guide to how each chain usually prices groceries compared with others. Real prices vary by item and week. Always check the weekly ad.</p></div>
<div class='card'><h3>Crime rates</h3><p class='note'><a href='https://cde.ucr.cjis.gov/' target='_blank' rel='noopener'>FBI Crime Data Explorer</a>, from what each city's police department reports. The latest three months are left out because departments are still reporting them. Updated $(& $fmtU $fbi.updated).</p></div>
<div class='card'><h3>Crime by ZIP code (Phoenix)</h3><p class='note'><a href='https://www.phoenixopendata.com/dataset/crime-data' target='_blank' rel='noopener'>City of Phoenix Open Data</a>. Updated $(& $fmtU $crime.updated).</p></div>
<div class='card'><h3>Income, poverty and rent burden</h3><p class='note'><a href='https://www.census.gov/programs-surveys/acs' target='_blank' rel='noopener'>U.S. Census Bureau American Community Survey</a>, $(Enc $census.year) 1-year estimates. Checked daily and updated when the Census releases a new year (usually September).</p></div>
<div class='card'><h3>News</h3><p class='note'>Headlines link to the original publishers through Google News search. Updated $(& $fmtU $news.updated).</p></div>
<div class='card'><h3>Reviews</h3><p class='note'>We don't copy reviews. The <em>See what locals say</em> buttons open Google, Reddit and local news searches so you can read what people say at the source.</p></div>
"@
Save-Page 'sources/index.html' (Layout "Data sources | $($site.name)" 'Where the cost of living, store, crime and news data comes from.' '../' 'sources/' $body)

# ------------------------------------------------------------------ static files, manifest, sitemap
Copy-Item (Join-Path $root 'static/*') $out -Recurse -Force
$manifest = [ordered]@{
    name = $site.name; short_name = $site.shortName; description = $site.tagline
    start_url = './'; scope = './'; display = 'standalone'
    background_color = '#f7f5f0'; theme_color = '#17694a'
    icons = @(
        [ordered]@{ src = 'icons/icon-192.png'; sizes = '192x192'; type = 'image/png' },
        [ordered]@{ src = 'icons/icon-512.png'; sizes = '512x512'; type = 'image/png' },
        [ordered]@{ src = 'icons/icon-512.png'; sizes = '512x512'; type = 'image/png'; purpose = 'maskable' }
    )
}
[IO.File]::WriteAllText((Join-Path $out 'manifest.webmanifest'), ($manifest | ConvertTo-Json -Depth 5), $utf8)
$robots = "User-agent: *`nAllow: /`n"
if ($site.baseUrl) {
    $base = $site.baseUrl.TrimEnd('/')
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $urls = ($pageUrls | ForEach-Object { "<url><loc>$(Enc "$base/$_")</loc><lastmod>$today</lastmod></url>" }) -join "`n"
    [IO.File]::WriteAllText((Join-Path $out 'sitemap.xml'), "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<urlset xmlns=`"http://www.sitemaps.org/schemas/sitemap/0.9`">`n$urls`n</urlset>`n", $utf8)
    $robots += "Sitemap: $base/sitemap.xml`n"
}
[IO.File]::WriteAllText((Join-Path $out 'robots.txt'), $robots, $utf8)
[IO.File]::WriteAllText((Join-Path $out '.nojekyll'), '', $utf8)
Write-Host "Built $($pageUrls.Count) pages into /site"
