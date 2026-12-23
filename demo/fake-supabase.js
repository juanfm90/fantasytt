// Servidor simulado para probar la web SIN conexión a Supabase.
// Imita las llamadas que usa la web y guarda los datos en este navegador (localStorage).
// No ejecuta el SQL real ni las reglas de seguridad reales: solo sirve para probar el flujo.
(() => {
"use strict";
const FRA = window.FRANCIA;
/* Equipos, calendario, jugadores, puntos FFTT y balance previo reales (datos/francia.js y datos/jugadores_fr.js). Los resultados de las jornadas de juego son SIMULADOS. */
const D = !FRA ? window.DATOS : (() => {
  const ESC = { M: [2400, 4500], F: [1900, 2950] }, sexo = new Map(FRA.equipos.map(e => [e.id, e.liga]));   // igual que supabase/fr_3_puntos_fftt.sql
  const jugadores = [], previa = {};
  for (const j of window.JUGADORES_FR) {
    const [lo, hi] = ESC[sexo.get(j.equipo)];
    jugadores.push({ id: j.id, nombre: j.nombre, equipo: j.equipo, puntos_fftt: j.puntos, fftt_provisional: j.provisional, edad: j.edad, mano: j.mano, valoracion: Math.max(0, Math.min(100, Math.round(100 * (j.puntos - lo) / (hi - lo)))) });
    if (j.jug) previa[j.id] = [j.jug, j.gan, j.forma];
  }
  return { equipos: FRA.equipos, jugadores, resultados: { 0: previa }, partidos: FRA.partidos.map(p => [p.jornada, p.fecha, p.local, p.visitante, null, null]) };
})();
const KEY = FRA ? "fantasy-demo-fr-v3" : "fantasy-demo-db-v12";
// Con ?ahora=... toda la demo (también el navegador) cree que es esa fecha: así se prueban jornadas cerradas.
{ const m = /ahora=([^&#]+)/.exec(location.search); const t = m ? Date.parse(decodeURIComponent(m[1])) : NaN; if (isFinite(t)) { const r0 = Date.now(), d0 = t - r0, n0 = Date.now.bind(Date); Date.now = () => n0() + d0; } }
const uuid = () => "id-" + Math.random().toString(36).slice(2, 10) + Date.now().toString(36).slice(-4);
const codigo = () => Math.random().toString(36).slice(2, 14).padEnd(12, "x");
const AJ = { jornada_inicio: 8, puntos_victoria: 3, max_jugadores: 5, max_por_equipo: 2, max_plantilla: 10, dinero_inicial: 100000, euros_por_punto: 1000, precio_base: 8000, precio_pendiente: 27, honor_precio_pct: 50, honor_puntos_pct: 50, coste_semanal_pct: 1, coste_jornada_inicio: 11, quiniela_premio: 2000, tactica_of_vic: 40, tactica_of_der: 10, tactica_de_vic: 20, tactica_de_jug: 5, pat_banco: 4000, pat_sportline: 1500, pat_aegis: 1500, pat_alcor: 2000, pat_valdes: 20, clausula_pct: 150, clausula_max_pct: 300, clausula_proteccion_dias: 7, clausula_max_semana: 1, ofertas_max: 3, duelo_premio: 5000, duelo_empate: 2500, duelo_reto: 5000, quiniela_partidos: 3, apuesta_minima: 1000, porra_jornada_inicio: 8 };
if (FRA) Object.assign(AJ, { jornada_inicio: 1, porra_jornada_inicio: 1, coste_jornada_inicio: 1, informe_precio: 2000 });
const precioDe = v => Math.round(AJ.precio_base * Math.exp(AJ.precio_pendiente / 1000 * v) / 100) * 100;
const valDe = pid => { const p = jugadores.find(x => x.id === pid); return p && p.valoracion != null ? p.valoracion : 0; };

const catEq = id => { const e = equipos.find(x => x.id === id); return e && e.categoria === "H" ? "H" : "S"; };
const precioJ = pid => { const p = jugadores.find(x => x.id === pid), b = precioDe(valDe(pid)); return p && catEq(p.equipo_id) === "H" ? Math.round(b * AJ.honor_precio_pct / 100 / 100) * 100 : b; };

/* Jornadas del juego (supabase/19_semanas.sql): hasta la J7 las antiguas; desde la J8, una semana (lunes a domingo). Cierre el viernes 00:00, fin el domingo. */
const FIN = [[1, "2026-10-11"], [2, "2026-10-25"], [3, "2026-10-31"], [4, "2026-11-01"], [5, "2026-11-15"], [6, "2026-11-22"], [7, "2026-12-13"]];
const sumaDias = (f, d) => new Date(Date.parse(f + "T12:00:00Z") + d * 864e5).toISOString().slice(0, 10);
if (FRA) FIN.splice(0, FIN.length, [0, "2026-12-29"], ...FRA.jornadas.map(j => [j.n, j.fin]));
else for (let k = 0; k < 28; k++) FIN.push([8 + k, sumaDias("2026-12-20", 7 * k)]);
const semanaDe = f => (FIN.find(x => f <= x[1]) || FIN[FIN.length - 1])[0];
const enFranja = f => { if (FRA) return true; const d = new Date(f + "T12:00:00Z").getUTCDay(); return d === 0 || d >= 5; };
const madrid = f => f + (f >= "2027-03-28" && f < "2027-10-31" ? "T00:00:00+02:00" : "T00:00:00+01:00");

const equipos = D.equipos.map(e => ({ id: e.id, corto: e.corto, nombre: e.nombre, liga: e.liga || "M", categoria: e.categoria || "S", grupo: null, ...(FRA ? { competicion: "FR" } : {}) }));
const jugadores = D.jugadores.map(p => ({ id: p.id, nombre: p.nombre, equipo_id: p.equipo, valoracion: p.valoracion, puntos_fftt: p.puntos_fftt, fftt_provisional: !!p.fftt_provisional, edad: p.edad || null, mano: p.mano || null }));
/* Historial de precios SIMULADO (tabla precios, supabase/fr_9_precios.sql): un cambio al mes como mucho y el último coincide con el precio actual. */
const preciosDemo = () => {
  if (!FRA) return [];
  const hoy = new Date(Date.now()).toISOString().slice(0, 10), dias = ["2026-10-08", "2026-11-09", "2026-12-08", "2027-01-11", "2027-02-09", "2027-03-09", "2027-04-12"].filter(d => d <= hoy), out = [];
  for (const p of jugadores) {
    const e = equipos.find(x => x.id === p.equipo_id), [lo, hi] = e.liga === "F" ? [1900, 2950] : [2400, 4500]; let s = 7; for (const c of p.id) s = (s * 31 + c.charCodeAt(0)) >>> 0;
    const azar = () => (s = (s * 1664525 + 1013904223) >>> 0) / 4294967296, dePts = q => { const b = precioDe(Math.max(0, Math.min(100, Math.round(100 * (q - lo) / (hi - lo))))); return e.categoria === "H" ? Math.round(b * AJ.honor_precio_pct / 100 / 100) * 100 : b; };
    let q = p.puntos_fftt; const xs = dias.map(() => 0); for (let i = dias.length - 1; i >= 0; i--) { xs[i] = dePts(q); if (azar() > .3) q -= Math.round((azar() - .42) * (hi - lo) * .11); }
    xs.forEach((v, i) => { if (!i || v !== xs[i - 1]) out.push({ jugador_id: p.id, desde: dias[i], precio: v, puntos: null }); });
  }
  return out;
};
const jornadas = FRA ? [{ n: 0, abre: "2026-09-22", fecha: "2026-09-22", fin: "2026-12-29" }, ...FRA.jornadas].map(j => ({ n: j.n, fecha: j.fecha, fin: j.fin, cierre: new Date(madrid(j.fecha)).toISOString(), abre: new Date(madrid(j.abre)).toISOString() })) : FIN.map(([n, fin]) => {
  const fecha = n >= 8 ? sumaDias(fin, -2) : D.jornadas.find(x => x.n === n).fecha;
  return { n, fecha, fin, cierre: new Date(madrid(fecha)).toISOString() };
});
const partidos = (D.partidos || []).map(m => ({ jornada: m[0], fecha: m[1], local: m[2], visitante: m[3], goles_local: m[4], goles_visitante: m[5], semana: semanaDe(m[1]) }));
const resultados = [];
for (const [j, m] of Object.entries(D.resultados)) for (const [pid, v] of Object.entries(m)) {   // los partidos del 11 dic (J8 antigua) caen en la J7
  const n = FRA ? +j : Math.min(+j, 7), r = resultados.find(x => x.jornada === n && x.jugador_id === pid);
  if (r) { r.jugados += v[0]; r.ganados += v[1]; r.racha = ((r.racha || "") + (v[2] || "")).slice(-4); } else resultados.push({ jornada: n, jugador_id: pid, jugados: v[0], ganados: v[1], racha: v[2] || "", jug_ap: 0, gan_ap: 0 });
}

const abreDe = j => j.abre ? new Date(j.abre).getTime() : new Date(j.cierre).getTime() - 4 * 864e5;

/* ---------- División de Honor de ejemplo ---------- */
/* Los equipos son los reales; los jugadores, calendarios y resultados son INVENTADOS (semilla fija) solo para probar la demo. */
(function honorDemo() {
  const HO = window.HONOR; if (FRA || !HO) return;
  const rng = seed => () => { seed |= 0; seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
  const R = rng(2026);
  const NM = ["Adrián", "Bruno", "Carlos", "David", "Enzo", "Fran", "Gonzalo", "Hugo", "Iván", "Jorge", "Koldo", "Luis", "Marcos", "Nacho", "Óscar", "Pablo", "Rubén", "Sergio", "Tomás", "Unai"];
  const NF = ["Alba", "Berta", "Carla", "Diana", "Elena", "Faina", "Gema", "Helena", "Irene", "Julia", "Karla", "Laura", "Marta", "Noa", "Olga", "Paula", "Rocío", "Sara", "Tania", "Vera"];
  const AP = ["Aguirre", "Barrios", "Cano", "Duarte", "Espino", "Ferrer", "Gallego", "Herrera", "Ibarra", "Jover", "Lozano", "Marín", "Navas", "Ortega", "Prieto", "Quiroga", "Rivas", "Soler", "Tejedor", "Uribe", "Vidal", "Zabala"];
  const SAB = ["2026-09-26", "2026-10-03", "2026-10-17", "2026-10-24", "2026-10-31", "2026-11-07", "2026-11-14", "2026-11-21", "2026-11-28", "2026-12-12", "2027-01-09", "2027-01-16", "2027-01-23", "2027-01-30", "2027-02-20", "2027-03-06", "2027-03-13", "2027-04-03", "2027-04-10", "2027-04-24", "2027-05-01", "2027-05-08"];
  const ORD = [["A", "Y"], ["B", "X"], ["C", "Z"], ["A", "X"], ["C", "Y"], ["B", "Z"]];
  const slug = t => t.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  const res = {}, stat = {};
  for (const g of HO.grupos) {
    const ids = g.equipos.map(e => e.id), fuerza = {}, plant = {};
    for (const e of g.equipos) {
      equipos.push({ id: e.id, corto: e.corto, nombre: e.nombre, liga: g.sexo, categoria: "H", grupo: g.grupo });
      fuerza[e.id] = 0.3 + R() * 0.4; plant[e.id] = [];
      for (let k = 0; k < (g.sexo === "M" ? 4 : 3); k++) {
        const nom = (g.sexo === "M" ? NM : NF)[Math.floor(R() * 20)] + " " + AP[Math.floor(R() * 22)] + " " + AP[Math.floor(R() * 22)];
        const id = slug(nom + " " + e.id); plant[e.id].push(id); jugadores.push({ id, nombre: nom, equipo_id: e.id, valoracion: null });
      }
    }
    const rondas = [], rot = ids.slice(); if (rot.length % 2) rot.push(null);
    for (let r = 0; r < rot.length - 1; r++) {
      const par = []; for (let i = 0; i < rot.length / 2; i++) { const a = rot[i], b = rot[rot.length - 1 - i]; if (a && b) par.push(r % 2 ? [b, a] : [a, b]); }
      rondas.push(par); rot.splice(1, 0, rot.pop());
    }
    const calendario = rondas.concat(rondas.map(p => p.map(([a, b]) => [b, a])));
    calendario.forEach((par, i) => {
      const nom = i + 1, fecha = SAB[Math.min(i, 21)];
      for (const [loc, vis] of par) {
        let gl = null, gv = null;
        if (nom <= 10) {
          const localGana = R() < fuerza[loc] / (fuerza[loc] + fuerza[vis]), x = Math.floor(R() * 4);
          gl = localGana ? 4 : x; gv = localGana ? x : 4;
          const sg = [...Array(Math.min(gl, 3)).fill(true), ...Array(Math.min(gv, 3)).fill(false)];
          if (gl === 4 && gv < 3) sg.push(true); else if (gv === 4 && gl < 3) sg.push(false);
          sg.sort(() => R() - 0.5);
          const pL = plant[loc].slice().sort(() => R() - 0.5), pV = plant[vis].slice().sort(() => R() - 0.5);
          const L = { A: pL[0], B: pL[1], C: pL[2] }, V = { X: pV[0], Y: pV[1], Z: pV[2] }, sem = semanaDe(fecha);
          sg.forEach((gana, k) => {
            for (const [pid, ok] of [[L[ORD[k][0]], gana], [V[ORD[k][1]], !gana]]) {
              if (!pid) continue;
              const m = (res[sem] = res[sem] || {}), row = (m[pid] = m[pid] || [0, 0, ""]); row[0]++; row[1] += ok ? 1 : 0; row[2] += ok ? "G" : "P";
              const t = (stat[pid] = stat[pid] || [0, 0]); t[0]++; t[1] += ok ? 1 : 0;
            }
          });
        }
        partidos.push({ jornada: nom, fecha, local: loc, visitante: vis, goles_local: gl, goles_visitante: gv, semana: semanaDe(fecha) });
      }
    });
  }
  for (const [sem, m] of Object.entries(res)) for (const [pid, v] of Object.entries(m)) resultados.push({ jornada: +sem, jugador_id: pid, jugados: v[0], ganados: v[1], racha: v[2] });
  const hj = jugadores.filter(p => catEq(p.equipo_id) === "H"), tj = hj.reduce((a, p) => a + (stat[p.id] || [0, 0])[0], 0), tg = hj.reduce((a, p) => a + (stat[p.id] || [0, 0])[1], 0), mu = tj ? tg / tj : 0.5;
  const raw = hj.map(p => { const [j, g] = stat[p.id] || [0, 0]; return (g + 8 * mu) / (j + 8); }), lo = Math.min(...raw), hi = Math.max(...raw);
  hj.forEach((p, i) => { p.valoracion = hi > lo ? Math.round(100 * (raw[i] - lo) / (hi - lo)) : 50; });
})();

const liga = pid => { const j = jugadores.find(x => x.id === pid); const e = j && equipos.find(x => x.id === j.equipo_id); return e ? e.liga : "M"; };
function semilla() {
  const top = jugadores.slice().sort((a, b) => (resultados.filter(r => r.jugador_id === b.id).reduce((s, r) => s + r.ganados, 0)) - (resultados.filter(r => r.jugador_id === a.id).reduce((s, r) => s + r.ganados, 0)));
  const db = { sesion: null, usuarios: {}, perfiles: [], salas: [], ali: [], plant: [], ventas: [], avisos: [], ofertas: [] };
  db.usuarios["admin@demo.es"] = { id: "u-admin", pw: "admin123" };
  db.perfiles.push({ id: "u-admin", nombre: "Admin", sala_id: null, es_admin: true });
  db.salas.push({ id: "s-demo", nombre: "Peña de prueba", codigo: "demo12345678", creado: new Date().toISOString() });
  db.usuarios["pedro@demo.es"] = { id: "u-pedro", pw: "demo1234" };
  db.perfiles.push({ id: "u-pedro", nombre: "Pedro (demo)", sala_id: "s-demo", es_admin: false });
  const sup = top.filter(p => catEq(p.equipo_id) === "S"), hon = jugadores.filter(p => catEq(p.equipo_id) === "H").sort((a, b) => b.valoracion - a.valoracion);
  const H = [...sup.filter(p => liga(p.id) === "M").slice(10, 14), hon.find(p => liga(p.id) === "M")], M = [...sup.filter(p => liga(p.id) === "F").slice(0, 3), hon.find(p => liga(p.id) === "F")];
  [...H, ...M].forEach(p => db.plant.push({ user_id: "u-pedro", jugador_id: p.id, precio_pagado: precioJ(p.id) }));
  db.usuarios["lucia@demo.es"] = { id: "u-lucia", pw: "demo1234" };
  db.perfiles.push({ id: "u-lucia", nombre: "Lucía (demo)", sala_id: "s-demo", es_admin: false });
  [...sup.filter(p => liga(p.id) === "M").slice(0, 3), sup.find(p => liga(p.id) === "F" && !M.includes(p))].forEach(p => db.plant.push({ user_id: "u-lucia", jugador_id: p.id, precio_pagado: precioJ(p.id) }));
  { const g = db.plant.filter(r => r.user_id === "u-lucia").reduce((t, r) => t + r.precio_pagado, 0); if (g > 70000) db.ventas.push({ user_id: "u-lucia", jugador_id: "demo", perdida: -(g - 70000) }); }   // solo demo: que Lucía también tenga saldo
  const gas = db.plant.filter(r => r.user_id === "u-pedro").reduce((t, r) => t + r.precio_pagado, 0); if (gas > 70000) db.ventas.push({ user_id: "u-pedro", jugador_id: "demo", perdida: -(gas - 70000) });   // solo demo: deja saldo para probar
  [H[0], H[4]].forEach(p => db.ali.push({ user_id: "u-pedro", jornada: AJ.jornada_inicio, jugador_id: p.id, rol: "titular" }));
  [M[0], M[3]].forEach(p => db.ali.push({ user_id: "u-pedro", jornada: AJ.jornada_inicio, jugador_id: p.id, rol: "titular" }));
  db.ali.push({ user_id: "u-pedro", jornada: AJ.jornada_inicio, jugador_id: H[2].id, rol: "reserva" });
  // Solo demo: más entrenadores en la sala, para probar la clasificación (top 5, "Tu posición", "Mostrar más") y las alineaciones ajenas.
  const sm = sup.filter(p => liga(p.id) === "M"), sf = sup.filter(p => liga(p.id) === "F");
  ["Lucía (demo)", "Marcos Vela", "Irene Costa", "Dani Ferrer", "Nuria Soto", "Álex Pardo", "Sara Beltrán", "Hugo Marín", "Paula Roca"].forEach((nom, i) => {
    let id = "u-lucia"; if (i) { id = "u-c" + i; db.perfiles.push({ id, nombre: nom, sala_id: "s-demo", es_admin: false }); }
    [sm[(i * 3 + 20) % sm.length], sm[(i * 3 + 21) % sm.length], sf[(i * 2 + 12) % sf.length], sf[(i * 2 + 13) % sf.length]].forEach((p, k) => db.ali.push({ user_id: id, jornada: AJ.jornada_inicio, jugador_id: p.id, rol: "titular", capitan: k === 0 }));
  });
  { const pl = db.plant.find(r => r.user_id === "u-lucia"), sd = db.salas[0]; if (pl && sd) db.ofertas.push({ id: 1, sala_id: sd.id, vendedor: "u-lucia", jugador_id: pl.jugador_id, precio: Math.round(precioJ(pl.jugador_id) * 1.1 / 100) * 100, estado: "activa", creada: Date.now() - 36e5 }); }   // solo demo
  return db;
}
let db;
try { db = JSON.parse(localStorage.getItem(KEY)); } catch (e) {}
if (!db || !db.perfiles || !db.ventas) db = semilla();
{ const E0 = { "u-lucia": "redondo.rayas.8.10.corona", "u-c1": "rombo.mitad.9.0.rayo", "u-c2": "hexagono.punta.6.4.luna", "u-c5": "blason.banda.0.2.estrella", "u-c6": "banderin.cuartos.7.8.llama" }; db.perfiles.forEach(x => { if (!x.escudo && E0[x.id]) x.escudo = E0[x.id]; }); }   // demo: algunos ya tienen escudo
const guardar = () => { try { localStorage.setItem(KEY, JSON.stringify(db)); } catch (e) {} };
const clone = x => JSON.parse(JSON.stringify(x));
const E = message => ({ data: null, error: { message } });
const OK = data => ({ data: clone(data), error: null });

const yoId = () => db.sesion;
const yo = () => db.perfiles.find(p => p.id === yoId());
const miSala = () => (yo() || {}).sala_id || null;
// Actividad de la sala (supabase/26_actividad.sql): se apunta al fichar, ganar una subasta, traspasar o vender.
function rpcDuelos(fn, a) {
  const uid = yoId(); if (!uid) return E("Inicia sesión");
  const sala = miSala(); db.duelos = db.duelos || [];
  const SEM = /semanas=1/.test(location.search + location.hash);
  const fin = j => new Date(j.fin + "T00:00:00Z").getTime();
  const nom = id => (db.perfiles.find(x => x.id === id) || {}).nombre;
  const aviso = (user_id, clave, titulo, texto) => { if (!db.avisos.some(x => x.user_id === user_id && x.clave === clave)) db.avisos.push({ id: db.avisos.length + 1, user_id, clave, tipo: "resultados", titulo, texto, creado: Date.now(), leido: false }); };
  const emparejar = j => {
    if (db.duelos.some(x => x.sala_id === sala && x.jornada === j.n)) return;
    let arr = db.perfiles.filter(x => x.sala_id === sala && !x.es_admin).map(x => x.id).sort((x, y) => h32(x + j.n) - h32(y + j.n));
    if (arr.length < 2) return;
    const veces = (x, y) => db.duelos.filter(z => z.sala_id === sala && ((z.a === x && z.b === y) || (z.a === y && z.b === x))).length;
    const nuevo = (a, b) => db.duelos.push({ id: db.duelos.length + 1, sala_id: sala, jornada: j.n, a, b, estado: "pendiente", pts_a: null, pts_b: null, ganador: null, premio_a: 0, premio_b: 0, reto: null, reto_por: null, reto_importe: null });
    if (arr.length % 2) { const bye = arr.map((x, o) => ({ x, o, c: db.duelos.filter(z => z.sala_id === sala && z.a === x && !z.b).length })).sort((p, q) => p.c - q.c || p.o - q.o)[0].x; arr = arr.filter(x => x !== bye); nuevo(bye, null); }
    let mejor = null, mejorc = 1e9;
    for (let k = 1; k <= 40 && mejorc > 0; k++) {   // varios repartos: nos quedamos con el que menos rivales repite
      let rest = arr.slice().sort((x, y) => h32(x + j.n + k) - h32(y + j.n + k)), c = 0; const cand = [];
      while (rest.length) { const u = rest.shift(); const p = rest.map((x, o) => ({ x, o, c: veces(u, x) })).sort((p, q) => p.c - q.c || p.o - q.o)[0].x; c += veces(u, p); rest = rest.filter(x => x !== p); cand.push([u, p]); }
      if (c < mejorc) { mejorc = c; mejor = cand; }
    }
    (mejor || []).forEach(([u, p]) => nuevo(u, p));
    db.duelos.filter(x => x.sala_id === sala && x.jornada === j.n).forEach(x => { aviso(x.a, "duelo-" + j.n, "Duelo de la semana", x.b ? "Esta semana te toca contra " + nom(x.b) + ". Gana quien sume más puntos." : "Esta semana descansas: tus puntos se comparan con la media de la sala."); if (x.b) aviso(x.b, "duelo-" + j.n, "Duelo de la semana", "Esta semana te toca contra " + nom(x.a) + ". Gana quien sume más puntos."); });
    guardar();
  };
  if (fn === "asegurar_duelos") {
    if (!sala || esAdmin()) return OK(null);
    const sorted = jornadas.filter(j => j.n >= AJ.jornada_inicio).sort((x, y) => x.n - y.n);
    for (const j of sorted) {
      const enSemana = Date.now() >= abreDe(j) && Date.now() < new Date(j.cierre).getTime();
      if (enSemana || (SEM && Date.now() > fin(j) + 864e5)) emparejar(j);
    }
    return OK(null);
  }
  if (fn === "resolver_duelos") {
    let hechos = 0; const bp = puntosBase();
    const pts = (u, n) => (bp.find(r => r.user_id === u && r.jornada === n) || { puntos: 0 }).puntos;
    for (const x of db.duelos.filter(z => z.sala_id === sala && z.estado === "pendiente")) {
      const j = jornadas.find(z => z.n === x.jornada); if (!j || Date.now() < fin(j) + 2 * 864e5 || !resultados.some(r => r.jornada === x.jornada)) continue;
      const pa = pts(x.a, x.jornada); let pb, gan;
      if (!x.b) { const ms = db.perfiles.filter(p => p.sala_id === sala && !p.es_admin); pb = Math.round(ms.reduce((t, p) => t + pts(p.id, x.jornada), 0) / ms.length); gan = pa > ms.reduce((t, p) => t + pts(p.id, x.jornada), 0) / ms.length ? x.a : null; }
      else { pb = pts(x.b, x.jornada); gan = pa > pb ? x.a : pb > pa ? x.b : null; }
      const tab = !gan && x.b;
      Object.assign(x, { estado: "resuelto", pts_a: pa, pts_b: pb, ganador: gan, premio_a: gan === x.a ? AJ.duelo_premio : tab ? AJ.duelo_empate : 0, premio_b: gan === x.b ? AJ.duelo_premio : tab ? AJ.duelo_empate : 0 });
      if (x.reto === "aceptado") { const i = x.reto_importe; for (const u of [x.a, x.b]) if (!gan || gan === u) db.ventas.push({ user_id: u, jugador_id: "reto-" + x.jornada, perdida: -(gan ? 2 * i : i) }); }
      if (x.premio_a) db.ventas.push({ user_id: x.a, jugador_id: "duelo-" + x.jornada, perdida: -x.premio_a });
      if (x.b && x.premio_b) db.ventas.push({ user_id: x.b, jugador_id: "duelo-" + x.jornada, perdida: -x.premio_b });
      for (const u of [x.a, x.b].filter(Boolean)) aviso(u, "duelo-res-" + x.id, !x.b ? (gan ? "Has superado a la media" : "No has superado a la media") : !gan ? "Duelo en tablas" : gan === u ? "Has ganado el duelo" : "Has perdido el duelo", !x.b ? "Tus " + pa + " puntos contra una media de " + pb + "." : nom(x.a) + " " + pa + " - " + pb + " " + nom(x.b) + ".");
      if (x.reto === "aceptado" && gan) x[gan === x.a ? "premio_a" : "premio_b"] += x.reto_importe;   // lo que se enseña como premio
      hechos++;
    }
    if (hechos) guardar();
    return OK(hechos);
  }
 if (/reto=1/.test(location.search)) {   // demo: tu rival te reta
    const x = db.duelos.find(z => z.estado === "pendiente" && z.b && !z.reto && !db.retoDemo && (z.a === uid || z.b === uid) && editable(z.jornada));
    if (x) { const rv = x.a === uid ? x.b : x.a; db.retoDemo = true; Object.assign(x, { reto: "pedido", reto_por: rv, reto_importe: AJ.duelo_reto }); evento("reto", rv, null, AJ.duelo_reto, uid); aviso(uid, "reto-" + x.id, nom(rv) + " te reta a doble o nada", "Cada uno pone 5.000 € y quien gane el duelo se lo lleva todo. Contesta en Equipo antes de que se bloquee la jornada."); guardar(); }
  }
  if (fn === "retar_duelo" || fn === "responder_reto") {
    const x = db.duelos.find(z => z.id === a.p_duelo && (z.a === uid || z.b === uid)); if (!x || !x.b) return E("Ese duelo no es tuyo"); const rv = x.a === uid ? x.b : x.a;
    if (x.estado !== "pendiente" || !editable(x.jornada)) return E("Solo se puede retar con la jornada abierta");
    if (fn === "retar_duelo" ? x.reto : x.reto !== "pedido" || x.reto_por === uid) return E("En este duelo ya se ha lanzado el doble o nada");
    if ((fn === "retar_duelo" || a.p_acepta) && saldoDe(uid).saldo < AJ.duelo_reto) return E("No tienes dinero suficiente");
    if (fn === "retar_duelo") Object.assign(x, { reto: "pedido", reto_por: uid, reto_importe: AJ.duelo_reto }); else { x.reto = a.p_acepta ? "aceptado" : "rechazado"; if (a.p_acepta) for (const u of [x.a, x.b]) db.ventas.push({ user_id: u, jugador_id: "reto-" + x.jornada, perdida: x.reto_importe }); }
    evento(fn === "retar_duelo" ? "reto" : a.p_acepta ? "reto_si" : "reto_no", uid, null, x.reto_importe, rv); guardar(); return OK(null);
  }
  if (fn === "duelos_sala") return OK(db.duelos.filter(x => x.sala_id === sala).sort((x, y) => y.jornada - x.jornada || x.id - y.id).map(x => ({ ...x, a_nombre: nom(x.a), b_nombre: x.b ? nom(x.b) : null })));
  return OK(null);
}
function rpcClausulas(fn, a) {
  const OKv = v => OK(v), ER = m => E(m);
  const uid = yoId(); if (!uid) return ER("Inicia sesión");
  db.ofc = db.ofc || []; db.clausulazos = db.clausulazos || [];
  const resuelveDe = j => new Date(madrid(sumaDias(j.fin, 1))).getTime();
  const ventana = () => jornadas.find(j => Date.now() >= new Date(j.cierre).getTime() && Date.now() < resuelveDe(j));
  const sigJ = () => ventana() || jornadas.find(j => j.n >= AJ.jornada_inicio && Date.now() < new Date(j.cierre).getTime());
  if (!db.ofcSeed && miSala()) {   // demo: Lucía ya ha ofertado por uno de tus jugadores para poder probar la bandeja
    db.ofcSeed = true;
    const mio = db.plant.find(r => r.user_id === "u-pedro" && catEq(jugadores.find(z => z.id === r.jugador_id).equipo_id) === "S");
    if (mio && sigJ()) db.ofc.push({ id: 1, sala_id: "s-demo", comprador: "u-lucia", vendedor: "u-pedro", jugador_id: mio.jugador_id, jornada: sigJ().n, precio: Math.max(precioJ(mio.jugador_id), Math.min(Math.round(clausulaDe(mio) * 0.8 / 100) * 100, Math.floor((saldoDe("u-lucia").saldo - 500) / 100) * 100)), es_clausula: false, estado: "pendiente", creada: Date.now() - 3600e3 });
  }
  const nombreP = id => (db.perfiles.find(x => x.id === id) || {}).nombre;
  const nomJ = id => (jugadores.find(z => z.id === id) || {}).nombre;
  const dueno = pid => db.plant.find(r => r.jugador_id === pid && mismaSala(r.user_id) && !(db.perfiles.find(x => x.id === r.user_id) || {}).es_admin);
  const aviso = (user_id, clave, titulo, texto) => { if (!db.avisos.some(x => x.user_id === user_id && x.clave === clave)) db.avisos.push({ id: db.avisos.length + 1, user_id, clave, tipo: "traspaso", titulo, texto, creado: Date.now(), leido: false }); };
  const suelo = f => precioJ(f.jugador_id) + (f.blindaje || 0);
  const mover = (v, c, pid, precio) => {
    const fila = db.plant.find(x => x.user_id === v && x.jugador_id === pid); if (!fila) return "Ese jugador ya no está en esa plantilla";
    const disp = saldoDe(c).saldo; if (precio > disp) return "No tienes dinero suficiente: cuesta " + precio + " € y tienes " + disp + " €";
    db.plant = db.plant.filter(x => x !== fila);
    const m = puedeTener(c, pid); if (m) { db.plant.push(fila); return m; }
    db.ventas.push({ user_id: v, jugador_id: pid, perdida: fila.precio_pagado - precio }); quitarDeAbiertas(v, pid);
    db.plant.push({ user_id: c, jugador_id: pid, precio_pagado: precio, creado: Date.now() });
    db.ofc.filter(o => o.jugador_id === pid && o.vendedor === v && o.estado === "pendiente").forEach(o => { o.estado = "retirada"; });
    return null;
  };
  const resolver = () => {   // al terminar la semana: gana la oferta más alta de cada jugador
    let hechos = 0;
    const grupos = {};
    db.ofc.filter(o => o.estado === "pendiente" && Date.now() >= resuelveDe(jornadas.find(j => j.n === o.jornada))).forEach(o => { (grupos[o.jornada + "|" + o.jugador_id] = grupos[o.jornada + "|" + o.jugador_id] || []).push(o); });
    for (const lista of Object.values(grupos)) {
      let ok = false; const nom = nomJ(lista[0].jugador_id);
      for (const o of lista.slice().sort((x, y) => y.precio - x.precio || (y.es_clausula - x.es_clausula) || x.id - y.id)) {
        const f = db.plant.find(r => r.user_id === o.vendedor && r.jugador_id === o.jugador_id);
        if (ok) { o.estado = "perdida"; aviso(o.comprador, "oferta-perdida-" + o.id, "No has conseguido a " + nom, "Otra oferta fue más alta. Tus " + fmtE(o.precio) + " vuelven a estar libres."); continue; }
        if (!f) { o.estado = "anulada"; continue; }
        if (o.precio < suelo(f)) { o.estado = "anulada"; aviso(o.comprador, "oferta-blindado-" + o.id, nom + " se ha blindado", "Su dueño subió la cláusula y tu oferta de " + fmtE(o.precio) + " se queda corta. Tu dinero vuelve a estar libre."); continue; }
        o.estado = "ganada";
        const e = mover(o.vendedor, o.comprador, o.jugador_id, o.precio);
        if (e) { o.estado = "anulada"; aviso(o.comprador, "oferta-anulada-" + o.id, "No se ha podido cerrar la oferta por " + nom, e); continue; }
        ok = true; hechos++;
        evento(o.es_clausula ? "clausula" : "traspaso", o.comprador, o.jugador_id, o.precio, o.vendedor);
        if (o.es_clausula) db.clausulazos.push({ comprador: o.comprador, vendedor: o.vendedor, jugador_id: o.jugador_id, importe: o.precio, creado: Date.now() });
        aviso(o.comprador, "oferta-ganada-" + o.id, nom + " es tuyo", "Tu oferta de " + fmtE(o.precio) + " ha ganado. Ya está en tu plantilla.");
        aviso(o.vendedor, "oferta-vendido-" + o.id, "Te han fichado a " + nom, nombreP(o.comprador) + " se lo lleva por " + fmtE(o.precio) + (o.es_clausula ? " (cláusula)" : "") + ". El dinero ya está en tu saldo.");
      }
    }
    if (hechos) guardar();
    return hechos;
  };
  if (fn === "resolver_ofertas_compra") return OKv(resolver());
  if (fn === "ventana_ofertas") { const j = ventana(); return OKv(j ? [{ jornada: j.n, resuelve: new Date(resuelveDe(j)).toISOString() }] : []); }
  if (fn === "clausulas_sala") return !miSala() ? OKv([]) : OKv(db.plant.filter(r => mismaSala(r.user_id) && !(db.perfiles.find(x => x.id === r.user_id) || {}).es_admin).map(r => ({ jugador_id: r.jugador_id, user_id: r.user_id, nombre: nombreP(r.user_id), clausula: clausulaDe(r), tope: clausulaTope(r), blindaje: r.blindaje || 0, protegido_hasta: new Date(protegidoHasta(r)).toISOString() })));
  if (fn === "ofertas_compra_mias") {
    const res = o => new Date(resuelveDe(jornadas.find(j => j.n === o.jornada))).toISOString();
    const mias = db.ofc.filter(o => o.estado === "pendiente" && o.comprador === uid).map(o => { const f = db.plant.find(r => r.user_id === o.vendedor && r.jugador_id === o.jugador_id); return { id: o.id, tipo: "mia", jugador_id: o.jugador_id, precio: o.precio, es_clausula: o.es_clausula, vendedor_id: o.vendedor, vendedor: nombreP(o.vendedor), resuelve: res(o), clausula: f ? clausulaDe(f) : 0, cuantas: 1 }; });
    const rec = {}; db.ofc.filter(o => o.estado === "pendiente" && o.vendedor === uid).forEach(o => { rec[o.jugador_id] = rec[o.jugador_id] || { o, n: 0 }; rec[o.jugador_id].n++; });
    return OKv(mias.concat(Object.values(rec).map(({ o, n }) => { const f = db.plant.find(r => r.user_id === uid && r.jugador_id === o.jugador_id); return { id: 0, tipo: "recibida", jugador_id: o.jugador_id, precio: null, es_clausula: false, vendedor_id: uid, vendedor: null, resuelve: res(o), clausula: f ? clausulaDe(f) : 0, cuantas: n }; })));
  }
  if (esAdmin()) return ER("La cuenta de administrador no hace traspasos");
  if (!miSala()) return ER("Únete a una sala con un enlace de invitación para jugar");
  if (fn === "comprar_informe") {
    if (!editable(a.p_jornada)) return ER("El informe solo se puede comprar con la jornada abierta");
    db.inf = db.inf || []; if (db.inf.some(x => x.user_id === uid && x.jornada === a.p_jornada)) return OKv(null);
    const disp = saldoDe(uid).saldo; if (AJ.informe_precio > disp) return ER("No tienes dinero suficiente: el informe cuesta " + AJ.informe_precio + " € y tienes " + disp + " €");
    db.inf.push({ user_id: uid, jornada: a.p_jornada }); db.ventas.push({ user_id: uid, jugador_id: "informe-" + a.p_jornada, perdida: AJ.informe_precio }); guardar(); return OKv(null);
  }
  if (fn === "blindar_jugador") {
    const f = db.plant.find(r => r.user_id === uid && r.jugador_id === a.p_jugador); if (!f) return ER("Ese jugador no está en tu plantilla");
    const imp = Math.round((a.p_importe || 0) / 100) * 100; if (imp < 1000) return ER("Blindar cuesta como mínimo 1.000 €");
    const cl = clausulaDe(f), tope = clausulaTope(f);
    if (cl >= tope) return ER("Ya está blindado al máximo (" + tope + " €)");
    if (cl + imp > tope) return ER("La cláusula no puede pasar de " + tope + " €: como mucho puedes subirla " + (tope - cl) + " €");
    const disp = saldoDe(uid).saldo; if (imp > disp) return ER("No tienes dinero suficiente: blindar cuesta " + imp + " € y tienes " + disp + " €");
    f.blindaje = (f.blindaje || 0) + imp; db.ventas.push({ user_id: uid, jugador_id: a.p_jugador, perdida: imp }); guardar(); return OKv(null);
  }
  if (fn === "retirar_oferta_compra") { db.ofc.filter(o => o.id === a.p_id && o.comprador === uid && o.estado === "pendiente").forEach(o => { o.estado = "retirada"; }); guardar(); return OKv(null); }
  if (fn === "pagar_clausula" || fn === "hacer_oferta") {
    const f = dueno(a.p_jugador);
    const vj = ventana(); if (!vj) return ER("Solo puedes ofertar con la alineación del rival a la vista: desde que se bloquea la jornada hasta que termina");
    if (!f) return ER("Ese jugador no está fichado por nadie de tu sala: puedes ficharlo directamente");
    if (f.user_id === uid) return ER("Ese jugador ya es tuyo");
    if (Date.now() < protegidoHasta(f)) return ER("Está protegido: lo fichó hace poco. Podrás ofertar por él el " + new Date(protegidoHasta(f)).toLocaleString("es-ES", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }));
    const cl = clausulaDe(f), pr = fn === "pagar_clausula" ? cl : a.p_precio, min = suelo(f);
    if (pr == null || pr < min) return ER("La oferta mínima por este jugador es " + min + " €");
    if (pr > cl) return ER("Su cláusula es " + cl + " €: no hace falta ofrecer más");
    const esc = pr >= cl;
    db.ofc.filter(o => o.comprador === uid && o.jugador_id === a.p_jugador && o.estado === "pendiente").forEach(o => { o.estado = "retirada"; });
    if (db.ofc.filter(o => o.comprador === uid && o.estado === "pendiente").length >= AJ.ofertas_max) return ER("Ya tienes " + AJ.ofertas_max + " ofertas pendientes: retira alguna o espera a que se resuelvan");
    if (esc && db.ofc.filter(o => o.comprador === uid && o.es_clausula && ["pendiente", "ganada"].includes(o.estado) && o.jornada === vj.n).length >= AJ.clausula_max_semana) return ER("Solo puedes pagar " + AJ.clausula_max_semana + " cláusula por semana");
    const disp = saldoDe(uid).saldo; if (pr > disp) return ER("No tienes dinero suficiente: ofreces " + pr + " € y tienes " + disp + " € libres");
    const id = db.ofc.length + 1; db.ofc.push({ id, sala_id: miSala(), comprador: uid, vendedor: f.user_id, jugador_id: a.p_jugador, jornada: vj.n, precio: pr, es_clausula: esc, estado: "pendiente", creada: Date.now() });
    aviso(f.user_id, "oferta-" + vj.n + "-" + a.p_jugador, "Quieren a " + nomJ(a.p_jugador), "Alguien ha ofertado por él. Si quieres defenderlo, sube su cláusula antes de que se resuelva.");
    guardar(); return OKv(null);
  }
  return OKv(null);
}
const fmtE = n => String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ".") + " €";
const refCl = r => Math.max(r.precio_pagado, precioJ(r.jugador_id));
const clausulaTope = r => Math.round(refCl(r) * AJ.clausula_max_pct / 100 / 100) * 100;
const clausulaDe = r => Math.min(Math.round(refCl(r) * AJ.clausula_pct / 100 / 100) * 100 + (r.blindaje || 0), clausulaTope(r));
const protegidoHasta = r => (r.creado || 0) + AJ.clausula_proteccion_dias * 864e5;
const evento = (tipo, uid, jid, importe, otro) => { const p = db.perfiles.find(x => x.id === uid); if (!p || !p.sala_id || p.es_admin) return; (db.actividad = db.actividad || []).push({ id: Date.now() + Math.random(), sala_id: p.sala_id, tipo, user_id: uid, jugador_id: jid, importe, otro_id: otro || null, creado: Date.now() }); };
const esAdmin = () => !!(yo() && yo().es_admin);
const mismaSala = uid => { const p = db.perfiles.find(x => x.id === uid); return !!(p && p.sala_id && p.sala_id === miSala()); };
const cerrada = n => Date.now() >= new Date(jornadas.find(j => j.n === n).cierre).getTime();
/* Alineación semanal (supabase/20_alineacion_semanal.sql): editable de lunes 00:00 a viernes 00:00; una semana sin alineación propia hereda la anterior. */
const editable = n => { const j = jornadas.find(x => x.n === n); return !!j && n >= AJ.jornada_inicio && Date.now() >= abreDe(j) && !cerrada(n); };
const isoSem = f => { const d = new Date(f + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() - (d.getUTCDay() + 6) % 7 + 3); const e = new Date(Date.UTC(d.getUTCFullYear(), 0, 4)); return 1 + Math.round(((d - e) / 864e5 - 3 + (e.getUTCDay() + 6) % 7) / 7); };
const wDe = n => FRA ? "jornada " + n : "W" + String(isoSem(jornadas.find(j => j.n === n).fecha)).padStart(2, "0");
const VENTANA = "La alineación solo se puede cambiar mientras la jornada está abierta";
if (!db.fij) { db.fij = []; for (const a of db.ali) if (!db.fij.some(f => f.user_id === a.user_id && f.jornada === a.jornada)) db.fij.push({ user_id: a.user_id, jornada: a.jornada }); }
const srcDe = (uid, n) => Math.max(-1, ...db.fij.filter(f => f.user_id === uid && f.jornada <= n).map(f => f.jornada));
const aliEf = (uid, n) => { const sr = srcDe(uid, n); return sr < 0 ? [] : db.ali.filter(a => a.user_id === uid && a.jornada === sr).map(a => ({ ...a, jornada: n })); };
const efAll = () => { const out = []; for (const uid of new Set(db.fij.map(f => f.user_id))) for (const j of jornadas) out.push(...aliEf(uid, j.n)); return out; };
const fijar = (uid, n, excluir) => {
  if (db.fij.some(f => f.user_id === uid && f.jornada === n)) return;
  const sr = srcDe(uid, n - 1); db.fij.push({ user_id: uid, jornada: n });
  if (sr < 0) return;
  db.ali.filter(a => a.user_id === uid && a.jornada === sr && a.jugador_id !== excluir && db.plant.some(p => p.user_id === uid && p.jugador_id === a.jugador_id))
    .sort((x, y) => (y.rol === "titular") - (x.rol === "titular")).forEach(a => db.ali.push({ user_id: uid, jornada: n, jugador_id: a.jugador_id, rol: a.rol, capitan: !!a.capitan }));
};
const quitarDeAbiertas = (uid, pid) => {   // al vender: el servidor fija la primera semana abierta sin el jugador y lo saca de las abiertas
  const t = jornadas.find(j => j.n >= AJ.jornada_inicio && !cerrada(j.n)); if (t) fijar(uid, t.n, pid);
  db.ali = db.ali.filter(a => !(a.user_id === uid && a.jugador_id === pid && !cerrada(a.jornada)));
};

/* ---------- Auth ---------- */
const listeners = [];
const sesionObj = id => { const email = Object.keys(db.usuarios).find(e => db.usuarios[e].id === id);
  return { access_token: "demo." + id, refresh_token: "r", expires_in: 3600, token_type: "bearer", user: { id, email, user_metadata: (db.usuarios[email] || {}).meta || {} } }; };
const emitir = (ev, s) => listeners.forEach(f => { try { f(ev, s); } catch (e) {} });
const auth = {
  async getSession() { if (/type=recovery/.test(location.hash) && db.usuarios["pedro@demo.es"]) { db.sesion = db.usuarios["pedro@demo.es"].id; guardar(); history.replaceState(null, "", location.href.split("#")[0]); }   // demo: #access_token=x&type=recovery hace de enlace del correo
    return { data: { session: db.sesion ? sesionObj(db.sesion) : null }, error: null }; },
  onAuthStateChange(f) { listeners.push(f); return { data: { subscription: { unsubscribe() {} } } }; },
  async signUp({ email, password, options }) {
    if (db.usuarios[email]) return { data: { session: null, user: null }, error: { message: "User already registered" } };
    const id = uuid(); db.usuarios[email] = { id, pw: password, meta: (options && options.data) || {} }; db.sesion = id; guardar();
    const s = sesionObj(id); emitir("SIGNED_IN", s); return { data: { session: s, user: s.user }, error: null };
  },
  async signInWithPassword({ email, password }) {
    const u = db.usuarios[email];
    if (!u || u.pw !== password) return { data: { session: null }, error: { message: "Invalid login credentials" } };
    db.sesion = u.id; guardar(); const s = sesionObj(u.id); emitir("SIGNED_IN", s); return { data: { session: s }, error: null };
  },
  async resetPasswordForEmail(email) { console.log("demo: correo de recuperación para " + email); return { data: {}, error: /error/.test(email) ? { message: "Error sending recovery email" } : null }; },
  async updateUser({ password }) { const e = Object.keys(db.usuarios).find(x => db.usuarios[x].id === db.sesion); if (!e) return { data: {}, error: { message: "Auth session missing!" } };
    if (db.usuarios[e].pw === password) return { data: {}, error: { message: "New password should be different from the old password.", code: "same_password" } }; db.usuarios[e].pw = password; guardar(); return { data: { user: sesionObj(db.sesion).user }, error: null }; },
  async signOut() { db.sesion = null; guardar(); emitir("SIGNED_OUT", null); return { error: null }; }
};

/* ---------- Consultas ---------- */
const equipoJugo = (n, eqId) => partidos.some(m => m.semana === n && m.goles_local != null && enFranja(m.fecha) && (m.local === eqId || m.visitante === eqId));
/* Porra (supabase/28_porra.sql): quiniela (3 partidos, 2.000 € por acierto) y apuesta (reparto del bote en la sala). */
const inicioSem = n => { const j = jornadas.find(x => x.n === n); if (j.abre) return abreDe(j); const d = new Date(j.fin + "T00:00:00"); d.setDate(d.getDate() - 6); return d.getTime(); };
const abiertaPorra = n => { const j = jornadas.find(x => x.n === n); return !!j && n >= AJ.porra_jornada_inicio && Date.now() >= abreDe(j) && !cerrada(n); };
const resPartido = m => m.goles_local == null ? null : m.goles_local > m.goles_visitante ? "L" : m.goles_local < m.goles_visitante ? "V" : "E";
const PRUEBA_RICO = /rico=1/.test(location.search + location.hash);   // solo para probar la demo: Pedro con 150.000 € más
const PRUEBA_RES = /porra_res=1/.test(location.search + location.hash);   // solo para probar la demo: da resultado a los partidos de la porra
function partidoPorra(m) {
  if (PRUEBA_RES && m.goles_local == null && cerrada(m.semana)) { const h = h32(m.local + m.visitante + "r"); return { ...m, goles_local: h % 3 === 0 ? 3 : 4, goles_visitante: h % 3 === 0 ? 3 : (h % 2 ? 1 : 4 + (h >> 3) % 2) }; }
  return m;
}
function seleccionPorra(n) {
  db.pporra = db.pporra || {};
  if (db.pporra[n]) return db.pporra[n];
  const j = jornadas.find(x => x.n === n), ord = (t, m) => h32(n + t + m.jornada + m.local);
  const cand = partidos.filter(m => m.semana === n && m.fecha >= j.fecha).sort((a, b) => ord(":q:", a) - ord(":q:", b));
  if (!cand.length) return { quiniela: [], apuesta: null };
  const q = cand.slice(0, AJ.quiniela_partidos), resto = cand.filter(m => !q.includes(m)), ap = (resto.length ? resto : cand).slice().sort((a, b) => ord(":a:", a) - ord(":a:", b))[0];
  db.pporra[n] = { quiniela: q.map(m => ({ jornada: m.jornada, local: m.local })), apuesta: { jornada: ap.jornada, local: ap.local } }; guardar();
  return db.pporra[n];
}
const pDe = (r) => partidoPorra(partidos.find(m => m.jornada === r.jornada && m.local === r.local));
function apuestasBase() {
  const out = [];
  for (const a of db.apuestas || []) {
    const sala = (db.perfiles.find(x => x.id === a.user_id) || {}).sala_id, res = resPartido(pDe(a));
    const mismos = (db.apuestas || []).filter(b => b.semana === a.semana && (db.perfiles.find(x => x.id === b.user_id) || {}).sala_id === sala);
    const bg = mismos.filter(b => b.ganador === res).reduce((t, b) => t + b.importe, 0), bp = mismos.filter(b => b.ganador !== res).reduce((t, b) => t + b.importe, 0);
    const pago = res == null ? null : (res === "E" || !bg || !bp) ? a.importe : a.ganador === res ? a.importe + Math.floor(a.importe * bp / bg) : 0;
    out.push({ ...a, res, pago });
  }
  return out;
}
const premioQuiniela = uid => (db.picks || []).filter(k => k.user_id === uid && resPartido(pDe(k)) === k.ganador).length * AJ.quiniela_premio;
const netoPorra = uid => premioQuiniela(uid) + apuestasBase().filter(a => a.user_id === uid).reduce((t, a) => t + (a.pago || 0) - a.importe, 0);
function porraJson(n, uid) {
  const j = jornadas.find(x => x.n === n), sala = (db.perfiles.find(x => x.id === uid) || {}).sala_id, sel = seleccionPorra(n);
  const cerr = cerrada(n), abierta = abiertaPorra(n);
  const info = r => { const m = pDe(r); return { jornada: m.jornada, local: m.local, visitante: m.visitante, fecha: m.fecha, gl: m.goles_local, gv: m.goles_visitante, res: resPartido(m) }; };
  const q = sel.quiniela.map(r => ({ ...info(r), pick: ((db.picks || []).find(k => k.user_id === uid && k.semana === n && k.jornada === r.jornada && k.local === r.local) || {}).ganador || null }));
  const mias = (db.picks || []).filter(k => k.user_id === uid && k.semana === n), hits = mias.filter(k => resPartido(pDe(k)) === k.ganador).length;
  let ap = null;
  if (sel.apuesta) {
    const base = apuestasBase().filter(a => a.semana === n && (db.perfiles.find(x => x.id === a.user_id) || {}).sala_id === sala), mia = base.find(a => a.user_id === uid);
    ap = { ...info(sel.apuesta), bote_l: base.filter(a => a.ganador === "L").reduce((t, a) => t + a.importe, 0), bote_v: base.filter(a => a.ganador === "V").reduce((t, a) => t + a.importe, 0),
      mia: mia ? { ganador: mia.ganador, importe: mia.importe, pago: mia.pago } : null,
      apuestas: cerr ? base.map(a => ({ nombre: db.perfiles.find(x => x.id === a.user_id).nombre, ganador: a.ganador, importe: a.importe, pago: a.pago })).sort((x, y) => y.importe - x.importe) : null };
  }
  let sq = null;
  if (cerr) { const us = [...new Set((db.picks || []).filter(k => k.semana === n).map(k => k.user_id))].filter(u => (db.perfiles.find(x => x.id === u) || {}).sala_id === sala);
    sq = us.map(u => ({ nombre: db.perfiles.find(x => x.id === u).nombre, aciertos: (db.picks || []).filter(k => k.user_id === u && k.semana === n && resPartido(pDe(k)) === k.ganador).length })).sort((x, y) => y.aciertos - x.aciertos); }
  return { semana: n, abierta, cerrada: cerr, cierre: j.cierre, quiniela: q, enviada: mias.length > 0, aciertos: hits, premio: hits * AJ.quiniela_premio, apuesta: ap, sala_quiniela: sq };
}
/* Entrenadores (supabase/27_entrenadores.sql): el último elegido hasta esa semana; se cambia una vez por semana. */
const tacEn = (uid, n) => { const r = (db.entre || []).filter(f => f.user_id === uid && f.jornada <= n).sort((a, b) => b.jornada - a.jornada)[0]; return r ? r.tactica || null : null; };
const patEn = (uid, n) => { const r = (db.pat || []).filter(f => f.user_id === uid && f.jornada <= n).sort((a, b) => b.jornada - a.jornada)[0]; return r ? r.patrocinador : null; };
const entEn = (uid, n) => { const r = (db.entre || []).filter(f => f.user_id === uid && f.jornada <= n).sort((a, b) => b.jornada - a.jornada)[0]; return r ? r.entrenador : null; };
const semActual = () => { const j = jornadas.find(x => x.n >= AJ.jornada_inicio && !cerrada(x.n)); return j ? j.n : null; };
const cobroVenta = (uid, pagado) => entEn(uid, semActual()) === "ojeador" ? Math.floor(pagado * 60 / 100) : Math.floor(pagado / 2);
const multDe = x => x.capitan ? (x.coach === "capitan" ? 2.5 : 2) : (x.rol === "reserva" && x.coach === "estratega" ? 1.5 : 1);
const pctHonor = x => x.coach === "cantera" ? 75 : AJ.honor_puntos_pct;
/* Cada usuario y semana con su alineación efectiva y lo que cuenta (titulares y el reserva que sustituye). */
function semanasBase() {
  const grupos = {}, out = [];
  for (const a of efAll()) { if (a.jornada < AJ.jornada_inicio) continue; (grupos[a.user_id + "|" + a.jornada] = grupos[a.user_id + "|" + a.jornada] || []).push(a); }
  for (const rows of Object.values(grupos)) {
    const info = rows.map(a => { const r = resultados.find(x => x.jornada === a.jornada && x.jugador_id === a.jugador_id) || { jugados: 0, ganados: 0 };
      const pl = jugadores.find(x => x.id === a.jugador_id); return { ...a, liga: liga(a.jugador_id), jug: r.jugados, gan: r.ganados, jugo: equipoJugo(a.jornada, pl.equipo_id), patro: patEn(a.user_id, a.jornada), coach: entEn(a.user_id, a.jornada), tactica: tacEn(a.user_id, a.jornada) }; });
    const aus = new Set(info.filter(x => x.rol === "titular" && x.jugo && x.jug === 0).map(x => x.liga));
    out.push({ user_id: rows[0].user_id, jornada: rows[0].jornada, info, cuentan: info.filter(x => x.rol === "titular" || aus.has(x.liga)) });
  }
  return out;
}
const esRoja = (uid, n) => (db.rojas || []).some(z => z.user_id === uid && z.jornada === n);
function puntosBase() {
  return semanasBase().filter(g => !esRoja(g.user_id, g.jornada) && cerrada(g.jornada)).map(g => {
    const ptsDe = x => x.gan * multDe(x) * (x.tactica === "ofensiva" ? AJ.tactica_of_vic / 10 : x.tactica === "defensiva" ? AJ.tactica_de_vic / 10 : AJ.puntos_victoria)
      + Math.max(x.jug - x.gan, 0) * (x.tactica === "ofensiva" ? -AJ.tactica_of_der / 10 : x.tactica === "defensiva" ? AJ.tactica_de_jug / 10 : 0);
    const pts = Math.round(g.cuentan.reduce((t, x) => t + ptsDe(x), 0));
    const euros = Math.round(g.cuentan.reduce((t, x) => t + ptsDe(x) * (catEq(jugadores.find(z => z.id === x.jugador_id).equipo_id) === "H" ? pctHonor(x) : 100), 0) * AJ.euros_por_punto / 100);
    const pat = patEn(g.user_id, g.jornada), tit = g.cuentan.filter(x => x.rol === "titular");
    const extra = pat === "banco" ? AJ.pat_banco
      : pat === "sportline" ? g.cuentan.reduce((t, x) => t + x.gan, 0) * AJ.pat_sportline
      : pat === "aegis" ? g.cuentan.reduce((t, x) => t + Math.max(x.jug - x.gan, 0), 0) * AJ.pat_aegis
      : pat === "alcor" ? g.cuentan.filter(x => x.jug > 0 && catEq(jugadores.find(z => z.id === x.jugador_id).equipo_id) === "H").length * AJ.pat_alcor
      : pat === "valdes" ? Math.round(tit.reduce((t, x) => t + precioJ(x.jugador_id), 0) * AJ.pat_valdes / 1000) : 0;
    return { user_id: g.user_id, jornada: g.jornada, puntos: pts, euros: euros + extra };
  });
}
function puntos() {
  if (!miSala()) return [];
  return puntosBase().filter(r => { const pf = db.perfiles.find(x => x.id === r.user_id); return pf && pf.sala_id === miSala(); }).map(r => ({ ...r, nombre: db.perfiles.find(x => x.id === r.user_id).nombre }));
}
/* Coste de convocatoria: titulares de semanas ya bloqueadas siempre; el reserva solo si sustituye y la semana no está en rojo. */
function costes() {
  const out = [], ini = AJ.coste_jornada_inicio;
  for (const g of semanasBase()) {
    const j = jornadas.find(x => x.n === g.jornada);
    if (g.jornada < ini || Date.now() < new Date(j.cierre).getTime()) continue;
    const roja = esRoja(g.user_id, g.jornada);
    for (const x of g.info) {
      if (x.rol === "titular" || (!roja && g.cuentan.includes(x) && x.coach !== "fisio"))
        out.push({ user_id: g.user_id, jornada: g.jornada, jugador_id: x.jugador_id, rol: x.rol, importe: Math.round(precioJ(x.jugador_id) * AJ.coste_semanal_pct * (x.coach === "contable" ? 0.5 : 1) / 100) });
    }
  }
  return out;
}
/* Al bloquearse una semana, quien queda en números rojos (con el coste de esa semana ya descontado) no puntúa. */
function cerrarSemanas() {
  db.rojas = db.rojas || []; db.cerradas = db.cerradas || [];
  for (const j of jornadas.filter(x => x.n >= AJ.coste_jornada_inicio && Date.now() >= new Date(x.cierre).getTime() && !db.cerradas.includes(x.n))) {
    const cs = costes().filter(c => c.jornada <= j.n), us = new Set(cs.filter(c => c.jornada === j.n).map(c => c.user_id));
    for (const uid of us) {
      const ing = puntosBase().filter(r => r.user_id === uid && r.jornada < j.n).reduce((t, r) => t + r.euros, 0);
      const gas = db.plant.filter(a => a.user_id === uid).reduce((t, a) => t + (a.precio_pagado || 0), 0), per = db.ventas.filter(v => v.user_id === uid).reduce((t, v) => t + v.perdida, 0);
      const caja = AJ.dinero_inicial + ing - gas - per - cs.filter(c => c.user_id === uid).reduce((t, c) => t + c.importe, 0);
      if (caja < 0) db.rojas.push({ user_id: uid, jornada: j.n, caja });
    }
    db.cerradas.push(j.n);
  }
  guardar();
}
/* ---------- Liberación por tandas y subastas (supabase/16_liberacion_subastas.sql) ---------- */
// Para probar el paso del tiempo: añade ?ahora=2027-01-08T10:00 al enlace de la demo (demo.html?ahora=...#sala=...).
const ahora = () => Date.now();   // el reloj ya va movido por ?ahora (arriba) y sigue corriendo
const jTanda = k => jornadas.find(x => x.n === AJ.jornada_inicio + k - 1);
const tCierra = k => { const j = jTanda(k); return j && FRA ? new Date(j.cierre).getTime() : j ? new Date(madrid(j.fin)).getTime() + 2 * 864e5 : null; };
const tAbre = k => k <= 1 ? -Infinity : FRA ? (jTanda(k) ? new Date(jTanda(k).abre).getTime() : null) : tCierra(k - 1);   // Francia: supabase/fr_11_jornadas.sql
const h32 = str => { let h = 2166136261; for (const c of str) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); } return h >>> 0; };

/* Solo para probar la demo: ?semanas=1 inventa resultados y movimientos de mercado de las semanas ya terminadas (J8 en adelante). */
if (/semanas=1/.test(location.search + location.hash)) {
  for (const j of jornadas) if (j.n >= AJ.jornada_inicio && Date.parse(j.fin + "T23:59:59") < Date.now()) {
    for (const p of jugadores) { const hv = h32(p.id + j.n); if (hv % 3 === 0) continue; const jug = 1 + hv % 2; resultados.push({ jornada: j.n, jugador_id: p.id, jugados: jug, ganados: Math.min(jug, (hv >>> 4) % 3), racha: "", jug_ap: 0, gan_ap: 0 }); }
    if (!(db.actividad || []).some(a => a.demoSem === j.n)) { const mio = db.plant.find(r => r.user_id === "u-lucia"), otro = db.plant.find(r => r.user_id === "u-pedro");
      if (mio && otro) { evento("clausula", "u-lucia", otro.jugador_id, 95000 + 1000 * j.n, "u-pedro"); evento("traspaso", "u-pedro", mio.jugador_id, 41000, "u-lucia"); const l = db.actividad.slice(-2); l.forEach((a, k) => { a.demoSem = j.n; a.creado = new Date(j.cierre).getTime() + (k + 1) * 3600e3; }); } }
  }
}
if (!db.lib) {
  db.lib = {}; db.subastas = []; db.pujas = [];
  jugadores.slice().sort((a, b) => h32(a.id + "demo") - h32(b.id + "demo")).forEach((p, i) => { db.lib[p.id] = Math.floor(i * 10 / jugadores.length) + 1; });
  { const m = /tanda1=(\d+)/.exec(location.search + location.hash); if (m) jugadores.slice().sort((a, b) => h32(a.id + "demo") - h32(b.id + "demo")).forEach((p, i) => { if (i < +m[1]) db.lib[p.id] = 1; }); }   // prueba: ?tanda1=N libera N jugadores en la tanda 1
  db.plant.forEach(a => { db.lib[a.jugador_id] = 1; });
}
const oculto = pid => tAbre(db.lib[pid] || 1) > ahora();
const subastaAbierta = pid => db.subastas.find(x => x.jugador_id === pid && x.abre <= ahora() && x.cierra > ahora());
const reservado = uid => db.pujas.filter(x => x.user_id === uid && x.estado === "activa").reduce((t, x) => t + x.importe, 0) + (db.ofc || []).filter(o => o.comprador === uid && o.estado === "pendiente").reduce((t, o) => t + o.precio, 0) + (db.duelos || []).filter(d => d.reto === "pedido" && d.reto_por === uid && editable(d.jornada)).reduce((t, d) => t + d.reto_importe, 0);
function puedeTener(uid, pid, importe) {   // plantilla con hueco, tope por equipo y nadie más en la sala con él
  const mias = db.plant.filter(a => a.user_id === uid);
  if (mias.length >= AJ.max_plantilla) return "La plantilla admite como máximo " + AJ.max_plantilla + " jugadores";
  const eqN = (jugadores.find(p => p.id === pid) || {}).equipo_id;
  if (mias.filter(a => (jugadores.find(p => p.id === a.jugador_id) || {}).equipo_id === eqN).length >= AJ.max_por_equipo) return "Máximo " + AJ.max_por_equipo + " jugadores del mismo equipo en tu plantilla";
  const sala = (db.perfiles.find(x => x.id === uid) || {}).sala_id;
  if (db.plant.some(a => a.jugador_id === pid && (db.perfiles.find(x => x.id === a.user_id) || {}).sala_id === sala && !(db.perfiles.find(x => x.id === a.user_id) || {}).es_admin)) return "Ese jugador ya ha sido fichado en tu sala";
  return null;
}
function procesar() {
  const t = ahora();
  for (let k = 1; k <= 10; k++) {
    const ab = tAbre(k); if (ab == null || ab > t) break;
    if (db.subastas.some(x => x.tanda === k)) continue;
    const c = jugadores.filter(p => db.lib[p.id] === k && !db.plant.some(a => a.jugador_id === p.id)).map(p => {
      const rs = resultados.filter(r => r.jugador_id === p.id && r.jornada >= AJ.jornada_inicio);
      return { id: p.id, gan: rs.reduce((x, r) => x + r.ganados, 0), jug: rs.reduce((x, r) => x + r.jugados, 0) }; })
      .sort((a, b) => b.gan - a.gan || (b.jug ? b.gan / b.jug : 0) - (a.jug ? a.gan / a.jug : 0) || (a.id < b.id ? -1 : 1)).slice(0, 3);
    c.forEach(x => db.subastas.push({ jugador_id: x.id, tanda: k, abre: ab, cierra: tCierra(k) }));
  }
  const vistos = new Set();
  for (const pu of db.pujas.filter(x => x.estado === "activa")) {
    const su = db.subastas.find(x => x.jugador_id === pu.jugador_id); if (!su || su.cierra > t) continue;
    const clave = pu.sala_id + "|" + pu.jugador_id; if (vistos.has(clave)) continue; vistos.add(clave);
    const cola = db.pujas.filter(x => x.sala_id === pu.sala_id && x.jugador_id === pu.jugador_id && x.estado === "activa").sort((a, b) => b.importe - a.importe || a.actualizada - b.actualizada);
    for (const b of cola) {
      if (puedeTener(b.user_id, b.jugador_id)) { b.estado = "sin_plaza"; continue; }
      db.plant.push({ user_id: b.user_id, jugador_id: b.jugador_id, precio_pagado: b.importe }); evento("subasta", b.user_id, b.jugador_id, b.importe); b.estado = "ganada"; break;
    }
    cola.forEach(b => { if (b.estado === "activa") b.estado = "perdida"; });
  }
  guardar();
}
function saldoDe(uid) {
  const ing = puntosBase().filter(r => r.user_id === uid).reduce((t, r) => t + r.euros, 0);
  const cos = costes().filter(c => c.user_id === uid).reduce((t, c) => t + c.importe, 0);
  const gas = db.plant.filter(a => a.user_id === uid).reduce((t, a) => t + (a.precio_pagado || 0), 0);
  const per = db.ventas.filter(v => v.user_id === uid).reduce((t, v) => t + v.perdida, 0);
  return { saldo: AJ.dinero_inicial + ing - gas - per - cos + netoPorra(uid) - reservado(uid) + (PRUEBA_RICO && uid === "u-pedro" ? 150000 : 0), ingresos: ing, gastado: gas, perdido: per };
}
function leer(t) {
  switch (t) {
    case "equipos": return equipos; case "jugadores": return jugadores; case "precios": return preciosDemo(); case "informes": return (db.inf || []).filter(x => x.user_id === yoId()); case "jornadas": return jornadas;
    case "resultados": return resultados;
    case "partidos": return partidos;
    case "ajustes": return Object.entries(AJ).map(([clave, valor]) => ({ clave, valor }));
    case "perfiles": return db.perfiles.filter(p => yo() && (p.id === yoId() || mismaSala(p.id) || esAdmin()));
    case "salas": return db.salas.filter(s => yo() && (s.id === miSala() || esAdmin())).map(s => ({ id: s.id, nombre: s.nombre }));
    case "alineaciones_fijadas": return db.fij.filter(a => a.user_id === yoId() || (yo() && mismaSala(a.user_id) && cerrada(a.jornada)));
    case "patrocinio_semana": return (db.pat || []).filter(a => a.user_id === yoId() || (yo() && mismaSala(a.user_id) && cerrada(a.jornada))).map(a => ({ ...a }));
    case "entrenadores_semana": return (db.entre || []).filter(a => a.user_id === yoId() || (yo() && mismaSala(a.user_id) && cerrada(a.jornada))).map(a => ({ ...a }));
    case "alineacion_efectiva": return efAll().filter(a => a.user_id === yoId() || (yo() && mismaSala(a.user_id) && cerrada(a.jornada)));
    case "alineaciones": return db.ali.filter(a => a.user_id === yoId() || (yo() && mismaSala(a.user_id) && cerrada(a.jornada)));
    case "plantilla": return db.plant.filter(a => a.user_id === yoId());
    case "puntos_usuario": return puntos();
    case "avisos": return db.avisos.filter(a => a.user_id === yoId()).sort((x, y) => y.creado - x.creado).map(a => ({ ...a, creado: new Date(a.creado).toISOString() }));
  }
  return null;
}
class Q {
  constructor(t) { this.t = t; this.op = "select"; this.f = []; this.cols = "*"; this.single = false; this.pay = null; }
  select(c) { this.cols = c || "*"; return this; }
  update(p) { this.op = "update"; this.pay = p; return this; }
  insert(p) { this.op = "insert"; this.pay = p; return this; }
  delete() { this.op = "delete"; return this; }
  eq(k, v) { this.f.push([k, v]); return this; }
  order() { return this; } limit() { return this; }
  range(a, b) { this.rg = [a, b]; return this; }
  maybeSingle() { this.single = true; return this; }
  then(res, rej) { return Promise.resolve().then(() => this.run()).then(res, rej); }
  filtrar(rows) { return rows.filter(r => this.f.every(([k, v]) => String(r[k]) === String(v))); }
  run() {
    const t = this.t;
    if (this.op === "select") {
      const rows = leer(t); if (!rows) return E("No existe la tabla " + t);
      let out = this.filtrar(rows);
      if (this.cols !== "*") { const cs = this.cols.split(",").map(s => s.trim()); out = out.map(r => Object.fromEntries(cs.map(c => [c, r[c]]))); }
      if (this.rg) out = out.slice(this.rg[0], this.rg[1] + 1);
      return this.single ? OK(out[0] || null) : OK(out);
    }
    if (this.op === "update") {
      if (t === "perfiles") {
        if (Object.keys(this.pay).some(k => k !== "escudo" && k !== "nombre")) return E("permission denied for table perfiles");
        if ("escudo" in this.pay && !/^[a-z]{3,12}\.[a-z]{3,12}\.\d{1,2}\.\d{1,2}\.[a-z]{3,12}$/.test(this.pay.escudo)) return E("violates check constraint perfiles_escudo_check");
        db.perfiles.filter(x => x.id === yoId() && this.f.every(([k, v]) => String(x[k]) === String(v))).forEach(x => Object.assign(x, this.pay)); guardar(); return OK(null);
      }
      if (t !== "avisos") return E("permission denied for table " + t);
      if (Object.keys(this.pay).some(k => k !== "leido")) return E("permission denied for table avisos");
      db.avisos.filter(a => a.user_id === yoId() && this.f.every(([k, v]) => String(a[k]) === String(v))).forEach(a => { a.leido = !!this.pay.leido; }); guardar(); return OK(null);
    }
    if (this.op === "insert") {
      const rows = Array.isArray(this.pay) ? this.pay : [this.pay];
      if (t === "perfiles") {
        const r = rows[0];
        if ("sala_id" in r || "es_admin" in r) return E("permission denied for table perfiles");
        if (r.id !== yoId()) return E("new row violates row-level security policy for table \"perfiles\"");
        if (!r.nombre || r.nombre.length < 2 || r.nombre.length > 24) return E("El nombre debe tener entre 2 y 24 caracteres");
        if (db.perfiles.some(p => p.id === r.id)) return E("duplicate key value violates unique constraint");
        db.perfiles.push({ id: r.id, nombre: r.nombre, sala_id: null, es_admin: false }); guardar(); return OK(null);
      }
      if (t === "plantilla") {
        procesar();
        for (const r of rows) {
          if (r.user_id !== yoId()) return E("new row violates row-level security policy for table \"plantilla\"");
          if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
          if (db.plant.filter(a => a.user_id === r.user_id).length >= AJ.max_plantilla) return E("La plantilla admite como máximo " + AJ.max_plantilla + " jugadores");
          if (db.plant.some(a => a.user_id === r.user_id && a.jugador_id === r.jugador_id)) return E("duplicate key value violates unique constraint");
          const eqN = (jugadores.find(p => p.id === r.jugador_id) || {}).equipo_id;
          if (db.plant.filter(a => a.user_id === r.user_id && (jugadores.find(p => p.id === a.jugador_id) || {}).equipo_id === eqN).length >= AJ.max_por_equipo) return E("Máximo " + AJ.max_por_equipo + " jugadores del mismo equipo en tu plantilla");
          if (!esAdmin()) {   // un jugador solo puede estar en un equipo de la sala (los fichajes del admin no cuentan)
            const o = db.plant.find(a => a.jugador_id === r.jugador_id && a.user_id !== r.user_id && mismaSala(a.user_id) && !(db.perfiles.find(x => x.id === a.user_id) || {}).es_admin);
            if (o) return E("Ese jugador ya ha sido fichado por " + db.perfiles.find(x => x.id === o.user_id).nombre + " en tu sala");
          }
          if (!esAdmin()) {
            if (oculto(r.jugador_id)) return E("Ese jugador todavía está oculto: se liberará más adelante");
            if (subastaAbierta(r.jugador_id)) return E("Ese jugador está en subasta: haz una puja");
          }
          const precio = precioJ(r.jugador_id), sd = saldoDe(r.user_id).saldo;
          if (precio > sd) return E("No tienes dinero suficiente: cuesta " + precio + " € y tienes " + sd + " €");
          db.plant.push({ user_id: r.user_id, jugador_id: r.jugador_id, precio_pagado: precio }); evento("fichaje", r.user_id, r.jugador_id, precio);
        }
        guardar(); return OK(null);
      }
      if (t === "alineaciones") {
        for (const r of rows) {
          if (r.user_id !== yoId()) return E("new row violates row-level security policy for table \"alineaciones\"");
          if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
          if (r.jornada < AJ.jornada_inicio) return E("El juego empieza en la jornada " + AJ.jornada_inicio);
          if (cerrada(r.jornada)) return E("La jornada " + r.jornada + " está cerrada");
          if (!editable(r.jornada)) return E(VENTANA);
          if (!db.plant.some(a => a.user_id === r.user_id && a.jugador_id === r.jugador_id)) return E("Ese jugador no está en tu plantilla");
          if (db.ali.some(a => a.user_id === r.user_id && a.jornada === r.jornada && a.jugador_id === r.jugador_id)) return E("duplicate key value violates unique constraint");
          const rol = r.rol || "titular", mias = db.ali.filter(a => a.user_id === r.user_id && a.jornada === r.jornada);
          if (rol === "reserva") { if (mias.some(a => a.rol === "reserva" && liga(a.jugador_id) === liga(r.jugador_id))) return E("Ya tienes un reserva " + (liga(r.jugador_id) === "F" ? "femenino" : "masculino") + " en esta jornada"); }
          else {
            const tit = mias.filter(a => a.rol === "titular");
            if (tit.length >= 4) return E("Máximo 4 titulares por jornada");
            if (tit.filter(a => liga(a.jugador_id) === liga(r.jugador_id)).length >= 2) return E("Máximo 2 titulares " + (liga(r.jugador_id) === "F" ? "femeninas" : "masculinos"));
          }
          if (r.capitan && (rol !== "titular" || mias.some(a => a.capitan))) return E("El capitán debe ser uno de tus 4 titulares");
          db.ali.push({ user_id: r.user_id, jornada: r.jornada, jugador_id: r.jugador_id, rol, capitan: !!r.capitan });
          if (!db.fij.some(f => f.user_id === r.user_id && f.jornada === r.jornada)) db.fij.push({ user_id: r.user_id, jornada: r.jornada });
        }
        guardar(); return OK(null);
      }
      return E("permission denied for table " + t);
    }
    if (this.op === "delete") {
      if (t === "plantilla") {
        const q = this.filtrar(db.plant.filter(a => a.user_id === yoId()));
        q.forEach(x => { const cb = cobroVenta(x.user_id, x.precio_pagado || 0); db.ventas.push({ user_id: x.user_id, jugador_id: x.jugador_id, perdida: (x.precio_pagado || 0) - cb }); evento("venta", x.user_id, x.jugador_id, cb); });
        db.plant = db.plant.filter(a => !q.includes(a));
        q.forEach(x => quitarDeAbiertas(yoId(), x.jugador_id));
        guardar(); return OK(null);
      }
      if (t !== "alineaciones") return E("permission denied for table " + t);
      const quitar = this.filtrar(db.ali.filter(a => a.user_id === yoId() && !cerrada(a.jornada)));
      if (quitar.some(a => !editable(a.jornada))) return E(VENTANA);
      db.ali = db.ali.filter(a => !quitar.includes(a)); guardar(); return OK(null);
    }
  }
}
const from = t => new Q(t);

/* ---------- RPC (funciones de la base de datos) ---------- */
const solo = () => esAdmin() ? null : E("Solo el administrador");
async function rpc(fn, a = {}) {
  const norm = c => String(c || "").trim().toLowerCase();
  if (fn === "fichados_sala") return !yoId() || !miSala() ? OK([]) : OK(db.plant.filter(a => mismaSala(a.user_id) && !(db.perfiles.find(x => x.id === a.user_id) || {}).es_admin).map(a => ({ jugador_id: a.jugador_id, entrenador: db.perfiles.find(x => x.id === a.user_id).nombre })));
  if (fn === "sincronizar_avisos") {
    if (!yoId() || !miSala()) return OK(null); procesar(); const t = ahora(), uid = yoId(), eu = n => String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ".") + " €";
    const nuevo = (clave, tipo, titulo, texto, creado) => { if (!db.avisos.some(x => x.user_id === uid && x.clave === clave)) db.avisos.push({ id: db.avisos.length + 1, user_id: uid, clave, tipo, titulo, texto, creado: creado || t, leido: false }); };
    for (let k = 2; k <= 10; k++) { const ab = tAbre(k); if (ab <= t && ab > t - 7 * 864e5) nuevo("tanda-" + k, "tanda", "Nueva liberación de jugadores", "Se ha liberado la tanda " + k + ": hay un 10 % más de jugadores a la venta. Los 3 mejores van a subasta.", ab); }
    for (const u of db.pujas.filter(x => x.user_id === uid && x.estado !== "activa")) { const nom = (jugadores.find(z => z.id === u.jugador_id) || {}).nombre;
      nuevo("puja-" + u.jugador_id, "puja", u.estado === "ganada" ? "Ganaste la subasta de " + nom : u.estado === "perdida" ? "Perdiste la puja por " + nom : "Subasta de " + nom + ": sin plaza",
        u.estado === "ganada" ? "Pagaste " + eu(u.importe) + ". Ya está en tu plantilla, en el banquillo." : u.estado === "perdida" ? "Alguien pujó más. Los " + eu(u.importe) + " que tenías reservados vuelven a tu saldo." : "Tu puja era la mejor, pero no tenías hueco en la plantilla. Se te devuelven los " + eu(u.importe) + ".", u.actualizada); }
    for (const j of jornadas.filter(x => x.n >= AJ.jornada_inicio)) { const c = new Date(j.cierre).getTime(), tit = aliEf(uid, j.n).filter(a => a.rol === "titular").length;
      if (c > t && c <= t + 864e5 && tit < 4) { const corto = c <= t + 3 * 36e5; nuevo((corto ? "cierre3-" : "cierre24-") + j.n, "cierre", "Se bloquea la alineación de la " + wDe(j.n) + (corto ? " en menos de 3 horas" : " en menos de 24 horas"), "Tu alineación tiene " + tit + " de 4 titulares. Complétala antes del bloqueo."); } }
    for (const r of puntos().filter(x => x.user_id === uid)) { const c = new Date(jornadas.find(x => x.n === r.jornada).cierre).getTime(); if (c > t - 14 * 864e5) nuevo("res-" + r.jornada, "resultados", "Resultados de la " + wDe(r.jornada), "Sumaste " + r.puntos + " puntos" + (r.euros > 0 ? " y ganaste " + eu(r.euros) + " para fichar" : "") + ".", c); }
    guardar(); return OK(null);
  }
  if (fn === "ofertas_sala") return !yoId() || !miSala() ? OK([]) : OK(db.ofertas.filter(o => o.estado === "activa" && o.sala_id === miSala() && Date.now() - o.creada < 7 * 864e5).sort((x, y) => y.creada - x.creada).map(o => ({ id: o.id, jugador_id: o.jugador_id, precio: o.precio, vendedor_id: o.vendedor, vendedor: (db.perfiles.find(x => x.id === o.vendedor) || {}).nombre, creada: new Date(o.creada).toISOString(), caduca: new Date(o.creada + 7 * 864e5).toISOString() })));
  if (fn === "caducar_ofertas") return OK(null);
  if (fn === "ofrecer_jugador") {
    if (!yoId()) return E("Inicia sesión"); if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar"); if (esAdmin()) return E("La cuenta de administrador no hace traspasos");
    if (!db.plant.some(x => x.user_id === yoId() && x.jugador_id === a.p_jugador)) return E("Ese jugador no está en tu plantilla");
    const n = precioJ(a.p_jugador), min = Math.ceil(n / 2), max = n * 3, pr = a.p_precio;
    if (!(pr >= min && pr <= max)) return E("El precio tiene que estar entre " + min + " € y " + max + " € (de la mitad al triple de su valor)");
    const of = db.ofertas.find(o => o.vendedor === yoId() && o.jugador_id === a.p_jugador && o.estado === "activa");
    if (of) { of.precio = pr; of.creada = Date.now(); } else db.ofertas.push({ id: db.ofertas.length + 1, sala_id: miSala(), vendedor: yoId(), jugador_id: a.p_jugador, precio: pr, estado: "activa", creada: Date.now() });
    guardar(); return OK(null);
  }
  if (fn === "retirar_oferta") { db.ofertas.filter(o => o.vendedor === yoId() && o.jugador_id === a.p_jugador && o.estado === "activa").forEach(o => { o.estado = "retirada"; }); guardar(); return OK(null); }
  if (fn === "comprar_jugador") {
    if (!yoId()) return E("Inicia sesión"); if (esAdmin()) return E("La cuenta de administrador no hace traspasos");
    const o = db.ofertas.find(x => x.id === a.p_oferta);
    if (!o || o.estado !== "activa" || o.sala_id !== miSala() || Date.now() - o.creada >= 7 * 864e5) return E("Esa oferta ya no está disponible");
    if (o.vendedor === yoId()) return E("No puedes comprar a tu propio jugador");
    const fila = db.plant.find(x => x.user_id === o.vendedor && x.jugador_id === o.jugador_id); if (!fila) return E("Esa oferta ya no está disponible");
    const disp = saldoDe(yoId()).saldo; if (o.precio > disp) return E("No tienes dinero suficiente: cuesta " + o.precio + " € y tienes " + disp + " €");
    db.plant = db.plant.filter(x => x !== fila);
    const m = puedeTener(yoId(), o.jugador_id); if (m) { db.plant.push(fila); return E(m); }
    db.ventas.push({ user_id: o.vendedor, jugador_id: o.jugador_id, perdida: fila.precio_pagado - o.precio });
    quitarDeAbiertas(o.vendedor, o.jugador_id);
    db.plant.push({ user_id: yoId(), jugador_id: o.jugador_id, precio_pagado: o.precio }); o.estado = "vendida"; o.comprador = yoId(); evento("traspaso", yoId(), o.jugador_id, o.precio, o.vendedor);
    const nom = (jugadores.find(z => z.id === o.jugador_id) || {}).nombre, comp = yo().nombre;
    db.avisos.push({ id: db.avisos.length + 1, user_id: o.vendedor, clave: "traspaso-" + o.id, tipo: "traspaso", titulo: "Has vendido a " + nom, texto: comp + " ha pagado " + String(o.precio).replace(/\B(?=(\d{3})+(?!\d))/g, ".") + " € por él. El dinero ya está en tu saldo.", creado: Date.now(), leido: false });
    guardar(); return OK(null);
  }
  if (fn === "mercado_estado") {
    if (!yoId()) return E("Inicia sesión"); procesar(); cerrarSemanas(); const t = ahora();
    const prox = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map(tAbre).filter(x => x > t).sort((x, y) => x - y)[0];
    return OK({ ahora: new Date(t).toISOString(), tanda: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10].filter(k => tAbre(k) <= t).length, liberados: jugadores.filter(p => !oculto(p.id)).map(p => ({ j: p.id, t: db.lib[p.id] || 1 })), ocultos: jugadores.filter(p => oculto(p.id)).map(p => p.id), proxima: prox ? new Date(prox).toISOString() : null,
      subastas: db.subastas.filter(x => x.abre <= t && x.cierra > t).map(x => ({ jugador_id: x.jugador_id, tanda: x.tanda, cierra: new Date(x.cierra).toISOString(), minimo: precioJ(x.jugador_id),
        mi_puja: (db.pujas.find(u => u.user_id === yoId() && u.jugador_id === x.jugador_id && u.estado === "activa") || {}).importe || null })),
      mis_pujas: db.pujas.filter(u => u.user_id === yoId() && u.estado !== "activa").sort((x, y) => y.actualizada - x.actualizada).slice(0, 10).map(u => ({ jugador_id: u.jugador_id, importe: u.importe, estado: u.estado })),
      rojas: (db.rojas || []).filter(z => z.user_id === yoId()).map(z => z.jornada).sort((x, y) => x - y),
      costes: costes().filter(c => c.user_id === yoId()).map(c => ({ jornada: c.jornada, jugador_id: c.jugador_id, rol: c.rol, importe: c.importe })) });
  }
  if (fn === "pujar") {
    if (!yoId()) return E("Inicia sesión"); procesar();
    if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
    if (esAdmin()) return E("La cuenta de administrador ficha directamente, no puja");
    const pid = a.pid, c = a.cantidad, su = subastaAbierta(pid); if (!su) return E("Ese jugador no está en subasta");
    const min = precioJ(pid); if (!(c > min)) return E("La puja tiene que superar el valor del jugador (" + min + " €)");
    const ya = db.pujas.find(u => u.user_id === yoId() && u.jugador_id === pid && u.estado === "activa");
    if (db.plant.some(x => x.jugador_id === pid && (x.user_id === yoId() || (mismaSala(x.user_id) && !(db.perfiles.find(z => z.id === x.user_id) || {}).es_admin)))) return E("Ese jugador ya ha sido fichado en tu sala");
    if (ya && c <= ya.importe) return E("Tu puja actual es de " + ya.importe + " €: tienes que subirla");
    const disp = saldoDe(yoId()).saldo + (ya ? ya.importe : 0); if (c > disp) return E("No tienes dinero suficiente: pujas " + c + " € y tienes " + disp + " € disponibles");
    const m = puedeTener(yoId(), pid); if (m) return E(m);
    if (ya) { ya.importe = c; ya.actualizada = Date.now(); } else db.pujas.push({ sala_id: miSala(), user_id: yoId(), jugador_id: pid, importe: c, estado: "activa", actualizada: Date.now() });
    guardar(); return OK(null);
  }
  if (fn === "retirar_puja") {
    if (!yoId()) return E("Inicia sesión"); procesar();
    db.pujas = db.pujas.filter(u => !(u.user_id === yoId() && u.jugador_id === a.pid && u.estado === "activa" && subastaAbierta(u.jugador_id))); guardar(); return OK(null);
  }
  if (fn === "mi_saldo") { procesar(); } if (fn === "mi_saldo") return yoId() ? OK([saldoDe(yoId())]) : E("Inicia sesión");
  if (fn === "porra_estado") {
    if (!yoId()) return E("Inicia sesión"); if (!miSala() || esAdmin()) return OK(null);
    const act = [...jornadas].reverse().find(j => j.n >= AJ.porra_jornada_inicio && Date.now() >= inicioSem(j.n));
    if (!act) return OK(null);
    if (/sinpartidos=1/.test(location.search + location.hash)) { const v = porraJson(act.n, yoId()); v.quiniela = []; v.apuesta = null; return OK({ minimo: AJ.apuesta_minima, premio_acierto: AJ.quiniela_premio, actual: v, anterior: null }); }   // solo para probar: semana sin partidos
    return OK({ minimo: AJ.apuesta_minima, premio_acierto: AJ.quiniela_premio, actual: porraJson(act.n, yoId()), anterior: act.n - 1 >= AJ.porra_jornada_inicio ? porraJson(act.n - 1, yoId()) : null });
  }
  if (fn === "enviar_quiniela") {
    if (!yoId()) return E("Inicia sesión"); if (esAdmin()) return E("La cuenta de administrador no juega la quiniela"); if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
    if (!abiertaPorra(a.p_semana)) return E("La quiniela de esa semana no está abierta");
    const sel = seleccionPorra(a.p_semana); db.picks = db.picks || [];
    if (db.picks.some(k => k.user_id === yoId() && k.semana === a.p_semana)) return E("Ya has enviado tu quiniela de esta semana");
    const ok = sel.quiniela.length && a.p_picks.length === sel.quiniela.length && sel.quiniela.every(r => a.p_picks.some(x => x.jornada === r.jornada && x.local === r.local && (x.ganador === "L" || x.ganador === "V")));
    if (!ok) return E("Marca quién gana en los " + sel.quiniela.length + " partidos de la quiniela");
    a.p_picks.forEach(x => db.picks.push({ user_id: yoId(), semana: a.p_semana, jornada: x.jornada, local: x.local, ganador: x.ganador })); guardar(); return OK(null);
  }
  if (fn === "apostar") {
    if (!yoId()) return E("Inicia sesión"); if (esAdmin()) return E("La cuenta de administrador no apuesta"); if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
    if (a.p_ganador !== "L" && a.p_ganador !== "V") return E("Elige el equipo ganador");
    if (!(a.p_importe >= AJ.apuesta_minima)) return E("La apuesta mínima es de " + AJ.apuesta_minima + " €");
    if (!abiertaPorra(a.p_semana)) return E("La apuesta de esa semana no está abierta");
    const sel = seleccionPorra(a.p_semana); db.apuestas = db.apuestas || [];
    if (!sel.apuesta) return E("Todavía no hay partido para la apuesta");
    if (db.apuestas.some(b => b.user_id === yoId() && b.semana === a.p_semana)) return E("Ya has apostado esta semana");
    const disp = saldoDe(yoId()).saldo; if (a.p_importe > disp) return E("No tienes dinero suficiente: apuestas " + a.p_importe + " € y tienes " + disp + " €");
    db.apuestas.push({ user_id: yoId(), semana: a.p_semana, jornada: sel.apuesta.jornada, local: sel.apuesta.local, ganador: a.p_ganador, importe: a.p_importe }); guardar(); return OK(null);
  }
  if (fn === "poner_entrenador") {
    if (!yoId()) return E("Inicia sesión"); if (esAdmin()) return E("La cuenta de administrador no elige entrenador");
    const ID = ["contable", "capitan", "ojeador", "cantera", "fisio", "estratega"], nuevo = a.p_entrenador == null ? null : a.p_entrenador, tac = a.p_tactica == null ? null : a.p_tactica;
    if (nuevo !== null && !ID.includes(nuevo)) return E("Ese entrenador no existe");
    if (tac !== null && !["ofensiva", "defensiva"].includes(tac)) return E("Esa táctica no existe");
    if (!editable(a.p_jornada)) return E("El entrenador y la táctica solo se pueden cambiar mientras la jornada está abierta");
    db.entre = db.entre || []; const f = db.entre.find(x => x.user_id === yoId() && x.jornada === a.p_jornada);
    if (f) {
      if (f.entrenador === nuevo && (f.tactica || null) === tac) return OK(null);
      if (f.cambios >= 1) return E("Ya has cambiado de entrenador o de táctica esta semana: puedes volver a hacerlo la semana que viene");
      f.entrenador = nuevo; f.tactica = tac; f.cambios++;
    } else {
      if (entEn(yoId(), a.p_jornada - 1) === nuevo && tacEn(yoId(), a.p_jornada - 1) === tac) return OK(null);
      db.entre.push({ user_id: yoId(), jornada: a.p_jornada, entrenador: nuevo, cambios: 1, tactica: tac });
    }
    guardar(); return OK(null);
  }
  /* Cláusulas y ofertas de compra (supabase/31_clausulas.sql) */
  if (["asegurar_duelos", "resolver_duelos", "duelos_sala", "retar_duelo", "responder_reto"].includes(fn)) return rpcDuelos(fn, a || {});
  if (["comprar_informe", "clausulas_sala", "blindar_jugador", "pagar_clausula", "hacer_oferta", "retirar_oferta_compra", "resolver_ofertas_compra", "ventana_ofertas", "ofertas_compra_mias"].includes(fn)) return rpcClausulas(fn, a);
  if (fn === "poner_patrocinador") {
    if (!yoId()) return E("Inicia sesión"); if (esAdmin()) return E("La cuenta de administrador no elige patrocinador");
    const nuevo = a.p_patrocinador == null ? null : a.p_patrocinador;
    if (nuevo !== null && !["banco", "sportline", "aegis", "alcor", "valdes"].includes(nuevo)) return E("Ese patrocinador no existe");
    if (!editable(a.p_jornada)) return E("El patrocinador solo se puede cambiar mientras la jornada está abierta");
    db.pat = db.pat || []; const f = db.pat.find(x => x.user_id === yoId() && x.jornada === a.p_jornada);
    if (f) {
      if (f.patrocinador === nuevo) return OK(null);
      if (f.cambios >= 1) return E("Ya has cambiado de patrocinador esta semana: puedes volver a hacerlo la semana que viene");
      f.patrocinador = nuevo; f.cambios++;
    } else {
      if (patEn(yoId(), a.p_jornada - 1) === nuevo) return OK(null);
      db.pat.push({ user_id: yoId(), jornada: a.p_jornada, patrocinador: nuevo, cambios: 1 });
    }
    guardar(); return OK(null);
  }
  if (fn === "actividad_sala") {
    if (!yoId()) return E("Inicia sesión"); const sala = miSala(); if (!sala) return OK([]);
    if (!db.actividad) {   // demo: unos movimientos de ejemplo para que el listado no salga vacío
      const hace = m => Date.now() - m * 60000; db.actividad = [];
      const otros = db.plant.filter(r => r.user_id !== "u-pedro" && r.user_id !== "u-admin").slice(0, 5);
      otros.forEach((r, i) => { const p = db.perfiles.find(x => x.id === r.user_id); if (p && p.sala_id === sala) db.actividad.push({ id: i + 1, sala_id: sala, tipo: ["fichaje", "subasta", "fichaje", "venta", "traspaso"][i], user_id: r.user_id, jugador_id: r.jugador_id, importe: r.precio_pagado, otro_id: i === 4 ? "u-pedro" : null, creado: hace([35, 190, 600, 1500, 3100][i]) }); });
      db.reacciones = [];
      const otrosU = db.perfiles.filter(p => p.sala_id === sala && !p.es_admin && p.id !== "u-pedro").map(p => p.id);
      [[0, "🔥", 0], [0, "👏", 1], [1, "😱", 0], [2, "😂", 1]].forEach(([i, e, k]) => { const ac = db.actividad[i], u = ac && otrosU.filter(x => x !== ac.user_id)[k]; if (ac && u) db.reacciones.push({ actividad_id: ac.id, user_id: u, emoji: e }); });
      guardar();
    }
    const nom = id => (db.perfiles.find(x => x.id === id) || {}).nombre;
    return OK(db.actividad.filter(x => x.sala_id === sala).sort((x, y) => y.creado - x.creado).slice(0, Math.min(a.p_limite || 30, 50))
      .map(x => ({ id: x.id, tipo: x.tipo, user_id: x.user_id, nombre: nom(x.user_id), jugador_id: x.jugador_id, importe: x.importe, otro_id: x.otro_id, otro: x.otro_id ? nom(x.otro_id) : null, creado: new Date(x.creado).toISOString() })));
  }
  if (fn === "reacciones_sala") {
    if (!yoId()) return E("Inicia sesión"); const sala = miSala(), ids = new Set((db.actividad || []).filter(x => x.sala_id === sala).map(x => x.id));
    return OK((db.reacciones || []).filter(r => ids.has(r.actividad_id)).map(r => ({ actividad_id: r.actividad_id, emoji: r.emoji, user_id: r.user_id, nombre: (db.perfiles.find(x => x.id === r.user_id) || {}).nombre })));
  }
  if (fn === "reaccionar") {
    const yo = yoId(); if (!yo) return E("Inicia sesión"); const ac = (db.actividad || []).find(x => x.id === a.p_actividad);
    if (!ac || ac.sala_id !== miSala()) return E("Ese movimiento ya no está");
    if (ac.user_id === yo) return E("No puedes reaccionar a tus propios movimientos");
    db.reacciones = db.reacciones || []; const i = db.reacciones.findIndex(r => r.actividad_id === ac.id && r.user_id === yo);
    if (i >= 0 && (!a.p_emoji || db.reacciones[i].emoji === a.p_emoji)) { db.reacciones.splice(i, 1); guardar(); return OK(""); }
    if (i >= 0) db.reacciones[i].emoji = a.p_emoji; else db.reacciones.push({ actividad_id: ac.id, user_id: yo, emoji: a.p_emoji });
    guardar(); return OK(a.p_emoji);
  }
  if (fn === "patrimonios_sala") {
    if (!yoId()) return E("Inicia sesión");
    return OK(db.perfiles.filter(u => u.sala_id && u.sala_id === miSala()).map(u => ({ user_id: u.id, patrimonio: saldoDe(u.id).saldo + db.plant.filter(r => r.user_id === u.id).reduce((x, r) => x + precioJ(r.jugador_id), 0) })));
  }
  if (fn === "fijar_alineacion") {
    if (!yoId()) return E("Inicia sesión");
    if (!editable(a.p_jornada)) return E(VENTANA);
    fijar(yoId(), a.p_jornada); guardar(); return OK(null);
  }
  if (fn === "poner_capitan") {
    if (!yoId()) return E("Inicia sesión");
    if (cerrada(a.p_jornada)) return E("La jornada " + a.p_jornada + " está cerrada");
    if (!editable(a.p_jornada)) return E(VENTANA);
    const mias = db.ali.filter(x => x.user_id === yoId() && x.jornada === a.p_jornada);
    if (a.p_jugador && !mias.some(x => x.jugador_id === a.p_jugador && x.rol === "titular")) return E("El capitán debe ser uno de tus 4 titulares");
    mias.forEach(x => { x.capitan = !!a.p_jugador && x.jugador_id === a.p_jugador; }); guardar(); return OK(null);
  }
  if (fn === "info_sala") { const s = db.salas.find(x => x.codigo === norm(a.p_codigo)); return OK(s ? s.nombre : null); }
  if (fn === "unirse_sala") {
    if (!yoId()) return E("Inicia sesión primero");
    if (!yo()) return E("Primero crea tu perfil");
    if (yo().sala_id) return E("Ya estás en una sala");
    const s = db.salas.find(x => x.codigo === norm(a.p_codigo)); if (!s) return E("El enlace de la sala no es válido");
    yo().sala_id = s.id; guardar(); return OK(s.id);
  }
  if (fn === "crear_sala") {
    if (!esAdmin()) return E("Solo el administrador puede crear salas");
    const n = String(a.p_nombre || "").trim(); if (n.length < 2 || n.length > 40) return E("El nombre debe tener entre 2 y 40 caracteres");
    const s = { id: uuid(), nombre: n, codigo: codigo(), creado: new Date().toISOString() }; db.salas.push(s); guardar();
    return OK([{ sala_id: s.id, sala_nombre: s.nombre, sala_codigo: s.codigo }]);
  }
  if (fn.startsWith("admin_")) {
    const x = solo(); if (x) return x;
    if (fn === "admin_salas") return OK(db.salas.map(s => ({ sala_id: s.id, sala_nombre: s.nombre, sala_codigo: s.codigo, miembros: db.perfiles.filter(p => p.sala_id === s.id).length, creada: s.creado })));
    if (fn === "admin_regenerar_codigo") { const s = db.salas.find(z => z.id === a.p_sala); if (!s) return E("Sala no encontrada"); s.codigo = codigo(); guardar(); return OK(s.codigo); }
    if (fn === "admin_renombrar_sala") { const s = db.salas.find(z => z.id === a.p_sala); const n = String(a.p_nombre || "").trim(); if (!s) return E("Sala no encontrada"); if (n.length < 2 || n.length > 40) return E("El nombre debe tener entre 2 y 40 caracteres"); s.nombre = n; guardar(); return OK(null); }
    if (fn === "admin_borrar_sala") { db.salas = db.salas.filter(z => z.id !== a.p_sala); db.perfiles.forEach(p => { if (p.sala_id === a.p_sala) p.sala_id = null; }); guardar(); return OK(null); }
    if (fn === "admin_quitar_miembro") { const p = db.perfiles.find(z => z.id === a.p_user); if (p) p.sala_id = null; guardar(); return OK(null); }
  }
  return E("Función no disponible en el modo demo: " + fn);
}

