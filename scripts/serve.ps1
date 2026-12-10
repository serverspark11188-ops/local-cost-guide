# Tiny local web server for previewing /site:  ./scripts/serve.ps1 [-Port 8080]
param([int]$Port = 8080)
$root = Join-Path (Split-Path $PSScriptRoot -Parent) 'site'
$types = @{ '.html' = 'text/html; charset=utf-8'; '.css' = 'text/css'; '.js' = 'application/javascript'; '.json' = 'application/json';
            '.webmanifest' = 'application/manifest+json'; '.png' = 'image/png'; '.svg' = 'image/svg+xml'; '.xml' = 'application/xml'; '.txt' = 'text/plain' }
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "Serving $root at http://localhost:$Port/"
while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    try {
        $path = [uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath).TrimStart('/')
        $file = Join-Path $root $path
        if ((Test-Path $file -PathType Container) -or $path -eq '') { $file = Join-Path $file 'index.html' }
        $full = [IO.Path]::GetFullPath($file)
        if ($full.StartsWith([IO.Path]::GetFullPath($root)) -and (Test-Path $full -PathType Leaf)) {
            $bytes = [IO.File]::ReadAllBytes($full)
            $ct = $types[[IO.Path]::GetExtension($full).ToLower()]; if (-not $ct) { $ct = 'application/octet-stream' }
            $ctx.Response.ContentType = $ct
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
        } else { $ctx.Response.StatusCode = 404 }
    } catch { $ctx.Response.StatusCode = 500 }
    $ctx.Response.Close()
}
