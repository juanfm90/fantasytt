#!/usr/bin/env python3
"""Presidentes automáticos («bots») para probar el juego. NO forma parte de la web: solo lo usa el workflow «Bots de prueba».

Cada bot es una cuenta normal: inicia sesión y juega con las mismas peticiones, permisos y reglas que una persona (ficha, puja, vende,
hace ofertas, alinea, elige entrenador y patrocinador, quiniela, apuesta…). La clave de servicio solo se usa para crear, encontrar,
abrir sesión y borrar las cuentas de los bots y para las comprobaciones finales; nunca para jugar.

  python3 pruebas/bots.py empezar   crea bots hasta que la sala tenga PRESIDENTES (sin contar administradores) y juegan su primer día
  python3 pruebas/bots.py jugar     un día de juego de los bots que haya (si no hay ninguno, no hace nada)
  python3 pruebas/bots.py mirar     solo cuenta qué hay; no escribe nada
  python3 pruebas/bots.py borrar    borra las cuentas de los bots y todo lo suyo

Variables: SUPABASE_URL, SUPABASE_SERVICE_KEY (secretos de GitHub, NUNCA en el repositorio), SALA (nombre; vale vacío si solo hay una), PRESIDENTES (10).
Termina con error si algo se rompe (un fallo del servidor o una regla del juego que no se cumple), para que GitHub avise."""
import json, math, os, random, re, sys, time, urllib.error, urllib.parse, urllib.request
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORREO = "bot-%02d@example.com"          # dominio reservado: no existe y nadie recibe nada

# Cómo es cada uno. tam: plantilla que busca · alfa: cuánto le importa el precio (0 = nada) · puja: cuánto sube en subastas · caja: parte del dinero que guarda
BOTS = [
    dict(nombre="Lola Revés",     tam=7, alfa=.45, puja=.18, caja=.10, trato=.5),
    dict(nombre="Tomás Topspin",  tam=5, alfa=.10, puja=.35, caja=.02, trato=.4),
    dict(nombre="Carla Corte",    tam=9, alfa=.75, puja=.10, caja=.12, trato=.7),
    dict(nombre="Nacho Net",      tam=6, alfa=.40, puja=.45, caja=.15, trato=.6),
    dict(nombre="Eva Efecto",     tam=8, alfa=.60, puja=.15, caja=.05, trato=.8),
    dict(nombre="Bruno Bloqueo",  tam=6, alfa=.50, puja=.12, caja=.25, trato=.3),
    dict(nombre="Sara Saque",     tam=6, alfa=.20, puja=.30, caja=.05, trato=.5),
    dict(nombre="Dani Derecha",   tam=8, alfa=.55, puja=.22, caja=.08, trato=.6),
    dict(nombre="Olga Globo",     tam=7, alfa=.35, puja=.25, caja=.10, trato=.4),
    dict(nombre="Paco Pala",      tam=7, alfa=.65, puja=.08, caja=.18, trato=.7),
]
ESCUDO = (["clasico", "hexagono", "rombo"], ["liso", "mitad", "banda", "cuartos"], ["raqueta", "bola", "rayo", "corona", "estrella", "llama", "diamante", "luna"])


class Regla(Exception):
    """El juego ha dicho que no (una regla). No es un fallo."""


class Fallo(Exception):
    """Algo se ha roto: permiso, función que no existe, error del servidor…"""


