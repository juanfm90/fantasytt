#!/usr/bin/env python3
"""Calendario de la liga francesa (Pro A y Pro B, 2026-27) -> datos/francia.json, datos/francia.js (demo) y supabase/fr_2_calendario.sql.

Fuente: https://www.fftt.com/pro/<proam|proad|probm|probd>/calendrier (consultado el 2026-12-21). Solo partidos por jugar.
Ejecuta `python3 datos/generar_francia.py` tras corregir una fecha aquí. No necesita red.
"""
import collections, datetime, json, os
RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
F = datetime.date.fromisoformat

# clave corta: (nombre corto, nombre en la web de la FFTT)
EQUIPOS = {
 "proam": {"rouen": ("Rouen", "SPO ROUEN TT 1"), "hennebont": ("Hennebont", "GV HENNEBONT 1"), "chartres": ("Chartres", "C'CHARTRES TT 1"),
           "bruille": ("Bruille", "BRUILLE CTT 1"), "stdenis": ("Saint-Denis", "ST-DENIS TT93 1"), "thorigne": ("Thorigné-Fouillard", "THORIGNE TT 1"),
           "romagne": ("La Romagne", "ROMAGNE (LA) 1"), "nimes": ("Nîmes-Montpellier", "NIMES / MONTPELLIER ALLIANCE 1"),
           "angers": ("Angers", "LOUPS ANGERS TT 1"), "roanne": ("Roanne", "ROANNE LNTT 1")},
 "proad": {"metz": ("Metz", "METZ TT 1"), "poitiers": ("Poitiers", "POITIERS 86 TTACC 1"), "etival": ("Étival-Clairefontaine", "ETIVAL-CLAIREFONTAINE A.S.R.T.T 1"),
           "nimes": ("Nîmes-Montpellier", "NIMES / MONTPELLIER ALLIANCE 1"), "stquentin": ("Saint-Quentin", "ST QUENTIN TT 1"), "stdenis": ("Saint-Denis", "ST-DENIS TT93 1"),
           "joue": ("Joué-lès-Tours", "JOUE LES TOURS TT 1"), "quevilly": ("Grand-Quevilly", "GRAND-QUEVILLY ALCL 1"), "lille": ("Lys-Lille Métropole", "LYS LILLE METROPOLE CP 1"),
           "stpierre": ("Entente Saint-Pierraise", "SAINT PIERRAISE ENT 1"), "quimper": ("Quimper", "QUIMPER CORNOUAILLE TT 1"), "lemans": ("Le Mans", "LE MANS SARTHE TT 1")},
 "probm": {"miramas": ("Miramas", "MIRAMAS AS 1"), "nantes": ("Nantes", "NANTES TT 1"), "amiens": ("Amiens", "AMIENS STT 1"), "frejus": ("Fréjus", "FREJUS AMSL 1"),
           "lille": ("Lille Métropole", "LILLE METROPOLE TT 1"), "compiegne": ("Pays Compiégnois", "COMPIEGNOIS TT 1"), "caen": ("Caen", "CAEN TTC 1"), "lehavre": ("Le Havre", "LE HAVRE ATT 1"),
           "pontoise": ("Pontoise-Cergy", "PONTOISE-CERGY 1"), "courbevoie": ("Courbevoie", "COURBEVOIE STT 1"), "proville": ("Proville", "PROVILLE ASL 1"), "boulogne": ("Boulogne-Billancourt", "BOULOGNE BILLANCOURT AC 1")},
 "probd": {"leers": ("Leers", "LEERS OSTT 1"), "issy": ("Issy/Antony", "UNION ISSY/ANTONY 1"), "lemans2": ("Le Mans 2", "LE MANS SARTHE 2"), "schiltigheim": ("Schiltigheim", "SCHILTIGHEIM SU 1"),
           "stpierre2": ("Entente Saint-Pierraise 2", "SAINT PIERRAISE ENT 2"), "paris13": ("Paris 13", "PARIS 13 TT 1"), "courbevoie": ("Courbevoie", "COURBEVOIE STT 1"), "argentan": ("Argentan", "ARGENTAN BAYARD 1")},
}
# división: (prefijo del id, sexo, categoría del juego: S = Pro A, H = Pro B)
DIV = {"proam": ("fam", "M", "S"), "proad": ("faf", "F", "S"), "probm": ("fbm", "M", "H"), "probd": ("fbf", "F", "H")}

