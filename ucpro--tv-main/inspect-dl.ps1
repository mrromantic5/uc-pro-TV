$base = "https://api.omegatech.app/api/movie/MovieBox-pro"

# 1. Check trending first item
$tr = Invoke-RestMethod -Uri ($base + "?action=trending")
Write-Host "Trending item 0:"
Write-Host ($tr.data.subjectList[0] | ConvertTo-Json -Depth 3)

$id = $tr.data.subjectList[0].subjectId
$detailPath = $tr.data.subjectList[0].detailPath
$type = $tr.data.subjectList[0].subjectType

Write-Host "`nTesting detail for id $id :"
$det = Invoke-RestMethod -Uri ($base + "?action=detail&subjectId=$id")
Write-Host "Detail subject title: $($det.data.subject.title)"
Write-Host "Detail subject detailPath: $($det.data.subject.detailPath)"
Write-Host "Detail subjectType: $($det.data.subject.subjectType)"

Write-Host "`nTesting download for id $id, path $($det.data.subject.detailPath):"
$dlUrl = $base + "?action=download&subjectId=$id&detailPath=" + [uri]::EscapeDataString($det.data.subject.detailPath) + "&se=0&ep=0"
Write-Host "Download URL: $dlUrl"
$dl = Invoke-RestMethod -Uri $dlUrl
Write-Host ($dl | ConvertTo-Json -Depth 3)