# ---------------------------------------------------------------- conexión
class Supabase:
    def __init__(s):
        s.url, s.serv = (os.environ.get("SUPABASE_URL") or "").rstrip("/"), os.environ.get("SUPABASE_SERVICE_KEY") or ""
        if not s.url or not s.serv: sys.exit("Faltan los secretos SUPABASE_URL y SUPABASE_SERVICE_KEY en GitHub.")
        s.publica = re.search(r'SUPABASE_KEY:\s*"([^"]+)"', open(os.path.join(RAIZ, "config.js"), encoding="utf-8").read()).group(1)
        web = re.search(r'SUPABASE_URL:\s*"([^"]+)"', open(os.path.join(RAIZ, "config.js"), encoding="utf-8").read()).group(1)
        if web.rstrip("/") != s.url: sys.exit("El secreto SUPABASE_URL no es el del proyecto de esta web. No sigo.")

    def pide(s, metodo, ruta, cuerpo=None, token=None, servicio=False, cab=None):
        c = {"apikey": s.serv if servicio else s.publica, "Content-Type": "application/json", **(cab or {})}
        if servicio and s.serv.startswith("ey"): c["Authorization"] = "Bearer " + s.serv
        if token: c["Authorization"] = "Bearer " + token
        for intento in range(3):
            try:
                rq = urllib.request.Request(s.url + ruta, method=metodo, headers=c, data=None if cuerpo is None else json.dumps(cuerpo).encode())
                with urllib.request.urlopen(rq, timeout=40) as r: t = r.read().decode(); return json.loads(t) if t.strip() else None
            except urllib.error.HTTPError as e:
                t = e.read().decode("utf-8", "replace")
                try: j = json.loads(t)
                except ValueError: j = {}
                m = j.get("message") or j.get("msg") or j.get("error_description") or t[:200]
                if j.get("code") == "P0001": raise Regla(m)
                if e.code in (429, 502, 503, 504) and intento < 2 and (metodo == "GET" or e.code == 429): time.sleep(5 * (intento + 1)); continue
                raise Fallo(f"{metodo} {ruta.split('?')[0]}: {e.code} {j.get('code') or ''} {m}")
            except (urllib.error.URLError, TimeoutError) as e:
                if intento < 2 and metodo == "GET": time.sleep(5); continue
                raise Fallo(f"{metodo} {ruta.split('?')[0]}: {e}")

    # -- cuentas de los bots (clave de servicio)
    def bots(s):
        us, p = [], 1
        while True:
            d = s.pide("GET", f"/auth/v1/admin/users?page={p}&per_page=200", servicio=True)["users"]; us += d; p += 1
            if len(d) < 200: break
        return {u["email"]: u["id"] for u in us if (u.get("app_metadata") or {}).get("bot") is True and re.fullmatch(r"bot-\d\d@example\.com", u.get("email") or "")}

    def crear(s, correo, nombre):
        import secrets
        return s.pide("POST", "/auth/v1/admin/users", {"email": correo, "password": secrets.token_urlsafe(40), "email_confirm": True, "app_metadata": {"bot": True}, "user_metadata": {"nombre": nombre}}, servicio=True)["id"]

    def borrar(s, uid): s.pide("DELETE", f"/auth/v1/admin/users/{uid}", servicio=True)

    def sesion(s, correo, uid):
        """Abre sesión sin guardar ninguna contraseña y sin mandar correos: enlace de un solo uso que se canjea aquí mismo."""
        d = s.pide("POST", "/auth/v1/admin/generate_link", {"type": "magiclink", "email": correo}, servicio=True)
        h = d.get("hashed_token") or (d.get("properties") or {}).get("hashed_token")
        return Cuenta(s, s.pide("POST", "/auth/v1/verify", {"type": "magiclink", "token_hash": h})["access_token"], uid)

    def todo(s, tabla, cols="*", **eq): return Cuenta(s, None, None, True).sel(tabla, cols, **eq)


class Cuenta:
    """Lo que puede hacer una cuenta: lo mismo que la web."""
    def __init__(s, sb, token, uid, servicio=False): s.sb, s.tk, s.uid, s.sv = sb, token, uid, servicio
    def _q(s, eq): return "".join(f"&{k}=eq.{urllib.parse.quote(str(v), safe='')}" for k, v in eq.items())
    def sel(s, tabla, cols="*", **eq):
        out = []
        while True:
            d = s.sb.pide("GET", f"/rest/v1/{tabla}?select={cols}{s._q(eq)}", token=s.tk, servicio=s.sv, cab={"Range-Unit": "items", "Range": f"{len(out)}-{len(out) + 999}"})
            out += d
            if len(d) < 1000: return out
    def ins(s, tabla, fila): s.sb.pide("POST", f"/rest/v1/{tabla}", fila, token=s.tk, cab={"Prefer": "return=minimal"})
    def cambia(s, tabla, datos, **eq): s.sb.pide("PATCH", f"/rest/v1/{tabla}?{s._q(eq)[1:]}", datos, token=s.tk, cab={"Prefer": "return=minimal"})
    def quita(s, tabla, **eq): s.sb.pide("DELETE", f"/rest/v1/{tabla}?{s._q(eq)[1:]}", token=s.tk, cab={"Prefer": "return=minimal"})
    def rpc(s, f, **a): return s.sb.pide("POST", f"/rest/v1/rpc/{f}", a, token=s.tk)


# ---------------------------------------------------------------- lo que sabe cualquiera
def fecha(t): return t if isinstance(t, datetime) else datetime.fromisoformat(str(t).replace("Z", "+00:00"))


