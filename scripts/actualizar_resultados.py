#!/usr/bin/env python3
"""Actualiza resultados de la Superdivisión y la División de Honor, masculinas (M) y femeninas (F).

Lee las actas de la RFETM, valida cada partido (sets, totales, marcador acumulado y
marcador final) y genera SQL. Con --aplicar lo escribe en Supabase.

  python3 scripts/actualizar_resultados.py --jornadas 9                    # solo genera salida/actualizar.sql
  python3 scripts/actualizar_resultados.py --jornadas 9 10 --aplicar       # además escribe en Supabase
  python3 scripts/actualizar_resultados.py --categoria H --jornadas 1 2 3  # solo División de Honor

Las jornadas que se piden son las DEL JUEGO (semanas, ver FIN). Un partido cuenta en la jornada del juego
en que se disputa; las jornadas de cada liga (J10 de Honor, J10 de Superdivisión...) no coinciden con ellas.
- Superdivisión: las actas se localizan por número (5 por jornada) y las fechas salen de datos/datos.js.
- División de Honor: el calendario (fechas, equipos y enlace al acta) se lee de la página de resultados de cada grupo.

Para --aplicar hacen falta las variables SUPABASE_URL y SUPABASE_SERVICE_KEY (clave service_role,
NUNCA en el repositorio). Solo usa la librería estándar de Python.

Un partido que no supera la validación se omite y se lista en el informe; el resto se procesa.
Si el formato HTML de las actas no se reconoce, usa --guardar-html DIR y revisa el HTML guardado.
"""
import argparse, collections, datetime, html, html.parser, json, os, re, sys, time, unicodedata, urllib.request

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIGAS = {"M": {"base": 31913}, "F": {"base": 32003}}   # id del primer acta de la jornada 1; 5 actas por jornada
# Último día (incluido) de cada jornada del juego. Debe coincidir con jornadas.fin de supabase/19_semanas.sql.
# Hasta la J7 son las jornadas antiguas. Desde la J8 cada jornada es una semana (lunes a domingo): fin = domingo.
JUEGO_DESDE = 8
FIN = [(1, "2026-10-11"), (2, "2026-10-25"), (3, "2026-10-31"), (4, "2026-11-01"), (5, "2026-11-15"), (6, "2026-11-22"), (7, "2026-12-13")]
FIN += [(JUEGO_DESDE + k, (datetime.date(2026, 12, 20) + datetime.timedelta(days=7 * k)).isoformat()) for k in range(28)]   # J8 .. J35

def fuera_de_franja(fecha, sem):
    """Desde la jornada 8 solo puntúan los partidos de viernes a domingo. Los de lunes a jueves (aplazados o sueltos)
    no dan puntos, pero sí cuentan en las estadísticas del jugador (columnas jug_ap / gan_ap de resultados)."""
    return sem >= JUEGO_DESDE and datetime.date.fromisoformat(fecha).weekday() < 4
URL_ACTA = "https://clubs.rfetm.es/ligas/partido/{id}/imprimir/acta"
ORDEN = ["AY", "BX", "CZ", "AX", "CY", "BZ"]
PARTICULAS = {"de", "da", "del", "las", "los", "la", "do", "dos", "di"}


def cargar_datos():
    t = open(os.path.join(RAIZ, "datos", "datos.js"), encoding="utf-8").read()
    return json.loads(t[t.index("=") + 1:].strip().rstrip(";"))


def slug(n):
    n = unicodedata.normalize("NFD", n).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", n).strip("-")


def norm(t):
    t = re.sub(r"[´`’']", " ", t)
    return re.sub(r"[^a-z0-9 ]+", " ", unicodedata.normalize("NFD", t).encode("ascii", "ignore").decode().lower())


def equipo_por_nombre(nombre, cands, eqs):
    """Equipo de cands que mejor encaja con el nombre de la página: cuenta las palabras distintivas del equipo (las raras pesan más)
    que aparecen en el nombre. Devuelve (id, puntuación 0-1) o (None, 0)."""
    pal = lambda x: {w for w in norm(x).split() if len(w) > 2}
    toks = {e: pal(eqs[e]["nombre"]) for e in cands}
    df = collections.Counter(w for t in toks.values() for w in t)
    n = len(cands); peso = lambda w: 1 + (n / df[w]) if df[w] else 1
    t = pal(nombre); mejor = (None, 0.0)
    for e, ws in toks.items():
        if not ws: continue
        sc = sum(peso(w) for w in ws & t) / sum(peso(w) for w in ws)
        if sc > mejor[1] + 1e-9: mejor = (e, sc)
    return mejor if mejor[1] >= 0.5 else (None, 0.0)