# "división jornada" y una línea por día: AAAA-MM-DD local-visitante ...
CALENDARIO = """
proam 9
2027-01-05 chartres-bruille stdenis-thorigne rouen-hennebont romagne-nimes angers-roanne
proam 10
2027-01-08 chartres-hennebont romagne-bruille angers-nimes thorigne-roanne
2027-01-10 stdenis-rouen
proam 11
2027-01-10 hennebont-romagne nimes-thorigne
2027-01-12 rouen-chartres bruille-angers roanne-stdenis
proam 12
2027-01-22 romagne-rouen
2027-01-26 chartres-stdenis angers-hennebont thorigne-bruille roanne-nimes
proam 13
2027-02-08 stdenis-nimes chartres-romagne
2027-02-09 rouen-angers hennebont-thorigne bruille-roanne
proam 14
2027-03-02 thorigne-rouen roanne-hennebont nimes-bruille angers-chartres romagne-stdenis
proam 15
2027-03-16 stdenis-bruille chartres-thorigne rouen-roanne hennebont-nimes romagne-angers
proam 16
2027-04-06 nimes-rouen bruille-hennebont roanne-chartres thorigne-romagne angers-stdenis
proam 17
2027-04-09 romagne-roanne angers-thorigne
2027-04-11 rouen-bruille stdenis-hennebont chartres-nimes
proam 18
2027-04-13 hennebont-rouen bruille-chartres nimes-romagne roanne-angers thorigne-stdenis
proad 7
2027-01-07 metz-poitiers
2027-01-22 etival-nimes stquentin-stdenis joue-quevilly lille-stpierre
2027-01-24 quimper-lemans
proad 8
2027-01-19 lemans-stpierre
2027-01-24 stdenis-etival poitiers-joue
2027-01-26 nimes-metz stquentin-lille quevilly-quimper
proad 9
2027-02-08 stpierre-quevilly
2027-02-09 lille-lemans metz-stdenis etival-stquentin quimper-poitiers joue-nimes
proad 10
2027-03-12 stquentin-metz
2027-03-14 stdenis-joue etival-lille quevilly-lemans poitiers-stpierre
proad 11
2027-03-16 stpierre-nimes lille-quevilly metz-etival joue-stquentin quimper-stdenis lemans-poitiers
probm 7
2027-01-08 miramas-nantes amiens-frejus lille-compiegne caen-lehavre pontoise-courbevoie proville-boulogne
probm 8
2027-01-10 amiens-miramas boulogne-lille compiegne-nantes
2027-01-12 lehavre-proville courbevoie-caen frejus-pontoise
probm 9
2027-01-22 nantes-boulogne proville-courbevoie
2027-01-25 pontoise-amiens
2027-01-26 miramas-compiegne lille-lehavre caen-frejus
probm 10
2027-02-09 amiens-caen lehavre-nantes pontoise-miramas frejus-proville courbevoie-lille boulogne-compiegne
probm 11
2027-03-14 nantes-courbevoie compiegne-lehavre lille-frejus miramas-boulogne caen-pontoise proville-amiens
probd 8
2027-01-15 leers-issy
2027-01-16 lemans2-schiltigheim stpierre2-paris13
2027-01-17 courbevoie-argentan
probd 9
2027-01-23 schiltigheim-leers issy-stpierre2
2027-01-24 paris13-courbevoie argentan-lemans2
probd 10
2027-02-05 leers-argentan
2027-02-06 stpierre2-schiltigheim lemans2-courbevoie
2027-02-07 paris13-issy
probd 11
2027-03-13 schiltigheim-paris13 lemans2-leers
2027-03-14 courbevoie-issy argentan-stpierre2
probd 12
2027-04-09 leers-courbevoie
2027-04-10 stpierre2-lemans2
2027-04-11 paris13-argentan issy-schiltigheim
probd 13
2027-05-21 leers-stpierre2
2027-05-22 lemans2-paris13
2027-05-23 courbevoie-schiltigheim argentan-issy
probd 14
2027-05-29 schiltigheim-argentan stpierre2-courbevoie
2027-05-30 paris13-leers issy-lemans2
"""
# La FFTT aún no ha puesto fecha (sale "1 de enero" y sin hora): no se cargan hasta que la publique.
SIN_FECHA = [("proad", 10, "nimes", "quimper")]
PREVIA = (F("2026-09-22"), F("2026-12-29"))   # jornada 0: lo jugado antes de empezar. Solo para estadísticas y valoración, no puntúa.
ABRE_J1 = datetime.date(2026, 12, 22)   # apertura de la J1, adelantada


