Add-Type -AssemblyName PresentationCore

function Convert-HeicToJpg {
    param(
        [string]$sourcePath,
        [string]$destPath
    )
    
    $stream = $null
    $destStream = $null
    try {
        $stream = New-Object System.IO.FileStream($sourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create($stream, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::None)
        $frame = $decoder.Frames[0]
        
        $encoder = New-Object System.Windows.Media.Imaging.JpegBitmapEncoder
        $encoder.Frames.Add($frame)
        $encoder.QualityLevel = 100
        
        $destStream = New-Object System.IO.FileStream($destPath, [System.IO.FileMode]::Create)
        $encoder.Save($destStream)
        
        $destStream.Close()
        $stream.Close()
        return $true
    }
    catch {
        Write-Host "ERROR: Failed to convert ${sourcePath} - $($_.Exception.Message)"
        if ($destStream) { $destStream.Close() }
        if ($stream) { $stream.Close() }
        return $false
    }
}

$sourceDir = "C:\tmp\2019 Dec - Europe Trip\Unsorted"
$destDir = "C:\tmp\2019 Dec - Europe Trip\Converted_JPG_Final"

if (-not (Test-Path $destDir)) {
    New-Item -ItemType Directory -Path $destDir
}

$files = Get-ChildItem -Path $sourceDir -Filter *.HEIC

foreach ($file in $files) {
    # Try to get date taken from metadata for the filename
    $datePrefix = ""
    $stream = $null
    try {
        $stream = New-Object System.IO.FileStream($file.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create($stream, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::None)
        if ($decoder.Frames[0].Metadata -and $decoder.Frames[0].Metadata.DateTaken) {
            $dt = [DateTime]::Parse($decoder.Frames[0].Metadata.DateTaken)
            $datePrefix = $dt.ToString("yyyyMMdd")
        }
        $stream.Close()
    }
    catch {
        if ($stream) { $stream.Close() }
    }
    
    if (-not $datePrefix) {
        $datePrefix = $file.CreationTime.ToString("yyyyMMdd")
    }
    
    $fileName = $file.BaseName
    $number = "00000"
    if ($fileName -match "\d+") {
        $number = $matches[0]
    }
    
    $newName = "${datePrefix}_${number}.jpg"
    $destPath = Join-Path $destDir $newName
    
    $counter = 1
    $finalPath = $destPath
    while (Test-Path $finalPath) {
        $finalPath = Join-Path $destDir ("${datePrefix}_${number}_$counter.jpg")
        $counter++
    }
    
    Write-Host "Converting $($file.Name) to $(Split-Path $finalPath -Leaf)..."
    if (Convert-HeicToJpg -sourcePath $file.FullName -destPath $finalPath) {
        # Copy metadata with exiftool
        # Use -overwrite_original to avoid .jpg_original files
        & exiftool -tagsFromFile $file.FullName -all:all -overwrite_original $finalPath | Out-Null
        
        # Set dates
        $newFile = Get-Item $finalPath
        $newFile.CreationTime = $file.CreationTime
        $newFile.LastWriteTime = $file.LastWriteTime
    }
    else {
        Write-Host "Skipped $($file.Name) due to error."
    }
}

Write-Host "Done!"
