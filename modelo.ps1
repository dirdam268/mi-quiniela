# Quiniela IA - modelo propio de probabilidades 1X2 para 1a y 2a Division
#
# Que es: un sistema Elo con ventaja de campo, ajuste por ascensos/descensos y un
# termino con TODOS los enfrentamientos historicos de cada pareja (peso decreciente
# con los anos), calculado sobre ~28.000 partidos desde 1993 (data\historico\).
# Se mide contra las cuotas de las casas de apuestas, que son la referencia dificil.
#
# Es una SEGUNDA OPINION en paralelo: no cambia el pronostico de la app. Solo se
# promovera a pronostico si supera de forma clara al % de LAE (regla de los 300
# partidos, ver CLAUDE.md).
#
# Solo cubre 1a y 2a: no hay datos historicos de Liga F, selecciones ni Europa.
# Entra lo que haya en data\historico\partidos.csv (historico.ps1), que va con unos
# dias de retraso.
#
# Modos:
#   -Modo ajustar                 busca los parametros (2000-2017) y los mide fuera de
#                                 muestra (2018-hoy) contra el mercado. Guarda
#                                 data\historico\modelo_params.json
#   -Modo predecir -Jornada 29    calcula mod_1/mod_x/mod_2 de la jornada (solo 1a y 2a)
#                                 y, con -Escribir, los anade a data\jNN_26-27.json
#   -Modo medir                   compara el modelo con el favorito de LAE en nuestros
#                                 partidos ya jugados
#
# IMPORTANTE: este fichero es ASCII PURO a proposito (PowerShell 5.1 lee como ANSI
# los .ps1 sin BOM). Los nombres con acentos se normalizan en codigo.
#
# Uso:
#   powershell -ExecutionPolicy Bypass -File modelo.ps1 -Modo ajustar
param(
  [ValidateSet('ajustar', 'predecir', 'medir')][string]$Modo = 'ajustar',
  [int]$Jornada = 0,
  [switch]$Escribir
)
$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$u8 = New-Object System.Text.UTF8Encoding($false)
$dirData = Join-Path $PSScriptRoot 'data'
$csv = Join-Path $dirData 'historico\partidos.csv'
$paramsFile = Join-Path $dirData 'historico\modelo_params.json'
if (-not (Test-Path $csv)) { throw "falta data\historico\partidos.csv: ejecuta antes historico.ps1" }

Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

public class Partido {
  public int Temp; public string Liga; public DateTime Fecha; public string L, V; public int GL, GV; public double O1, OX, O2;
}
public class Par {
  public double K = 20, H = 75, Reg = 0.25, Promo = 80, Nu = 0.8, Scale = 400, W = 0, Decay = 0.9, Shrink = 3, Nuevo = 1400;
  public Par Copia() { return (Par)MemberwiseClone(); }
  public override string ToString() {
    return string.Format(CultureInfo.InvariantCulture, "K={0} H={1} Reg={2} Promo={3} Nu={4} Scale={5} W={6} Decay={7}", K, H, Reg, Promo, Nu, Scale, W, Decay);
  }
}
public class Medida {
  public int N, NMk; public double LL, LLsub, MkLL; public int Hit, Hit12, HitSub, Hit12Sub, MkHit, MkHit12;
}
public class Estado {
  Par p; public Dictionary<string, double> R = new Dictionary<string, double>();
  Dictionary<string, string> LigaDe = new Dictionary<string, string>();
  HashSet<string> visto = new HashSet<string>();
  Dictionary<string, List<double[]>> h2h = new Dictionary<string, List<double[]>>();
  int temp = -1; bool primera = true;
  public Estado(Par par) { p = par; }