def partidos():
    out, div, jor = [], None, None
    for ln in CALENDARIO.strip().splitlines():
        a, *r = ln.split()
        if a in DIV: div, jor = a, int(r[0]); continue
        for p in r:
            l, v = p.split("-"); assert l in EQUIPOS[div] and v in EQUIPOS[div] and l != v, ln
            out.append({"div": div, "jornada": jor, "fecha": a, "local": f"{DIV[div][0]}-{l}", "visitante": f"{DIV[div][0]}-{v}"})
    return out


def comprobar(ps):
    """Cada equipo juega exactamente una vez por jornada de su división y ningún cruce local-visitante se repite."""
    falta = {(d, j, x) for d, j, l, v in SIN_FECHA for x in (l, v)}
    g = collections.defaultdict(list)
    for p in ps: g[p["div"], p["jornada"]] += [p["local"], p["visitante"]]
    for (d, j), eqs in g.items():
        esperados = sorted(f"{DIV[d][0]}-{k}" for k in EQUIPOS[d] if (d, j, k) not in falta)
        assert sorted(eqs) == esperados, (d, j, set(esperados) ^ set(eqs))
    c = collections.Counter((p["local"], p["visitante"]) for p in ps); assert max(c.values()) == 1, c.most_common(2)


def jornadas(ps):
    """Jornada del juego = racha de días de partido. Un solo día de descanso entre medias no la corta: hacen falta dos o más días libres.
    Se bloquea a las 00:00 del día del primer partido y la siguiente se abre a las 00:00 del día después del último. La J1 se abre antes (ABRE_J1).
    Ojo: con la liga en marcha, cambiar fechas puede juntar o partir jornadas y mover su número. Compara la lista antes de aplicar el SQL."""
    rachas = []
    for d in sorted({F(p["fecha"]) for p in ps}):
        if rachas and (d - rachas[-1][-1]).days <= 2: rachas[-1].append(d)
        else: rachas.append([d])
    out, abre = [], ABRE_J1
    for n, ds in enumerate(rachas, 1):
        out.append({"n": n, "abre": abre, "fecha": ds[0], "fin": ds[-1]}); abre = ds[-1] + datetime.timedelta(days=1)
    return out