class Liga:
    def __init__(s, c, ahora):
        s.ahora = ahora
        s.eq = {e["id"]: e for e in c.sel("equipos", "id,corto,liga,categoria")}
        s.jug = {j["id"]: j for j in c.sel("jugadores", "id,nombre,equipo_id,valoracion")}
        s.jor = sorted(c.sel("jornadas", "n,abre,cierre,fin"), key=lambda j: j["n"])
        s.aj = {a["clave"]: a["valor"] for a in c.sel("ajustes", "clave,valor")}
        s.por_equipo = defaultdict(Counter); jugados = Counter()
        for p in c.sel("partidos", "semana,local,visitante,goles_local"):
            for e in (p["local"], p["visitante"]):
                s.por_equipo[e][p["semana"]] += 1
                if p["goles_local"] is not None: jugados[e] += 1
        s.hist = defaultdict(lambda: [0, 0])
        for r in c.sel("resultados", "jugador_id,jugados,ganados"): h = s.hist[r["jugador_id"]]; h[0] += r["jugados"]; h[1] += r["ganados"]
        medias = defaultdict(list)
        for j in s.jug.values(): medias[s.division(j["id"])].append(j["valoracion"] or 0)
        medias = {k: sum(v) / len(v) for k, v in medias.items()}
        s.gana, s.ritmo = {}, {}
        for i, j in s.jug.items():
            ju, ga = s.hist[i]; v = (j["valoracion"] or 0) - medias[s.division(i)]
            base = min(.88, max(.12, .5 + v / 110)); peso = ju / (ju + 8)
            s.gana[i] = base * (1 - peso) + (ga / ju if ju else 0) * peso
            s.ritmo[i] = min(2.0, (ju + .7) / (jugados[j["equipo_id"]] + 1))         # partidos individuales por encuentro de su equipo
        s.INI = s.aj["jornada_inicio"]
        s.abierta = next((j["n"] for j in s.jor if j["n"] >= s.INI and fecha(j["abre"]) <= ahora < fecha(j["cierre"])), None)
        s.quedan = next(((fecha(j["cierre"]) - ahora).total_seconds() / 3600 for j in s.jor if j["n"] == s.abierta), 0)      # horas hasta que se bloquee
        s.proximas = [j["n"] for j in s.jor if j["n"] >= s.INI and ahora < fecha(j["cierre"])]

    def sexo(s, i): return s.eq[s.jug[i]["equipo_id"]]["liga"]
    def division(s, i): e = s.eq[s.jug[i]["equipo_id"]]; return e["liga"] + e["categoria"]
    def nom(s, i): return s.jug[i]["nombre"]
    def precio(s, i):
        b = math.floor(s.aj["precio_base"] * math.exp(s.aj["precio_pendiente"] / 1000 * (s.jug[i]["valoracion"] or 0)) / 100 + .5) * 100
        return math.floor(b * s.aj["honor_precio_pct"] / 100 / 100 + .5) * 100 if s.division(i)[1] == "H" else b
    def espera(s, i, n):
        """Puntos que se esperan de un jugador en una jornada."""
        return s.por_equipo[s.jug[i]["equipo_id"]][n] * s.ritmo[i] * s.gana[i] * s.aj["puntos_victoria"]
    def futuro(s, i): return sum(w * s.espera(i, n) for w, n in zip((1, .7, .5, .35), s.proximas))
    def fuerza(s, e): v = sorted((j["valoracion"] or 0 for j in s.jug.values() if j["equipo_id"] == e), reverse=True)[:3]; return sum(v) / max(1, len(v))


def miles(n): return f"{int(n):,}".replace(",", ".") + " €"


