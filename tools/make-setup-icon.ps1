#requires -Version 5.1
# NekoBход Setup icon generator: draws the NekoBход chibi cat (white fur, black
# outline, red collar) in a yellow construction hard hat holding a big wrench,
# and writes nekobhod-setup.ico (multi-size) + nekobhod-setup-icon.png preview.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$icoPath = Join-Path $root 'nekobhod-setup.ico'
$previewPath = Join-Path $root 'nekobhod-setup-icon.png'

function New-Point([float]$x, [float]$y) {
    return [System.Drawing.PointF]::new($x, $y)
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

    $ink = [System.Drawing.Color]::FromArgb(255, 20, 16, 40)
    $outline = [System.Drawing.Pen]::new($ink, 9)
    $outline.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $outline.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $outline.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $mid = [System.Drawing.Pen]::new($ink, 5)
    $mid.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $mid.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $mid.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thin = [System.Drawing.Pen]::new($ink, 4)
    $thin.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $thin.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thin.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
    $pink = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 247, 168, 184))
    $blush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(210, 255, 130, 155))
    $red = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 226, 36, 48))
    $blackBrush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::Black)
    $hatYellow = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 255, 200, 52))
    $hatShade = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 247, 176, 34))
    $hatLight = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 255, 224, 122))
    $steel = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 188, 199, 216))
    $steelDark = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 138, 151, 173))

    # --- ears (behind the head and helmet) ---
    $earLeft = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $earLeft.AddPolygon([System.Drawing.PointF[]]@((New-Point 30 112), (New-Point 38 18), (New-Point 108 66)))
    $earRight = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $earRight.AddPolygon([System.Drawing.PointF[]]@((New-Point 226 112), (New-Point 218 18), (New-Point 148 66)))
    foreach ($ear in @($earLeft, $earRight)) {
        $g.FillPath($white, $ear)
        $g.DrawPath($outline, $ear)
        $ear.Dispose()
    }
    $innerLeft = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $innerLeft.AddPolygon([System.Drawing.PointF[]]@((New-Point 54 92), (New-Point 57 46), (New-Point 92 68)))
    $innerRight = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $innerRight.AddPolygon([System.Drawing.PointF[]]@((New-Point 202 92), (New-Point 199 46), (New-Point 164 68)))
    foreach ($inner in @($innerLeft, $innerRight)) {
        $g.FillPath($pink, $inner)
        $inner.Dispose()
    }

    # --- body ---
    $g.FillEllipse($white, 54, 190, 148, 60)
    $g.DrawEllipse($outline, 54, 190, 148, 60)

    # --- head ---
    $head = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $head.AddEllipse(30, 72, 196, 156)
    $g.FillPath($white, $head)
    $g.DrawPath($outline, $head)
    $head.Dispose()

    # --- red collar under the chin ---
    $collar = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $collar.AddArc(74, 204, 108, 22, 0, 180)
    $collar.AddArc(74, 208, 108, 22, 180, 180)
    $collar.CloseFigure()
    $g.FillPath($red, $collar)
    $collar.Dispose()

    # --- construction hard hat ---
    $dome = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $dome.StartFigure()
    $dome.AddBezier(54, 90, 58, 44, 88, 16, 128, 16)
    $dome.AddBezier(128, 16, 168, 16, 198, 44, 202, 90)
    $dome.CloseFigure()
    $g.FillPath($hatYellow, $dome)
    $shine = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(230, 255, 241, 184), 8)
    $shine.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $shine.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $shineCurve = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $shineCurve.AddBezier(76, 70, 80, 50, 92, 36, 106, 30)
    $g.DrawPath($shine, $shineCurve)
    $shineCurve.Dispose()
    $shine.Dispose()
    $g.DrawPath($outline, $dome)
    $dome.Dispose()

    # central rib of the hard hat
    $rib = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $rib.StartFigure()
    $rib.AddBezier(113, 92, 115, 58, 121, 26, 128, 14)
    $rib.AddBezier(128, 14, 135, 26, 141, 58, 143, 92)
    $rib.CloseFigure()
    $g.FillPath($hatLight, $rib)
    $g.DrawPath($mid, $rib)
    $rib.Dispose()

    # brim of the hard hat
    $brim = New-RoundRect 32 84 192 24 12
    $g.FillPath($hatShade, $brim)
    $brimShine = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $brimShine.AddLine(52, 92, 100, 92)
    $brimShinePen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(220, 255, 236, 168), 5)
    $brimShinePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $brimShinePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawPath($brimShinePen, $brimShine)
    $brimShinePen.Dispose()
    $brimShine.Dispose()
    $g.DrawPath($outline, $brim)
    $brim.Dispose()

    # --- face ---
    $g.FillEllipse($blush, 52, 156, 34, 15)
    $g.FillEllipse($blush, 164, 156, 34, 15)

    $g.FillEllipse($blackBrush, 74, 114, 28, 42)
    $g.FillEllipse($blackBrush, 148, 114, 28, 42)
    $g.FillEllipse($white, 82, 122, 9, 13)
    $g.FillEllipse($white, 156, 122, 9, 13)

    $nose = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $nose.AddPolygon([System.Drawing.PointF[]]@((New-Point 119 166), (New-Point 143 166), (New-Point 131 177)))
    $g.FillPath($blackBrush, $nose)
    $nose.Dispose()
    $g.DrawLine($mid, (New-Point 131 177), (New-Point 131 183))
    $g.DrawLine($mid, (New-Point 131 183), (New-Point 119 191))
    $g.DrawLine($mid, (New-Point 131 183), (New-Point 143 191))

    $whiskers = @(
        @((New-Point 60 164), (New-Point 22 156)),
        @((New-Point 60 174), (New-Point 20 176)),
        @((New-Point 60 184), (New-Point 24 192))
    )
    foreach ($line in $whiskers) { $g.DrawLine($thin, $line[0], $line[1]) }

    # --- big wrench in front (jaw up-right, handle down-left) ---
    $wrench = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $wrench.FillMode = [System.Drawing.Drawing2D.FillMode]::Winding
    # handle
    $handle = New-RoundRect -11 -44 22 138 11
    $wrench.AddPath($handle, $false)
    $handle.Dispose()
    # open-end jaw (circle r=30 centered at (0,-62), slot down to y=-56)
    $wrench.AddArc(-30, -92, 60, 60, 200, -220)
    $wrench.AddLine(28.2, -72.3, 25, -97)
    $wrench.AddLine(25, -97, 10, -97)
    $wrench.AddLine(10, -97, 9, -62)
    $wrench.AddArc(-9, -71, 18, 18, 0, 180)
    $wrench.AddLine(-9, -62, -10, -97)
    $wrench.AddLine(-10, -97, -25, -97)
    $wrench.CloseFigure()

    $matrix = [System.Drawing.Drawing2D.Matrix]::new()
    $matrix.Translate(164, 170)
    $matrix.RotateAt(38, (New-Point 0 0))
    $matrix.Scale(0.86, 0.86)
    $wrench.Transform($matrix)
    $matrix.Dispose()

    # outline first (so the stroke stays outside the metal), then fill
    $wrenchOutlinePen = [System.Drawing.Pen]::new($ink, 8)
    $wrenchOutlinePen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $wrenchOutlinePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $wrenchOutlinePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawPath($wrenchOutlinePen, $wrench)
    $g.FillPath($steel, $wrench)
    $wrenchOutlinePen.Dispose()

    # metal shading on the handle and a dark band
    $shadeMatrix = [System.Drawing.Drawing2D.Matrix]::new()
    $shadeMatrix.Translate(164, 170)
    $shadeMatrix.RotateAt(38, (New-Point 0 0))
    $shadeMatrix.Scale(0.86, 0.86)
    $g.Transform = $shadeMatrix
    $shadePen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(255, 232, 238, 247), 5)
    $shadePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $shadePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawLine($shadePen, (New-Point -4 6), (New-Point -4 72))
    $shadePen.Dispose()
    $g.FillRectangle($steelDark, -11, 54, 22, 9)
    $g.ResetTransform()
    $shadeMatrix.Dispose()

    # --- paws gripping the wrench handle ---
    $pawPen = [System.Drawing.Pen]::new($ink, 6)
    $pawPen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $paws = @(
        @(151, 187, 36, 28),
        @(135, 207, 36, 28)
    )
    foreach ($p in $paws) {
        $px = [int]$p[0] - [int]($p[2] / 2)
        $py = [int]$p[1] - [int]($p[3] / 2)
        $g.FillEllipse($white, $px, $py, [int]$p[2], [int]$p[3])
        $g.DrawEllipse($pawPen, $px, $py, [int]$p[2], [int]$p[3])
    }
    $pawPen.Dispose()
    # toe marks on paws
    $g.DrawLine($thin, (New-Point 143 175), (New-Point 143 184))
    $g.DrawLine($thin, (New-Point 153 175), (New-Point 153 184))
    $g.DrawLine($thin, (New-Point 127 195), (New-Point 127 204))
    $g.DrawLine($thin, (New-Point 137 195), (New-Point 137 204))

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
