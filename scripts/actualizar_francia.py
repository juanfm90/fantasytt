#!/usr/bin/env python3
"""Resultados y puntos FFTT de la liga francesa (Pro A y Pro B, masculina y femenina).

Abre con un navegador (Chrome) las fichas públicas fftt.com/pro/<división>/match/<id>, valida cada partido y actualiza:
marcadores, partidos individuales de cada jugador en su jornada DEL JUEGO, puntos FFTT (de ellos salen valoración y precio) y jugadores nuevos.

  python3 scripts/actualizar_francia.py                       # jornadas con partidos recientes; solo informe, no escribe
  python3 scripts/actualizar_francia.py --jornadas 1 2 --aplicar
  python3 scripts/actualizar_francia.py --probar proam:8      # lee una jornada de liga ya jugada; nunca escribe
  python3 scripts/actualizar_francia.py --plantillas          # edad, mano y estilo desde la página de cada club; con --aplicar los guarda
  python3 scripts/actualizar_francia.py --fechas              # repasa los partidos pendientes y avisa de cambios de fecha; no escribe

--aplicar necesita SUPABASE_URL y SUPABASE_SERVICE_KEY (secretos de GitHub, NUNCA en el repositorio).
Repetirlo es seguro: cada jornada se recalcula entera. Si una ficha falla, no se tocan los resultados de los jugadores de esos dos equipos.
Si la web responde 403 o 429 se detiene: no intenta saltarse ningún bloqueo.
"""
import argparse, collections, datetime, json, os, re, sys, time, urllib.parse, urllib.request, zoneinfo
RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(RAIZ, "datos"))
from generar_francia import DIV, EQUIPOS
from generar_jugadores import bonito, slug

# id de la primera ficha de la jornada 1 y partidos por jornada: los ids son correlativos
FICHAS = {"proam": (6498669, 5), "proad": (6498825, 6), "probm": (6498891, 6), "probd": (6499069, 4)}
URL = "https://www.fftt.com/pro/{div}/match/{id}"
ID_EQ = {d: {fftt: f"{DIV[d][0]}-{k}" for k, (_, fftt) in x.items()} for d, x in EQUIPOS.items()}
CORTO = {f"{DIV[d][0]}-{k}": c for d, x in EQUIPOS.items() for k, (c, _) in x.items()}
DIV_DE = {f"{DIV[d][0]}-{k}": d for d, x in EQUIPOS.items() for k in x}

JS_CLUBES = r"""() => [...document.querySelectorAll('a[href*="/joueurs"]')].map(a => a.getAttribute("href").match(/\/pro\/(\w+)\/([\w-]+)\/joueurs\/?$/)).filter(Boolean).map(m => [m[1], m[2]])"""

class Bloqueo(Exception): pass

# Se ejecuta en la página: devuelve título, texto, filas de jugadores y partidos individuales en orden.
JS = r"""() => {
  const t = e => (e.innerText || "").replace(/\u00a0/g, " ").trim();
  const nombre = e => { const a = [...e.querySelectorAll('a[href*="/joueurs/"]')].find(x => t(x)); if (a) return t(a);
    return [...e.querySelectorAll("*")].filter(x => !x.children.length).map(t).find(x => /[A-ZÀ-Ý]{2,}.* .*[a-zà-ÿ]/.test(x) && !/pts|Match/.test(x)) || ""; };
  const lados = [...document.querySelectorAll("table,[role=table]")].map(tb => [...tb.querySelectorAll("tr,[role=row]")].map(r => ({ nombre: nombre(r), texto: t(r) }))).filter(f => f.some(r => /pts|\d\s*[WV]\s*[-–]\s*\d/.test(r.texto)));
  const juegos = [];
  for (const e of document.querySelectorAll("*")) {
    if (e.children.length || !/^(Match|Partie)\s+\d+\b/.test(t(e))) continue;
    let c = e; while (c && c.querySelectorAll("strong").length < 2) c = c.parentElement;
    if (!c || c.querySelectorAll("strong").length !== 2) continue;
    juegos.push([...c.querySelectorAll("strong")].map(s => ({ nombre: nombre(s.parentElement), sets: parseInt(t(s), 10) })));
  }
  const m = document.querySelector("main") || document.body;
  return { titulo: document.title, texto: t(m), lados, juegos };
}"""

