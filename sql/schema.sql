-- 外免切替 実技試験シミュレーター：ID・パスワードと練習記録
-- Supabase の SQL Editor に全文を貼り付けて Run してください。
-- 新しく作るときだけ使います。続けて 02_admin_scope.sql も実行します（本番は適用後にこのファイルを再実行しないこと）。
-- 最後の行の「ここに管理者パスワード」を、石橋さんが決めたパスワードに書き換えてから実行します。

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.gs_trainees(
  id uuid primary key default gen_random_uuid(),
  login_id text unique not null,
  pw_hash text not null,
  name text not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.gs_sessions(
  token uuid primary key default gen_random_uuid(),
  trainee_id uuid not null references public.gs_trainees(id) on delete cascade,
  expires_at timestamptz not null
);
create table if not exists public.gs_logs(
  id bigserial primary key,
  trainee_id uuid not null references public.gs_trainees(id) on delete cascade,
  vehicle text not null,
  mode text not null,
  scene int,
  created_at timestamptz not null default now()
);
create table if not exists public.gs_admin(
  id int primary key default 1 check (id = 1),
  pw_hash text not null
);

-- 表は直接読み書きさせない（アクセスは下の関数経由だけ）
alter table public.gs_trainees enable row level security;
alter table public.gs_sessions enable row level security;
alter table public.gs_logs enable row level security;
alter table public.gs_admin enable row level security;
revoke all on public.gs_trainees, public.gs_sessions, public.gs_logs, public.gs_admin from anon, authenticated;

create or replace function public.gs_check_admin(p_pw text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if exists(select 1 from gs_admin where pw_hash = extensions.crypt(p_pw, pw_hash)) then return true; end if;
  perform pg_sleep(1);
  return false;
end $$;
revoke execute on function public.gs_check_admin(text) from public, anon, authenticated;

create or replace function public.gs_new_password() returns text
language plpgsql security definer set search_path = public, extensions as $$
declare a text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea := extensions.gen_random_bytes(8); s text := ''; i int;
begin
  for i in 0..7 loop s := s || substr(a, (get_byte(b, i) % length(a)) + 1, 1); end loop;
  return s;
end $$;
revoke execute on function public.gs_new_password() from public, anon, authenticated;

-- 候補者ログイン
create or replace function public.gs_login(p_login text, p_pw text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare t gs_trainees; tok uuid;
begin
  select * into t from gs_trainees where login_id = upper(trim(p_login)) and active;
  if not found or t.pw_hash <> extensions.crypt(upper(trim(p_pw)), t.pw_hash) then
    perform pg_sleep(0.7); return null;
  end if;
  delete from gs_sessions where expires_at < now();
  insert into gs_sessions(trainee_id, expires_at) values (t.id, now() + interval '60 days') returning token into tok;
  return json_build_object('token', tok, 'name', t.name, 'login_id', t.login_id);
end $$;

-- 練習の記録（点数は記録しない）
create or replace function public.gs_log(p_token uuid, p_vehicle text, p_mode text, p_scene int) returns boolean
language plpgsql security definer set search_path = public as $$
declare tid uuid;
begin
  select s.trainee_id into tid from gs_sessions s join gs_trainees t on t.id = s.trainee_id
   where s.token = p_token and s.expires_at > now() and t.active;
  -- false を返すのは「ログインが無効（期限切れ・利用停止）」のときだけ。画面側は false でログアウトさせる。
  if tid is null then return false; end if;
  -- 値がおかしい・連打（3秒以内）のときは、記録せずに true を返す
  if p_vehicle not in ('car','truck') or p_mode not in ('exam','practice','scene') then return true; end if;
  if p_mode = 'scene' and (p_scene is null or p_scene not between 0 and 11) then return true; end if;
  if exists(select 1 from gs_logs where trainee_id = tid and created_at > now() - interval '3 seconds') then return true; end if;
  insert into gs_logs(trainee_id, vehicle, mode, scene)
    values (tid, p_vehicle, p_mode, case when p_mode = 'scene' then p_scene end);
  return true;
end $$;

-- 管理：一覧
create or replace function public.gs_admin_list(p_admin text)
returns table(login_id text, name text, active boolean, created_at timestamptz,
  car_exam int, car_practice int, car_scene int, truck_exam int, truck_practice int, truck_scene int, last_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not gs_check_admin(p_admin) then raise exception 'unauthorized'; end if;
  return query
  select t.login_id, t.name, t.active, t.created_at,
    count(l.id) filter (where l.vehicle='car' and l.mode='exam')::int,
    count(l.id) filter (where l.vehicle='car' and l.mode='practice')::int,
    count(l.id) filter (where l.vehicle='car' and l.mode='scene')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='exam')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='practice')::int,
    count(l.id) filter (where l.vehicle='truck' and l.mode='scene')::int,
    max(l.created_at)
  from gs_trainees t left join gs_logs l on l.trainee_id = t.id
  group by t.id
  order by max(l.created_at) desc nulls last, t.created_at desc;
end $$;

-- 管理：場面別の内訳
create or replace function public.gs_admin_scenes(p_admin text, p_login text)
returns table(vehicle text, scene int, cnt int, last_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not gs_check_admin(p_admin) then raise exception 'unauthorized'; end if;
  return query
  select l.vehicle, l.scene, count(*)::int, max(l.created_at)
  from gs_logs l join gs_trainees t on t.id = l.trainee_id
  where t.login_id = upper(trim(p_login)) and l.mode = 'scene'
  group by l.vehicle, l.scene order by 1, 2;
end $$;

-- 管理：ID・パスワード発行
create or replace function public.gs_admin_create(p_admin text, p_name text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare n int; lid text; pw text;
begin
  if not gs_check_admin(p_admin) then raise exception 'unauthorized'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'name required'; end if;
  select coalesce(max(substr(login_id, 3)::int), 0) into n from gs_trainees where login_id ~ '^YS[0-9]+$';
  loop
    n := n + 1; lid := 'YS' || lpad(n::text, 4, '0');
    exit when not exists(select 1 from gs_trainees where login_id = lid);
  end loop;
  pw := gs_new_password();
  insert into gs_trainees(login_id, pw_hash, name) values (lid, extensions.crypt(pw, extensions.gen_salt('bf')), left(trim(p_name), 60));
  return json_build_object('login_id', lid, 'password', pw, 'name', trim(p_name));
end $$;

-- 管理：パスワード再発行
create or replace function public.gs_admin_reset(p_admin text, p_login text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare pw text; tid uuid;
begin
  if not gs_check_admin(p_admin) then raise exception 'unauthorized'; end if;
  pw := gs_new_password();
  update gs_trainees set pw_hash = extensions.crypt(pw, extensions.gen_salt('bf'))
   where login_id = upper(trim(p_login)) returning id into tid;
  if tid is null then raise exception 'not found'; end if;
  delete from gs_sessions where trainee_id = tid;
  return json_build_object('login_id', upper(trim(p_login)), 'password', pw);
end $$;

-- 管理：利用停止・再開
create or replace function public.gs_admin_set_active(p_admin text, p_login text, p_active boolean) returns boolean
language plpgsql security definer set search_path = public as $$
declare tid uuid;
begin
  if not gs_check_admin(p_admin) then raise exception 'unauthorized'; end if;
  update gs_trainees set active = p_active where login_id = upper(trim(p_login)) returning id into tid;
  if tid is null then return false; end if;
  if not p_active then delete from gs_sessions where trainee_id = tid; end if;
  return true;
end $$;

revoke execute on function public.gs_login(text,text), public.gs_log(uuid,text,text,int), public.gs_admin_list(text),
  public.gs_admin_scenes(text,text), public.gs_admin_create(text,text), public.gs_admin_reset(text,text),
  public.gs_admin_set_active(text,text,boolean) from public;
grant execute on function public.gs_login(text,text), public.gs_log(uuid,text,text,int), public.gs_admin_list(text),
  public.gs_admin_scenes(text,text), public.gs_admin_create(text,text), public.gs_admin_reset(text,text),
  public.gs_admin_set_active(text,text,boolean) to anon;

-- 管理者パスワードの設定（「ここに管理者パスワード」を書き換えてから実行）
insert into public.gs_admin(id, pw_hash) values (1, extensions.crypt('ここに管理者パスワード', extensions.gen_salt('bf')))
on conflict (id) do update set pw_hash = excluded.pw_hash;
