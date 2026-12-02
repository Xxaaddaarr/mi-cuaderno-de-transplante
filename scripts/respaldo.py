#!/usr/bin/env python3
"""Respaldo de Mi Cuaderno Tx: exporta todas las tablas a JSON (una por archivo) usando la API de
administración de Supabase. Uso: SUPABASE_ACCESS_TOKEN=... python3 scripts/respaldo.py <carpeta_salida>
Solo lee; no cambia nada en la base."""
import json, os, sys, time, urllib.request, urllib.error

REF = os.environ.get("SUPABASE_PROJECT_REF", "wbivucivzmudlwtbovjd")
TOKEN = os.environ.get("SUPABASE_ACCESS_TOKEN", "")
TABLES = ["patients", "profiles", "staff", "care_team", "med_versions", "doses", "days", "readings",
          "labs", "fluids", "audit_log", "staff_log"]
# Cuentas: lo necesario para que cada persona vuelva a entrar con su misma contraseña.
AUTH = {
    "auth_users": "select id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at from auth.users",
    "auth_identities": "select provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at from auth.identities",
}

def query(sql):
    body = json.dumps({"query": sql}).encode()
    req = urllib.request.Request(f"https://api.supabase.com/v1/projects/{REF}/database/query", data=body, method="POST",
                                 headers={"Content-Type": "application/json", "Authorization": f"Bearer {TOKEN}"})
    for intento in range(4):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429:
                raise SystemExit(f"Error {e.code}: {e.read()[:300]!r}")
        except urllib.error.URLError:
            pass
        time.sleep(2 ** intento * 5)
    raise SystemExit("La API de Supabase no respondió")

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "respaldo"
    os.makedirs(out, exist_ok=True)
    resumen = {"fecha_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "proyecto": REF, "tablas": {}}
    consultas = {t: f"select coalesce(json_agg(x), '[]'::json) as filas from public.{t} x" for t in TABLES}
    consultas.update({k: f"select coalesce(json_agg(x), '[]'::json) as filas from ({q}) x" for k, q in AUTH.items()})
    for nombre, sql in consultas.items():
        filas = query(sql)[0]["filas"]
        with open(os.path.join(out, f"{nombre}.json"), "w", encoding="utf-8") as f:
            json.dump(filas, f, ensure_ascii=False)
        resumen["tablas"][nombre] = len(filas)
    with open(os.path.join(out, "resumen.json"), "w", encoding="utf-8") as f:
        json.dump(resumen, f, ensure_ascii=False, indent=2)
    print(json.dumps(resumen, ensure_ascii=False))

if __name__ == "__main__":
    main()