# Plantilla de un club: edad, mano y estilo de cada jugador, tal como los publica la FFTT.
JS_PLANTILLA = r"""() => [...document.querySelectorAll("article,[role=article]")].map(a => { const n = a.querySelector("h1,h2,h3,h4,[role=heading]");
  return { nombre: n ? n.innerText.trim() : "", texto: (a.innerText || "").replace(/\u00a0/g, " ") }; }).filter(x => x.nombre)"""
MANO = {"right-handed": "diestro", "left-handed": "zurdo"}
ESTILO = {"attacker": "ataque", "defender": "defensa", "all-round": "mixto", "allround": "mixto", "all-rounder": "mixto"}

def leer_plantilla(filas):
    """[{nombre, texto}] -> {slug: {nombre, edad, mano, estilo}}; lo que no aparece queda en None."""
    out = {}
    for x in filas:
        t = x["texto"]; e = re.search(r"\b(\d{1,2}) years? old\b", t, re.I)
        trozos = [w.strip(" ·\n\t").lower() for w in re.split(r"[·\n]", t)]
        out[slug(x["nombre"])] = {"nombre": x["nombre"], "edad": int(e.group(1)) if e else None, "mano": next((MANO[w] for w in trozos if w in MANO), None),
                                  "estilo": next((ESTILO[w] for w in trozos if w in ESTILO), None), "crudo": [w for w in trozos if w and w != x["nombre"].lower()][:4]}
    return out

def leer(d):
    """Convierte lo leído en la página en un partido. Devuelve un dict con 'estado': jugado, pendiente, directo o error."""
    m = re.match(r"^(.*?) [–-] (?:Day|Journée|Jour) (\d+)\b", d["titulo"])
    if not m: return {"estado": "error", "motivo": f"título no reconocido: {d['titulo']!r}"}
    cab, r = m.group(1), {"jornada": int(m.group(2))}
    k = re.match(r"^(.*?) (\d+)\s*[-–]\s*(\d+) (.*)$", cab)
    if k and k.group(1) in d["nombres"] and k.group(4) in d["nombres"]: loc, gl, gv, vis = k.group(1), int(k.group(2)), int(k.group(3)), k.group(4)
    else:
        par = next(((a, b) for a in d["nombres"] for b in d["nombres"] if a != b and cab in (f"{a} – {b}", f"{a} - {b}")), None)
        if not par: return {**r, "estado": "error", "motivo": f"equipos no reconocidos: {cab!r}"}
        (loc, vis), gl, gv = par, None, None
    r.update(local=d["nombres"][loc], visitante=d["nombres"][vis], gl=gl, gv=gv)
    f = re.search(r"\b(\d{2})/(\d{2})/(\d{4})\b", d["texto"])
    r["fecha"] = f"{f.group(3)}-{f.group(2)}-{f.group(1)}" if f else None
    if gl is None: return {**r, "estado": "pendiente"}
    if max(gl, gv) != 3 or gl == gv: return {**r, "estado": "directo"}     # todavía en juego: gana quien llega a 3
    if len(d["lados"]) != 2: return {**r, "estado": "error", "motivo": f"{len(d['lados'])} tablas de jugadores en vez de 2"}
    jug, avisos = {}, []
    for lado, eq in zip(d["lados"], (r["local"], r["visitante"])):
        for x in lado:
            if not x["nombre"]: continue
            wl = re.search(r"(\d+)\s*[WV]\s*[-–]\s*(\d+)\s*[LD]\b", x["texto"]); p = re.search(r"(\d[\d ]*)\s*pts", x["texto"])
            jug[slug(x["nombre"])] = {"nombre": x["nombre"], "equipo": eq, "g": int(wl.group(1)) if wl else 0, "p": int(wl.group(2)) if wl else 0,
                                      "puntos": int(p.group(1).replace(" ", "")) if p else None, "racha": ""}
    # Un suplente que entra a mitad de partido puede faltar en la tabla: se toma de los partidos individuales.
    tabla = set(jug)
    for j in d["juegos"]:
        s = [x["sets"] for x in j]
        if None in s or s[0] == s[1]: continue
        for i, x in enumerate(j):
            pid = slug(x["nombre"])
            if not pid or pid in tabla: continue
            q = jug.setdefault(pid, {"nombre": x["nombre"], "equipo": (r["local"], r["visitante"])[i], "g": 0, "p": 0, "puntos": None, "racha": ""})
            q["g" if s[i] > s[1 - i] else "p"] += 1
    gan = lambda e, c: sum(j[c] for j in jug.values() if j["equipo"] == e)
    L, V = r["local"], r["visitante"]; total = gan(L, "g") + gan(V, "g")
    if not 3 <= total <= 5: return {**r, "estado": "error", "motivo": f"suman {total} victorias individuales"}
    dif = abs(gan(L, "g") - gan(V, "p")) + abs(gan(V, "g") - gan(L, "p"))
    if dif > 2: return {**r, "estado": "error", "motivo": "victorias y derrotas no cuadran"}
    if dif: avisos.append("falta un rival en un partido individual (¿incomparecencia?)")
    if (gan(L, "g"), gan(V, "g")) != (gl, gv): avisos.append(f"en la mesa {gan(L, 'g')}-{gan(V, 'g')}, oficial {gl}-{gv} (sanción o partido de más): cuentan los partidos individuales jugados")
    # Orden de victorias (forma del jugador): solo si coincide exactamente con el balance de la tabla
    orden = collections.defaultdict(str)
    for j in d["juegos"]:
        s = [x["sets"] for x in j]
        if None in s or s[0] == s[1]: continue
        for i, x in enumerate(j): orden[slug(x["nombre"])] += "G" if s[i] > s[1 - i] else "P"
    for pid, j in jug.items():
        o = orden.get(pid, "")
        if o.count("G") == j["g"] and o.count("P") == j["p"]: j["racha"] = o
        elif not j["g"] or not j["p"]: j["racha"] = "G" * j["g"] + "P" * j["p"]   # todo ganado o todo perdido: el orden da igual
        elif j["g"] + j["p"]: avisos.append(f"sin orden de partidos para {j['nombre']}")
    return {**r, "estado": "jugado", "jug": {k: j for k, j in jug.items() if j["g"] + j["p"] or j["puntos"]}, "avisos": avisos}

