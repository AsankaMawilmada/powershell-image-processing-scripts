# rename_recursive_v2.ps1 - Professional Grade Bulk Organizer
# Phase 1: Bulk Metadata Extraction
# Phase 2: Batch GPS to Geo-Cache
# Phase 3: High-Speed Rename

$rootPath = "C:\tmp\2019 Dec - Europe Trip"
$cacheFile = "C:\tmp\geo_cache.json"
$metadataFile = "C:\tmp\metadata.json"

Write-Host "--- Media Organizer v2 (Ultra-Fast) ---" -ForegroundColor Blue

# 1. Load or init Geo Cache
$geoCache = @{}
if (Test-Path $cacheFile) {
    try {
        $json = Get-Content $cacheFile -Raw
        if ($json.Trim()) {
            $obj = $json | ConvertFrom-Json
            foreach ($prop in $obj.psobject.Properties) {
                $geoCache[$prop.Name] = @{ Country = $prop.Value.Country; City = $prop.Value.City }
            }
        }
    }
    catch { Write-Host "Warning: Cache load error." }
}

# 2. Phase 1: Bulk Metadata Scan (Exiftool once for the whole tree)
if (-not (Test-Path $metadataFile)) {
    Write-Host "Step 1: Extracting metadata from 10,000+ files (this takes ~5-10 mins)..." -ForegroundColor Cyan
    & exiftool -json -r -n -DateTimeOriginal -CreateDate -CreationDate -GPSDateStamp -GPSLatitude -GPSLongitude "$rootPath" > $metadataFile
}
else {
    Write-Host "Step 1: Using existing metadata.json." -ForegroundColor Gray
}

Write-Host "Loading metadata into memory..." -ForegroundColor Gray
$allMetadata = Get-Content $metadataFile -Raw | ConvertFrom-Json
Write-Host "Found $($allMetadata.Count) files." -ForegroundColor Green

# 3. Phase 2: Batch GPS Lookup
Write-Host "Step 2: Checking GPS coordinates..." -ForegroundColor Cyan
$uniqueGPS = @()
foreach ($item in $allMetadata) {
    if ($item.GPSLatitude -and $item.GPSLongitude) {
        $lat = [Math]::Round([double]$item.GPSLatitude, 3)
        $lon = [Math]::Round([double]$item.GPSLongitude, 3)
        $gpsKey = "$lat $lon"
        if (-not $geoCache.ContainsKey($gpsKey) -and $uniqueGPS -notcontains $gpsKey) {
            $uniqueGPS += $gpsKey
        }
    }
}

if ($uniqueGPS.Count -gt 0) {
    Write-Host "Found $($uniqueGPS.Count) new unique locations to resolve." -ForegroundColor Cyan
    foreach ($gps in $uniqueGPS) {
        $parts = $gps -split " "
        $lat = $parts[0]; $lon = $parts[1]
        Write-Host "  -> API Lookup: $gps" -ForegroundColor DarkCyan
        try {
            $uri = "https://nominatim.openstreetmap.org/reverse?lat=$lat&lon=$lon&format=json&accept-language=en"
            $resp = Invoke-RestMethod -Uri $uri -UserAgent "AntigravityV2"
            $city = $resp.address.city; if (-not $city) { $city = $resp.address.town }; if (-not $city) { $city = $resp.address.village }; if (-not $city) { $city = $resp.address.suburb }; if (-not $city) { $city = $resp.address.neighbourhood }
            $country = $resp.address.country
            $res = @{ 
                Country = if ($country) { ($country -replace '[^\w\s]', '').Trim().Replace(' ', '_') } else { "UnknownCountry" }
                City    = if ($city) { ($city -replace '[^\w\s]', '').Trim().Replace(' ', '_') } else { "UnknownCity" }
            }
            $geoCache[$gps] = $res
            $geoCache | ConvertTo-Json | Set-Content $cacheFile
            Start-Sleep -Seconds 1 
        }
        catch { Write-Host "    -> API Error: $($_.Exception.Message)" -ForegroundColor Red }
    }
}
else { Write-Host "All GPS coordinates are cached." -ForegroundColor Gray }

# 4. Phase 3: High-Speed Rename
Write-Host "Step 3: Running Rename loop (Processing every file)..." -ForegroundColor Cyan