# ---------------------------------------------------------------- un presidente
class Bot:
    def __init__(s, c, liga, forma, dado):
        s.c, s.L, s.f, s.d, s.hecho, s.noes, s.fallos = c, liga, forma, dado, [], [], []

    def haz(s, que, fn):
        """Intenta una acción y apunta qué ha pasado."""
        try: fn()
        except Regla as e: s.noes.append(f"{que}: {e}"); return False
        except Fallo as e: s.fallos.append(f"{que}: {e}"); return False
        s.hecho.append(que); return True

    def mira(s):
        c = s.c
        m = c.rpc("mercado_estado"); s.ocultos = set(m["ocultos"]); s.subastas = m["subastas"]
        s.pl = {r["jugador_id"]: r["precio_pagado"] for r in c.sel("plantilla", "jugador_id,precio_pagado", user_id=c.uid)}
        s.saldo = c.rpc("mi_saldo")[0]["saldo"]
        s.sala = {r["jugador_id"]: r["entrenador"] for r in c.rpc("fichados_sala")}
        s.valor = {i: s.L.futuro(i) * max(.4, s.d.gauss(1, .22)) for i in s.L.jug}      # nivel medio: acierta a grandes rasgos, no siempre
        s.pujados = [x for x in s.subastas if x["mi_puja"]]
        s.vendidos = {a["jugador_id"] for a in c.rpc("actividad_sala", p_limite=50) if a["tipo"] == "venta" and a["user_id"] == c.uid and s.L.ahora - fecha(a["creado"]) < timedelta(days=7)}      # no vuelve a por ellos en una semana
        s.quiere = None      # a quién va a fichar con lo que saque de una venta

    def refresca(s):
        s.pl = {r["jugador_id"]: r["precio_pagado"] for r in s.c.sel("plantilla", "jugador_id,precio_pagado", user_id=s.c.uid)}
        s.saldo = s.c.rpc("mi_saldo")[0]["saldo"]

    def de(s, sx): return [i for i in s.pl if s.L.sexo(i) == sx]
    def cabe(s, i): return len(s.pl) + len(s.pujados) < s.L.aj["max_plantilla"] and sum(s.L.jug[x]["equipo_id"] == s.L.jug[i]["equipo_id"] for x in s.pl) < s.L.aj["max_por_equipo"]
    def nota(s, i, precio=None, alfa=1): return s.valor[i] / (max(1000, precio or s.L.precio(i)) / 10000) ** (s.f["alfa"] * alfa)
    def bloqueados(s):
        """Titulares y suplentes de la jornada que se está jugando: no se venden."""
        n = max((j["n"] for j in s.L.jor if j["n"] >= s.L.INI and fecha(j["cierre"]) <= s.L.ahora < fecha(j["fin"] if isinstance(j["fin"], datetime) else str(j["fin"]) + "T23:59:59+00:00")), default=None)
        return {a["jugador_id"] for a in s.c.sel("alineacion_efectiva", "jugador_id", user_id=s.c.uid, jornada=n)} if n else set()

    # -- mercado
    def libres(s, tambien=()):
        en = {x["jugador_id"] for x in s.subastas}; no = s.vendidos - set(tambien)
        return [i for i in s.L.jug if i not in no and i not in s.ocultos and i not in en and i not in s.sala and i not in s.pl and s.cabe(i)]

    def ficha(s, i):
        p = s.L.precio(i)
        if s.haz(f"ficha a {s.L.nom(i)} por {miles(p)}", lambda: s.c.ins("plantilla", {"user_id": s.c.uid, "jugador_id": i})):
            s.refresca(); s.sala[i] = "yo"; return True
        s.sala[i] = "?"; return False                                                    # otro se ha adelantado: que no lo intente más hoy

    def fichajes(s):
        if s.quiere and s.quiere in s.libres() and s.L.precio(s.quiere) <= s.saldo and s.ficha(s.quiere): s.nuevos += 1
        for vuelta in range(8):
            faltan = {sx: max(0, 2 - len(s.de(sx))) for sx in "MF"}; hueco = sum(faltan.values())
            if len(s.pl) >= s.f["tam"] and not hueco: return
            cand = [i for i in s.libres() if s.valor[i] > .3]
            if hueco: cand = [i for i in cand if faltan[s.L.sexo(i)]] or [i for i in s.libres(s.vendidos) if faltan[s.L.sexo(i)]]      # sin nadie más para completar el equipo, vale uno que vendió
            else:
                pocos = min("MF", key=lambda sx: len(s.de(sx))); cand = [i for i in cand if s.L.sexo(i) == pocos or s.d.random() < .3]
                if s.nuevos >= 2: return                                                 # una vez montado el equipo, como mucho dos al día
            barato = min((s.L.precio(i) for i in cand), default=0)
            tope = s.saldo - max(0, hueco - 1) * max(6000, barato * 1.3) - (0 if hueco else 100000 * s.f["caja"])
            cand = [i for i in cand if s.L.precio(i) <= tope]
            if not cand: return
            if s.ficha(max(cand, key=lambda i: s.nota(i, alfa=.5 if hueco else 1))): s.nuevos += 0 if hueco else 1

    def subasta(s):
        if any(len(s.de(sx)) < 2 for sx in "MF"): return
        for x in sorted(s.subastas, key=lambda x: -s.nota(x["jugador_id"], x["minimo"])):
            i, mio = x["jugador_id"], x["mi_puja"]
            if i in s.sala or i in s.pl or i in s.vendidos or (not mio and (not s.cabe(i) or len(s.pujados) >= 2)): continue
            if mio:
                if s.d.random() > .12: continue
                puja = mio * 1.05
            else:
                peor = min(s.valor[k] for k in s.pl)
                if s.valor[i] < .8 * peor or s.d.random() > .75: continue
                puja = x["minimo"] * (1.02 + s.d.random() * s.f["puja"])
            puja = int(puja // 100 * 100) + 100
            if puja > s.saldo + (mio or 0) - 3000: continue
            if s.haz(f"puja {miles(puja)} por {s.L.nom(i)}", lambda: s.c.rpc("pujar", pid=i, cantidad=puja)):
                if not mio: s.pujados.append({**x, "mi_puja": puja})
                s.refresca()

    def traspasos(s):
        """Compra a otros presidentes lo que tengan en venta, si le compensa."""
        for o in s.c.rpc("ofertas_sala"):
            i = o["jugador_id"]
            if o["vendedor_id"] == s.c.uid or i in s.pl or i in s.vendidos or not s.cabe(i) or not s.pl: continue
            if o["precio"] > s.saldo - 4000 or o["precio"] > s.L.precio(i) * 1.15 or s.valor[i] < sorted(s.valor[k] for k in s.pl)[len(s.pl) // 2] or s.d.random() > .7: continue
            if s.haz(f"compra a {s.L.nom(i)} a {o['vendedor']} por {miles(o['precio'])}", lambda: s.c.rpc("comprar_jugador", p_oferta=o["id"])): s.refresca(); return

    def ventas(s):
        if len(s.pl) < 5 and s.saldo >= 0: return
        quietos = s.bloqueados(); mias = {o["jugador_id"]: o for o in s.c.rpc("ofertas_sala") if o["vendedor_id"] == s.c.uid}
        vend = [i for i in s.pl if i not in quietos and (len(s.de(s.L.sexo(i))) > 2 or s.saldo < 0)]
        if not vend: return
        peor = min(vend, key=lambda i: s.valor[i]); cobro = s.pl[peor] * .5
        mejor = max((i for i in s.L.jug if i not in s.vendidos and i not in s.ocultos and i not in s.sala and i not in s.pl and s.L.sexo(i) == s.L.sexo(peor) and i not in {x["jugador_id"] for x in s.subastas}
                     and s.L.precio(i) <= s.saldo + cobro - 2000), key=lambda i: s.valor[i], default=None)
        mejora = mejor and s.valor[mejor] > 1.6 * s.valor[peor] + .5
        if s.saldo < 0 or (mejora and (s.d.random() < .35 or (peor in mias and s.L.ahora - fecha(mias[peor]["creada"]) > timedelta(days=2)))):
            if s.haz(f"vende a {s.L.nom(peor)} al banco por {miles(cobro)}", lambda: s.c.quita("plantilla", user_id=s.c.uid, jugador_id=peor)):
                s.refresca(); s.sala.pop(peor, None); s.vendidos.add(peor); s.quiere = mejor if mejora else None; return
        if peor not in mias and (mejora or s.valor[peor] < .5 or len(s.pl) > s.f["tam"]) and s.d.random() < s.f["trato"]:
            pide = int(s.L.precio(peor) * s.d.uniform(.75, 1.15) // 100 * 100)
            s.haz(f"pone en venta a {s.L.nom(peor)} por {miles(pide)}", lambda: s.c.rpc("ofrecer_jugador", p_jugador=peor, p_precio=pide))
        elif peor in mias and not mejora and s.d.random() < .2:
            s.haz(f"retira de la venta a {s.L.nom(peor)}", lambda: s.c.rpc("retirar_oferta", p_jugador=peor))

    def ofertas(s):
        """Con la jornada en juego: ofertas y cláusulas por jugadores de otros, y defensa de los propios."""
        mias = s.c.rpc("ofertas_compra_mias"); clau = {x["jugador_id"]: x for x in s.c.rpc("clausulas_sala")}
        for o in mias:
            if o["tipo"] != "recibida" or s.d.random() > .5: continue
            k = clau.get(o["jugador_id"]); sube = min(s.d.choice([1000, 2000, 3000]), (k["tope"] - k["clausula"]) if k else 0)
            if sube >= 1000 and sube < s.saldo * .3: s.haz(f"blinda a {s.L.nom(o['jugador_id'])} con {miles(sube)}", lambda: s.c.rpc("blindar_jugador", p_jugador=o["jugador_id"], p_importe=sube)) and s.refresca()
        if not s.c.rpc("ventana_ofertas") or any(o["tipo"] == "mia" for o in mias) or s.d.random() > s.f["trato"] or not s.pl: return
        peor = min(s.valor[k] for k in s.pl); cand = []
        for i, k in clau.items():
            suelo = s.L.precio(i) + k["blindaje"]
            if k["user_id"] != s.c.uid and fecha(k["protegido_hasta"]) < s.L.ahora and s.cabe(i) and s.valor[i] > 1.4 * peor and suelo <= s.saldo * .8: cand.append((s.valor[i] / suelo, i, suelo, k["clausula"]))
        if not cand: return
        _, i, suelo, cl = max(cand); da = min(cl, int(suelo * s.d.uniform(1.03, 1.35) // 100 * 100) + 100, int(s.saldo // 100 * 100))
        if s.d.random() < .15 and cl <= s.saldo * .8: s.haz(f"paga la cláusula de {s.L.nom(i)}: {miles(cl)}", lambda: s.c.rpc("pagar_clausula", p_jugador=i)) and s.refresca()
        elif da >= suelo: s.haz(f"ofrece {miles(da)} por {s.L.nom(i)}", lambda: s.c.rpc("hacer_oferta", p_jugador=i, p_precio=da)) and s.refresca()

    # -- equipo
    def alinea(s):
        n = s.L.abierta
        if n is None or not s.pl: return
        ideal, cap, d = {}, None, random.Random(f"{s.f['nombre']} {n}")            # el mismo criterio toda la jornada: no cambia de idea cada día
        for sx in "MF":
            xs = sorted(s.de(sx), key=lambda i: -(s.L.espera(i, n) + .01 * s.L.futuro(i)) * max(.6, random.Random(f"{s.f['nombre']} {n} {i}").gauss(1, .12)))
            for i in xs[:2]: ideal[i] = "titular"
            if xs[2:]: ideal[xs[2]] = "reserva"
        tit = [i for i in ideal if ideal[i] == "titular"]
        if tit: cap = max(tit, key=lambda i: s.L.espera(i, n) * max(.7, d.gauss(1, .12)))
        lee = lambda: {a["jugador_id"]: (a["rol"], a["capitan"]) for a in s.c.sel("alineaciones", "jugador_id,rol,capitan", user_id=s.c.uid, jornada=n)}
        fijada = bool(s.c.sel("alineaciones_fijadas", "jornada", user_id=s.c.uid, jornada=n)); ahora = lee()
        if fijada and {i: r for i, (r, _) in ahora.items()} == ideal and cap in ahora and ahora[cap][1]: s.titulares = tit; return
        if not s.haz(f"prepara la alineación de la J{n}", lambda: s.c.rpc("fijar_alineacion", p_jornada=n)): return
        ahora = lee()
        for i, (r, _) in ahora.items():
            if ideal.get(i) != r: s.haz(f"quita a {s.L.nom(i)}", lambda: s.c.quita("alineaciones", user_id=s.c.uid, jornada=n, jugador_id=i))
        for i, r in ideal.items():
            if ahora.get(i, ("",))[0] != r: s.haz(f"alinea a {s.L.nom(i)} ({r})", lambda: s.c.ins("alineaciones", {"user_id": s.c.uid, "jornada": n, "jugador_id": i, "rol": r}))
        if cap: s.haz(f"capitán: {s.L.nom(cap)}", lambda: s.c.rpc("poner_capitan", p_jornada=n, p_jugador=cap))
        s.titulares = tit

    def despacho(s):
        """Entrenador, táctica y patrocinador: uno por jornada."""
        n, t = s.L.abierta, getattr(s, "titulares", [])
        if n is None or len(t) < 3: return
        ent = sorted(s.c.sel("entrenadores_semana", "jornada,entrenador,tactica", user_id=s.c.uid), key=lambda x: x["jornada"]); pat = sorted(s.c.sel("patrocinio_semana", "jornada,patrocinador", user_id=s.c.uid), key=lambda x: x["jornada"])
        ga = sum(s.L.espera(i, n) for i in t) / s.L.aj["puntos_victoria"]; ju = sum(s.L.espera(i, n) / max(.05, s.L.gana[i]) for i in t) / s.L.aj["puntos_victoria"]
        proB = [i for i in t if s.L.division(i)[1] == "H"]
        if not any(x["jornada"] == n for x in ent) and (not ent or s.d.random() < .35):
            e = s.d.choice(["cantera", "capitan"]) if len(proB) >= 3 else s.d.choice(["capitan", "capitan", "estratega", "fisio", "ojeador"] + (["contable"] * 2 if n >= s.L.aj["coste_jornada_inicio"] else []))
            tac = "ofensiva" if ju and ga / ju > .62 else "defensiva" if ju and ga / ju < .45 else s.d.choice([None, "ofensiva", "defensiva"])
            if not ent or (ent[-1]["entrenador"], ent[-1]["tactica"]) != (e, tac): s.haz(f"entrenador: {e}" + (f", táctica {tac}" if tac else ""), lambda: s.c.rpc("poner_entrenador", p_jornada=n, p_entrenador=e, p_tactica=tac))
        if not any(x["jornada"] == n for x in pat):
            a = s.L.aj; gan = dict(banco=a["pat_banco"], sportline=a["pat_sportline"] * ga, aegis=a["pat_aegis"] * (ju - ga), valdes=sum(s.L.precio(i) for i in t) * a["pat_valdes"] / 1000, alcor=a["pat_alcor"] * sum(s.L.por_equipo[s.L.jug[i]["equipo_id"]][n] > 0 for i in proB))
            p = max(gan, key=lambda k: gan[k] * max(.5, s.d.gauss(1, .2)))
            if not pat or pat[-1]["patrocinador"] != p: s.haz(f"patrocinador: {p}", lambda: s.c.rpc("poner_patrocinador", p_jornada=n, p_patrocinador=p))

    def informe(s):
        """Informe del analista: a veces lo compra, si va sobrado. No le cambia el juego: es para probar el cobro."""
        n, pr = s.L.abierta, s.L.aj.get("informe_precio")
        if n is None or pr is None or s.saldo < 12000 or s.d.random() > .25: return
        if s.c.sel("informes", "jornada", user_id=s.c.uid, jornada=n): return
        s.refresca(); antes = s.saldo
        if s.haz(f"compra el informe del analista por {miles(pr)}", lambda: s.c.rpc("comprar_informe", p_jornada=n)):
            s.refresca()
            if s.saldo != antes - pr: s.fallos.append(f"informe: tenía {miles(antes)} y se queda con {miles(s.saldo)}")

    def reto(s):
        """Doble o nada: contesta si le han retado y, si no, se anima a retar. Los más lanzados (los que más pujan) lo hacen antes; el último día, casi todos."""
        d = next((x for x in s.c.rpc("duelos_sala") if x["jornada"] == s.L.abierta and x["b"] and s.c.uid in (x["a"], x["b"])), None); imp = s.L.aj.get("duelo_reto"); osado = s.f["puja"]
        if not d or imp is None or "reto" not in d: return
        s.refresca(); antes = s.saldo; rv = d["b_nombre"] if d["a"] == s.c.uid else d["a_nombre"]
        if d["reto"] == "pedido" and d["reto_por"] != s.c.uid:
            if s.saldo <= d["reto_importe"] + 2000 and s.L.quedan >= 30: return      # ahora no le llega: espera por si consigue el dinero
            si = s.saldo > d["reto_importe"] + 2000 and s.d.random() < .5 + osado; gasto = d["reto_importe"] if si else 0
            ok = s.haz(f"{'acepta' if si else 'no acepta'} el doble o nada de {rv}", lambda: s.c.rpc("responder_reto", p_duelo=d["id"], p_acepta=si))
        elif d["reto"] is None and s.saldo > imp + 2000 and s.d.random() < (.8 if s.L.quedan < 30 else .15 + osado): gasto = imp; ok = s.haz(f"reta a doble o nada a {rv}", lambda: s.c.rpc("retar_duelo", p_duelo=d["id"]))
        else: return
        if ok:
            s.refresca()
            if s.saldo != antes - gasto: s.fallos.append(f"doble o nada: tenía {miles(antes)} y se queda con {miles(s.saldo)}")

    # -- lo demás
    def porra(s):
        e = (s.c.rpc("porra_estado") or {}).get("actual")
        if not e or not e.get("abierta"): return
        fav = lambda m: ("L" if s.L.fuerza(m["local"]) + 4 >= s.L.fuerza(m["visitante"]) else "V") if s.d.random() < .82 else s.d.choice("LV")
        if e.get("quiniela") and not e.get("enviada"): s.haz("envía la quiniela", lambda: s.c.rpc("enviar_quiniela", p_semana=e["semana"], p_picks=[{"jornada": m["jornada"], "local": m["local"], "ganador": fav(m)} for m in e["quiniela"]]))
        a = e.get("apuesta")
        if a and not a.get("mia") and s.saldo > 9000 and s.d.random() < .6:
            imp = s.d.choice([1000, 1000, 2000, 3000]); s.haz(f"apuesta {miles(imp)}", lambda: s.c.rpc("apostar", p_semana=e["semana"], p_ganador=fav(a), p_importe=imp)) and s.refresca()

    def reacciona(s):
        if s.d.random() > .35: return
        ya = {r["actividad_id"] for r in s.c.rpc("reacciones_sala") if r["user_id"] == s.c.uid}
        cosas = [a for a in s.c.rpc("actividad_sala", p_limite=20) if a["user_id"] != s.c.uid and a["id"] not in ya and s.L.ahora - fecha(a["creado"]) < timedelta(days=2)]
        pique = [a for a in cosas if a["tipo"].startswith("reto")]      # los retos son lo que más comentan
        if cosas: a = s.d.choice(pique or cosas); em = s.d.choice("😂🔥😱" if a["tipo"] == "reto_no" else "🔥👏😱" if pique else "👏🔥😂😱💸"); s.haz(f"reacciona {em} a un movimiento de {a['nombre']}", lambda: s.c.rpc("reaccionar", p_actividad=a["id"], p_emoji=em))

    def dia(s):
        """Un día: entra, mira y hace lo que puede y le conviene."""
        s.nuevos = 0
        pasos = [("entrar", lambda: (s.c.rpc("resolver_ofertas_compra"), s.c.rpc("asegurar_duelos"), s.c.rpc("resolver_duelos"), s.mira())), ("ventas", s.ventas), ("traspasos", s.traspasos), ("fichajes", s.fichajes), ("subastas", s.subasta),
                 ("ofertas", s.ofertas), ("alineación", s.alinea), ("despacho", s.despacho), ("informe", s.informe), ("doble o nada", s.reto), ("quiniela", s.porra), ("reacciones", s.reacciona), ("avisos", lambda: s.c.rpc("sincronizar_avisos"))]
        for nombre, f in pasos:
            try: f()
            except (Regla, Fallo) as e:
                s.fallos.append(f"{nombre}: {e}")
                if nombre == "entrar": return


# ---------------------------------------------------------------- la sala
def busca_sala(sb):
    salas, quiere = sb.todo("salas", "id,nombre,codigo"), (os.environ.get("SALA") or "").strip()
    ss = [x for x in salas if x["nombre"].lower() == quiere.lower()] if quiere else salas
    if len(ss) != 1: sys.exit(f"No sé en qué sala jugar: hay {len(ss)}" + (f" con el nombre «{quiere}»." if quiere else ". Pon su nombre en SALA."))
    return ss[0]


def presidentes(sb, sala): return [p for p in sb.todo("perfiles", "id,nombre,es_admin", sala_id=sala["id"]) if not p["es_admin"]]


def completa(sb, sala, meta, di):
    """Crea cuentas de bot hasta que la sala tenga `meta` presidentes."""
    hay = sb.bots(); faltan = meta - len(presidentes(sb, sala))
    for k, f in enumerate(BOTS, 1):
        if faltan <= 0: break
        correo = CORREO % k
        if correo in hay and sb.todo("perfiles", "id", id=hay[correo], sala_id=sala["id"]): continue
        uid = hay.get(correo) or sb.crear(correo, f["nombre"]); c = sb.sesion(correo, uid); d = random.Random(correo)
        if not c.sel("perfiles", "id", id=uid): c.ins("perfiles", {"id": uid, "nombre": f["nombre"]})
        c.rpc("unirse_sala", p_codigo=sala["codigo"])
        c1, c2 = d.sample(range(12), 2); c.cambia("perfiles", {"escudo": f"{d.choice(ESCUDO[0])}.{d.choice(ESCUDO[1])}.{c1}.{c2}.{d.choice(ESCUDO[2])}"}, id=uid)
        di(f"- Se une **{f['nombre']}**"); faltan -= 1
    if faltan > 0: di(f"- Faltan {faltan} para llegar a {meta}: no hay más bots definidos.")


def comprueba(sb, sala, c, liga):
    """Reglas que deben cumplirse siempre, mirando la sala entera después de jugar."""
    mal, a = [], liga.aj; ids = {p["id"]: p["nombre"] for p in presidentes(sb, sala)}
    pl = [r for r in sb.todo("plantilla", "user_id,jugador_id") if r["user_id"] in ids]; dueno = defaultdict(list); de = defaultdict(list)
    for r in pl: dueno[r["jugador_id"]].append(ids[r["user_id"]]); de[r["user_id"]].append(r["jugador_id"])
    mal += [f"{liga.nom(j)} está en dos plantillas: {', '.join(x)}" for j, x in dueno.items() if len(x) > 1]
    for u, js in de.items():
        if len(js) > a["max_plantilla"]: mal.append(f"{ids[u]} tiene {len(js)} jugadores")
        mal += [f"{ids[u]} tiene {k} de {liga.eq[e]['corto']}" for e, k in Counter(liga.jug[j]["equipo_id"] for j in js).items() if k > a["max_por_equipo"]]
    al = defaultdict(list)
    for r in sb.todo("alineaciones", "user_id,jornada,jugador_id,rol,capitan"):
        if r["user_id"] in ids: al[r["user_id"], r["jornada"]].append(r)
    for (u, n), rs in al.items():
        quien = f"Alineación de {ids[u]} en la J{n}"
        for sx in "MF":
            t = [r["rol"] for r in rs if liga.sexo(r["jugador_id"]) == sx]
            if t.count("titular") > 2 or t.count("reserva") > 1: mal.append(f"{quien}: demasiados en {sx}")
        if sum(r["capitan"] for r in rs) > 1: mal.append(f"{quien}: dos capitanes")
        if n == liga.abierta: mal += [f"{quien}: {liga.nom(r['jugador_id'])} no es suyo" for r in rs if r["jugador_id"] not in de[u]]
    futuras = {j["n"] for j in liga.jor if fecha(j["cierre"]) > liga.ahora}
    cobros = Counter(r["nombre"] for r in c.sel("puntos_usuario", "nombre,jornada,puntos,euros") if r["jornada"] in futuras and (r["euros"] or r["puntos"]))
    mal += [f"{n} ya ha cobrado {k} jornadas que no se han jugado" for n, k in cobros.items()]
    return mal


def main(sb=None, ahora=None, que=None, semilla=None):
    que = que or (sys.argv[1] if len(sys.argv) > 1 else "mirar"); sb = sb or Supabase(); ahora = ahora or datetime.now(timezone.utc)
    lin = []; di = lambda t: (lin.append(t), print(t, flush=True))
    malo = 0
    try: malo = _main(sb, ahora, que, semilla, di)
    finally:
        r = os.environ.get("GITHUB_STEP_SUMMARY")
        if r: open(r, "a", encoding="utf-8").write("\n".join(lin) + "\n")
    return malo


def _main(sb, ahora, que, semilla, di):
    if que not in ("empezar", "jugar", "mirar", "borrar"): sys.exit("Acción desconocida: " + que)
    hay = sb.bots()
    if que == "borrar":
        for correo, uid in sorted(hay.items()): sb.borrar(uid)
        di(f"Borrados {len(hay)} bots y todo lo suyo."); return 0
    sala = busca_sala(sb); di(f"## Bots de prueba · sala «{sala['nombre']}»\n")
    if que == "mirar": di(f"Hay {len(presidentes(sb, sala))} presidentes, {sum(p['id'] in hay.values() for p in presidentes(sb, sala))} de ellos bots. No he tocado nada."); return 0
    if que == "jugar" and not hay: di("No hay bots. Para crearlos, lanza el workflow a mano con la acción «empezar»."); return 0
    completa(sb, sala, int(os.environ.get("PRESIDENTES") or 10), di); hay = sb.bots()
    enla = {p["id"] for p in presidentes(sb, sala)}; juegan = [(k, f, hay[CORREO % k]) for k, f in enumerate(BOTS, 1) if hay.get(CORREO % k) in enla]
    dado = random.Random(semilla if semilla is not None else f"{ahora:%Y-%m-%d %H}"); dado.shuffle(juegan)      # cada día empieza uno distinto
    malo, liga, noes = 0, None, 0
    for k, f, uid in juegan:
        try:
            c = sb.sesion(CORREO % k, uid); liga = liga or Liga(c, ahora); nom = c.sel("perfiles", "nombre", id=uid)[0]["nombre"]
            if nom != f["nombre"]: c.cambia("perfiles", {"nombre": f["nombre"]}, id=uid)          # por si se les ha cambiado el nombre arriba
            b = Bot(c, liga, f, random.Random(dado.random())); b.dia()
        except Fallo as e: di(f"### {f['nombre']}\n- ❌ No ha podido entrar: {e}"); malo += 1; continue
        di(f"### {f['nombre']} · {miles(getattr(b, 'saldo', 0))} · {len(getattr(b, 'pl', []))} jugadores")
        for t in b.hecho or ["hoy no hace nada"]: di("- " + t)
        for t in b.noes: di("- ✋ " + t)
        for t in b.fallos: di("- ❌ " + t)
        malo += len(b.fallos); noes += len(b.noes)
    mal = comprueba(sb, sala, c, liga) if liga else []
    di("\n## Comprobaciones"); di("Todo en orden." if not mal and not malo else "")
    for t in mal: di("- ❌ " + t)
    if malo: di(f"- ❌ {malo} acciones han fallado (están marcadas arriba)")
    if noes: di(f"- ✋ {noes} veces el juego ha dicho que no a una jugada (normal si otro se adelanta)")
    return len(mal) + malo


if __name__ == "__main__": sys.exit(1 if main() else 0)
