-- Yangilanish 111: 3 kundan ortiq kelmagan o'quvchi paydo bo'lishi bilan mas'ul xodimga AVTOMATIK bildirishnoma.
--   Har kuni 10:30 (Toshkent, dushanba–shanba): yangi uzoq kelmaganlar va hali qo'ng'iroq qilinmaganlar soni telefonga xabar bo'lib boradi.
--   Bir o'quvchi uchun «yangi» xabar faqat bir marta yuboriladi.
--   Xodim o'z profilida «Bildirishnomani yoqish» tugmasini bosgan bo'lishi kerak.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Avval 110 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

create or replace function public.yk_call_rows(p_min int default 4)
returns table (student_id uuid, class_id bigint, class_name text, full_name text, phone text, days int, since date, upto date, all_excused boolean,
               calls int, last_call timestamptz, last_by text, last_result text, last_note text, called boolean)
language plpgsql stable security definer set search_path = public as $$
declare t date := (now() at time zone 'Asia/Tashkent')::date;
begin
  return query
  with st as (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname, c.name::text as cname
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
       and coalesce(btrim(s.full_name), '') <> ''),
  cd as (select distinct s.class_id::bigint as cid, d.day from public.daily_scores d join public.students s on s.id = d.student_id
          where d.att is not null and d.day between t - 60 and t),
  sd as (select st.id as sid, st.cid, cd.day, ds.att, coalesce(ds.excused, false) as exc
           from st join cd on cd.cid = st.cid left join public.daily_scores ds on ds.student_id = st.id and ds.day = cd.day),
  lo as (select sd.sid, max(sd.day) filter (where sd.att is distinct from 0) as ok_day from sd group by sd.sid),
  sk as (
    select sd.sid, count(*)::int as n, min(sd.day) as since, max(sd.day) as upto, bool_and(sd.exc) as allx
      from sd join lo on lo.sid = sd.sid
     where sd.att = 0 and (lo.ok_day is null or sd.day > lo.ok_day)
     group by sd.sid having count(*) >= greatest(p_min, 1))
  select st.id, st.cid, st.cname, st.fname, coalesce(nullif(btrim(sp.parent_phone), ''), '')::text, sk.n, sk.since, sk.upto, sk.allx,
         (select count(*) from public.call_log l where l.student_id = st.id and l.since = sk.since)::int,
         (select max(l.called_at) from public.call_log l where l.student_id = st.id and l.since = sk.since),
         (select l.by_name from public.call_log l where l.student_id = st.id and l.since = sk.since order by l.called_at desc limit 1),
         (select l.result from public.call_log l where l.student_id = st.id and l.since = sk.since order by l.called_at desc limit 1),
         (select l.note from public.call_log l where l.student_id = st.id and l.since = sk.since order by l.called_at desc limit 1),
         exists (select 1 from public.call_log l where l.student_id = st.id and l.since = sk.since)
    from sk join st on st.id = sk.sid left join public.student_private sp on sp.student_id = st.id
   order by exists (select 1 from public.call_log l where l.student_id = st.id and l.since = sk.since), sk.n desc, st.cname, st.fname;
end $$;
revoke all on function public.yk_call_rows(int) from public, anon, authenticated;

create or replace function public.call_long_absent(p_min int default 4)
returns table (student_id uuid, class_id bigint, class_name text, full_name text, phone text, days int, since date, upto date, all_excused boolean,
               calls int, last_call timestamptz, last_by text, last_result text, last_note text, called boolean)
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.call_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return query select * from public.yk_call_rows(p_min);
end $$;
revoke all on function public.call_long_absent(int) from public, anon;
grant execute on function public.call_long_absent(int) to authenticated;

create table if not exists public.call_notified (student_id uuid not null, since date not null, at timestamptz not null default now(), primary key (student_id, since));
alter table public.call_notified enable row level security;
revoke all on public.call_notified from public, anon, authenticated;

-- Mas'ul xodim telefonini bildirishnomaga ulaydi (pending akkaunt jadvalga to'g'ridan-to'g'ri yoza olmaydi)
create or replace function public.call_push_save(p_endpoint text, p_p256dh text, p_auth text, p_ua text default null) returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.call_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  insert into public.push_subs (user_id, endpoint, p256dh, auth, ua) values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_ua, 200))
  on conflict (endpoint) do update set user_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth, ua = excluded.ua;
end $$;
revoke all on function public.call_push_save(text, text, text, text) from public, anon;
grant execute on function public.call_push_save(text, text, text, text) to authenticated;

create or replace function public.call_push_test() returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.call_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  insert into public.push_queue (user_id, kind, student_id, title, body)
  values (auth.uid(), 'test', 'calltest:' || extract(epoch from now())::bigint, '🔔 Bildirishnoma yoqildi', 'Endi 3 kundan ortiq kelmagan o''quvchilar haqida shu telefonga xabar keladi.');
end $$;
revoke all on function public.call_push_test() from public, anon;
grant execute on function public.call_push_test() to authenticated;

-- Har kuni 10:30: mas'ul xodimlarga xabar
create or replace function public.yk_call_notify() returns int
language plpgsql security definer set search_path = public as $$
declare t date := (now() at time zone 'Asia/Tashkent')::date; nn int; nu int; lst text; n int := 0;
begin
  if extract(isodow from t) = 7 then return 0; end if;
  if not exists (select 1 from public.call_staff s where s.active and exists (select 1 from public.push_subs x where x.user_id = s.user_id)) then return 0; end if;
  create temp table if not exists _cr on commit drop as select * from public.yk_call_rows(4) limit 0;
  delete from _cr; insert into _cr select * from public.yk_call_rows(4);
  select count(*) filter (where not exists (select 1 from public.call_notified c where c.student_id = r.student_id and c.since = r.since)),
         count(*) filter (where not r.called) into nn, nu from _cr r;
  if nu = 0 then return 0; end if;
  select string_agg(x.full_name || ' (' || x.class_name || ', ' || x.days || ' kun)', '; ') into lst
    from (select * from _cr r where not r.called order by (not exists (select 1 from public.call_notified c where c.student_id = r.student_id and c.since = r.since)) , r.days desc limit 8) x;
  insert into public.push_queue (user_id, kind, student_id, title, body, day)
  select s.user_id, 'tk', 'call:' || t, '📞 Uzoq kelmagan o''quvchilar',
         case when nn > 0 then 'Yangi: ' || nn || ' ta o''quvchi 3 kundan ortiq kelmayapti. ' else '' end
         || 'Qo''ng''iroq qilinmagan: ' || nu || ' ta. ' || lst || case when nu > 8 then ' …' else '' end, t
    from public.call_staff s where s.active and exists (select 1 from public.push_subs x where x.user_id = s.user_id)
  on conflict do nothing;
  get diagnostics n = row_count;
  insert into public.call_notified (student_id, since) select r.student_id, r.since from _cr r on conflict do nothing;
  return n;
end $$;
revoke all on function public.yk_call_notify() from public, anon, authenticated;

do $$ begin perform cron.unschedule('yk-call-bildirish'); exception when others then null; end $$;
do $$ begin
  perform cron.schedule('yk-call-bildirish', '30 5 * * 1-6', 'select public.yk_call_notify()');
exception when others then raise notice 'pg_cron topilmadi — jadval qo''yilmadi: %', sqlerrm;
end $$;

notify pgrst, 'reload schema';
select jobname as "Jadval", schedule as "vaqt (UTC)" from cron.job where jobname = 'yk-call-bildirish';
