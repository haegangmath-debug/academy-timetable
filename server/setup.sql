-- 해강수학 학생앱 서버 설정. Supabase > SQL Editor 에 전체를 붙여넣고 Run 을 한 번 누른다. 다시 실행해도 자료는 지워지지 않는다.
-- 마지막에 나오는 '선생님 등록 코드'는 선생님 앱의 학생앱 탭에 한 번만 넣는다.

create schema if not exists private;
revoke all on schema private from public;

create table if not exists private.teachers (uid uuid primary key);
create table if not exists private.setup (code text primary key);

create table if not exists public.students_app (
  sid text primary key,            -- 선생님 앱의 학생 id
  code text unique,                -- 초대 코드. 학생이 연결하면 비워진다
  uid uuid unique,                 -- 연결된 카카오 로그인 사용자
  data jsonb,                      -- 그 학생에게 보여 줄 자료
  updated_at timestamptz not null default now()
);
alter table public.students_app enable row level security;

create or replace function public.is_teacher() returns boolean
language sql stable security definer set search_path = '' as
$$ select exists (select 1 from private.teachers where uid = auth.uid()) $$;

create or replace function public.my_sid() returns text
language sql stable security definer set search_path = '' as
$$ select sid from public.students_app where uid = auth.uid() $$;

-- 등록된 선생님이 없을 때, SQL 결과로 받은 코드를 가진 사람만 선생님이 된다
create or replace function public.claim_teacher(p_code text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return false; end if;
  delete from private.setup where code = upper(p_code);
  if not found then return false; end if;
  insert into private.teachers values (auth.uid()) on conflict do nothing;
  return true;
end $$;

-- 초대 코드는 한 번 쓰면 사라진다
create or replace function public.claim_student(p_code text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return 'bad'; end if;
  if exists (select 1 from public.students_app where uid = auth.uid()) then return 'linked'; end if;
  update public.students_app set uid = auth.uid(), code = null where code = upper(p_code) and uid is null;
  return case when found then 'ok' else 'bad' end;
end $$;

revoke all on public.students_app from public, anon, authenticated;
grant select, insert, update, delete on public.students_app to authenticated;
revoke all on function public.is_teacher(), public.my_sid(), public.claim_teacher(text), public.claim_student(text) from public, anon;
grant execute on function public.is_teacher(), public.my_sid(), public.claim_teacher(text), public.claim_student(text) to authenticated;

drop policy if exists "teacher all" on public.students_app;
create policy "teacher all" on public.students_app for all to authenticated using ((select public.is_teacher())) with check ((select public.is_teacher()));
drop policy if exists "student own" on public.students_app;
create policy "student own" on public.students_app for select to authenticated using (uid = (select auth.uid()));

-- 채점한 시험지 사진: 비공개 보관함, 파일 경로는 학생id/파일이름
insert into storage.buckets (id, name, public) values ('papers', 'papers', false) on conflict (id) do update set public = false;
drop policy if exists "papers teacher" on storage.objects;
create policy "papers teacher" on storage.objects for all to authenticated
  using (bucket_id = 'papers' and (select public.is_teacher())) with check (bucket_id = 'papers' and (select public.is_teacher()));
drop policy if exists "papers student" on storage.objects;
create policy "papers student" on storage.objects for select to authenticated
  using (bucket_id = 'papers' and split_part(name, '/', 1) = (select public.my_sid()));

delete from private.setup;
insert into private.setup select upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)) where not exists (select 1 from private.teachers);
select coalesce((select code from private.setup), '이미 선생님이 등록되어 있어요') as "선생님 등록 코드";