def main():
    ps = partidos(); comprobar(ps); js = jornadas(ps)
    for p in ps: p["semana"] = next(j["n"] for j in js if F(p["fecha"]) <= j["fin"])
    eqs = [{"id": f"{DIV[d][0]}-{k}", "corto": c, "nombre": c, "fftt": f, "liga": DIV[d][1], "categoria": DIV[d][2], "div": d} for d, x in EQUIPOS.items() for k, (c, f) in x.items()]
    q = lambda s: "'" + s.replace("'", "''") + "'"
    datos = {"temporada": "2026-2027", "consulta": "2026-12-21", "fuente": "https://www.fftt.com/pro/", "equipos": eqs, "partidos": ps,
             "jornadas": [{**j, **{k: j[k].isoformat() for k in ("abre", "fecha", "fin")}} for j in js],
             "sin_fecha": [{"div": d, "jornada": j, "local": f"{DIV[d][0]}-{l}", "visitante": f"{DIV[d][0]}-{v}"} for d, j, l, v in SIN_FECHA]}
    json.dump(datos, open(os.path.join(RAIZ, "datos", "francia.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    open(os.path.join(RAIZ, "datos", "francia.js"), "w", encoding="utf-8").write("window.FRANCIA = " + json.dumps(datos, ensure_ascii=False) + ";\n")   # para la demo
    ts = lambda d: f"timestamp '{d} 00:00' at time zone 'Europe/Madrid'"
    fj = [f"  (0, '{PREVIA[0]}', {ts(PREVIA[0])}, '{PREVIA[1]}', {ts(PREVIA[0])})"] + [f"  ({j['n']}, '{j['fecha']}', {ts(j['fecha'])}, '{j['fin']}', {ts(j['abre'])})" for j in js]
    sql = f"""-- Calendario francés 2026-27: Pro A y Pro B, masculina y femenina. GENERADO por datos/generar_francia.py: no lo edites a mano.
-- Ejecuta DESPUÉS de fr_1_reglas.sql. Se puede repetir para actualizar fechas (no borra nada ni toca resultados).
-- Fuente: https://www.fftt.com/pro/ (consultado el {datos['consulta']}). {len(eqs)} equipos, {len(js)} jornadas de juego y {len(ps)} partidos por jugar.
-- La jornada 0 agrupa lo jugado antes de empezar: sirve para estadísticas y valoraciones, no puntúa.
-- Sin fecha en la FFTT (no se cargan): {'; '.join(f"{EQUIPOS[d][l][0]} - {EQUIPOS[d][v][0]} ({d}, jornada {j})" for d, j, l, v in SIN_FECHA)}.
begin;
insert into public.equipos (id, corto, nombre, liga, categoria, competicion) values
""" + ",\n".join(f"  ({q(e['id'])}, {q(e['corto'])}, {q(e['nombre'])}, '{e['liga']}', '{e['categoria']}', 'FR')" for e in eqs) + """
on conflict (id) do update set corto = excluded.corto, nombre = excluded.nombre, liga = excluded.liga, categoria = excluded.categoria, competicion = excluded.competicion;

insert into public.jornadas (n, fecha, cierre, fin, abre) values
""" + ",\n".join(fj) + """
on conflict (n) do update set fecha = excluded.fecha, cierre = excluded.cierre, fin = excluded.fin, abre = excluded.abre;

insert into public.partidos (jornada, fecha, local, visitante, semana) values
""" + ",\n".join(f"  ({p['jornada']}, '{p['fecha']}', {q(p['local'])}, {q(p['visitante'])}, {p['semana']})" for p in ps) + """
on conflict (jornada, local) do update set fecha = excluded.fecha, visitante = excluded.visitante, semana = excluded.semana;

-- Si el calendario nuevo tiene menos jornadas, sobran las últimas (falla, sin cambiar nada, si alguna ya se ha usado).
delete from public.jornadas where n > """ + str(len(js)) + """;
commit;
"""
    open(os.path.join(RAIZ, "supabase", "fr_2_calendario.sql"), "w", encoding="utf-8").write(sql)
    print(f"{len(eqs)} equipos, {len(ps)} partidos")
    for j in js:
        c = collections.Counter(p["div"] for p in ps if p["semana"] == j["n"])
        print(j["n"], "abre", j["abre"], "| bloquea", j["fecha"], "| fin", j["fin"], "| días para editar", (j["fecha"] - j["abre"]).days, dict(c))


if __name__ == "__main__": main()