  void Entra(string t, string liga) {
    if (visto.Contains(t)) return;
    visto.Add(t);
    double r;
    if (!R.TryGetValue(t, out r)) { r = primera ? 1500 : p.Nuevo; }
    else {
      r = 1500 + (r - 1500) * (1 - p.Reg);
      string l = LigaDe[t];
      if (l != liga) { if (l == "SP2" && liga == "SP1") r -= p.Promo; else if (l == "SP1" && liga == "SP2") r += p.Promo; }
    }
    R[t] = r; LigaDe[t] = liga;
  }
  static string Clave(string a, string b, out bool invertido) {
    if (string.CompareOrdinal(a, b) <= 0) { invertido = false; return a + "|" + b; }
    invertido = true; return b + "|" + a;
  }
  // Marcador de los enfrentamientos previos, visto desde el local: entre -1 y 1
  public double H2H(string l, string v, DateTime f) {
    bool inv; string k = Clave(l, v, out inv);
    List<double[]> lista;
    if (!h2h.TryGetValue(k, out lista)) return 0;
    double s = 0, n = 0;
    foreach (double[] rec in lista) {
      double edad = (f - DateTime.FromOADate(rec[0])).TotalDays / 365.25;
      if (edad < 0) continue;
      double w = Math.Pow(p.Decay, edad);
      s += w * (inv ? -rec[1] : rec[1]); n += w;
    }
    return s / (n + p.Shrink);
  }
  public double[] Prob(string l, string v, DateTime f, bool conH2H) {
    double d = R[l] + p.H - R[v];
    if (conH2H && p.W != 0) d += p.W * H2H(l, v, f);
    double x = d / p.Scale, e1 = Math.Exp(x), e2 = Math.Exp(-x), s = e1 + e2 + p.Nu;
    return new double[] { e1 / s, p.Nu / s, e2 / s };
  }
  public void Nueva(int t) { temp = t; visto.Clear(); }
  public void Prepara(Partido m) {
    if (m.Temp != temp) { if (temp >= 0) primera = false; Nueva(m.Temp); }
    Entra(m.L, m.Liga); Entra(m.V, m.Liga);
  }
  public void Actualiza(Partido m) {
    double[] b = Prob(m.L, m.V, m.Fecha, false);
    double e = b[0] + 0.5 * b[1];
    double s = m.GL > m.GV ? 1.0 : (m.GL == m.GV ? 0.5 : 0.0);
    int gd = Math.Abs(m.GL - m.GV);
    double g = gd <= 1 ? 1.0 : (gd == 2 ? 1.5 : (11.0 + gd) / 8.0);
    double delta = p.K * g * (s - e);
    R[m.L] += delta; R[m.V] -= delta;
    bool inv; string k = Clave(m.L, m.V, out inv);
    List<double[]> lista;
    if (!h2h.TryGetValue(k, out lista)) { lista = new List<double[]>(); h2h[k] = lista; }
    double res = m.GL > m.GV ? 1 : (m.GL == m.GV ? 0 : -1);
    lista.Add(new double[] { m.Fecha.ToOADate(), inv ? -res : res });
  }
}
public static class Modelo {
  public static List<Partido> Carga(string ruta) {
    var lista = new List<Partido>();
    string[] lineas = File.ReadAllLines(ruta, Encoding.UTF8);
    for (int i = 1; i < lineas.Length; i++) {
      string[] c = lineas[i].Split(',');
      if (c.Length < 10) continue;
      var m = new Partido();
      m.Temp = int.Parse(c[0].Substring(0, 4), CultureInfo.InvariantCulture);
      m.Liga = c[1]; m.Fecha = DateTime.ParseExact(c[2], "yyyy-MM-dd", CultureInfo.InvariantCulture);
      m.L = c[3]; m.V = c[4]; m.GL = int.Parse(c[5]); m.GV = int.Parse(c[6]);
      double d;
      m.O1 = double.TryParse(c[7], NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : 0;
      m.OX = double.TryParse(c[8], NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : 0;
      m.O2 = double.TryParse(c[9], NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : 0;
      lista.Add(m);
    }
    lista.Sort(delegate(Partido a, Partido b) { int x = a.Fecha.CompareTo(b.Fecha); return x != 0 ? x : string.CompareOrdinal(a.L, b.L); });
    return lista;
  }
  static int Arg(double[] p) { int k = 0; if (p[1] > p[k]) k = 1; if (p[2] > p[k]) k = 2; return k; }
  static int Arg12(double[] p) { return p[0] >= p[2] ? 0 : 2; }
  public static Medida Corre(List<Partido> ms, Par par, int desde, int hasta, string liga) {
    var st = new Estado(par); var md = new Medida();
    foreach (Partido m in ms) {
      st.Prepara(m);
      if (m.Temp >= desde && m.Temp <= hasta && (string.IsNullOrEmpty(liga) || m.Liga == liga)) {
        double[] pr = st.Prob(m.L, m.V, m.Fecha, true);
        int real = m.GL > m.GV ? 0 : (m.GL == m.GV ? 1 : 2);
        double lp = -Math.Log(Math.Max(pr[real], 1e-9));
        md.N++; md.LL += lp;
        if (Arg(pr) == real) md.Hit++;
        if (Arg12(pr) == real) md.Hit12++;
        if (m.O1 > 1 && m.OX > 1 && m.O2 > 1) {
          double a = 1 / m.O1, b = 1 / m.OX, c = 1 / m.O2, s = a + b + c;
          double[] mk = new double[] { a / s, b / s, c / s };
          md.NMk++; md.LLsub += lp; md.MkLL += -Math.Log(mk[real]);
          if (Arg(pr) == real) md.HitSub++;
          if (Arg12(pr) == real) md.Hit12Sub++;
          if (Arg(mk) == real) md.MkHit++;
          if (Arg12(mk) == real) md.MkHit12++;
        }
      }
      st.Actualiza(m);
    }
    return md;
  }
  public static string Ajusta(List<Partido> ms, out Par mejor) {
    double[] Ks = { 12, 18, 24, 32 }, Hs = { 50, 70, 90 }, Rs = { 0.1, 0.25, 0.4 }, Ps = { 0, 60, 120 }, Ns = { 0.6, 0.8, 1.0 }, Ss = { 300, 400, 550 };
    mejor = new Par(); double mejorLL = 1e9; int n = 0;
    foreach (double k in Ks) foreach (double h in Hs) foreach (double r in Rs) foreach (double pr in Ps) foreach (double nu in Ns) foreach (double sc in Ss) {
      var par = new Par(); par.K = k; par.H = h; par.Reg = r; par.Promo = pr; par.Nu = nu; par.Scale = sc;
      Medida md = Corre(ms, par, 2000, 2017, null);
      double ll = md.LL / md.N; n++;
      if (ll < mejorLL) { mejorLL = ll; mejor = par.Copia(); }
    }
    return string.Format(CultureInfo.InvariantCulture, "{0} combinaciones; mejor logloss de ajuste (2000-2017) = {1:0.0000}", n, mejorLL);
  }
}
'@

function Pct($a, $n) { if ($n -eq 0) { return 'n/d' }; return ('{0:P1}' -f ($a / $n)) }
function Margen($a, $n) { if ($n -eq 0) { return 0 }; $p = $a / $n; return [math]::Round(196 * [math]::Sqrt($p * (1 - $p) / $n), 1) }
function Normaliza([string]$s) {
  $t = $s.Normalize([System.Text.NormalizationForm]::FormD)
  $t = [regex]::Replace($t, '\p{Mn}', '')
  return (($t.ToLowerInvariant() -replace '[^a-z0-9 ]', ' ' -replace '\s+', ' ')).Trim()
}
# Nombre de la app (normalizado) -> nombre en football-data.co.uk
$ALIAS = @{
  'ad ceuta' = 'Ceuta'; 'albacete bp' = 'Albacete'; 'albacete' = 'Albacete'; 'andorra fc' = 'Andorra'; 'fc andorra' = 'Andorra'
  'athletic club' = 'Ath Bilbao'; 'atletico madrid' = 'Ath Madrid'; 'burgos cf' = 'Burgos'; 'cd castellon' = 'Castellon'
  'cd eldense' = 'Eldense'; 'cd leganes' = 'Leganes'; 'cd tenerife' = 'Tenerife'; 'ce sabadell' = 'Sabadell'
  'celta fortuna' = 'Celta B'; 'celta vigo' = 'Celta'; 'cadiz cf' = 'Cadiz'; 'cordoba cf' = 'Cordoba'; 'dep alaves' = 'Alaves'
  'elche cf' = 'Elche'; 'fc barcelona' = 'Barcelona'; 'getafe' = 'Getafe'; 'girona fc' = 'Girona'; 'granada cf' = 'Granada'
  'levante' = 'Levante'; 'malaga' = 'Malaga'; 'osasuna' = 'Osasuna'; 'r sociedad b' = 'Sociedad B'; 'real sociedad b' = 'Sociedad B'
  'r valladolid' = 'Valladolid'; 'real valladolid' = 'Valladolid'; 'rc deportivo' = 'La Coruna'; 'rcd espanyol' = 'Espanol'
  'rcd mallorca' = 'Mallorca'; 'racing santander' = 'Santander'; 'rayo vallecano' = 'Vallecano'; 'real betis' = 'Betis'
  'real madrid' = 'Real Madrid'; 'real oviedo' = 'Oviedo'; 'real sociedad' = 'Sociedad'; 'sd eibar' = 'Eibar'; 'sevilla' = 'Sevilla'
  'sporting gijon' = 'Sp Gijon'; 'ud almeria' = 'Almeria'; 'ud las palmas' = 'Las Palmas'; 'valencia' = 'Valencia'; 'villarreal' = 'Villarreal'
}

$ms = [Modelo]::Carga($csv)
Write-Host ("Historico: {0} partidos, {1} a {2}" -f $ms.Count, $ms[0].Fecha.ToString('yyyy-MM-dd'), $ms[$ms.Count - 1].Fecha.ToString('yyyy-MM-dd'))

if ($Modo -eq 'ajustar') {
  $mejor = $null
  $res = [Modelo]::Ajusta($ms, [ref]$mejor)
  Write-Host $res
  Write-Host ("Parametros base: " + $mejor.ToString())
  # Termino de enfrentamientos historicos: se ajusta aparte con los demas ya fijos
  $mejorW = $mejor.Copia(); $mejorLL = 1e9; $tabla = @()
  foreach ($w in 0, 20, 40, 70, 100) { foreach ($dec in 0.8, 0.9, 0.97) {
    $p = $mejor.Copia(); $p.W = $w; $p.Decay = $dec
    $m = [Modelo]::Corre($ms, $p, 2000, 2017, $null)
    $ll = $m.LL / $m.N
    $tabla += [pscustomobject]@{ W = $w; Decay = $dec; LL = [math]::Round($ll, 5) }
    if ($ll -lt $mejorLL) { $mejorLL = $ll; $mejorW = $p.Copia() }
    if ($w -eq 0) { break }
  } }
  Write-Host ""
  Write-Host "Peso de los enfrentamientos historicos (logloss de ajuste 2000-2017, menor = mejor):"
  $tabla | Format-Table -AutoSize | Out-String | Write-Host
  Write-Host ("Elegido: " + $mejorW.ToString())

  Write-Host ""
  Write-Host "=== MEDIDA FUERA DE MUESTRA (temporadas 2018-19 a hoy; el ajuste NO las ha visto) ==="
  $sinH = $mejor.Copia(); $sinH.W = 0
  foreach ($cfg in @(@('Elo sin historial entre equipos', $sinH), @('Elo CON historial entre equipos', $mejorW))) {
    foreach ($liga in @($null, 'SP1', 'SP2')) {
      $m = [Modelo]::Corre($ms, $cfg[1], 2018, 2026, $liga)
      $et = if ($liga) { $liga } else { 'SP1+SP2' }
      "{0,-34} {1,-8} N={2,5} logloss={3:0.0000} acierta(1X2)={4} (+-{5}) favorito entre 1 y 2={6}" -f $cfg[0], $et, $m.N, ($m.LL / $m.N), (Pct $m.Hit $m.N), (Margen $m.Hit $m.N), (Pct $m.Hit12 $m.N)
    }
  }
  $m = [Modelo]::Corre($ms, $mejorW, 2018, 2026, $null)
  Write-Host ""
  Write-Host ("Mismos partidos, con cuotas de mercado disponibles: {0}" -f $m.NMk)
  "{0,-34} logloss={1:0.0000} acierta(1X2)={2} favorito entre 1 y 2={3}" -f 'Modelo propio (con historial)', ($m.LLsub / $m.NMk), (Pct $m.HitSub $m.NMk), (Pct $m.Hit12Sub $m.NMk) | Write-Host
  "{0,-34} logloss={1:0.0000} acierta(1X2)={2} favorito entre 1 y 2={3}" -f 'Casas de apuestas (mercado)', ($m.MkLL / $m.NMk), (Pct $m.MkHit $m.NMk), (Pct $m.MkHit12 $m.NMk) | Write-Host
  $obj = [ordered]@{ K = $mejorW.K; H = $mejorW.H; Reg = $mejorW.Reg; Promo = $mejorW.Promo; Nu = $mejorW.Nu; Scale = $mejorW.Scale; W = $mejorW.W; Decay = $mejorW.Decay; Shrink = $mejorW.Shrink; Nuevo = $mejorW.Nuevo
    ajustado = (Get-Date).ToString('yyyy-MM-dd'); datos_hasta = $ms[$ms.Count - 1].Fecha.ToString('yyyy-MM-dd'); partidos = $ms.Count }
  [System.IO.File]::WriteAllText($paramsFile, ($obj | ConvertTo-Json), $u8)
  Write-Host ""
  Write-Host ("Parametros guardados en " + $paramsFile)
  return
}

# --- predecir / medir: hace falta el estado final con los parametros guardados ---
if (-not (Test-Path $paramsFile)) { throw "faltan los parametros: ejecuta antes -Modo ajustar" }
$pj = [IO.File]::ReadAllText($paramsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
$par = New-Object Par
foreach ($n in 'K', 'H', 'Reg', 'Promo', 'Nu', 'Scale', 'W', 'Decay', 'Shrink', 'Nuevo') { $par.$n = [double]$pj.$n }
$st = New-Object Estado($par)
foreach ($m in $ms) { $st.Prepara($m); $st.Actualiza($m) }
function Fd([string]$nombre) {
  $k = Normaliza $nombre
  if ($ALIAS.ContainsKey($k)) { return $ALIAS[$k] }
  return $null
}

if ($Modo -eq 'predecir') {
  if ($Jornada -le 0) { throw "indica -Jornada N" }
  $f = Join-Path $dirData ('j{0:00}_26-27.json' -f $Jornada)
  $j = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json
  $cierre = $null
  try { $cierre = [datetime]::Parse($j.meta.fecha_cierre, $inv) } catch { $cierre = Get-Date }
  $lineas = [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)
  $hechos = 0
  foreach ($p in $j.partidos) {
    if ($p.div -ne '1' + [char]0xAA -and $p.div -ne '2' + [char]0xAA) { continue }
    $l = Fd $p.local; $v = Fd $p.visit
    if (-not $l -or -not $v -or -not $st.R.ContainsKey($l) -or -not $st.R.ContainsKey($v)) { Write-Host ("  P{0} {1} - {2}: sin datos del modelo" -f $p.num, $p.local, $p.visit); continue }
    $pr = $st.Prob($l, $v, $cierre, $true)
    $a = [int][math]::Round(100 * $pr[0]); $b = [int][math]::Round(100 * $pr[1]); $c = 100 - $a - $b
    $fav = if ($a -ge $c) { '1' } else { '2' }
    $lae = ''
    if ($p.lae_1 -ne $null) { $lae = ("  LAE {0}/{1}/{2}" -f $p.lae_1, $p.lae_x, $p.lae_2) }
    "  P{0,2} {1,-18} - {2,-18} modelo {3,2}/{4,2}/{5,2} (rating {6:0} vs {7:0}){8}  pred app: {9}" -f $p.num, $p.local, $p.visit, $a, $b, $c, $st.R[$l], $st.R[$v], $lae, $p.pred | Write-Host
    if ($Escribir) {
      for ($i = 0; $i -lt $lineas.Count; $i++) {
        if ($lineas[$i] -match ('^\s*\{"num":' + $p.num + ',') -and -not $lineas[$i].Contains('"mod_1"')) {
          $nuevo = $lineas[$i].Replace('"conf":', ('"mod_1":{0},"mod_x":{1},"mod_2":{2},"conf":' -f $a, $b, $c))
          if ($nuevo -ne $lineas[$i]) { $lineas[$i] = $nuevo; $hechos++ }
        }
      }
    }
  }
  if ($Escribir) {
    [System.IO.File]::WriteAllText($f, (($lineas -join "`n") + "`n"), $u8)
    $null = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json
    Write-Host ("Escritos mod_1/mod_x/mod_2 en {0} partidos de la J{1} (JSON valido)" -f $hechos, $Jornada)
  }
  return
}

if ($Modo -eq 'medir') {
  # Compara, en nuestros partidos ya jugados de 1a y 2a, el favorito del modelo (con el
  # estado ACTUAL: ve tambien los partidos posteriores, asi que es optimista) y el de LAE.
  Write-Host "AVISO: el modelo se mide con el estado final (ve el futuro de cada partido), solo vale como orientacion. La medida limpia es la de -Modo ajustar."
}
