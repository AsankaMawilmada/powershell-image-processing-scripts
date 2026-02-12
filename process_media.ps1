# PowerShell script to organize JPG and MOV files
# Requirements: 
# 1. Names: YYYYMMDD_XXXXX
# 2. Retain file system dates (Created/Modified)
# 3. Retain Geo location (already in files, just need to preserve)

$sourceDir = "C:\tmp\2019 Dec - Europe Trip\Unsorted"
$destDir = "C:\tmp\2019 Dec - Europe Trip\Processed_Media"

if (-not (Test-Path $destDir)) {
    New-Item -ItemType Directory -Path $destDir
}

# Get JPG and MOV files
$files = Get-ChildItem -Path $sourceDir -File | Where-Object { $_.Extension -match '^\.(JPG|MOV)$' }

function Get-MediaDate {
    param([string]$filePath)
    
    # Try exiftool for the most accurate date
    $exifDate = & exiftool -s3 -d "%Y%m%d" -DateTimeOriginal $filePath
    if (-not $exifDate) { $exifDate = & exiftool -s3 -d "%Y%m%d" -CreationDate $filePath }
    if (-not $exifDate) { $exifDate = & exiftool -s3 -d "%Y%m%d" -CreateDate $filePath }
    
    if ($exifDate) {
        return $exifDate.Trim()
    }
    return $null
}

foreach ($file in $files) {
    Write-Host "Processing $($file.Name)..."
    
    # Get Date
    $datePrefix = Get-MediaDate $file.FullName
    if (-not $datePrefix) {
        $datePrefix = $file.CreationTime.ToString("yyyyMMdd")
    }
    
    # Get Number
    $number = "00000"
    if ($file.BaseName -match "\d+") {
        $number = $matches[0]
    }
    
    $extension = $file.Extension
    $newName = "${datePrefix}_${number}${extension}"
    $destPath = Join-Path $destDir $newName
    
    # Handle collisions
    $counter = 1
    while (Test-Path $destPath) {
        $newName = "${datePrefix}_${number}_${counter}${extension}"
        $destPath = Join-Path $destDir $newName
        $counter++
    }
    
    # Copy file (preserves internal metadata like GPS)
    Copy-Item -Path $file.FullName -Destination $destPath
    
    # Set file system dates
    $newFile = Get-Item $destPath
    $newFile.CreationTime = $file.CreationTime
    $newFile.LastWriteTime = $file.LastWriteTime
    
    Write-Host "  -> $newName"
}

Write-Host "Done! Processed $($files.Count) files."
