#!/usr/bin/env python3
"""Actualiza resultados de la Superdivisión masculina (M) y femenina (F).

Lee las actas de la RFETM, valida cada partido (sets, totales, marcador acumulado y
marcador final) y genera SQL. Con --aplicar lo escribe en Supabase.

  python3 scripts/actualizar_resultados.py --liga M F --jornadas 9        # solo genera salida/actualizar.sql
  python3 scripts/actualizar_resultados.py --jornadas 9 10 --aplicar      # además escribe en Supabase

Para --aplicar hacen falta las variables SUPABASE_URL y SUPABASE_SERVICE_KEY (clave service_role,
NUNCA en el repositorio). Solo usa la librería estándar de Python.

Un partido que no supera la validación se omite y se lista en el informe; el resto se procesa.
Si el formato HTML de las actas no se reconoce, usa --guardar-html DIR y revisa el HTML guardado.
"""
import argparse, collections, html.parser, json, os, re, sys, time, unicodedata, urllib.request

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIGAS = {"M": {"base": 31913}, "F": {"base": 32003}}   # id del primer acta de la jornada 1; 5 actas por jornada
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
    return re.sub(r"[^a-z0-9 ]+", " ", unicodedata.normalize("NFD", t).encode("ascii", "ignore").decode().lower())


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


