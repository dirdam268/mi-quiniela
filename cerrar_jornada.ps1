# Quiniela IA - cerrar una jornada: anade los resultados oficiales a data\jNN_26-27.json
#
# Los resultados se copian de la casilla oficial del escrutinio (leer_web.ps1 las
# muestra en la columna "cas="), NUNCA de un resumen de un modelo ni de memoria.
#
# Lo que hace: a cada partido 1..14 le anade "resultado" y al pleno le anade
# "resultado_marcador". Falla si el partido ya tenia resultado o si no cuadra
# el numero de partidos, para no pisar nada por error.
#
# Despues hay que actualizar a mano meta.actualizado y la primera alerta
# ("Jornada cerrada...") y volver a construir: construir.ps1.
#
# IMPORTANTE: este fichero es ASCII PURO a proposito (PowerShell 5.1 lee como ANSI
# los .ps1 sin BOM).
#
# Uso (14 signos separados por comas, y el marcador del pleno):
#   powershell -ExecutionPolicy Bypass -File cerrar_jornada.ps1 -Jornada 23 `
#     -Signos "1,2,1,1,1,1,2,X,2,1,2,2,1,2" -Pleno "1-1"
param(
  [Parameter(Mandatory = $true)][int]$Jornada,
  [Parameter(Mandatory = $true)][string]$Signos,
  [Parameter(Mandatory = $true)][string]$Pleno,
  [string]$Temporada = '26-27'
)
$ErrorActionPreference = 'Stop'
$f = Join-Path $PSScriptRoot ('data\j{0:00}_{1}.json' -f $Jornada, $Temporada)
if (-not (Test-Path $f)) { throw ("no existe " + $f) }
$u8 = New-Object System.Text.UTF8Encoding($false)
$lista = @($Signos.Split(',') | ForEach-Object { $_.Trim().ToUpper() })
if ($lista.Count -ne 14) { throw ("hacen falta 14 signos y has dado " + $lista.Count) }
foreach ($s in $lista) { if ($s -notin @('1', 'X', '2')) { throw ("signo no valido: " + $s) } }
if ($Pleno -notmatch '^[0-2M]-[0-2M]$') { throw ("marcador de pleno no valido (usa p. ej. 1-2 o 2-M): " + $Pleno) }

$lineas = [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)
$hechas = 0
for ($i = 0; $i -lt $lineas.Count; $i++) {
  $m = [regex]::Match($lineas[$i], '^\s*\{"num":(\d+),')
  if (-not $m.Success) { continue }
  $n = [int]$m.Groups[1].Value
  if ($n -lt 1 -or $n -gt 14) { continue }
  if ($lineas[$i].Contains('"resultado":')) { throw ("el partido " + $n + " ya tiene resultado") }
  $nuevo = $lineas[$i].Replace('"suspendido":false,"urgente":false}', '"resultado":"' + $lista[$n - 1] + '","suspendido":false,"urgente":false}')
  if ($nuevo -eq $lineas[$i]) { throw ("no pude anadir el resultado al partido " + $n) }
  $lineas[$i] = $nuevo; $hechas++
}
if ($hechas -ne 14) { throw ("esperaba 14 partidos y he cambiado " + $hechas) }
$txt = ($lineas -join "`n")
if ($txt.Contains('"resultado_marcador"')) { throw "el pleno ya tiene resultado_marcador" }
$mp = [regex]::Match($txt, '"pred_marcador":"[^"]*",')
if (-not $mp.Success) { throw "no encuentro pred_marcador del pleno" }
$txt = $txt.Replace($mp.Value, $mp.Value + "`n" + '    "resultado_marcador":"' + $Pleno + '",')
[IO.File]::WriteAllText($f, $txt + "`n", $u8)
# Comprobar que sigue siendo JSON valido
$null = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json
"J{0}: {1} resultados + pleno {2} (JSON valido)" -f $Jornada, $hechas, $Pleno
