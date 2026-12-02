-- 0007 · Alta de pacientes por el equipo, cuentas creadas por la unidad y consentimiento de datos.
-- Un paciente solo aparece en el panel (y el personal solo puede verlo o editarlo) cuando la unidad lo dio de alta.

-- ---------- alta y consentimiento ----------
alter table public.patients add column if not exists enrolled boolean not null default false;
alter table public.patients add column if not exists consent_at timestamptz;
alter table public.patients add column if not exists consent_version text check (consent_version is null or consent_version ~ '^[0-9a-z.-]{1,20}$');
update public.patients set enrolled = true where not enrolled;   -- quien ya usa la app queda dado de alta

-- El personal ve solo pacientes dados de alta; el paciente siempre se ve a sí mismo.
create or replace function public.can_read_patient(pid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select pid = auth.uid()
      or exists (select 1 from public.care_team c where c.patient_id = pid and c.clinician_id = auth.uid())
      or (exists (select 1 from public.staff s where s.user_id = auth.uid() and s.active)
          and exists (select 1 from public.patients p where p.id = pid and p.enrolled))
$$;

-- El médico solo escribe en pacientes dados de alta.
drop policy if exists med_versions_doctor_write on public.med_versions;
create policy med_versions_doctor_write on public.med_versions for all to authenticated
  using (public.staff_role() = 'doctor' and public.can_read_patient(patient_id))
  with check (public.staff_role() = 'doctor' and public.can_read_patient(patient_id));
drop policy if exists labs_doctor_write on public.labs;
create policy labs_doctor_write on public.labs for all to authenticated
  using (public.staff_role() = 'doctor' and public.can_read_patient(patient_id))
  with check (public.staff_role() = 'doctor' and public.can_read_patient(patient_id));
drop policy if exists patients_doctor_update on public.patients;
create policy patients_doctor_update on public.patients for update to authenticated
  using (public.staff_role() = 'doctor' and public.can_read_patient(id))
  with check (public.staff_role() = 'doctor' and public.can_read_patient(id));

-- Nadie se da de alta solo: "enrolled" lo cambian únicamente las funciones de la unidad.
create or replace function public.patients_enroll_guard() returns trigger
language plpgsql set search_path = public as $$
begin
  if coalesce(current_setting('mct.enroll', true), '') = 'on' then return new; end if;
  if tg_op = 'INSERT' then new.enrolled := false;
  elsif new.enrolled is distinct from old.enrolled then raise exception 'Solo la unidad de trasplante acepta pacientes';
  end if;
  return new;
end $$;
drop trigger if exists patients_enroll_guard on public.patients;
create trigger patients_enroll_guard before insert or update on public.patients
  for each row execute function public.patients_enroll_guard();

-- El personal (no el paciente) puede cambiar alta/consentimiento solo por las funciones; ampliar la lista del trigger del médico.
create or replace function public.patients_doctor_cols() returns trigger
language plpgsql set search_path = public as $$
begin
  if auth.uid() is distinct from old.id and public.staff_role() is not null
     and coalesce(current_setting('mct.enroll', true), '') <> 'on' then
    if (to_jsonb(new) - 'tx_date' - 'lab_date' - 'lab_tentative' - 'updated_at')
       is distinct from (to_jsonb(old) - 'tx_date' - 'lab_date' - 'lab_tentative' - 'updated_at') then
      raise exception 'El personal solo puede cambiar la fecha de trasplante y la del dosaje';
    end if;
  end if;
  return new;
end $$;

-- ---------- funciones de la unidad ----------
-- Crea la cuenta de un paciente (o da de alta una existente) con contraseña temporal. Admin o médico.
create or replace function public.staff_create_patient(p_email text, p_name text, p_password text, p_tx_date date default null)
returns uuid
language plpgsql security definer set search_path = public, auth, extensions as $$
declare
  uid uuid;
  em text := lower(trim(p_email));
begin
  if public.staff_role() not in ('admin', 'doctor') then raise exception 'Solo el admin o un médico pueden crear pacientes'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Correo inválido'; end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 80 then raise exception 'Escribe un nombre de hasta 80 letras'; end if;
  select id into uid from auth.users where lower(email) = em;
  if uid = auth.uid() then raise exception 'Esa es tu propia cuenta'; end if;
  if uid is not null and exists (select 1 from public.staff s where s.user_id = uid) then raise exception 'Esa cuenta es del personal'; end if;
  if uid is null then
    if length(coalesce(p_password, '')) < 10 then raise exception 'La contraseña debe tener al menos 10 caracteres'; end if;
    uid := gen_random_uuid();
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                            confirmation_token, recovery_token, email_change_token_new, email_change)
    values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', em,
            extensions.crypt(p_password, extensions.gen_salt('bf')), now(),
            '{"provider":"email","providers":["email"]}', jsonb_build_object('display_name', trim(p_name), 'role', 'patient'),
            now(), now(), '', '', '', '');
    insert into auth.identities (provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (uid::text, uid, jsonb_build_object('sub', uid::text, 'email', em, 'email_verified', true), 'email', now(), now(), now());
  end if;
  update public.profiles set display_name = trim(p_name) where id = uid and coalesce(display_name, '') = '';
  perform set_config('mct.enroll', 'on', true);
  insert into public.patients (id, base_date, tx_date, enrolled) values (uid, current_date, p_tx_date, true)
  on conflict (id) do update set enrolled = true, tx_date = coalesce(public.patients.tx_date, excluded.tx_date);
  perform set_config('mct.enroll', 'off', true);
  insert into public.staff_log (actor, actor_name, target, action, after)
  values (auth.uid(), coalesce((select display_name from public.staff where user_id = auth.uid()), ''), uid, 'paciente aceptado',
          jsonb_build_object('email', em, 'name', trim(p_name)));
  return uid;
end $$;
revoke all on function public.staff_create_patient(text, text, text, date) from public, anon;
grant execute on function public.staff_create_patient(text, text, text, date) to authenticated;

-- Pacientes que se registraron solos y esperan el alta (admin o médico).
create or replace function public.staff_pending_patients()
returns table (id uuid, name text, email text, desde timestamptz)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if public.staff_role() not in ('admin', 'doctor') then raise exception 'Sin permiso'; end if;
  return query
    select p.id, coalesce(pr.display_name, ''), u.email::text, u.created_at
    from public.patients p join auth.users u on u.id = p.id left join public.profiles pr on pr.id = p.id
    where not p.enrolled and not exists (select 1 from public.staff s where s.user_id = p.id)
    order by u.created_at desc;
end $$;
revoke all on function public.staff_pending_patients() from public, anon;
grant execute on function public.staff_pending_patients() to authenticated;

-- Dar de alta (o de baja del panel) a un paciente existente (admin o médico).
create or replace function public.staff_set_enrolled(p_patient uuid, p_on boolean)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.staff_role() not in ('admin', 'doctor') then raise exception 'Sin permiso'; end if;
  perform set_config('mct.enroll', 'on', true);
  update public.patients set enrolled = p_on where id = p_patient;
  perform set_config('mct.enroll', 'off', true);
  insert into public.staff_log (actor, actor_name, target, action, after)
  values (auth.uid(), coalesce((select display_name from public.staff where user_id = auth.uid()), ''), p_patient,
          case when p_on then 'paciente aceptado' else 'paciente retirado del panel' end, null);
end $$;
revoke all on function public.staff_set_enrolled(uuid, boolean) from public, anon;
grant execute on function public.staff_set_enrolled(uuid, boolean) to authenticated;

-- Nueva contraseña temporal para un paciente o alguien del personal (solo admin; nunca otro admin; queda registrado).
create or replace function public.admin_reset_password(p_user uuid, p_password text)
returns void
language plpgsql security definer set search_path = public, auth, extensions as $$
begin
  if public.staff_role() is distinct from 'admin' then raise exception 'Solo el admin puede cambiar contraseñas'; end if;
  if p_user = auth.uid() then raise exception 'Cambia tu propia contraseña desde Cuenta'; end if;
  if exists (select 1 from public.staff s where s.user_id = p_user and s.role = 'admin') then raise exception 'No se puede cambiar la contraseña de otro admin'; end if;
  if not exists (select 1 from public.patients where id = p_user) and not exists (select 1 from public.staff where user_id = p_user) then
    raise exception 'Cuenta no encontrada';
  end if;
  if length(coalesce(p_password, '')) < 10 then raise exception 'La contraseña debe tener al menos 10 caracteres'; end if;
  update auth.users set encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')), updated_at = now() where id = p_user;
  insert into public.staff_log (actor, actor_name, target, action, after)
  values (auth.uid(), coalesce((select display_name from public.staff where user_id = auth.uid()), ''), p_user, 'contraseña temporal', null);
end $$;
revoke all on function public.admin_reset_password(uuid, text) from public, anon;
grant execute on function public.admin_reset_password(uuid, text) to authenticated;