# ---------------- descarga ----------------
def pdf_a_texto(datos):
    import subprocess, tempfile
    with tempfile.NamedTemporaryFile(suffix=".pdf") as f:
        f.write(datos); f.flush()
        return subprocess.run(["pdftotext", "-layout", f.name, "-"], capture_output=True, check=True).stdout.decode("utf-8", "replace")


def descargar(i, cache):
    """Devuelve el texto del acta (la RFETM la sirve en PDF). Guarda el PDF y el texto en la caché."""
    f = os.path.join(cache, f"{i}.txt") if cache else None
    if f and os.path.exists(f):
        return open(f, encoding="utf-8").read()
    req = urllib.request.Request(URL_ACTA.format(id=i), headers={"User-Agent": "Mozilla/5.0 (fantasy-superdivision)"})
    with urllib.request.urlopen(req, timeout=30) as r:
        datos = r.read()
    txt = pdf_a_texto(datos) if datos[:4] == b"%PDF" else datos.decode("utf-8", "replace")
    if f:
        os.makedirs(cache, exist_ok=True)
        if datos[:4] == b"%PDF": open(os.path.join(cache, f"{i}.pdf"), "wb").write(datos)
        open(f, "w", encoding="utf-8").write(txt)
    time.sleep(1)
    return txt


# ---------------- lectura del acta ----------------
class Filas(html.parser.HTMLParser):
    def __init__(s):
        super().__init__(); s.filas = []; s.fila = None; s.celda = None; s.texto = []
    def handle_starttag(s, t, a):
        if t == "tr": s.fila = []
        elif t in ("td", "th") and s.fila is not None: s.celda = []
    def handle_endtag(s, t):
        if t in ("td", "th") and s.fila is not None and s.celda is not None:
            s.fila.append(" ".join("".join(s.celda).split())); s.celda = None
        elif t == "tr" and s.fila is not None:
            s.filas.append(s.fila); s.fila = None
    def handle_data(s, d):
        s.texto.append(d)
        if s.celda is not None: s.celda.append(d)


def leer_acta(txt):
    """Devuelve (texto_plano, [ {par, na, nx, tok} ])."""
    if "<tr" not in txt.lower():
        return leer_acta_texto(txt)
    p = Filas(); p.feed(txt)
    texto = " ".join(" ".join(p.texto).split())
    juegos = []
    for fila in p.filas:
        c = [x for x in fila if x != ""]
        par = None
        for k, x in enumerate(c[:3]):
            q = re.sub(r"[^A-Za-z]", "", x).upper()
            if re.fullmatch(r"[ABC][XYZ]", q): par = q; resto = c[k + 1:]; break
        if not par: continue
        nombres = [x for x in resto if re.search(r"[A-Za-zÀ-ÿ]{2}", x)][:2]
        if len(nombres) < 2: continue
        i = resto.index(nombres[1]) + 1
        tok = [int(n) for x in resto[i:] for n in re.findall(r"\d+", x)]
        juegos.append({"par": par, "na": nombres[0].strip(), "nx": nombres[1].strip(), "tok": tok})
    return texto, juegos


class Juegos(list):
    abc = xyz = None   # nombres de los equipos de cada lado, tal como figuran en el acta


def leer_acta_texto(txt):
    """Texto del PDF oficial: cabecera 'ABC <equipo> XYZ <equipo>' y una línea por partido individual."""
    juegos = Juegos()
    m = re.search(r"ABC\s+(.+?)\s{2,}XYZ\s+(.+?)\s{2,}J1", txt)
    if m: juegos.abc, juegos.xyz = m.group(1).strip(), m.group(2).strip()
    for ln in txt.splitlines():
        m = re.match(r"^\s*([ABC])\s+(.+?)\s*\((\d+)\)\s+([XYZ])\s+(.+?)\s*\((\d+)\)\s+(.*)$", ln)
        if not m: continue
        tok = [int(n) for n in re.findall(r"\d+", m.group(7))]
        limpio = lambda n: re.sub(r"\s+,", ",", " ".join(n.split()))
        juegos.append({"par": m.group(1) + m.group(4), "na": limpio(m.group(2)), "nx": limpio(m.group(5)), "tok": tok})
    return " ".join(txt.split()), juegos


