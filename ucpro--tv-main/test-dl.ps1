$base = 'https://api.omegatech.app/api/movie/MovieBox-pro'
$res1 = Invoke-RestMethod -Uri ($base + '?action=download&subjectId=1950173900541676320&detailPath=the-dark-knightI0HXX8FO3k2&se=0&ep=0')
Write-Host 'Dark Knight qualities count:' $res1.qualities.Count
Write-Host 'Dark Knight bestQualityUrl:' $res1.bestQualityUrl
Write-Host 'Dark Knight qualities:' ($res1.qualities | Select-Object quality, resolution, format | ConvertTo-Json -Compress)

$res2 = Invoke-RestMethod -Uri ($base + '?action=download&subjectId=1167223938976469784&detailPath=all-american-qHnle0GTdo1&se=1&ep=1')
Write-Host 'All American S1:E1 qualities count:' $res2.qualities.Count
Write-Host 'All American S1:E1 bestQualityUrl:' $res2.bestQualityUrl