class Lector:
    """Abre las fichas una a una, con pausa. Recuerda lo leído."""
    def __init__(s):
        from playwright.sync_api import sync_playwright
        s.pw = sync_playwright().start()
        s.b = s.pw.chromium.launch(channel="chrome"); s.p = s.b.new_page(locale="en-US", timezone_id="Europe/Madrid"); s.memo = {}; s.clubes = set()
    def ficha(s, div, i):
        if (div, i) not in s.memo:
            for intento in range(2):
                try:
                    resp = s.p.goto(URL.format(div=div, id=i), wait_until="domcontentloaded", timeout=45000)
                    if resp and resp.status in (401, 403, 429): raise Bloqueo(f"la FFTT responde {resp.status}")
                    s.p.wait_for_function(r"() => /(Day|Journée) \d+/.test(document.title) || /not found|introuvable/i.test(document.body.innerText)", timeout=30000)
                    if re.search(r" \d+\s*[-–]\s*\d+ ", s.p.title()):
                        try: s.p.wait_for_function(r"() => /\d\s*[WV]\s*[-–]\s*\d/.test(document.body.innerText)", timeout=15000)
                        except Exception: pass
                    s.p.wait_for_timeout(700)
                    d = s.p.evaluate(JS); s.clubes |= {tuple(x) for x in s.p.evaluate(JS_CLUBES)}; d["nombres"] = ID_EQ[div]; s.memo[div, i] = leer(d); break
                except Bloqueo: raise
                except Exception as e:
                    s.memo[div, i] = {"estado": "error", "motivo": f"no se pudo leer ({type(e).__name__})"}
            time.sleep(1.5)
        return s.memo[div, i]
    def jornada(s, div, j):
        base, n = FICHAS[div]
        return [(base + (j - 1) * n + k, s.ficha(div, base + (j - 1) * n + k)) for k in range(n)]
    def plantilla(s, div, codigo):
        for intento in range(2):
            try:
                resp = s.p.goto(f"https://www.fftt.com/pro/{div}/{codigo}/joueurs", wait_until="domcontentloaded", timeout=45000)
                if resp and resp.status in (401, 403, 429): raise Bloqueo(f"la FFTT responde {resp.status}")
                s.p.wait_for_function(r"() => document.querySelectorAll('article,[role=article]').length > 0", timeout=30000)
                s.p.wait_for_timeout(700); return leer_plantilla(s.p.evaluate(JS_PLANTILLA))
            except Bloqueo: raise
            except Exception as e: print(f"[ERROR] plantilla {div}/{codigo}: {type(e).__name__}")
            finally: time.sleep(1.5)
        return None
    def cerrar(s): s.b.close(); s.pw.stop()

