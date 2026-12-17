-- 管理者ごとの閲覧範囲（schema.sql のあとに実行する）
-- gs_admin.scope : '*' = 全員 ／ それ以外 = その会社（gs_trainees.company が同じ人）だけ
-- 会社が未設定の人は、全体管理者にしか見えない。

alter table public.gs_trainees add column if not exists company text;
alter table public.gs_admin add column if not exists scope text not null default '*';
alter table public.gs_admin drop constraint if exists gs_admin_id_check;

-- パスワードから閲覧範囲を返す。違うときは null（内部用）
create or replace function public.gs_admin_scope(p_pw text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare s text;
begin
  select a.scope into s from gs_admin a where a.pw_hash = extensions.crypt(p_pw, a.pw_hash) limit 1;
  if s is null then perform pg_sleep(1); end if;
  return s;
end $$;
revoke execute on function public.gs_admin_scope(text) from public, anon, authenticated;

create or replace function public.gs_admin_whoami(p_admin text) returns json
language plpgsql security definer set search_path = public as $$
declare sc text := gs_admin_scope(p_admin);
begin
  if sc is null then raise exception 'unauthorized'; end if;
  return json_build_object('all', sc = '*');
end $$;

drop function if exists public.gs_admin_list(text);
create function public.gs_admin_list(p_admin text)
returns table(login_id text, name text, company text, active boolean, created_at timestamptz,
  car_exam int, car_practice int, car_scene int, truck_exam int, truck_practice int, truck_scene int, last_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare sc text := gs_admin_scope(p_admin);
begin
  if sc is null then raise exception 'unauthorized'; end if;
  return query
  select t.login_id, t.name, t.company, t.active, t.created_at,
    count(l.id) filter (where l.vehicle='car' and l.mode='exam')::int,
    count(l.id) filter (where l.vehicle='car' and l.mode='practice')::int,
    count(l.id) filter (where l.vehicle='car' and l.mode='scene')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='exam')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='practice')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='scene')::int,
    max(l.created_at)
  from gs_trainees t left join gs_logs l on l.trainee_id = t.id
  where sc = '*' or t.company = sc
  group by t.id
  order by max(l.created_at) desc nulls last, t.created_at desc;
end $$;

create or replace function public.gs_admin_scenes(p_admin text, p_login text)
returns table(vehicle text, scene int, cnt int, last_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare sc text := gs_admin_scope(p_admin);
begin
  if sc is null then raise exception 'unauthorized'; end if;
  return query
  select l.vehicle, l.scene, count(*)::int, max(l.created_at)
  from gs_logs l join gs_trainees t on t.id = l.trainee_id
  where t.login_id = upper(trim(p_login)) and (sc = '*' or t.company = sc) and l.mode = 'scene'
  group by l.vehicle, l.scene order by 1, 2;
end $$;

-- 会社の管理者が発行した人は、必ずその会社の所属になる
drop function if exists public.gs_admin_create(text, text);
create or replace function public.gs_admin_create(p_admin text, p_name text, p_company text default null) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare sc text := gs_admin_scope(p_admin); n int; lid text; pw text; co text;
begin
  if sc is null then raise exception 'unauthorized'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'name required'; end if;
  co := case when sc = '*' then nullif(left(trim(p_company), 60), '') else sc end;
  select coalesce(max(substr(login_id, 3)::int), 0) into n from gs_trainees where login_id ~ '^YS[0-9]+$';
  loop
    n := n + 1; lid := 'YS' || lpad(n::text, 4, '0');
    exit when not exists(select 1 from gs_trainees where login_id = lid);
  end loop;
  pw := gs_new_password();
  insert into gs_trainees(login_id, pw_hash, name, company)
    values (lid, extensions.crypt(pw, extensions.gen_salt('bf')), left(trim(p_name), 60), co);
  return json_build_object('login_id', lid, 'password', pw, 'name', trim(p_name));
end $$;

create or replace function public.gs_admin_reset(p_admin text, p_login text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare sc text := gs_admin_scope(p_admin); pw text; tid uuid;
begin
  if sc is null then raise exception 'unauthorized'; end if;
  pw := gs_new_password();
  update gs_trainees set pw_hash = extensions.crypt(pw, extensions.gen_salt('bf'))
   where login_id = upper(trim(p_login)) and (sc = '*' or company = sc) returning id into tid;
  if tid is null then raise exception 'not found'; end if;
  delete from gs_sessions where trainee_id = tid;
  return json_build_object('login_id', upper(trim(p_login)), 'password', pw);
end $$;

create or replace function public.gs_admin_set_active(p_admin text, p_login text, p_active boolean) returns boolean
language plpgsql security definer set search_path = public as $$
declare sc text := gs_admin_scope(p_admin); tid uuid;
begin
  if sc is null then raise exception 'unauthorized'; end if;
  update gs_trainees set active = p_active
   where login_id = upper(trim(p_login)) and (sc = '*' or company = sc) returning id into tid;
  if tid is null then return false; end if;
  if not p_active then delete from gs_sessions where trainee_id = tid; end if;
  return true;
end $$;

-- 会社の変更（全体管理者だけ）
create or replace function public.gs_admin_set_company(p_admin text, p_login text, p_company text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if gs_admin_scope(p_admin) is distinct from '*' then raise exception 'unauthorized'; end if;
  update gs_trainees set company = nullif(left(trim(p_company), 60), '') where login_id = upper(trim(p_login));
  return found;
end $$;

drop function if exists public.gs_check_admin(text);

revoke execute on function public.gs_admin_whoami(text), public.gs_admin_list(text), public.gs_admin_scenes(text,text),
  public.gs_admin_create(text,text,text), public.gs_admin_reset(text,text), public.gs_admin_set_active(text,text,boolean),
  public.gs_admin_set_company(text,text,text) from public;
grant execute on function public.gs_admin_whoami(text), public.gs_admin_list(text), public.gs_admin_scenes(text,text),
  public.gs_admin_create(text,text,text), public.gs_admin_reset(text,text), public.gs_admin_set_active(text,text,boolean),
  public.gs_admin_set_company(text,text,text) to anon;

notify pgrst, 'reload schema';
