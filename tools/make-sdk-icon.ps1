#requires -Version 5.1
# NekoBhod SDK icon generator: draws the NekoBhod chibi cat (white fur, black
# outline, red collar) popping out of an open toolbox with tools, and writes
# nekobhod-sdk.ico (multi-size) + nekobhod-sdk-icon.png preview.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$icoPath = Join-Path $root 'nekobhod-sdk.ico'
$previewPath = Join-Path $root 'nekobhod-sdk-icon.png'

function New-Point([float]$x, [float]$y) {
    return [System.Drawing.PointF]::new($x, $y)
}

# --- chibi cat (256x256), same style as make-icon.ps1 ----------------------
function New-CatBitmap {
    $bmp = New-Object System.Drawing.Bitmap(256, 256, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $black = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 9)
    $black.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $black.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $black.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thinBlack = [System.Drawing.Pen]::new([System.Drawing.Color]::Black, 5)
    $thinBlack.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $thinBlack.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thinBlack.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
    $pink = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 247, 168, 184))
    $blush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(210, 255, 130, 155))
    $red = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 226, 36, 48))
    $blackBrush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::Black)

    $fluffLeft = @(
        [System.Drawing.PointF[]]@((New-Point 42 138), (New-Point 12 146), (New-Point 44 160)),
        [System.Drawing.PointF[]]@((New-Point 38 160), (New-Point 8 174), (New-Point 42 184)),
        [System.Drawing.PointF[]]@((New-Point 46 184), (New-Point 20 198), (New-Point 56 202))
    )
    foreach ($poly in $fluffLeft) {
        $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
        $path.AddPolygon($poly)
        $g.FillPath($white, $path)
        $g.DrawPath($black, $path)
        $path.Dispose()
    }
    $fluffRight = @(
        [System.Drawing.PointF[]]@((New-Point 214 138), (New-Point 244 146), (New-Point 212 160)),
        [System.Drawing.PointF[]]@((New-Point 218 160), (New-Point 248 174), (New-Point 214 184)),
        [System.Drawing.PointF[]]@((New-Point 210 184), (New-Point 236 198), (New-Point 200 202))
    )
    foreach ($poly in $fluffRight) {
        $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
        $path.AddPolygon($poly)
        $g.FillPath($white, $path)
        $g.DrawPath($black, $path)
        $path.Dispose()
    }

    $earLeft = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $earLeft.AddPolygon([System.Drawing.PointF[]]@((New-Point 36 104), (New-Point 52 14), (New-Point 116 64)))
    $earRight = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $earRight.AddPolygon([System.Drawing.PointF[]]@((New-Point 220 104), (New-Point 204 14), (New-Point 140 64)))
    foreach ($ear in @($earLeft, $earRight)) {
        $g.FillPath($white, $ear)
        $g.DrawPath($black, $ear)
        $ear.Dispose()
    }

    $innerLeft = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $innerLeft.AddPolygon([System.Drawing.PointF[]]@((New-Point 56 88), (New-Point 66 40), (New-Point 98 66)))
    $innerRight = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $innerRight.AddPolygon([System.Drawing.PointF[]]@((New-Point 200 88), (New-Point 190 40), (New-Point 158 66)))
    foreach ($inner in @($innerLeft, $innerRight)) {
        $g.FillPath($pink, $inner)
        $inner.Dispose()
    }

    $head = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $head.AddEllipse(30, 50, 196, 160)
    $g.FillPath($white, $head)
    $g.DrawPath($black, $head)
    $head.Dispose()

    $g.FillEllipse($blush, 56, 152, 32, 14)
    $g.FillEllipse($blush, 168, 152, 32, 14)

    $g.FillEllipse($blackBrush, 76, 106, 30, 44)
    $g.FillEllipse($blackBrush, 150, 106, 30, 44)
    $g.FillEllipse($white, 84, 114, 9, 18)
    $g.FillEllipse($white, 158, 114, 9, 18)

    $nose = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $nose.AddPolygon([System.Drawing.PointF[]]@((New-Point 119 166), (New-Point 137 166), (New-Point 128 176)))
    $g.FillPath($blackBrush, $nose)
    $nose.Dispose()
    $g.DrawLine($thinBlack, (New-Point 128 176), (New-Point 128 182))
    $g.DrawLine($thinBlack, (New-Point 128 180), (New-Point 117 188))
    $g.DrawLine($thinBlack, (New-Point 128 180), (New-Point 139 188))

    $whiskers = @(
        @((New-Point 62 170), (New-Point 22 162)),
        @((New-Point 62 180), (New-Point 20 180)),
        @((New-Point 62 190), (New-Point 22 198)),
        @((New-Point 194 170), (New-Point 234 162)),
        @((New-Point 194 180), (New-Point 236 180)),
        @((New-Point 194 190), (New-Point 234 198))
    )
    foreach ($line in $whiskers) { $g.DrawLine($thinBlack, $line[0], $line[1]) }

    $collar = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $collar.AddArc(60, 184, 136, 20, 0, 180)
    $collar.AddArc(60, 188, 136, 20, 180, 180)
    $collar.CloseFigure()
    $g.FillPath($red, $collar)
    $collar.Dispose()

    $g.Dispose()
    return $bmp
}