class Base:
    def __init__(s):
        s.url, s.key = (os.environ.get("SUPABASE_URL") or "").rstrip("/"), os.environ.get("SUPABASE_SERVICE_KEY") or ""
        s.hay = bool(s.url and s.key)
        s.cab = {"apikey": s.key, "Content-Type": "application/json", **({"Authorization": "Bearer " + s.key} if s.key.startswith("ey") else {})}
    def pide(s, metodo, ruta, datos=None, prefer="return=minimal"):
        rq = urllib.request.Request(f"{s.url}/rest/v1/{ruta}", method=metodo, data=None if datos is None else json.dumps(datos).encode(), headers={**s.cab, "Prefer": prefer})
        try:
            with urllib.request.urlopen(rq, timeout=60) as r: t = r.read().decode()
        except urllib.error.HTTPError as e: raise SystemExit(f"Supabase rechaza {metodo} {ruta.split('?')[0]}: {e.code} {e.read().decode()[:300]}")
        return json.loads(t) if t else None
    def upsert(s, tabla, filas, conflicto):
        if filas: s.pide("POST", f"{tabla}?on_conflict={conflicto}", filas, "resolution=merge-duplicates,return=minimal")

def calcular(partidos, fichas, semanas, conocidos):
    """partidos: los de esas semanas ya disputables. fichas: {(div, jornada, local): ficha}. Devuelve lo que hay que escribir y el informe."""
    res, marc, jug, inf, malos = collections.defaultdict(dict), [], {}, [], collections.defaultdict(set)
    for m in sorted(partidos, key=lambda m: (m["fecha"], m["jornada"], m["local"])):
        etq = f"{DIV_DE[m['local']]} J{m['jornada']} {CORTO[m['local']]} - {CORTO[m['visitante']]}"
        f = fichas.get((DIV_DE[m["local"]], m["jornada"], m["local"])) or {"estado": "error", "motivo": "ficha no encontrada"}
        if f["estado"] == "jugado" and f["visitante"] != m["visitante"]: f = {"estado": "error", "motivo": "el rival no coincide con el calendario"}
        if f["estado"] == "error":
            inf.append(("ERROR", f"{etq}: {f['motivo']}")); malos[m["semana"]] |= {m["local"], m["visitante"]}; continue
        if f.get("fecha") and f["fecha"] != m["fecha"]:
            inf.append(("ERROR", f"{etq}: la FFTT lo pone el {f['fecha']} y el calendario del juego el {m['fecha']}. Corrige datos/generar_francia.py")); malos[m["semana"]] |= {m["local"], m["visitante"]}; continue
        if f["estado"] != "jugado": inf.append(("aviso", f"{etq}: {'en juego' if f['estado'] == 'directo' else 'sin resultado todavía'}")); malos[m["semana"]] |= {m["local"], m["visitante"]}; continue
        inf += [("aviso", f"{etq}: {a}") for a in f["avisos"]]; inf.append(("ok", f"{etq}: {f['gl']}-{f['gv']}"))
        marc.append({**{k: m[k] for k in ("jornada", "fecha", "local", "visitante", "semana")}, "goles_local": f["gl"], "goles_visitante": f["gv"]})
        for s, j in f["jug"].items():
            pid = "fr-" + s; c = conocidos.get(pid)
            if c and c["equipo_id"] != j["equipo"]: inf.append(("aviso", f"{c['nombre']} juega con {CORTO[j['equipo']]} y en el juego está en {CORTO.get(c['equipo_id'], c['equipo_id'])}"))
            if not c and pid not in jug: inf.append(("aviso", f"jugador nuevo: {bonito(j['nombre'])} ({CORTO[j['equipo']]}), {j['puntos'] or 'sin'} puntos FFTT"))
            fila = {"id": pid, "nombre": c["nombre"] if c else bonito(j["nombre"]), "equipo_id": c["equipo_id"] if c else j["equipo"]}
            if j["puntos"]:
                fila.update(puntos_fftt=j["puntos"], fftt_provisional=False)
                if c and (c["puntos_fftt"] != j["puntos"] or c["fftt_provisional"]): inf.append(("puntos", f"{c['nombre']}: {c['puntos_fftt']}{'*' if c['fftt_provisional'] else ''} -> {j['puntos']}"))
            else: fila.update(puntos_fftt=c["puntos_fftt"] if c else 0, fftt_provisional=c["fftt_provisional"] if c else True)
            jug[pid] = fila
            if j["g"] + j["p"]:
                r = res[m["semana"]].setdefault(pid, {"jugados": 0, "ganados": 0, "racha": "", "equipo": j["equipo"]})
                r["jugados"] += j["g"] + j["p"]; r["ganados"] += j["g"]; r["racha"] += j["racha"]
    # Un equipo puede jugar dos veces en la misma jornada: si una ficha falta, sus resultados se dejan para la próxima vez y no se suman a medias.
    filas = [{"jornada": s, "jugador_id": p, "jugados": v["jugados"], "ganados": v["ganados"], "racha": v["racha"]}
             for s in sorted(res) for p, v in sorted(res[s].items()) if v["equipo"] not in malos[s]]
    return marc, list(jug.values()), filas, inf