def id_equipo(nombre, candidatos, equipos):
    t = set(w for w in norm(nombre).split() if len(w) > 2)
    mejor = max(candidatos, key=lambda e: len(t & set(w for w in norm(equipos[e]["nombre"]).split() if len(w) > 2)) / max(1, len(t | set(w for w in norm(equipos[e]["nombre"]).split() if len(w) > 2))))
    inter = t & set(w for w in norm(equipos[mejor]["nombre"]).split() if len(w) > 2)
    return mejor if inter else None


def set_ok(a, b):
    w, l = max(a, b), min(a, b)
    return w >= 11 and w - l >= 2 and (w == 11 or w - l == 2)


AVISOS = []   # avisos de validar() para el informe


def validar(juegos, completo=False):
    """Devuelve (lista de errores, juegos con ganador, marcador A-X)."""
    err, ra, rx, out = [], 0, 0, []
    if not juegos: return ["sin partidos individuales (¿no jugado?)"], [], (0, 0)
    for n, g in enumerate(juegos):
        t = g["tok"]
        if n >= 6 or g["par"] != ORDEN[n]: err.append(f"G{n+1} orden {g['par']}")
        eg, ganaA = [], None
        if len(t) % 2: eg.append(f"G{n+1} valores impares")
        else:
            pr = [(t[i], t[i + 1]) for i in range(0, len(t), 2)]
            sets, tot, run = pr[:-2], pr[-2], pr[-1]
            if not 3 <= len(sets) <= 5 or not all(set_ok(*s) for s in sets): eg.append(f"G{n+1} sets {sets}")
            else:
                wa = sum(1 for s in sets if s[0] > s[1]); wx = len(sets) - wa
                # A veces el texto del PDF pierde un set (p. ej. 1-3 con solo 3 sets leídos): si falta exactamente uno y el resto cuadra, se da por bueno el total del acta.
                falta1 = wa <= tot[0] and wx <= tot[1] and (tot[0] - wa) + (tot[1] - wx) == 1 and len(sets) == sum(tot) - 1 and min(tot) < 3
                if ((wa, wx) != tot and not falta1) or max(tot) != 3 or min(tot) == 3: eg.append(f"G{n+1} total sets {tot}")
                else:
                    ganaA = tot[0] > tot[1]
                    if run != (ra + ganaA, rx + (not ganaA)): eg.append(f"G{n+1} acumulado {run} != {(ra + ganaA, rx + (not ganaA))}")
        if eg and len(t) >= 2:
            # Línea ilegible: el ganador se deduce del marcador acumulado, que sube exactamente en uno.
            r_ = (t[-2], t[-1])
            if r_ == (ra + 1, rx) or r_ == (ra, rx + 1):
                AVISOS.append(f"G{n+1} ilegible ({'; '.join(eg)}): ganador deducido del marcador acumulado {r_}")
                eg, ganaA = [], r_ == (ra + 1, rx)
        err += eg
        if ganaA is None: continue
        ra, rx = ra + ganaA, rx + (not ganaA)
        if max(ra, rx) == 4 and not completo and n != len(juegos) - 1: err.append(f"G{n+1} sigue tras llegar a 4")
        out.append((g, ganaA))
    if (max(ra, rx) < 4 or completo) and len(juegos) != 6: err.append(f"termina en {ra}-{rx} con {len(juegos)} juegos")
    return err, out, (ra, rx)


# ---------------- nombres ----------------
def bonito(n):
    if "," in n:
        a, b = [s.strip() for s in n.split(",", 1)]; n = b + " " + a
    res = []
    for i, w in enumerate(n.split(" ")):
        res.append("-".join(p.lower() if (p.lower() in PARTICULAS and i > 0) else p[:1].upper() + p[1:].lower() for p in w.split("-")))
    return " ".join(res)


def resolver(nombre, equipo, completos):
    if "," in nombre: return nombre
    c = [f for f in completos[equipo] if f.split(",")[0].strip() == nombre or f.split(",")[0].strip().startswith(nombre + " ")]
    return c[0] if len(c) == 1 else nombre


