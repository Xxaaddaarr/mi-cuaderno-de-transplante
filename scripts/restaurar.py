#!/usr/bin/env python3
"""Convierte un respaldo (carpeta con los JSON de respaldo.py) en un archivo SQL para restaurar.
Uso: python3 scripts/restaurar.py <carpeta_respaldo> > restaurar.sql
Luego se pega en Supabase → SQL Editor (o se corre con psql). Solo AGREGA lo que falte:
no borra ni pisa filas que ya existan (on conflict do nothing). El orden respeta las relaciones."""
import json, os, sys

ORDEN = [("auth_users", "auth.users"), ("auth_identities", "auth.identities"), ("profiles", "public.profiles"),
         ("patients", "public.patients"), ("staff", "public.staff"), ("care_team", "public.care_team"),
         ("med_versions", "public.med_versions"), ("doses", "public.doses"), ("days", "public.days"),
         ("readings", "public.readings"), ("labs", "public.labs"), ("fluids", "public.fluids"),
         ("audit_log", "public.audit_log"), ("staff_log", "public.staff_log")]

def lit(s):
    return "'" + s.replace("'", "''") + "'"

def main():
    d = sys.argv[1]
    print("-- Restauración de Mi Cuaderno Tx (solo agrega filas que falten)")
    print("begin;")
    print("set local session_replication_role = replica;  -- sin disparadores: no duplica la huella ni cambia fechas")
    for archivo, tabla in ORDEN:
        ruta = os.path.join(d, archivo + ".json")
        if not os.path.exists(ruta):
            continue
        filas = json.load(open(ruta, encoding="utf-8"))
        if not filas:
            continue
        cols = ", ".join(f'"{c}"' for c in filas[0].keys())
        over = " overriding system value" if tabla in ("public.audit_log", "public.staff_log") else ""
        print(f"insert into {tabla} ({cols}){over} select {cols} from json_populate_recordset(null::{tabla}, {lit(json.dumps(filas, ensure_ascii=False))}::json) on conflict do nothing;")
    print("select setval(pg_get_serial_sequence('public.audit_log','id'), greatest((select max(id) from public.audit_log), 1));")
    print("select setval(pg_get_serial_sequence('public.staff_log','id'), greatest((select max(id) from public.staff_log), 1));")
    print("commit;")

if __name__ == "__main__":
    main()
