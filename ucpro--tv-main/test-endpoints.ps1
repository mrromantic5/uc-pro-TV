$base = "https://api.omegatech.app/api/movie/MovieBox-pro"
$urls = [ordered]@{
  "country" = ($base + "?action=country")
  "home" = ($base + "?action=home")
  "trending" = ($base + "?action=trending")
  "suggest" = ($base + "?action=suggest&keyword=bat")
  "search" = ($base + "?action=search&keyword=batman&page=1")
  "filter" = ($base + "?action=filter&genre=Action&year=2025&page=1")
  "detail" = ($base + "?action=detail&subjectId=1950173900541676320")
  "recommend" = ($base + "?action=recommend&subjectId=1950173900541676320")
  "staffrel" = ($base + "?action=staffrel&staffId=1")
  "download" = ($base + "?action=download&subjectId=1950173900541676320&detailPath=the-dark-knightI0HXX8FO3k2&se=0&ep=0")
}

foreach ($k in $urls.Keys) {
  try {
    $u = $urls[$k]
    $r = Invoke-RestMethod -Uri $u -Method Get -TimeoutSec 15
    Write-Host "Endpoint $k : SUCCESS (code=$($r.statusCode))"
    if ($k -eq "download") {
      Write-Host "  qualities: $($r.qualities.Count), bestQualityUrl: $($r.bestQualityUrl)"
    } elseif ($k -eq "detail") {
      Write-Host "  title: $($r.data.subject.title)"
    } elseif ($k -eq "recommend") {
      Write-Host "  recs count: $($r.data.items.Count)"
    }
  } catch {
    Write-Host "Endpoint $k : FAILED ($($_))"
  }
}