$i = 0
foreach ($item in $allMetadata) {
    $i++
    $origPath = $item.SourceFile
    if (-not (Test-Path $origPath)) { continue }
    
    $fileInfo = Get-Item $origPath
    $ext = $fileInfo.Extension.ToLower()
    if ($ext -notmatch "jpg|jpeg|mov|mp4|png") { continue }

    # A. Recover Date
    $dateStr = $null
    $possibleDates = @($item.DateTimeOriginal, $item.CreateDate, $item.CreationDate, $item.GPSDateStamp)
    foreach ($d in $possibleDates) {
        if ($d) {
            $clean = $d.ToString().Replace(":", "").Replace("-", "").Replace(" ", "_").Trim()
            if ($clean -match "^201[89]") { $dateStr = $clean; break }
        }
    }
    if ($dateStr -notmatch "^201[89]") {
        if ($fileInfo.Name -match "(2019\d{4}_\d{6})") { $dateStr = $matches[1] }
        elseif ($fileInfo.Name -match "(2019\d{4})") { $dateStr = $matches[1] + "_000000" }
    }
    if (-not $dateStr -or $dateStr -notmatch "^201[892]") { $dateStr = $fileInfo.CreationTime.ToString("yyyyMMdd_HHmmss") }
    if ($dateStr.Length -eq 8) { $dateStr += "_000000" }
    if ($dateStr.Length -gt 15) { $dateStr = $dateStr.Substring(0, 15) }

    # B. Recover Location
    $location = $null
    if ($item.GPSLatitude -and $item.GPSLongitude) {
        $gpsKey = "$([Math]::Round([double]$item.GPSLatitude, 3)) $([Math]::Round([double]$item.GPSLongitude, 3))"
        $location = $geoCache[$gpsKey]
    }
    if (-not $location -or $location.City -eq "UnknownCity") {
        if ($fileInfo.Name -match "_\d{3,5}_([^_]+)_([^\.]+)") {
            $cCity = $matches[2]; $cCountry = $matches[1]
            if ($cCity -notmatch "Unknown") { $location = @{ Country = $cCountry; City = $cCity } }
        }
    }
    if (-not $location -or $location.City -match "Unknown|UnknownCity") {
        $tempP = $origPath
        while ($tempP -and $tempP -notlike "*Europe Trip") {
            $tempP = Split-Path $tempP
            $dirName = Split-Path $tempP -Leaf
            if ($dirName -match " - (.*), (.*)") { $location = @{ Country = $matches[1].Trim().Replace(' ', '_'); City = $matches[2].Trim().Replace(' ', '_') }; break }
            if ($dirName -match " - (.*)") { $n = $matches[1].Trim().Replace(' ', '_'); $location = @{ Country = $n; City = $n }; break }
        }
    }
    if (-not $location) { $location = @{ Country = "Unknown"; City = "Unknown" } }

    # C. Sequence Number
    $num = "000"
    if ($fileInfo.BaseName -match "^\d{8}_\d{6}_(\d{3,5})_") { $num = $matches[1] }
    elseif ($fileInfo.BaseName -match "IMG_(\d+)") { $num = $matches[1] }
    elseif ($fileInfo.BaseName -match "(?<!\d)(?!2019|2020|2023)(\d{3,5})(?!\d)") { $num = $matches[1] }

    $finalName = "${dateStr}_${num}_$($location.Country)_$($location.City)${ext}"
    
    # Still check if the final calculation results in no change to avoid useless disk I/O
    if ($finalName -eq $fileInfo.Name) {
        if ($i % 500 -eq 0) { Write-Host "[$i/$($allMetadata.Count)] Correct: $($fileInfo.Name)" -ForegroundColor Gray }
        continue 
    }

    $destPath = Join-Path $fileInfo.DirectoryName $finalName
    $idx = 1
    while (Test-Path $destPath) {
        if ((Get-Item $destPath).FullName -ceq $fileInfo.FullName) { break }
        $finalName = "${dateStr}_${num}_${idx}_$($location.Country)_$($location.City)${ext}"
        $destPath = Join-Path $fileInfo.DirectoryName $finalName
        $idx++
    }

    $cT = $fileInfo.CreationTime; $mT = $fileInfo.LastWriteTime
    Write-Host "[$i/$($allMetadata.Count)] Re-Organizing: $($fileInfo.Name) -> $finalName" -ForegroundColor DarkGray
    try {
        Rename-Item -Path $fileInfo.FullName -NewName $finalName -ErrorAction Stop
        $r = Get-Item $destPath; $r.CreationTime = $cT; $r.LastWriteTime = $mT
    }
    catch { }
}

Write-Host "`nXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX" -ForegroundColor Green
Write-Host "XXX               Batch Task Fully Complete                 XXX" -ForegroundColor Green
Write-Host "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX" -ForegroundColor Green
