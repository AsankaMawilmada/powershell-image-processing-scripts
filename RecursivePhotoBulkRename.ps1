# PowerShell script to organize media using GPS but falling back to Folder/Filename info
# It ensures no data is lost and 2023 dates are corrected to 2019

$rootPath = "C:\tmp\2019 Dec - Europe Trip"
$cacheFile = "C:\tmp\geo_cache.json"

# Load or init cache as Hashtable
$geoCache = @{}
if (Test-Path $cacheFile) {
    try {
        $json = Get-Content $cacheFile -Raw
        if ($json.Trim().Length -gt 0) {
            $obj = $json | ConvertFrom-Json
            if ($obj) {
                # Load properties manually to handle PSCustomObject vs Hashtable
                foreach ($prop in $obj.psobject.Properties) {
                    $geoCache[$prop.Name] = @{ Country = $prop.Value.Country; City = $prop.Value.City }
                }
            }
        }
    }
    catch {
        Write-Host "Warning: Cache load error: $($_.Exception.Message)"
    }
}

function Get-LocationFromGps {
    param([string]$gpsStr)
    # Robust check for existence
    if ($geoCache.Keys -contains $gpsStr) { return $geoCache[$gpsStr] }
    
    $parts = $gpsStr -split " "
    $lat = $parts[0]; $lon = $parts[1]
    Write-Host "    -> API Lookup GPS: $gpsStr" -ForegroundColor Cyan
    try {
        $uri = "https://nominatim.openstreetmap.org/reverse?lat=$lat&lon=$lon&format=json&accept-language=en"
        $response = Invoke-RestMethod -Uri $uri -UserAgent "AntigravityGeo"
        
        $city = $response.address.city; if (-not $city) { $city = $response.address.town }; if (-not $city) { $city = $response.address.village }; if (-not $city) { $city = $response.address.suburb }; if (-not $city) { $city = $response.address.neighbourhood }
        $country = $response.address.country
        
        $res = @{ Country = "UnknownCountry"; City = "UnknownCity" }
        if ($country) { $res.Country = ($country -replace '[^\w\s]', '').Trim().Replace(' ', '_') }
        if ($city) { $res.City = ($city -replace '[^\w\s]', '').Trim().Replace(' ', '_') }
        
        $geoCache[$gpsStr] = $res
        $geoCache | ConvertTo-Json | Set-Content $cacheFile
        Start-Sleep -Seconds 1 # Delay to respect API limits
        return $res
    }
    catch {
        Write-Host "    -> API Error: $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}

function Get-FolderLocation {
    param([string]$folderName)
    if ($folderName -match " - (.*), (.*)") { return @{ Country = $matches[1].Trim().Replace(' ', '_'); City = $matches[2].Trim().Replace(' ', '_') } }
    if ($folderName -match " - (.*)") { $n = $matches[1].Trim().Replace(' ', '_'); return @{ Country = $n; City = $n } }
    return $null
}

$files = Get-ChildItem -Path $rootPath -File -Recurse | Where-Object { $_.Extension -match "jpg|jpeg|mov|mp4|png" }
Write-Host "Scanning $($files.Count) files..."

$i = 0
foreach ($file in $files) {
    $i++
    # Show progress immediately for every file
    Write-Host "[$i/$($files.Count)] Processing: $($file.Name)"

    # 1. Recover Date
    $rawExif = & exiftool -s3 -DateTimeOriginal -CreateDate -CreationDate -GPSDateStamp $file.FullName
    $allDates = $rawExif -split "`n" | Where-Object { $_ -match '\d{4}' }
    
    $dateStr = $null
    foreach ($d in $allDates) {
        $clean = $d.Replace(":", "").Replace("-", "").Replace(" ", "_").Trim()
        if ($clean -match "^201[89]") {
            $dateStr = $clean; break
        }
    }
    
    if (-not $dateStr -and $allDates.Count -gt 0) {
        $dateStr = $allDates[0].Replace(":", "").Replace("-", "").Replace(" ", "_").Trim()
    }

    if ($dateStr) {
        if ($dateStr.Length -eq 8) { $dateStr += "_000000" } 
        if ($dateStr.Length -gt 15) { $dateStr = $dateStr.Substring(0, 15) }
    }
    
    if ($dateStr -notmatch "^201[89]") {
        if ($file.Name -match "(2019\d{4}_\d{6})") { $dateStr = $matches[1] }
        elseif ($file.Name -match "(2019\d{4})") { $dateStr = $matches[1] + "_000000" }
    }
    
    if ($dateStr -notmatch "^201[892]") { $dateStr = $file.CreationTime.ToString("yyyyMMdd_HHmmss") }

    # 2. Get Location
    $location = $null
    $gpsRaw = & exiftool -s3 -n -GPSLatitude -GPSLongitude $file.FullName
    $gpsParts = $gpsRaw -split "`n" | Where-Object { $_ -match '^-?\d+\.?\d*' }
    if ($gpsParts.Count -ge 2) {
        $location = Get-LocationFromGps -gpsStr ("$([Math]::Round([double]$gpsParts[0],3)) $([Math]::Round([double]$gpsParts[1],3))")
    }
    
    if (-not $location -or $location.City -eq "UnknownCity") {
        if ($file.Name -match "_\d{3,5}_([^_]+)_([^\.]+)") {
            $cCity = $matches[2]; $cCountry = $matches[1]
            if ($cCity -notmatch "Unknown") { $location = @{ Country = $cCountry; City = $cCity } }
        }
    }
    
    if (-not $location -or $location.City -match "Unknown|UnknownCity") {
        $p = $file.Directory
        while ($p -and $p.FullName -ne (Split-Path $rootPath)) {
            $f = Get-FolderLocation $p.Name
            if ($f) { $location = $f; break }
            $p = $p.Parent
        }
    }
    
    if (-not $location) { $location = @{ Country = "Unknown"; City = "Unknown" } }

    # 3. Sequence Number
    $num = "000"
    if ($file.BaseName -match "^\d{8}_\d{6}_(\d{3,5})_") { $num = $matches[1] }
    elseif ($file.BaseName -match "IMG_(\d+)") { $num = $matches[1] }
    elseif ($file.BaseName -match "(?<!\d)(?!2019|2020|2023)(\d{3,5})(?!\d)") { $num = $matches[1] }

    $ext = $file.Extension.ToLower()
    $finalName = "${dateStr}_${num}_$($location.Country)_$($location.City)${ext}"
    
    if ($finalName -eq $file.Name) { continue }

    $destPath = Join-Path $file.DirectoryName $finalName
    $idx = 1
    while (Test-Path $destPath) {
        if ((Get-Item $destPath).FullName -ceq $file.FullName) { break }
        $finalName = "${dateStr}_${num}_${idx}_$($location.Country)_$($location.City)${ext}"
        $destPath = Join-Path $file.DirectoryName $finalName
        $idx++
    }

    $cT = $file.CreationTime; $mT = $file.LastWriteTime
    Write-Host "    -> Renaming: $($file.Name) -> $finalName" -ForegroundColor Green
    try {
        Rename-Item -Path $file.FullName -NewName $finalName -ErrorAction Stop
        $r = Get-Item $destPath; $r.CreationTime = $cT; $r.LastWriteTime = $mT
    }
    catch {
        Write-Host "    -> Skip: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

Write-Host "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX" -ForegroundColor Green
Write-Host "XXX                          Done                           XXX" -ForegroundColor Green
Write-Host "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX" -ForegroundColor Green
