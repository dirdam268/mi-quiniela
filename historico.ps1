# Quiniela IA - descargar el historico de resultados de 1a y 2a Division
#
# Fuente: football-data.co.uk (ficheros CSV por temporada: SP1 = Primera, SP2 =
# Segunda), desde la 1993/94. Trae resultado y, desde los 2000, cuotas de casas de
# apuestas, que sirven de referencia para medir el modelo propio.
#
# Guarda UN solo fichero compacto: data\historico\partidos.csv
#   temporada,liga,fecha,local,visitante,gl,gv,c1,cx,c2
# (c1/cx/c2 = cuota media de mercado a 1/X/2; vacio si no hay.)
#
# Los nombres de equipo se dejan TAL CUAL de la fuente; la traduccion a los de la
# app esta en modelo.ps1.
#
# IMPORTANTE: este fichero es ASCII PURO a proposito (PowerShell 5.1 lee como ANSI
# los .ps1 sin BOM).
#
# Uso:
#   powershell -ExecutionPolicy Bypass -File historico.ps1
param([int]$Desde = 1993, [int]$Hasta = 2026)
$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$u8 = New-Object System.Text.UTF8Encoding($false)
$dir = Join-Path $PSScriptRoot 'data\historico'
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

function Num($v) {
  $s = [string]$v
  if ([string]::IsNullOrWhiteSpace($s)) { return $null }
  $d = 0.0
  if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Float, $inv, [ref]$d) -and $d -gt 1.0) { return $d }
  return $null
}
function Fecha($s) {
  $s = ([string]$s).Trim()
  foreach ($fmt in @('dd/MM/yyyy', 'dd/MM/yy')) {
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
  }
  return $null
}

$filas = New-Object System.Collections.Generic.List[string]
$filas.Add('temporada,liga,fecha,local,visitante,gl,gv,c1,cx,c2')
$ok = 0; $faltan = @()
for ($y = $Desde; $y -le $Hasta; $y++) {
  $cod = ('{0:00}{1:00}' -f ($y % 100), (($y + 1) % 100))
  foreach ($liga in 'SP1', 'SP2') {
    $url = "https://www.football-data.co.uk/mmz4281/$cod/$liga.csv"
    try {
      $r = Invoke-WebRequest -Uri $url -UseBasicParsing -UserAgent $ua -TimeoutSec 60
    } catch { $faltan += "$liga $cod"; continue }
    $txt = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()).TrimStart([char]0xFEFF)
    if ($txt.TrimStart().StartsWith('<')) { $faltan += "$liga $cod"; continue }
    $n = 0
    foreach ($row in ($txt | ConvertFrom-Csv)) {
      $f = Fecha $row.Date
      if (-not $f -or [string]::IsNullOrWhiteSpace($row.FTHG) -or [string]::IsNullOrWhiteSpace($row.FTAG)) { continue }
      # Cuota: media de mercado si existe, si no Bet365, si no Bwin
      $c = @($null, $null, $null)
      foreach ($pre in 'Avg', 'B365', 'BW') {
        $h = Num $row."${pre}H"; $d = Num $row."${pre}D"; $a = Num $row."${pre}A"
        if ($h -and $d -and $a) { $c = @($h, $d, $a); break }
      }
      $cs = ($c | ForEach-Object { if ($_) { $_.ToString('0.00', $inv) } else { '' } }) -join ','
      $filas.Add(('{0}-{1},{2},{3},{4},{5},{6},{7},{8}' -f $y, (($y + 1) % 100).ToString('00'), $liga, $f.ToString('yyyy-MM-dd'), $row.HomeTeam.Trim(), $row.AwayTeam.Trim(), [int]$row.FTHG, [int]$row.FTAG, $cs))
      $n++
    }
    $ok++
    Write-Host ("{0} {1}: {2} partidos" -f $liga, $cod, $n)
  }
}
[System.IO.File]::WriteAllLines((Join-Path $dir 'partidos.csv'), $filas, $u8)
Write-Host ""
Write-Host ("Guardados {0} partidos de {1} ficheros en data\historico\partidos.csv" -f ($filas.Count - 1), $ok)
if ($faltan.Count) { Write-Host ("No disponibles: " + ($faltan -join ', ')) }