def plantillas(base, aplicar):
    """Edad, mano y estilo. Los clubes salen de las fichas de la jornada 1 de cada división, donde están todos."""
    l, leidos, mal = Lector(), {}, 0
    try:
        for div in FICHAS: l.jornada(div, 1)
        clubes = sorted(l.clubes); print(len(clubes), "clubes de", len(CORTO))
        if len(clubes) != len(CORTO): mal += 1
        for div, cod in clubes:
            x = l.plantilla(div, cod)
            if x is None: mal += 1; continue
            leidos.update({"fr-" + k: v for k, v in x.items()})
    except Bloqueo as e: sys.exit(f"Detenido: {e}. No se ha escrito nada.")
    finally: l.cerrar()
    for k, v in sorted(leidos.items()): print(f"  {k}|{v['edad'] or ''}|{v['mano'] or ''}|{v['estilo'] or ''}|{' / '.join(v['crudo'])}")
    if base.hay:
        con = {j["id"]: j for j in base.pide("GET", "jugadores?select=*&limit=5000")}
        print(len(leidos), "en plantillas;", len(set(con) & set(leidos)), "de los", len(con), "del juego. Sin ficha:", sorted(set(con) - set(leidos)))
        print("En plantilla pero no en el juego (aún no han jugado):", sorted(set(leidos) - set(con)))
        if aplicar:   # lo que la FFTT no publica no borra lo que ya hubiera
            base.upsert("jugadores", [{"id": i, "nombre": con[i]["nombre"], "equipo_id": con[i]["equipo_id"], **{c: leidos[i][c] or con[i].get(c) for c in ("edad", "mano", "estilo")}} for i in sorted(set(con) & set(leidos))], "id")
            print("Aplicado en Supabase.")
    sys.exit(2 if mal else 0)

