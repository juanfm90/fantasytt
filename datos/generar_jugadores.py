#!/usr/bin/env python3
"""Jugadores franceses: lee balances_fr.txt y puntos_fftt.txt y genera supabase/fr_4_jugadores.sql y datos/jugadores_fr.js (demo).

Quien no tiene puntos oficiales en puntos_fftt.txt recibe un valor PROVISIONAL deducido de su puesto francés
(interpolando entre los jugadores del mismo sexo con puntos conocidos). Para corregirlo: añade su línea y vuelve a ejecutar."""
import json, os, re, statistics, unicodedata
from generar_francia import DIV, EQUIPOS, RAIZ

def leer(nombre):
    d, s = {}, None
    for l in open(os.path.join(RAIZ, "datos", nombre), encoding="utf-8"):
        l = l.strip()
        if not l or l[0] == "#": continue
        if l[0] == "[": s = l[1:-1]; assert s in DIV; d[s] = {}; continue
        a = l.split("|"); assert a[0] not in d[s], "repetido: " + l
        d[s][a[0]] = a[1:]
    return d

def slug(t): return re.sub(r"[^a-z0-9]+", "-", unicodedata.normalize("NFD", t).encode("ascii", "ignore").decode().lower()).strip("-")
def bonito(t):
    p = t.split(); k = next((i for i, w in enumerate(p) if w != w.upper()), len(p) - 1)   # APELLIDOS Nombre
    return " ".join(p[k:] + [re.sub(r"[^\W\d_]+", lambda m: m.group(0).capitalize(), w) for w in p[:k]])

def interpolar(puesto, tabla):
    """tabla: {puesto: puntos}; línea recta entre los dos puestos conocidos más cercanos."""
    if puesto in tabla: return tabla[puesto]
    ant = [p for p in tabla if p < puesto]; sig = [p for p in tabla if p > puesto]
    if not ant or not sig: return tabla[min(sig) if sig else max(ant)]
    a, b = max(ant), min(sig)
    return round(tabla[a] + (tabla[b] - tabla[a]) * (puesto - a) / (b - a))

def main():
    bal, pts = leer("balances_fr.txt"), leer("puntos_fftt.txt")
    for d in pts: assert not set(pts[d]) - set(bal[d]), set(pts[d]) - set(bal[d])
    tablas = {}
    for sexo in "MF":
        t = {}
        for d in DIV:
            if DIV[d][1] == sexo:
                for n, (p,) in pts[d].items():
                    if bal[d][n][1]: t.setdefault(int(bal[d][n][1]), []).append(int(p))
        tablas[sexo] = {k: round(statistics.median(v)) for k, v in t.items()}
    perfil = {a[0]: a[1:] for a in (l.strip().split("|") for l in open(os.path.join(RAIZ, "datos", "perfiles_fr.txt"), encoding="utf-8")) if len(a) == 3}
    js = []
    for d in DIV:
        pre, sexo, cat = DIV[d]; minimo = min(int(p) for (p,) in pts[d].values())
        for n, (e, puesto, g, p, forma) in bal[d].items():
            assert e in EQUIPOS[d], (n, e)
            prov = n not in pts[d]
            v = int(pts[d][n][0]) if not prov else interpolar(int(puesto), tablas[sexo]) if puesto else minimo
            js.append({"id": "fr-" + slug(n), "nombre": bonito(n), "equipo": f"{pre}-{e}", "puntos": v, "provisional": prov, "jug": int(g) + int(p), "gan": int(g), "forma": forma, "edad": int((perfil.get("fr-" + slug(n)) or ["", ""])[0] or 0) or None, "mano": (perfil.get("fr-" + slug(n)) or ["", ""])[1] or None})
    ids = [j["id"] for j in js]; assert len(ids) == len(set(ids)), [i for i in ids if ids.count(i) > 1]
    q = lambda s: "'" + s.replace("'", "''") + "'"
    np = sum(j["provisional"] for j in js)
    sql = f"""-- Jugadores franceses 2026-27. GENERADO por datos/generar_jugadores.py: no lo edites a mano.
-- Ejecuta DESPUÉS de fr_3_puntos_fftt.sql. Se puede repetir: actualiza puntos y equipos, y no cambia a nadie de tanda.
-- Fuente: https://www.fftt.com/pro/ (21-12-2026). {len(js)} jugadores; {np} con puntos provisionales (estimados por su puesto francés).
begin;
insert into public.jugadores (id, nombre, equipo_id, puntos_fftt, fftt_provisional) values
""" + ",\n".join(f"  ({q(j['id'])}, {q(j['nombre'])}, {q(j['equipo'])}, {j['puntos']}, {str(j['provisional']).lower()})" for j in js) + """
on conflict (id) do update set nombre = excluded.nombre, equipo_id = excluded.equipo_id,
  -- un valor provisional nunca pisa a uno oficial
  puntos_fftt      = case when excluded.fftt_provisional and not jugadores.fftt_provisional then jugadores.puntos_fftt else excluded.puntos_fftt end,
  fftt_provisional = excluded.fftt_provisional and jugadores.fftt_provisional;

-- Lo jugado antes de empezar (jornada 0): solo estadística, no puntúa.
insert into public.resultados (jornada, jugador_id, jugados, ganados, racha) values
""" + ",\n".join(f"  (0, {q(j['id'])}, {j['jug']}, {j['gan']}, '{j['forma']}')" for j in js if j["jug"]) + """
on conflict (jornada, jugador_id) do update set jugados = excluded.jugados, ganados = excluded.ganados, racha = excluded.racha;

-- Reparto al azar en 10 tandas iguales, solo si aún no se ha hecho. Quien llegue después sale libre directamente.
insert into public.liberacion (jugador_id, tanda)
select id, ntile(10) over (order by md5(id || 'fr-2026')) from public.jugadores
 where not exists (select 1 from public.liberacion);
commit;
"""
    open(os.path.join(RAIZ, "supabase", "fr_4_jugadores.sql"), "w", encoding="utf-8").write(sql)
    open(os.path.join(RAIZ, "datos", "jugadores_fr.js"), "w", encoding="utf-8").write("window.JUGADORES_FR = " + json.dumps(js, ensure_ascii=False) + ";\n")
    print(len(js), "jugadores;", np, "provisionales")
    vacios = [f"{DIV[d][0]}-{k}" for d in EQUIPOS for k in EQUIPOS[d] if sum(j["equipo"] == f"{DIV[d][0]}-{k}" for j in js) < 3]
    print("equipos con menos de 3:", vacios)

if __name__ == "__main__": main()