def buscar_conocido(nombre, e1, e2, jug):
    """Jugador ya existente de e1/e2 que encaja con el nombre del acta (por apellido)."""
    ap = slug(nombre.split(",")[0])
    c = [p for p in jug.values() if p["equipo"] in (e1, e2) and (p["id"] == slug(bonito(nombre)) or ap and (ap in p["id"].split("-") or p["id"].startswith(ap)))]
    return c[0]["id"] if len(c) == 1 else None


# ---------------- equipos de un acta ----------------
def equipos_del_acta(texto, fixtures, equipos):
    """Elige, entre los partidos de la jornada, el que mejor encaja con el texto del acta."""
    t = norm(texto); mejor = None
    for (loc, vis) in fixtures:
        def pts(e):
            pal = [w for w in norm(equipos[e]["nombre"]).split() if len(w) > 3]
            return sum(1 for w in pal if w in t) / max(1, len(pal))
        s = pts(loc) + pts(vis)
        if mejor is None or s > mejor[0]: mejor = (s, loc, vis)
    if mejor and mejor[0] >= 0.8: return mejor[1], mejor[2]
    return None


def semana_de(f):
    """Jornada del juego (semana) en la que cuenta un partido jugado en la fecha f (AAAA-MM-DD)."""
    for n, fin in FIN:
        if f <= fin: return n
    return FIN[-1][0]


def cargar_honor():
    return json.load(open(os.path.join(RAIZ, "datos", "honor.json"), encoding="utf-8"))["grupos"]


def descargar_pagina(url, cache, nombre):
    """Descarga la página de resultados (3 intentos, 90 s cada uno). Si no hay forma, usa datos/paginas/<nombre> si existe."""
    local = os.path.join(RAIZ, "datos", "paginas", nombre)
    ultimo = None
    for intento in range(3):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36",
                                                       "Accept": "text/html,*/*", "Accept-Language": "es-ES,es;q=0.9"})
            with urllib.request.urlopen(req, timeout=90) as r:
                txt = r.read().decode("utf-8", "replace")
            break
        except Exception as e:
            ultimo = e; time.sleep(5 * (intento + 1))
    else:
        if os.path.exists(local):
            print(f"aviso: {nombre} no se pudo descargar ({ultimo}); se usa la copia de datos/paginas/")
            return open(local, encoding="utf-8").read()
        raise ultimo
    if cache:
        os.makedirs(cache, exist_ok=True)
        open(os.path.join(cache, nombre), "w", encoding="utf-8").write(txt)
    time.sleep(1)
    return txt


def texto_pagina(h):
    """Página de resultados -> texto plano; cada enlace al acta queda como @@ACTA<id>@@."""
    h = re.sub(r"(?is)<(script|style)\b.*?</\1>", " ", h)
    h = re.sub(r'(?is)<a\b[^>]*href=["\'][^"\']*partido/(\d+)/imprimir/acta[^"\']*["\'][^>]*>.*?</a>', r" @@ACTA\1@@ ", h)
    h = re.sub(r"(?s)<[^>]+>", " ", h)
    return " ".join(html.unescape(h).split())


RE_ANCLA = re.compile(r"(\d{2})/(\d{2})/(\d{4})\s+(\d{1,2}:\d{2})\s")
RE_JORNADA = re.compile(r"Jornada\s+(\d+)")