def validar(juegos):
    """Devuelve (lista de errores, juegos con ganador, marcador A-X)."""
    err, ra, rx, out = [], 0, 0, []
    if not juegos: return ["sin partidos individuales (¿no jugado?)"], [], (0, 0)
    for n, g in enumerate(juegos):
        t = g["tok"]
        if n >= 6 or g["par"] != ORDEN[n]: err.append(f"G{n+1} orden {g['par']}")
        if len(t) % 2: err.append(f"G{n+1} valores impares"); continue
        pr = [(t[i], t[i + 1]) for i in range(0, len(t), 2)]
        sets, tot, run = pr[:-2], pr[-2], pr[-1]
        if not 3 <= len(sets) <= 5 or not all(set_ok(*s) for s in sets): err.append(f"G{n+1} sets {sets}"); continue
        wa = sum(1 for s in sets if s[0] > s[1]); wx = len(sets) - wa
        if (wa, wx) != tot or max(tot) != 3: err.append(f"G{n+1} total sets {tot}")
        ra, rx = ra + (wa > wx), rx + (wa < wx)
        if run != (ra, rx): err.append(f"G{n+1} acumulado {run} != {(ra, rx)}")
        fin = max(ra, rx) == 4
        if fin and n != len(juegos) - 1: err.append(f"G{n+1} sigue tras llegar a 4")
        out.append((g, wa > wx))
    if max(ra, rx) < 4 and len(juegos) != 6: err.append(f"termina en {ra}-{rx} con {len(juegos)} juegos")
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--liga", nargs="+", default=["M", "F"], choices=["M", "F"])
    ap.add_argument("--jornadas", nargs="+", type=int, help="jornadas a procesar (por defecto, la última jugada y la siguiente)")
    ap.add_argument("--aplicar", action="store_true", help="escribe en Supabase")
    ap.add_argument("--guardar-html", metavar="DIR", help="guarda/reutiliza el HTML descargado")
    ap.add_argument("--salida", default=os.path.join(RAIZ, "salida"))
    a = ap.parse_args()
    D = cargar_datos(); eqs = {e["id"]: e for e in D["equipos"]}
    jug = {p["id"]: p for p in D["jugadores"]}
    ultima = max((m[0] for m in D["partidos"] if m[4] is not None), default=0)
    jornadas = a.jornadas or [ultima, ultima + 1]
    informe, partidos_ok, jugadores_nuevos, res = [], {}, {}, collections.defaultdict(dict)
    nombres_completos = collections.defaultdict(set)
    brutos = []
    for liga in a.liga:
        for j in jornadas:
            fx = [(m[2], m[3]) for m in D["partidos"] if m[0] == j and (eqs[m[2]].get("liga", "M") == liga)]
            if not fx: continue
            for k in range(5):
                i = LIGAS[liga]["base"] + (j - 1) * 5 + k
                try: txt = descargar(i, a.guardar_html)
                except Exception as e: informe.append(f"[{i}] J{j} {liga}: no se pudo descargar ({e})"); continue
                texto, juegos = leer_acta(txt)
                err, out, (ra, rx) = validar(juegos)
                if err: informe.append(f"[{i}] J{j} {liga}: OMITIDO: " + "; ".join(err)); continue
                par = None
                if getattr(juegos, "abc", None):
                    cands = sorted({e for pr in fx for e in pr})
                    eA_, eX_ = id_equipo(juegos.abc, cands, eqs), id_equipo(juegos.xyz, cands, eqs)
                    par = next(((l_, v_) for l_, v_ in fx if {l_, v_} == {eA_, eX_}), None)
                    if par: a_lado = eA_ == par[0]
                else:
                    par = equipos_del_acta(texto, fx, eqs); a_lado = None
                if not par: informe.append(f"[{i}] J{j} {liga}: OMITIDO: no reconozco los equipos del acta"); continue
                loc, vis = par
                # orientación: ¿el lado A es el local? Si el marcador es 3-3 se asume por orden de aparición.
                if a_lado is not None:
                    a_local = a_lado
                elif ra != rx:
                    # el local figura primero en el acta; se comprueba con el marcador oficial si lo hay
                    oficial = next((m for m in D["partidos"] if m[0] == j and m[2] == loc and m[4] is not None), None)
                    a_local = (ra, rx) == (oficial[4], oficial[5]) if oficial else texto.lower().find(norm(eqs[loc]["nombre"]).split()[0]) <= texto.lower().find(norm(eqs[vis]["nombre"]).split()[0])
                else:
                    votos = 0
                    for g, _ in out:
                        for lado, key in ((0, "na"), (1, "nx")):
                            pid = buscar_conocido(g[key], loc, vis, jug)
                            if pid: votos += (1 if jug[pid]["equipo"] == loc else -1) * (1 if lado == 0 else -1)
                    if votos: a_local = votos > 0
                    else:
                        a_local = True
                    if votos == 0: informe.append(f"[{i}] J{j} {liga}: aviso: empate, se asume que el lado A es {eqs[loc]['corto']}; revisa si algún jugador aparece en el equipo contrario")
                eA, eX = (loc, vis) if a_local else (vis, loc)
                brutos.append((i, j, loc, vis, eA, eX, out, (ra, rx) if a_local else (rx, ra)))
                for g, _ in out:
                    for eq_, key in ((eA, "na"), (eX, "nx")):
                        if "," in g[key]: nombres_completos[eq_].add(g[key])
    for i, j, loc, vis, eA, eX, out, (gl, gv) in brutos:
        partidos_ok[(j, loc)] = (vis, gl, gv)
        for g, gana_a in out:
            for eq_, key, gana in ((eA, "na", gana_a), (eX, "nx", not gana_a)):
                nombre = resolver(g[key], eq_, nombres_completos)
                pid = buscar_conocido(nombre, eq_, eq_, jug) or slug(bonito(nombre))
                if pid not in jug and pid not in jugadores_nuevos:
                    jugadores_nuevos[pid] = (bonito(nombre), eq_)
                r = res[j].setdefault(pid, [0, 0, ""]); r[0] += 1; r[1] += int(gana); r[2] += "G" if gana else "P"
    # el marcador de actas de un mismo jugador/jornada repetido en varias actas se suma (no ocurre en la práctica)
    q = lambda s: "'" + s.replace("'", "''") + "'"
    sql = ["-- Generado por scripts/actualizar_resultados.py", "begin;"]
    if jugadores_nuevos:
        sql.append("insert into public.jugadores (id, nombre, equipo_id) values\n" + ",\n".join(f"({q(k)}, {q(v[0])}, {q(v[1])})" for k, v in jugadores_nuevos.items()) + "\non conflict (id) do nothing;")
    for (j, loc), (vis, gl, gv) in sorted(partidos_ok.items()):
        sql.append(f"update public.partidos set goles_local = {gl}, goles_visitante = {gv} where jornada = {j} and local = {q(loc)};")
    filas = [(j, p, v[0], v[1], v[2]) for j, d in res.items() for p, v in d.items()]
    if filas:
        sql.append("insert into public.resultados (jornada, jugador_id, jugados, ganados, racha) values\n" + ",\n".join(f"({j}, {q(p)}, {a_}, {b}, {q(c)})" for j, p, a_, b, c in sorted(filas)) +
                   "\non conflict (jornada, jugador_id) do update set jugados = excluded.jugados, ganados = excluded.ganados, racha = excluded.racha;")
    sql.append("commit;")
    os.makedirs(a.salida, exist_ok=True)
    open(os.path.join(a.salida, "actualizar.sql"), "w", encoding="utf-8").write("\n".join(sql) + "\n")
    open(os.path.join(a.salida, "informe.txt"), "w", encoding="utf-8").write("\n".join(informe) + "\n")
    print(f"{len(partidos_ok)} partidos validados, {len(jugadores_nuevos)} jugadores nuevos, {len(filas)} filas de resultados.")
    print("\n".join(informe) or "Sin incidencias.")
    if a.aplicar:
        url, key = os.environ.get("SUPABASE_URL"), os.environ.get("SUPABASE_SERVICE_KEY")
        if not url or not key: sys.exit("Faltan SUPABASE_URL y SUPABASE_SERVICE_KEY")
        def post(tabla, filas_, conflicto):
            if not filas_: return
            rq = urllib.request.Request(f"{url}/rest/v1/{tabla}?on_conflict={conflicto}", data=json.dumps(filas_).encode(), method="POST",
                headers={"apikey": key, "Authorization": "Bearer " + key, "Content-Type": "application/json", "Prefer": "resolution=merge-duplicates,return=minimal"})
            urllib.request.urlopen(rq, timeout=60)
        post("jugadores", [{"id": k, "nombre": v[0], "equipo_id": v[1]} for k, v in jugadores_nuevos.items()], "id")
        for (j, loc), (vis, gl, gv) in partidos_ok.items():
            rq = urllib.request.Request(f"{url}/rest/v1/partidos?jornada=eq.{j}&local=eq.{loc}", data=json.dumps({"goles_local": gl, "goles_visitante": gv}).encode(), method="PATCH",
                headers={"apikey": key, "Authorization": "Bearer " + key, "Content-Type": "application/json", "Prefer": "return=minimal"})
            urllib.request.urlopen(rq, timeout=60)
        post("resultados", [{"jornada": j, "jugador_id": p, "jugados": a_, "ganados": b, "racha": c} for j, p, a_, b, c in filas], "jornada,jugador_id")
        print("Aplicado en Supabase.")
    # "sin partidos individuales" = partido aplazado o no jugado: es un aviso, no un error.
    graves = [x for x in informe if ("OMITIDO" in x and "sin partidos individuales" not in x) or "no se pudo" in x]
    if graves: sys.exit(2)


if __name__ == "__main__":
    main()