window.supabase = { createClient: () => ({ auth, from, rpc }) };

/* ---------- Aviso de modo demo ---------- */
document.addEventListener("DOMContentLoaded", () => {
  const b = document.createElement("div");
  b.setAttribute("style", "position:sticky;top:0;z-index:5;background:#FDE7DA;color:#3A2418;border-bottom:1px solid #E0B9A3;padding:8px 14px;font:14px system-ui,sans-serif;display:flex;gap:12px;flex-wrap:wrap;align-items:center;justify-content:space-between");
  const t = document.createElement("span");
  t.textContent = "MODO DEMO sin conexión. Cuenta admin: admin@demo.es / admin123 · Enlace de la sala de prueba: demo.html#sala=demo12345678";
  const r = document.createElement("button");
  r.textContent = "Reiniciar demo"; r.setAttribute("style", "font:inherit;padding:4px 10px;border-radius:6px;border:1px solid #A33A2B;background:#fff;color:#A33A2B;cursor:pointer");
  r.onclick = () => { try { localStorage.removeItem(KEY); localStorage.removeItem("fantasy-sala-pendiente"); localStorage.removeItem("fantasy-nombre-pendiente"); } catch (e) {} location.href = location.href.split("#")[0]; };
  b.append(t, r); document.body.prepend(b);
});
})();