def leer_calendario(pagina, cands, eqs):
    """Devuelve ([partidos], [avisos]). Cada partido: nominal (jornada de su liga), fecha, loc, vis, gl, gv, acta."""
    t = texto_pagina(pagina)
    cabeceras = [(m.start(), int(m.group(1))) for m in RE_JORNADA.finditer(t)]
    anclas = list(RE_ANCLA.finditer(t))
    res, avisos = [], []
    for k, m in enumerate(anclas):
        fin = anclas[k + 1].start() if k + 1 < len(anclas) else len(t)
        seg = t[m.end():fin]
        seg = re.split(r"\s(?:Lugar|Árbitro|Arbitro|CAMBIO)\b|\s[Nn]ota\b|\s\(nota|\sJornada\s+\d+", seg)[0]
        am = re.search(r"@@ACTA(\d+)@@", seg)
        acta = int(am.group(1)) if am else None
        seg = re.sub(r"@@ACTA\d+@@", " ", seg).strip()
        pm = re.match(r"^(.+?)\s+(\d+)(?:\s*[-–:]\s*|\s+)(\d+)\s+(\D.*)$", seg)
        gl = gv = None
        if pm:
            a_, gl, gv, b_ = pm.group(1), int(pm.group(2)), int(pm.group(3)), pm.group(4)
        else:
            a_ = b_ = None; mejor = 0
            for h_ in re.finditer(r"\s[-–]\s", seg):
                x, y = seg[:h_.start()], seg[h_.end():]
                (ex, sx), (ey, sy) = equipo_por_nombre(x, cands, eqs), equipo_por_nombre(y, cands, eqs)
                if ex and ey and ex != ey and sx + sy > mejor: a_, b_, mejor = x, y, sx + sy
        if not a_:
            avisos.append("no entiendo la fila: " + m.group(0) + seg[:80]); continue
        loc, vis = equipo_por_nombre(a_.strip(), cands, eqs)[0], equipo_por_nombre(b_.strip(), cands, eqs)[0]
        if not loc or not vis or loc == vis:
            avisos.append(f"equipo no reconocido en: {a_!r} / {b_!r}"); continue
        nom = next((n for pos, n in reversed(cabeceras) if pos < m.start()), 0)
        res.append({"nom": nom, "fecha": f"{m.group(3)}-{m.group(2)}-{m.group(1)}", "loc": loc, "vis": vis, "gl": gl, "gv": gv, "acta": acta})
    return res, avisos


