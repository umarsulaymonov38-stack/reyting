-- Yangilanish 106: «Texnik ishlar» rejimi. YOQILGANDA bosh admindan boshqa hamma (ota-ona, o'qituvchi, kuzatuvchi) faqat "Texnik ishlar" ekranini ko'radi.
-- DIQQAT: bu fayl rejimni darhol YOQADI. O'chirish: admin profilida «Texnik ishlar rejimi» bo'limidagi tugma yoki pastdagi 2-qator.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run.

create table if not exists public.app_flags (key text primary key, val boolean not null default false, updated_at timestamptz not null default now());
alter table public.app_flags enable row level security;
revoke all on public.app_flags from public, anon, authenticated;

create or replace function public.app_maint() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select val from public.app_flags where key = 'maint'), false)
$$;
revoke all on function public.app_maint() from public;
grant execute on function public.app_maint() to anon, authenticated;

create or replace function public.app_maint_set(p_on boolean) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  insert into public.app_flags (key, val, updated_at) values ('maint', coalesce(p_on, false), now())
  on conflict (key) do update set val = excluded.val, updated_at = now();
  return coalesce(p_on, false);
end $$;
revoke all on function public.app_maint_set(boolean) from public, anon;
grant execute on function public.app_maint_set(boolean) to authenticated;

insert into public.app_flags (key, val) values ('maint', true) on conflict (key) do update set val = true, updated_at = now();

notify pgrst, 'reload schema';
select 'Tayyor — Texnik ishlar rejimi YOQILDI (faqat bosh admin kira oladi)' as natija;
-- Qayta O'CHIRISH uchun (alohida ishga tushiring):
-- update public.app_flags set val = false, updated_at = now() where key = 'maint';
