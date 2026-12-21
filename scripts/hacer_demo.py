#!/usr/bin/env python3
"""Regenera demo.html a partir de index.html (cambia Supabase por el servidor simulado). Ejecútalo tras cada cambio de index.html."""
import os, re
r = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
h = open(os.path.join(r, "index.html"), encoding="utf-8").read()
cdn = re.search(r'<script src="https://cdn\.jsdelivr\.net/npm/@supabase/supabase-js[^"]*"></script>', h).group(0)
h = h.replace(cdn, '<script src="datos/francia.js"></script>\n<script src="datos/jugadores_fr.js"></script>\n<script src="demo/fake-supabase.js"></script>')
h = re.sub(r"<title>(.*?)</title>", lambda m: "<title>" + m.group(1) + " (demo)</title>", h, count=1)
open(os.path.join(r, "demo.html"), "w", encoding="utf-8").write(h)
print("demo.html regenerado")
