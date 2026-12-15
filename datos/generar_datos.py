import json, re, unicodedata, collections
B="/tmp/claude-0/-home-claude/6abdc555-28e2-5961-b90d-2e80f5518786/scratchpad/"
d=json.load(open(B+"detalle.json")); l=json.load(open(B+"liga.json"))
teams={t["id"]:t for t in l["equipos"]}
def slug(n):
    n=unicodedata.normalize("NFD",n).encode("ascii","ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+","-",n).strip("-")
players={}; res=collections.defaultdict(dict)   # res[jornada][pid]=[jugados,ganados]
for k,v in d.items():
    j,h,a=k.split("|"); j=int(j)
    for g in v["juegos"]:
        for team,name,won in ((h,g["h"],g["ph"]>g["pa"] if "ph" in g else None),(a,g["a"],None)):
            pass
        hw = g["sh"]>g["sa"]
        for team,name,won in ((h,g["h"],hw),(a,g["a"],not hw)):
            pid=slug(name)
            players.setdefault(pid,{"id":pid,"nombre":name,"equipo":team})
            r=res[j].setdefault(pid,[0,0]); r[0]+=1; r[1]+=int(won)
# jornadas
jor=collections.defaultdict(list)
for m in l["partidos"]: jor[m[0]].append(m)
J=[]
for n in sorted(jor):
    ms=jor[n]; jugada=all(m[4] is not None for m in ms)
    J.append({"n":n,"fecha":min(m[1] for m in ms),"jugada":jugada})
out={"temporada":l["temporada"],"consulta":l["consulta"],"fuente":l["fuente"],
 "equipos":[{"id":t["id"],"corto":t["corto"],"nombre":t["nombre"]} for t in l["equipos"]],
 "jugadores":sorted(players.values(),key=lambda p:p["nombre"]),
 "jornadas":J,
 "resultados":{str(j):res[j] for j in sorted(res)}}
open(B+"fantasy/datos/datos.js","w",encoding="utf-8").write("window.DATOS = "+json.dumps(out,ensure_ascii=False,separators=(",",":"))+";\n")
print(len(players),"jugadores;",sum(1 for x in J if x["jugada"]),"jornadas jugadas;",J[7:10])
# sanity: victorias totales = juegos
tot=sum(r[0] for j in res.values() for r in j.values()); w=sum(r[1] for j in res.values() for r in j.values()); print(tot,w)
