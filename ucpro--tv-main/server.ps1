# UCPRO TV dev server: serves static files and forwards /api/* to https://api.omegatech.app
# (the API sends no CORS headers, so the browser must talk to a same-origin path).
# Usage:  powershell -File server.ps1 [-Port 5173]
param([int]$Port = 5173)
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
Add-Type -AssemblyName System.Net.Http
$root = $PSScriptRoot
$mime = @{ '.html'='text/html; charset=utf-8'; '.js'='text/javascript; charset=utf-8'; '.css'='text/css; charset=utf-8'; '.svg'='image/svg+xml'; '.json'='application/json'; '.png'='image/png'; '.ico'='image/x-icon' }
$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "UCPRO TV running at http://localhost:$Port/  (Ctrl+C to stop)"
$handler = {
  param($ctx, $root, $mime, $http)
  $req = $ctx.Request; $res = $ctx.Response
  try {
    $path = $req.Url.AbsolutePath
    if ($path.StartsWith('/api/')) {
      $target = 'https://api.omegatech.app' + $req.Url.PathAndQuery
      $msg = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $target)
      $msg.Headers.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 UCPRO-TV') | Out-Null
      $msg.Headers.TryAddWithoutValidation('Accept', '*/*') | Out-Null
      if ($req.Headers['Range']) { $msg.Headers.TryAddWithoutValidation('Range', $req.Headers['Range']) | Out-Null }
      $up = $http.SendAsync($msg, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
      $res.StatusCode = [int]$up.StatusCode
      if ($up.Content.Headers.ContentType) { $res.ContentType = $up.Content.Headers.ContentType.ToString() }
      foreach ($h in 'Accept-Ranges') { if ($up.Headers.Contains($h)) { $res.AddHeader($h, ($up.Headers.GetValues($h) -join ',')) } }
      if ($up.Content.Headers.ContentRange) { $res.AddHeader('Content-Range', $up.Content.Headers.ContentRange.ToString()) }
      if ($up.Content.Headers.ContentLength) { $res.ContentLength64 = $up.Content.Headers.ContentLength }
      $s = $up.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
      $s.CopyTo($res.OutputStream); $s.Dispose()
    } else {
      if ($path -eq '/') { $path = '/index.html' }
      $file = [System.IO.Path]::GetFullPath((Join-Path $root ($path.TrimStart('/') -replace '/', '\')))
      if (-not $file.StartsWith($root) -or -not (Test-Path $file -PathType Leaf)) { $res.StatusCode = 404; $file = $null }
      if ($file) {
        $res.ContentType = $(if ($mime[[System.IO.Path]::GetExtension($file)]) { $mime[[System.IO.Path]::GetExtension($file)] } else { 'application/octet-stream' })
        $res.AddHeader('Cache-Control', 'no-cache')
        $bytes = [System.IO.File]::ReadAllBytes($file); $res.ContentLength64 = $bytes.Length
        if ($req.HttpMethod -ne 'HEAD') {
          $res.OutputStream.Write($bytes, 0, $bytes.Length)
        }
      }
    }
  } catch { [Console]::WriteLine("proxy error: $($_.Exception.Message)"); try { $res.StatusCode = 502 } catch {} }
  finally { try { $res.OutputStream.Close() } catch {} }
}
$http = [System.Net.Http.HttpClient]::new(); $http.Timeout = [TimeSpan]::FromMinutes(5)
$pool = [runspacefactory]::CreateRunspacePool(1, 24); $pool.Open()
while ($listener.IsListening) {
  $ctx = $listener.GetContext()
  $ps = [powershell]::Create(); $ps.RunspacePool = $pool
  [void]$ps.AddScript($handler).AddArgument($ctx).AddArgument($root).AddArgument($mime).AddArgument($http)
  [void]$ps.BeginInvoke()
}
