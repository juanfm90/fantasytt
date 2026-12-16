// Servidor simulado para probar la web SIN conexión a Supabase.
// Imita las llamadas que usa la web y guarda los datos en este navegador (localStorage).
// No ejecuta el SQL real ni las reglas de seguridad reales: solo sirve para probar el flujo.
(() => {
"use strict";
const D = window.DATOS, KEY = "fantasy-demo-db-v3";
const uuid = () => "id-" + Math.random().toString(36).slice(2, 10) + Date.now().toString(36).slice(-4);
const codigo = () => Math.random().toString(36).slice(2, 14).padEnd(12, "x");
const AJ = { jornada_inicio: 8, puntos_victoria: 3, max_jugadores: 5, max_por_equipo: 2, max_plantilla: 10, dinero_inicial: 100000, euros_por_punto: 1000, precio_base: 8000, precio_pendiente: 27 };
const precioDe = v => Math.round(AJ.precio_base * Math.exp(AJ.precio_pendiente / 1000 * v) / 100) * 100;
const valDe = pid => { const p = jugadores.find(x => x.id === pid); return p && p.valoracion != null ? p.valoracion : 0; };

const equipos = D.equipos.map(e => ({ id: e.id, corto: e.corto, nombre: e.nombre, liga: e.liga || "M" }));
const jugadores = D.jugadores.map(p => ({ id: p.id, nombre: p.nombre, equipo_id: p.equipo, valoracion: p.valoracion }));
const jornadas = D.jornadas.map(j => ({ n: j.n, fecha: j.fecha,
  cierre: new Date((j.n === 8 ? D.jornadas.find(x => x.n === 9).fecha : j.fecha) + "T00:00:00+01:00").toISOString() }));
const partidos = (D.partidos || []).map(m => ({ jornada: m[0], fecha: m[1], local: m[2], visitante: m[3], goles_local: m[4], goles_visitante: m[5] }));
const resultados = [];
for (const [j, m] of Object.entries(D.resultados)) for (const [pid, v] of Object.entries(m)) resultados.push({ jornada: +j, jugador_id: pid, jugados: v[0], ganados: v[1], racha: v[2] || "" });

const liga = pid => { const j = jugadores.find(x => x.id === pid); const e = j && equipos.find(x => x.id === j.equipo_id); return e ? e.liga : "M"; };
function semilla() {
  const top = jugadores.slice().sort((a, b) => (resultados.filter(r => r.jugador_id === b.id).reduce((s, r) => s + r.ganados, 0)) - (resultados.filter(r => r.jugador_id === a.id).reduce((s, r) => s + r.ganados, 0)));
  const db = { sesion: null, usuarios: {}, perfiles: [], salas: [], ali: [], plant: [], ventas: [] };
  db.usuarios["admin@demo.es"] = { id: "u-admin", pw: "admin123" };
  db.perfiles.push({ id: "u-admin", nombre: "Admin", sala_id: null, es_admin: true });
  db.salas.push({ id: "s-demo", nombre: "Peña de prueba", codigo: "demo12345678", creado: new Date().toISOString() });
  db.usuarios["pedro@demo.es"] = { id: "u-pedro", pw: "demo1234" };
  db.perfiles.push({ id: "u-pedro", nombre: "Pedro (demo)", sala_id: "s-demo", es_admin: false });
  const H = top.filter(p => liga(p.id) === "M").slice(10, 16), M = top.filter(p => liga(p.id) === "F").slice(0, 4);
  [...H, ...M].forEach(p => db.plant.push({ user_id: "u-pedro", jugador_id: p.id, precio_pagado: precioDe(p.valoracion || 0) }));
  const gas = db.plant.reduce((t, r) => t + r.precio_pagado, 0); if (gas > 70000) db.ventas.push({ user_id: "u-pedro", jugador_id: "demo", perdida: -(gas - 70000) });   // solo demo: deja saldo para probar
  [H[0], H[1]].forEach(p => db.ali.push({ user_id: "u-pedro", jornada: 8, jugador_id: p.id, rol: "titular" }));
  [M[0], M[1]].forEach(p => db.ali.push({ user_id: "u-pedro", jornada: 8, jugador_id: p.id, rol: "titular" }));
  db.ali.push({ user_id: "u-pedro", jornada: 8, jugador_id: H[2].id, rol: "reserva" });
  return db;
}
let db;
try { db = JSON.parse(localStorage.getItem(KEY)); } catch (e) {}
if (!db || !db.perfiles || !db.ventas) db = semilla();
const guardar = () => { try { localStorage.setItem(KEY, JSON.stringify(db)); } catch (e) {} };
const clone = x => JSON.parse(JSON.stringify(x));
const E = message => ({ data: null, error: { message } });
const OK = data => ({ data: clone(data), error: null });

const yoId = () => db.sesion;
const yo = () => db.perfiles.find(p => p.id === yoId());
const miSala = () => (yo() || {}).sala_id || null;
const esAdmin = () => !!(yo() && yo().es_admin);
const mismaSala = uid => { const p = db.perfiles.find(x => x.id === uid); return !!(p && p.sala_id && p.sala_id === miSala()); };
const cerrada = n => Date.now() >= new Date(jornadas.find(j => j.n === n).cierre).getTime();

/* ---------- Auth ---------- */
const listeners = [];
const sesionObj = id => { const email = Object.keys(db.usuarios).find(e => db.usuarios[e].id === id);
  return { access_token: "demo." + id, refresh_token: "r", expires_in: 3600, token_type: "bearer", user: { id, email } }; };
const emitir = (ev, s) => listeners.forEach(f => { try { f(ev, s); } catch (e) {} });
const auth = {
  async getSession() { return { data: { session: db.sesion ? sesionObj(db.sesion) : null }, error: null }; },
  onAuthStateChange(f) { listeners.push(f); return { data: { subscription: { unsubscribe() {} } } }; },
  async signUp({ email, password }) {
    if (db.usuarios[email]) return { data: { session: null, user: null }, error: { message: "User already registered" } };
    const id = uuid(); db.usuarios[email] = { id, pw: password }; db.sesion = id; guardar();
    const s = sesionObj(id); emitir("SIGNED_IN", s); return { data: { session: s, user: s.user }, error: null };
  },
  async signInWithPassword({ email, password }) {
    const u = db.usuarios[email];
    if (!u || u.pw !== password) return { data: { session: null }, error: { message: "Invalid login credentials" } };
    db.sesion = u.id; guardar(); const s = sesionObj(u.id); emitir("SIGNED_IN", s); return { data: { session: s }, error: null };
  },
  async signOut() { db.sesion = null; guardar(); emitir("SIGNED_OUT", null); return { error: null }; }
};

/* ---------- Consultas ---------- */
const equipoJugo = (n, eqId) => partidos.some(m => m.jornada === n && m.goles_local != null && (m.local === eqId || m.visitante === eqId));
function puntos() {
  if (!miSala()) return [];
  const o = {}, grupos = {};
  for (const a of db.ali) {
    const pf = db.perfiles.find(x => x.id === a.user_id);
    if (!pf || pf.sala_id !== miSala() || a.jornada < AJ.jornada_inicio) continue;
    (grupos[a.user_id + "|" + a.jornada] = grupos[a.user_id + "|" + a.jornada] || []).push(a);
  }
  for (const [k, rows] of Object.entries(grupos)) {
    const pf = db.perfiles.find(x => x.id === rows[0].user_id);
    const info = rows.map(a => { const r = resultados.find(x => x.jornada === a.jornada && x.jugador_id === a.jugador_id) || { jugados: 0, ganados: 0 };
      const pl = jugadores.find(x => x.id === a.jugador_id); return { ...a, liga: liga(a.jugador_id), jug: r.jugados, gan: r.ganados, jugo: equipoJugo(a.jornada, pl.equipo_id) }; });
    const aus = new Set(info.filter(x => x.rol === "titular" && x.jugo && x.jug === 0).map(x => x.liga));
    const pts = info.filter(x => x.rol === "titular" || aus.has(x.liga)).reduce((s, x) => s + x.gan * (x.capitan ? 2 : 1), 0) * AJ.puntos_victoria;
    o[k] = { user_id: rows[0].user_id, nombre: pf.nombre, jornada: rows[0].jornada, puntos: pts };
  }
  return Object.values(o);
}
function saldoDe(uid) {
  const ing = puntos().filter(r => r.user_id === uid).reduce((t, r) => t + r.puntos, 0) * AJ.euros_por_punto;
  const gas = db.plant.filter(a => a.user_id === uid).reduce((t, a) => t + (a.precio_pagado || 0), 0);
  const per = db.ventas.filter(v => v.user_id === uid).reduce((t, v) => t + v.perdida, 0);
  return { saldo: AJ.dinero_inicial + ing - gas - per, ingresos: ing, gastado: gas, perdido: per };
}
function leer(t) {
  switch (t) {
    case "equipos": return equipos; case "jugadores": return jugadores; case "jornadas": return jornadas;
    case "resultados": return resultados;
    case "partidos": return partidos;
    case "ajustes": return Object.entries(AJ).map(([clave, valor]) => ({ clave, valor }));
    case "perfiles": return db.perfiles.filter(p => yo() && (p.id === yoId() || mismaSala(p.id) || esAdmin()));
    case "salas": return db.salas.filter(s => yo() && (s.id === miSala() || esAdmin())).map(s => ({ id: s.id, nombre: s.nombre }));
    case "alineaciones": return db.ali.filter(a => a.user_id === yoId());
    case "plantilla": return db.plant.filter(a => a.user_id === yoId());
    case "puntos_usuario": return puntos();
  }
  return null;
}
class Q {
  constructor(t) { this.t = t; this.op = "select"; this.f = []; this.cols = "*"; this.single = false; this.pay = null; }
  select(c) { this.cols = c || "*"; return this; }
  insert(p) { this.op = "insert"; this.pay = p; return this; }
  delete() { this.op = "delete"; return this; }
  eq(k, v) { this.f.push([k, v]); return this; }
  order() { return this; } limit() { return this; }
  maybeSingle() { this.single = true; return this; }
  then(res, rej) { return Promise.resolve().then(() => this.run()).then(res, rej); }
  filtrar(rows) { return rows.filter(r => this.f.every(([k, v]) => String(r[k]) === String(v))); }
  run() {
    const t = this.t;
    if (this.op === "select") {
      const rows = leer(t); if (!rows) return E("No existe la tabla " + t);
      let out = this.filtrar(rows);
      if (this.cols !== "*") { const cs = this.cols.split(",").map(s => s.trim()); out = out.map(r => Object.fromEntries(cs.map(c => [c, r[c]]))); }
      return this.single ? OK(out[0] || null) : OK(out);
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
        for (const r of rows) {
          if (r.user_id !== yoId()) return E("new row violates row-level security policy for table \"plantilla\"");
          if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
          if (db.plant.filter(a => a.user_id === r.user_id).length >= AJ.max_plantilla) return E("La plantilla admite como máximo " + AJ.max_plantilla + " jugadores");
          if (db.plant.some(a => a.user_id === r.user_id && a.jugador_id === r.jugador_id)) return E("duplicate key value violates unique constraint");
          const eqN = (jugadores.find(p => p.id === r.jugador_id) || {}).equipo_id;
          if (db.plant.filter(a => a.user_id === r.user_id && (jugadores.find(p => p.id === a.jugador_id) || {}).equipo_id === eqN).length >= AJ.max_por_equipo) return E("Máximo " + AJ.max_por_equipo + " jugadores del mismo equipo en tu plantilla");
          const precio = precioDe(valDe(r.jugador_id)), sd = saldoDe(r.user_id).saldo;
          if (precio > sd) return E("No tienes dinero suficiente: cuesta " + precio + " € y tienes " + sd + " €");
          db.plant.push({ user_id: r.user_id, jugador_id: r.jugador_id, precio_pagado: precio });
        }
        guardar(); return OK(null);
      }
      if (t === "alineaciones") {
        for (const r of rows) {
          if (r.user_id !== yoId()) return E("new row violates row-level security policy for table \"alineaciones\"");
          if (!miSala()) return E("Únete a una sala con un enlace de invitación para jugar");
          if (r.jornada < AJ.jornada_inicio) return E("El juego empieza en la jornada " + AJ.jornada_inicio);
          if (cerrada(r.jornada)) return E("La jornada " + r.jornada + " está cerrada");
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
        }
        guardar(); return OK(null);
      }
      return E("permission denied for table " + t);
    }
    if (this.op === "delete") {
      if (t === "plantilla") {
        const q = this.filtrar(db.plant.filter(a => a.user_id === yoId()));
        q.forEach(x => db.ventas.push({ user_id: x.user_id, jugador_id: x.jugador_id, perdida: (x.precio_pagado || 0) - Math.floor((x.precio_pagado || 0) / 2) }));
        db.plant = db.plant.filter(a => !q.includes(a));
        db.ali = db.ali.filter(a => !(q.some(x => x.jugador_id === a.jugador_id) && a.user_id === yoId() && !cerrada(a.jornada)));
        guardar(); return OK(null);
      }
      if (t !== "alineaciones") return E("permission denied for table " + t);
      const quitar = this.filtrar(db.ali.filter(a => a.user_id === yoId() && !cerrada(a.jornada)));
      db.ali = db.ali.filter(a => !quitar.includes(a)); guardar(); return OK(null);
    }
  }
}
const from = t => new Q(t);

/* ---------- RPC (funciones de la base de datos) ---------- */
const solo = () => esAdmin() ? null : E("Solo el administrador");
async function rpc(fn, a = {}) {
  const norm = c => String(c || "").trim().toLowerCase();
  if (fn === "mi_saldo") return yoId() ? OK([saldoDe(yoId())]) : E("Inicia sesión");
  if (fn === "poner_capitan") {
    if (!yoId()) return E("Inicia sesión");
    if (cerrada(a.p_jornada)) return E("La jornada " + a.p_jornada + " está cerrada");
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