def cargar_remoto():
    """Jugadores que ya están en Supabase (si hay claves), para no volver a crearlos con otro nombre."""
    url, key = os.environ.get("SUPABASE_URL"), os.environ.get("SUPABASE_SERVICE_KEY")
    if not url or not key: return []
    try:
        rq = urllib.request.Request(f"{url}/rest/v1/jugadores?select=id,nombre,equipo_id&limit=5000", headers={"apikey": key, "Authorization": "Bearer " + key})
        return [{"id": r["id"], "nombre": r["nombre"], "equipo": r["equipo_id"]} for r in json.load(urllib.request.urlopen(rq, timeout=30))]
    except Exception as e:
        print("aviso: no se pudieron leer los jugadores de Supabase:", e); return []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--liga", nargs="+", default=["M", "F"], choices=["M", "F"], help="sexo: M masculino, F femenino")
    ap.add_argument("--categoria", nargs="+", default=["S", "H"], choices=["S", "H"], help="S Superdivisión, H División de Honor")
    ap.add_argument("--jornadas", nargs="+", type=int, help="jornadas DEL JUEGO a procesar (por defecto, la semana actual y la anterior)")
    ap.add_argument("--aplicar", action="store_true", help="escribe en Supabase")
    ap.add_argument("--guardar-html", metavar="DIR", help="guarda/reutiliza el HTML descargado")
    ap.add_argument("--salida", default=os.path.join(RAIZ, "salida"))
    a = ap.parse_args()
    D = cargar_datos(); eqs = {e["id"]: dict(e) for e in D["equipos"]}
    jug = {p["id"]: p for p in D["jugadores"]}
    for p in cargar_remoto(): jug.setdefault(p["id"], p)
    honor = cargar_honor()
    for g in honor:
        for e in g["equipos"]: eqs[e["id"]] = {"id": e["id"], "corto": e["corto"], "nombre": e["nombre"], "liga": g["sexo"], "categoria": "H"}
    sem_hoy = semana_de(datetime.date.today().isoformat())
    jornadas = set(a.jornadas or [max(1, sem_hoy - 1), sem_hoy])
    informe, partidos_ok, jugadores_nuevos, res, res_ap = [], {}, {}, collections.defaultdict(dict), collections.defaultdict(dict)
    nombres_completos = collections.defaultdict(set)
    brutos, trabajos, honor_filas = [], [], []
    # --- Superdivisión: las actas se localizan por número (5 por jornada de su liga) ---
    if "S" in a.categoria:
        for liga in a.liga:
            sup = [m for m in D["partidos"] if eqs[m[2]].get("liga", "M") == liga]
            for jn in sorted({m[0] for m in sup}):
                fxs = [m for m in sup if m[0] == jn]
                sems = {(m[2], m[3]): (jn if jn < 8 else semana_de(m[1])) for m in fxs}
                if not (set(sems.values()) & jornadas): continue
                for k in range(5):
                    trabajos.append({"id": LIGAS[liga]["base"] + (jn - 1) * 5 + k, "etq": f"J{jn} {liga}", "fx": list(sems), "sems": sems, "nom": jn, "liga": liga,
                                     "fechas": {(m[2], m[3]): m[1] for m in fxs}})
    # --- División de Honor: el calendario sale de la página de cada grupo ---
    if "H" in a.categoria:
        for g in honor:
            if g["sexo"] not in a.liga: continue
            cands = [e["id"] for e in g["equipos"]]
            try: pagina = descargar_pagina(g["url"], a.guardar_html, f"pagina_{g['id']}.html")
            except Exception as e: informe.append(f"[{g['id']}] no se pudo descargar la página ({e})"); continue
            fixt, avisos = leer_calendario(pagina, cands, eqs)
            informe += [f"[{g['id']}] aviso: {x}" for x in avisos[:10]]
            vistos = {x for f in fixt for x in (f["loc"], f["vis"])}
            if not fixt or len(vistos) < len(cands) - 1:
                informe.append(f"[{g['id']}] OMITIDO: la página no se reconoce ({len(fixt)} partidos, {len(vistos)} de {len(cands)} equipos). Revisa el HTML guardado.")
                continue
            for f in fixt:
                sem = semana_de(f["fecha"])
                honor_filas.append({"jornada": f["nom"], "fecha": f["fecha"], "local": f["loc"], "visitante": f["vis"],
                                    "goles_local": f["gl"], "goles_visitante": f["gv"], "semana": sem})
                if f["acta"] and sem in jornadas and f["gl"] is not None:
                    trabajos.append({"id": f["acta"], "etq": f"{g['id']} J{f['nom']}", "fx": [(f["loc"], f["vis"])], "sems": {(f["loc"], f["vis"]): sem},
                                     "nom": f["nom"], "liga": g["sexo"], "oficial": (f["gl"], f["gv"]), "fechas": {(f["loc"], f["vis"]): f["fecha"]}})
    for t in trabajos:
        i, j, liga, etq = t["id"], t["nom"], t["liga"], t["etq"]
        try: txt = descargar(i, a.guardar_html)
        except Exception as e: informe.append(f"[{i}] {etq}: no se pudo descargar ({e})"); continue
        texto, juegos = leer_acta(txt)
        err, out, (ra, rx) = validar(juegos, completo=bool(t.get("oficial")))
        informe += [f"[{i}] {etq}: aviso: {x}" for x in AVISOS]; AVISOS.clear()
        if err:
            informe.append(f"[{i}] {etq}: OMITIDO: " + "; ".join(err))
            informe += ["      " + g["par"] + " " + g["na"] + " / " + g["nx"] + " " + " ".join(map(str, g["tok"])) for g in juegos[:7]]
            continue
        fx = t["fx"]
        par = None
        if getattr(juegos, "abc", None):
            cands = sorted({e for pr in fx for e in pr})
            eA_, eX_ = equipo_por_nombre(juegos.abc, cands, eqs)[0], equipo_por_nombre(juegos.xyz, cands, eqs)[0]
            par = next(((l_, v_) for l_, v_ in fx if {l_, v_} == {eA_, eX_}), None)
            if par: a_lado = eA_ == par[0]
        else:
            par = equipos_del_acta(texto, fx, eqs); a_lado = None
        if not par: informe.append(f"[{i}] {etq}: OMITIDO: no reconozco los equipos del acta"); continue
        loc, vis = par
        sem = t["sems"][par]
        if sem not in jornadas: continue
        # orientación: ¿el lado A es el local? Si el marcador es 3-3 se asume por orden de aparición.
        if a_lado is not None:
            a_local = a_lado
        elif ra != rx:
            oficial = next((m for m in D["partidos"] if m[0] == j and m[2] == loc and m[4] is not None), None)
            a_local = (ra, rx) == (oficial[4], oficial[5]) if oficial else texto.lower().find(norm(eqs[loc]["nombre"]).split()[0]) <= texto.lower().find(norm(eqs[vis]["nombre"]).split()[0])
        else:
            votos = 0
            for g, _ in out:
                for lado, key in ((0, "na"), (1, "nx")):
                    pid = buscar_conocido(g[key], loc, vis, jug)
                    if pid: votos += (1 if jug[pid]["equipo"] == loc else -1) * (1 if lado == 0 else -1)
            a_local = votos > 0 if votos else True
            if votos == 0: informe.append(f"[{i}] {etq}: aviso: empate, se asume que el lado A es {eqs[loc]['corto']}; revisa si algún jugador aparece en el equipo contrario")
        gl, gv = (ra, rx) if a_local else (rx, ra)
        if t.get("oficial") and not (( gl, gv) == t["oficial"] or ((gl, gv) == (3, 3) and sorted(t["oficial"]) == [3, 4])):
            informe.append(f"[{i}] {etq}: OMITIDO: el acta da {gl}-{gv} y la página {t['oficial'][0]}-{t['oficial'][1]}"); continue
        eA, eX = (loc, vis) if a_local else (vis, loc)
        brutos.append((i, j, sem, loc, vis, eA, eX, out, (gl, gv), t["fechas"][par]))
        for g, _ in out:
            for eq_, key in ((eA, "na"), (eX, "nx")):
                if "," in g[key]: nombres_completos[eq_].add(g[key])
    # dentro de una jornada del juego, en orden cronológico (para la racha)
    brutos.sort(key=lambda b: (b[2], b[1], b[0]))
    fuera = 0
    for i, j, sem, loc, vis, eA, eX, out, (gl, gv), fecha in brutos:
        partidos_ok[(j, loc)] = (vis, gl, gv)
        ap = fuera_de_franja(fecha, sem)
        if ap:
            fuera += 1
            informe.append(f"[{i}] J{j} {eqs[loc]['corto']}-{eqs[vis]['corto']} ({fecha}): jugado de lunes a jueves; cuenta en las estadísticas pero no puntúa")
        for g, gana_a in out:
            for eq_, key, gana in ((eA, "na", gana_a), (eX, "nx", not gana_a)):
                nombre = resolver(g[key], eq_, nombres_completos)
                pid = buscar_conocido(nombre, eq_, eq_, jug) or slug(bonito(nombre))
                if pid not in jug and pid not in jugadores_nuevos:
                    jugadores_nuevos[pid] = (bonito(nombre), eq_)
                if ap:
                    r = res_ap[sem].setdefault(pid, [0, 0]); r[0] += 1; r[1] += int(gana)
                    res[sem].setdefault(pid, [0, 0, ""])   # la fila existe aunque no tenga partidos en la franja
                else:
                    r = res[sem].setdefault(pid, [0, 0, ""]); r[0] += 1; r[1] += int(gana); r[2] += "G" if gana else "P"
    honor_filas = list({(f["jornada"], f["local"]): f for f in honor_filas}.values())   # un partido por (jornada, local)
    q = lambda s: "'" + s.replace("'", "''") + "'"
    num = lambda v: "null" if v is None else str(v)
    sql = ["-- Generado por scripts/actualizar_resultados.py", "begin;"]
    if jugadores_nuevos:
        sql.append("insert into public.jugadores (id, nombre, equipo_id) values\n" + ",\n".join(f"({q(k)}, {q(v[0])}, {q(v[1])})" for k, v in jugadores_nuevos.items()) + "\non conflict (id) do nothing;")
    if honor_filas:
        sql.append("insert into public.partidos (jornada, fecha, local, visitante, goles_local, goles_visitante, semana) values\n" +
                   ",\n".join(f"({f['jornada']}, {q(f['fecha'])}, {q(f['local'])}, {q(f['visitante'])}, {num(f['goles_local'])}, {num(f['goles_visitante'])}, {f['semana']})" for f in honor_filas) +
                   "\non conflict (jornada, local) do update set fecha = excluded.fecha, visitante = excluded.visitante, goles_local = excluded.goles_local, goles_visitante = excluded.goles_visitante, semana = excluded.semana;")
    for (j, loc), (vis, gl, gv) in sorted(partidos_ok.items()):
        if eqs[loc].get("categoria") == "H": continue
        sql.append(f"update public.partidos set goles_local = {gl}, goles_visitante = {gv} where jornada = {j} and local = {q(loc)};")
    filas = [(j, p, v[0], v[1], v[2], *res_ap.get(j, {}).get(p, [0, 0])) for j, d in res.items() for p, v in d.items()]
    hay_ap = any(f[5] or f[6] for f in filas)
    if filas:
        sql.append("insert into public.resultados (jornada, jugador_id, jugados, ganados, racha, jug_ap, gan_ap) values\n" + ",\n".join(f"({j}, {q(p)}, {a_}, {b}, {q(c)}, {d_}, {e_})" for j, p, a_, b, c, d_, e_ in sorted(filas)) +
                   "\non conflict (jornada, jugador_id) do update set jugados = excluded.jugados, ganados = excluded.ganados, racha = excluded.racha, jug_ap = excluded.jug_ap, gan_ap = excluded.gan_ap;")
    sql.append("select public.fijar_valoraciones();")
    sql.append("commit;")
    os.makedirs(a.salida, exist_ok=True)
    open(os.path.join(a.salida, "actualizar.sql"), "w", encoding="utf-8").write("\n".join(sql) + "\n")
    open(os.path.join(a.salida, "informe.txt"), "w", encoding="utf-8").write("\n".join(informe) + "\n")
    print(f"Jornadas del juego: {sorted(jornadas)}. {len(partidos_ok)} partidos validados, {len(jugadores_nuevos)} jugadores nuevos, {len(filas)} filas de resultados, {fuera} partidos fuera de franja, {len(honor_filas)} partidos de Honor en el calendario.")
    print("\n".join(informe) or "Sin incidencias.")
    if a.aplicar:
        url, key = os.environ.get("SUPABASE_URL"), os.environ.get("SUPABASE_SERVICE_KEY")
        if not url or not key: sys.exit("Faltan SUPABASE_URL y SUPABASE_SERVICE_KEY")
        cab = {"apikey": key, "Authorization": "Bearer " + key, "Content-Type": "application/json"}
        def post(tabla, filas_, conflicto, ignorar=False):
            for k in range(0, len(filas_), 500):
                rq = urllib.request.Request(f"{url}/rest/v1/{tabla}?on_conflict={conflicto}", data=json.dumps(filas_[k:k + 500]).encode(), method="POST",
                    headers={**cab, "Prefer": ("resolution=ignore-duplicates" if ignorar else "resolution=merge-duplicates") + ",return=minimal"})
                urllib.request.urlopen(rq, timeout=60)
        post("jugadores", [{"id": k, "nombre": v[0], "equipo_id": v[1]} for k, v in jugadores_nuevos.items()], "id", ignorar=True)
        post("partidos", honor_filas, "jornada,local")
        for (j, loc), (vis, gl, gv) in partidos_ok.items():
            if eqs[loc].get("categoria") == "H": continue
            rq = urllib.request.Request(f"{url}/rest/v1/partidos?jornada=eq.{j}&local=eq.{loc}", data=json.dumps({"goles_local": gl, "goles_visitante": gv}).encode(), method="PATCH",
                headers={**cab, "Prefer": "return=minimal"})
            urllib.request.urlopen(rq, timeout=60)
        post("resultados", [{"jornada": j, "jugador_id": p, "jugados": a_, "ganados": b, "racha": c, **({"jug_ap": d_, "gan_ap": e_} if hay_ap else {})} for j, p, a_, b, c, d_, e_ in filas], "jornada,jugador_id")   # jug_ap/gan_ap: requiere supabase/19_semanas.sql
        try:   # valoración fija de los jugadores nuevos (solo rellena los que no tienen)
            rq = urllib.request.Request(f"{url}/rest/v1/rpc/fijar_valoraciones", data=b"{}", method="POST", headers=cab)
            print("Valoraciones fijadas:", urllib.request.urlopen(rq, timeout=60).read().decode())
        except Exception as e:
            print("aviso: no se pudo ejecutar fijar_valoraciones (ejecútala en el SQL Editor: select public.fijar_valoraciones();)", e)
        try:   # abre las liberaciones y cierra las subastas que toquen, con los resultados ya cargados (supabase/16)
            rq = urllib.request.Request(f"{url}/rest/v1/rpc/procesar_mercado", data=b"{}", method="POST", headers=cab)
            urllib.request.urlopen(rq, timeout=60); print("Mercado procesado.")
        except Exception as e:
            print("aviso: procesar_mercado no disponible (¿ejecutaste 16_liberacion_subastas.sql?)", e)
        print("Aplicado en Supabase.")
    # "sin partidos individuales" = partido aplazado o no jugado: es un aviso, no un error.
    graves = [x for x in informe if ("OMITIDO" in x and "sin partidos individuales" not in x) or "no se pudo" in x]
    if graves: sys.exit(2)


if __name__ == "__main__":
    main()