function New-RoundRect([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function New-MasterBitmap {
    $bmp = New-Object System.Drawing.Bitmap(256, 256, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.Clear([System.Drawing.Color]::Transparent)

    $outline = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 20, 16, 40), 8)
    $outline.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $thinOutline = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 20, 16, 40), 5)
    $thinOutline.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round

    $gray = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 176, 186, 204))
    $grayDark = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 116, 128, 150))
    $orange = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 255, 150, 54))
    $wood = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 214, 164, 74))
    $box = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 124, 58, 237))
    $boxDark = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 76, 29, 149))
    $boxLight = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 196, 181, 253))
    $gold = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 255, 205, 64))
    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)

    # --- tools sticking out behind the box rim (left: wrench, right: screwdriver)
    $g.FillRectangle($gray, 34, 102, 14, 64)
    $g.DrawRectangle($thinOutline, 34, 102, 14, 64)
    $wrenchHead = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $wrenchHead.AddPolygon([System.Drawing.PointF[]]@(
        (New-Point 26 74), (New-Point 56 74), (New-Point 60 92), (New-Point 48 100),
        (New-Point 44 88), (New-Point 38 88), (New-Point 34 100), (New-Point 22 92)
    ))
    $g.FillPath($gray, $wrenchHead)
    $g.DrawPath($thinOutline, $wrenchHead)
    $wrenchHead.Dispose()

    $g.FillRectangle($orange, 206, 84, 18, 46)
    $g.DrawRectangle($thinOutline, 206, 84, 18, 46)
    $g.FillRectangle($gray, 211, 126, 8, 44)
    $g.DrawRectangle($thinOutline, 211, 126, 8, 44)
    $g.FillRectangle($grayDark, 209, 166, 12, 8)
    $g.DrawRectangle($thinOutline, 209, 166, 12, 8)

    # --- cat popping out of the box (scaled to 180x180, ears near the top)
    $cat = New-CatBitmap
    $g.DrawImage($cat, 38, 2, 180, 180)
    $cat.Dispose()

    # --- toolbox rim (open top)
    $rim = New-RoundRect 18 134 220 26 10
    $g.FillPath($boxLight, $rim)
    $g.DrawPath($outline, $rim)
    $rim.Dispose()

    # --- toolbox front panel
    $front = New-RoundRect 26 150 204 90 14
    $g.FillPath($box, $front)
    $g.DrawPath($outline, $front)
    $front.Dispose()

    # panel inset highlight + bottom shadow strip
    $panel = New-RoundRect 40 166 176 56 10
    $g.DrawPath($thinOutline, $panel)
    $panel.Dispose()
    $g.FillRectangle($boxDark, 46, 212, 164, 14)

    # --- cat paws gripping the rim (in front of the box)
    $pawPen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 20, 16, 40), 6)
    $pawPen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    foreach ($px in @(62, 158)) {
        $g.FillEllipse($white, $px, 122, 36, 30)
        $g.DrawEllipse($pawPen, $px, 122, 36, 30)
        $g.DrawLine($pawPen, (New-Point ($px + 12) 132), (New-Point ($px + 12) 141))
        $g.DrawLine($pawPen, (New-Point ($px + 24) 132), (New-Point ($px + 24) 141))
    }
    $pawPen.Dispose()

    # --- golden latch with keyhole
    $latch = New-RoundRect 108 168 40 34 8
    $g.FillPath($gold, $latch)
    $g.DrawPath($thinOutline, $latch)
    $latch.Dispose()
    $g.FillEllipse($boxDark, 122, 177, 12, 12)
    $g.FillRectangle($boxDark, 125, 185, 6, 10)

    # --- corner rivets
    foreach ($pt in @(@(46, 180), @(198, 180), @(46, 222), @(198, 222))) {
        $g.FillEllipse($gold, [int]$pt[0], [int]$pt[1], 12, 12)
        $g.DrawEllipse($thinOutline, [int]$pt[0], [int]$pt[1], 12, 12)
    }

    $g.Dispose()
    return $bmp
}

$master = New-MasterBitmap
$preview = New-Object System.Drawing.Bitmap(256, 256, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$pg = [System.Drawing.Graphics]::FromImage($preview)
$pg.Clear([System.Drawing.Color]::Transparent)
$pg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$pg.DrawImage($master, 0, 0, 256, 256)
$pg.Dispose()
$preview.Save($previewPath, [System.Drawing.Imaging.ImageFormat]::Png)
$preview.Dispose()

$sizes = @(16, 24, 32, 48, 64, 128, 256)
$pngList = @()
foreach ($s in $sizes) {
    $bmp = New-Object System.Drawing.Bitmap($s, $s, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($master, 0, 0, $s, $s)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $pngList += , $ms.ToArray()
    $ms.Dispose()
}
$master.Dispose()

$fs = [System.IO.File]::Create($icoPath)
$bw = New-Object System.IO.BinaryWriter($fs)
$bw.Write([UInt16]0)
$bw.Write([UInt16]1)
$bw.Write([UInt16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $dim = $sizes[$i]
    $bw.Write([byte]($(if ($dim -ge 256) { 0 } else { $dim })))
    $bw.Write([byte]($(if ($dim -ge 256) { 0 } else { $dim })))
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    $bw.Write([UInt16]1)
    $bw.Write([UInt16]32)
    $bw.Write([UInt32]$pngList[$i].Length)
    $bw.Write([UInt32]$offset)
    $offset += $pngList[$i].Length
}
foreach ($png in $pngList) { $bw.Write($png) }
$bw.Flush()
$bw.Close()
$fs.Close()

Get-Item $icoPath, $previewPath | Select-Object Name, Length
