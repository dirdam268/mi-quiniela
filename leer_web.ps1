# Quiniela IA - leer de eduardolosilla.es lo que hace falta para "actualizar"
#
# Para cada jornada pedida lee su pagina de escrutinio (resultados oficiales con la
# casilla ganadora, recaudacion y bote) y, ademas, la pagina de la quiniela vigente
# (porcentajes: 1) % Quinielista, 2) % LAE, 3) Probabilidad real, 4) otra vez
# Quinielista; horarios; y el cierre oficial "fechaFinApuestas").
#
# Se lee el HTML directamente, sin resumen de ningun modelo. Las paginas se guardan
# en -Salida por si hay que revisarlas a mano.
#
# OJO: la pagina de escrutinio de una jornada que todavia no existe en la
# temporada actual enseña datos de OTRA temporada. Fiate solo de las que dicen
# que tienen resultado y de la jornada que muestra /quiniela.
#
# IMPORTANTE: este fichero es ASCII PURO a proposito (PowerShell 5.1 lee como ANSI
# los .ps1 sin BOM). No meter caracteres no ASCII aqui.
#
# Uso:
#   powershell -ExecutionPolicy Bypass -File leer_web.ps1 -Lista 23,24,25
param(
  [string]$Lista = '',
  [string]$Salida = (Join-Path $env:TEMP 'quiniela_web')
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path $Salida)) { New-Item -ItemType Directory -Path $Salida | Out-Null }
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
$u8 = New-Object System.Text.UTF8Encoding($false)
function Limpia([string]$s) {
  $t = [regex]::Replace($s, '<[^>]+>', ' ')
  return (($t -replace '&nbsp;', ' ' -replace '&quot;', '"' -replace '&amp;', '&') -replace '\s+', ' ').Trim()
}
$pares = @()
if ($Lista) { foreach ($n in $Lista.Split(',')) { $pares += , @(("esc" + $n), ("https://www.eduardolosilla.es/quiniela/ayudas/escrutinio/jornada_" + $n)) } }
$pares += , @('quiniela', 'https://www.eduardolosilla.es/quiniela')
foreach ($par in $pares) {
  $r = Invoke-WebRequest -Uri $par[1] -UseBasicParsing -UserAgent $ua -TimeoutSec 40
  $raw = [string]$r.Content
  [IO.File]::WriteAllText((Join-Path $Salida ($par[0] + '.html')), $raw, $u8)
  $c = [regex]::Replace($raw, '<style[\s\S]*?</style>', ' ')
  $c = [regex]::Replace($c, '<script[\s\S]*?</script>', ' ')
  $fin = [regex]::Match($raw, 'fechaFinApuestas&q;:(\d+)').Groups[1].Value
  $finTxt = ''
  if ($fin) { $finTxt = [DateTimeOffset]::FromUnixTimeSeconds([long]$fin).ToLocalTime().ToString('yyyy-MM-dd HH:mm') }
  "===== " + $par[0] + " | " + ([regex]::Match($c, 'JORNADA\s*\d+').Value) + " | recaud " + ([regex]::Match($c, 'recaudacion__price[^>]*>\s*([^<]+)<').Groups[1].Value.Trim()) + " | bote " + ([regex]::Match($c, 'bote__price[^>]*>\s*([^<]+)<').Groups[1].Value.Trim()) + " | finApuestas(local) " + $finTxt
  $ps = [regex]::Matches($c, 'aria-label="Partido n.mero (\d+)"')
  for ($k = 0; $k -lt [math]::Min(15, $ps.Count); $k++) {
    $ini = $ps[$k].Index
    $fi = if ($k + 1 -lt $ps.Count) { $ps[$k + 1].Index } else { $c.Length }
    $seg = $c.Substring($ini, $fi - $ini)
    $nom = Limpia ([regex]::Match($seg, 'c-equipos__teams[^>]*>([\s\S]*?)</span>').Groups[1].Value)
    if ($k -eq 14) {
      # El pleno separa los equipos en dos lineas: se sacan del JSON incrustado
      $nom = (Limpia ([regex]::Match($seg, 'local&q;:&q;([^&]+)&q;').Groups[1].Value)) + ' - ' + (Limpia ([regex]::Match($seg, 'visitante&q;:&q;([^&]+)&q;').Groups[1].Value))
      if ($nom -eq ' - ') { $nom = Limpia $seg.Substring(0, [math]::Min(160, $seg.Length)) }
    }
    if ($nom.Length -gt 34) { $nom = $nom.Substring(0, 34) }
    $sc = Limpia ([regex]::Match($seg, 'match__score[^>]*>([\s\S]*?)</div>').Groups[1].Value)
    $cas = ([regex]::Matches($seg, 'm-resultado" id="\d+_\d" data-casilla="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) -join ','
    $dia = (Limpia ([regex]::Match($seg, 'time__day[^>]*>([\s\S]*?)</div>').Groups[1].Value)) + ' ' + (Limpia ([regex]::Match($seg, 'time__hour[^>]*>([\s\S]*?)</div>').Groups[1].Value))
    $bl = [regex]::Matches($seg, '<app-boleto-multiples-porcentajes[\s\S]*?</app-boleto-multiples-porcentajes>')
    $vals = @()
    foreach ($b in $bl) { $v = [regex]::Matches($b.Value, '<span[^>]*>\s*([^<\s][^<]*?)\s*</span>') | ForEach-Object { $_.Groups[1].Value }; $vals += , (($v) -join '/') }
    "{0,2} {1,-34} sc={2,-5} cas={3,-3} {4,-9} | {5}" -f ($k + 1), $nom, $sc, $cas, $dia, ($vals -join ' | ')
  }
}