def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--jornadas", nargs="*", type=int, help="jornadas DEL JUEGO")
    ap.add_argument("--aplicar", action="store_true"); ap.add_argument("--probar", nargs="+", metavar="DIV:N"); ap.add_argument("--fechas", action="store_true"); ap.add_argument("--plantillas", action="store_true", help="edad, mano y estilo de los jugadores")
    a = ap.parse_args(); hoy = datetime.datetime.now(zoneinfo.ZoneInfo("Europe/Madrid")).date(); base = Base()
    if a.plantillas:
        if a.aplicar and not base.hay: sys.exit("Faltan los secretos SUPABASE_URL y SUPABASE_SERVICE_KEY en GitHub.")
        plantillas(base, a.aplicar)
    if a.probar:
        l = Lector(); mal = 0
        try:
            for x in a.probar:
                div, n = x.split(":")
                for i, f in l.jornada(div, int(n)):
                    print(i, f["estado"], f.get("fecha"), CORTO.get(f.get("local")), f"{f.get('gl')}-{f.get('gv')}", CORTO.get(f.get("visitante")), f.get("motivo") or "", *f.get("avisos", [])); mal += f["estado"] == "error"
                    for s, j in f.get("jug", {}).items(): print("     ", s, j["puntos"], f"{j['g']}-{j['p']}", j["racha"])
        finally: l.cerrar()
        sys.exit(2 if mal else 0)
    cal = json.load(open(os.path.join(RAIZ, "datos", "francia.json"), encoding="utf-8"))["partidos"]
    if base.hay:
        partidos = base.pide("GET", "partidos?select=jornada,fecha,local,visitante,semana,goles_local"); conocidos = {j["id"]: j for j in base.pide("GET", "jugadores?select=id,nombre,equipo_id,puntos_fftt,fftt_provisional&limit=5000")}
    else:
        partidos, conocidos = [{**p, "goles_local": None} for p in cal], {}
        print("Sin claves de Supabase: se usa el calendario del repositorio.")
    if a.fechas:
        elegidos = [m for m in partidos if m["goles_local"] is None]
    else:
        hechos = [m for m in partidos if m["fecha"] <= hoy.isoformat()]
        sem = set(a.jornadas or []) or {m["semana"] for m in hechos if (base.hay and m["goles_local"] is None) or m["fecha"] >= (hoy - datetime.timedelta(days=2)).isoformat()}
        elegidos = [m for m in hechos if m["semana"] in sem]
        if not elegidos: print("No hay partidos que leer."); return
        if a.aplicar and not base.hay: sys.exit("Faltan los secretos SUPABASE_URL y SUPABASE_SERVICE_KEY en GitHub (Settings > Secrets and variables > Actions).")
        print("Jornadas del juego:", sorted(sem))
    l, fichas = Lector(), {}
    try:
        for div, j in sorted({(DIV_DE[m["local"]], m["jornada"]) for m in elegidos}):
            for i, f in l.jornada(div, j):
                if f.get("local"): fichas[div, f.get("jornada"), f["local"]] = f
    except Bloqueo as e: sys.exit(f"Detenido: {e}. No se ha escrito nada.")
    finally: l.cerrar()
    if a.fechas:
        cambios = 0
        previstos = {(DIV_DE[m["local"]], m["jornada"], m["local"]): m for m in elegidos}
        for k, f in sorted(fichas.items()):
            m = previstos.get(k)
            if not m and (f.get("fecha") or "").endswith("-01-01"): print(f"aviso: {k[0]} J{k[1]} {CORTO[f['local']]} - {CORTO[f['visitante']]} sigue sin fecha en la FFTT"); continue   # la FFTT pone el 1 de enero mientras no hay fecha
            if f["estado"] == "pendiente" and f.get("fecha") and (not m or m["fecha"] != f["fecha"]): cambios += 1; print(f"CAMBIO {k[0]} J{k[1]} {CORTO[f['local']]} - {CORTO[f['visitante']]}: {m['fecha'] if m else 'sin fecha'} -> {f['fecha']}")
        print(cambios, "cambios de fecha."); sys.exit(2 if cambios else 0)
    marc, jug, filas, inf = calcular(elegidos, fichas, sem, conocidos)
    for tipo, t in inf: print(f"[{tipo}] {t}")
    print(f"{len(marc)} partidos, {len(filas)} filas de resultados, {len(jug)} jugadores leídos.")
    if a.aplicar:
        base.upsert("jugadores", jug, "id"); base.upsert("partidos", marc, "jornada,local"); base.upsert("resultados", filas, "jornada,jugador_id")
        base.pide("POST", "rpc/procesar_mercado", {}); print("Aplicado en Supabase.")
    else: print("Solo informe: no se ha escrito nada.")
    if any(t == "ERROR" for t, _ in inf): sys.exit(2)

if __name__ == "__main__": main()
