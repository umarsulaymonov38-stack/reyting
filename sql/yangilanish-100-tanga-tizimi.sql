-- Yangilanish 100: TANGA TIZIMI (eski 620 ballik tizim bilan PARALLEL ishlaydi, uni almashtirmaydi).
--   Kunlik tanga (eng ko'pi 10) mavjud kiritishlardan AVTOMATIK hisoblanadi:
--     maktabga keldi +0,5 (turniket) · kitob: 1–5 ball→1, 6–8→1,5, 9–10→2 · odob ball×0,25 (≤2,5) ·
--     Matematika / Ingliz tili: uyga vazifa va faollik o'rtachasi bo'yicha pog'onali (5→5, 4→4, 3→2,5, 2→1, 1→0),
--     odob shu kuni 8 dan past bo'lsa 0.
--   Haftalik «Ota-onaga yaxshilik» so'rovnomasi: juma–yakshanba kunlari ichida javob berilsa +2, berilmasa −1.
--   Qo'lda tanga qo'shish / ayirish: o'qituvchi yoki sinf rahbari ro'yxatdan SABAB tanlaydi (jurnalga yoziladi).
-- Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing (loyiha: YUKSALISH-REYTING). Avval 69, 79, 83 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

create table if not exists public.coin_defs (code text primary key, label text not null, amount numeric not null, sort int not null default 0);
insert into public.coin_defs (code, label, amount, sort) values
  ('kitob85', 'Kitobxonlik ko''rsatkichi 85% dan yuqori', 10, 1),
  ('guruh_oshdi', 'Matematika yoki Ingliz tilidan bir guruh yuqoriga ko''tarildi', 10, 2),
  ('kitob_erta', 'O''qish uchun berilgan kitobni muddatidan oldin tugatdi', 3, 3),
  ('olimpiada', 'Olimpiada / tanlovda yutuq', 5, 4),
  ('yordam', 'Sinfga yordam', 2, 5),
  ('sokindi', 'So''kindi (asoslangan holda)', -5, 10),
  ('kech', 'Maktabga juda kech qoldi', -5, 11),
  ('formasiz', 'Formasiz keldi', -5, 12),
  ('xulq', 'Xulq-atvori buzildi', -5, 13)
on conflict (code) do nothing;
alter table public.coin_defs enable row level security;
revoke all on public.coin_defs from anon;
grant select on public.coin_defs to authenticated;
drop policy if exists coin_defs_read on public.coin_defs;
create policy coin_defs_read on public.coin_defs for select to authenticated using (true);

create table if not exists public.coin_events (
  id bigserial primary key,
  student_id uuid not null,
  day date not null default (now() at time zone 'Asia/Tashkent')::date,
  code text not null references public.coin_defs(code),
  amount numeric not null,
  note text,
  by_user uuid,
  by_name text,
  created_at timestamptz not null default now(),
  voided_at timestamptz, voided_by text, void_reason text
);
create index if not exists coin_events_st_idx on public.coin_events (student_id, day);
alter table public.coin_events enable row level security;
revoke all on public.coin_events from anon, authenticated;

-- Guruh (Matematika/Ingliz tili) o'quvchisini asosiy sinfdagi farzandiga aylantiradi (bog'lanish yoki ism-familiya bo'yicha)
create or replace function public.yk_coin_kid(p_sid uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from public.students s join public.classes c on c.id = s.class_id
                  where s.id = p_sid and c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)') then p_sid
    else coalesce(
      (select l.kid::uuid from public.student_links l where l.gid = p_sid::text limit 1),
      (select m.id from public.students g join public.classes gc on gc.id = g.class_id,
              public.students m join public.classes mc on mc.id = m.class_id
        where g.id = p_sid and public.yk_norm3(m.full_name) = public.yk_norm3(g.full_name)
          and mc.kind is distinct from 'rep' and coalesce(mc.grp, '') = '' and coalesce(mc.subject, '') !~* '^(arab|koreys)'
          and (gc.grade is null or mc.grade is null or gc.grade = mc.grade) limit 1))
  end
$$;
revoke all on function public.yk_coin_kid(uuid) from public, anon;
grant execute on function public.yk_coin_kid(uuid) to authenticated;

-- Kim shu o'quvchiga tanga qo'sha/ayira oladi: bosh admin, yoki o'quvchining sinfidagi (yoki unga bog'langan guruhdagi) o'qituvchi
create or replace function public.yk_coin_can(p_sid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.yk_role() = 'admin' or (
    not coalesce(public.yk_obs(), false) and exists (
      select 1 from public.teacher_classes t
       where t.user_id = auth.uid()
         and (t.class_id = (select s.class_id from public.students s where s.id = p_sid)
              or t.class_id in (select g.class_id from public.student_links l join public.students g on g.id::text = l.gid where l.kid = p_sid::text)
              or t.class_id in (select g.class_id from public.students g join public.classes gc on gc.id = g.class_id
                                 where coalesce(gc.grp, '') <> '' and public.yk_norm3(g.full_name) = (select public.yk_norm3(s2.full_name) from public.students s2 where s2.id = p_sid)))))
$$;
revoke all on function public.yk_coin_can(uuid) from public, anon;
grant execute on function public.yk_coin_can(uuid) to authenticated;

create or replace function public.coin_add(p_student uuid, p_code text, p_note text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare a numeric; nm text; new_id bigint; kid uuid;
begin
  kid := public.yk_coin_kid(p_student);
  if kid is null then raise exception 'Bu o''quvchining asosiy sinfdagi yozuvi topilmadi'; end if;
  if not (public.yk_coin_can(kid) or public.yk_coin_can(p_student)) then raise exception 'Bu o''quvchiga tanga qo''shish/ayirish huquqingiz yo''q' using errcode = '42501'; end if;
  select amount into a from public.coin_defs where code = p_code;
  if a is null then raise exception 'Sabab topilmadi'; end if;
  select p.full_name into nm from public.profiles p where p.id = auth.uid();
  insert into public.coin_events (student_id, code, amount, note, by_user, by_name)
  values (kid, p_code, a, nullif(btrim(p_note), ''), auth.uid(), coalesce(nm, 'Admin')) returning coin_events.id into new_id;
  return new_id;
end $$;
revoke all on function public.coin_add(uuid, text, text) from public, anon;
grant execute on function public.coin_add(uuid, text, text) to authenticated;

-- E'tiroz tasdiqlansa: faqat bosh admin yozuvni bekor qiladi (yozuv saqlanib qoladi)
create or replace function public.coin_void(p_id bigint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare nm text;
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  select p.full_name into nm from public.profiles p where p.id = auth.uid();
  update public.coin_events set voided_at = now(), voided_by = coalesce(nm, 'Admin'), void_reason = nullif(btrim(p_reason), '')
   where id = p_id and voided_at is null;
end $$;
revoke all on function public.coin_void(bigint, text) from public, anon;
grant execute on function public.coin_void(bigint, text) to authenticated;

-- Pog'onali tanga: baho 1→0, 2→1, 3→2,5, 4→4, 5→5 (oralig'ida to'g'ri chiziq bo'yicha)
create or replace function public.coin_g(a numeric) returns numeric language sql immutable as $$
  select case when a is null or a <= 1 then 0::numeric when a <= 2 then (a - 1) when a <= 3 then 1 + (a - 2) * 1.5
              when a <= 4 then 2.5 + (a - 3) * 1.5 when a < 5 then 4 + (a - 4) else 5::numeric end
$$;

-- Kunlik tangalar (ichki funksiya: to'g'ridan-to'g'ri chaqirilmaydi)
create or replace function public.coin_days(p_from date, p_to date, p_sids uuid[] default null)
returns table (sid uuid, cid bigint, fname text, day date, kelish numeric, kitob numeric, odob numeric, mat numeric, eng numeric, tot numeric)
language sql stable security definer set search_path = public as $$
  with st as materialized (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname, public.yk_norm3(s.full_name) as nk
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
       and coalesce(btrim(s.full_name), '') <> '' and (p_sids is null or s.id = any(p_sids))),
  d as (select x.student_id, x.day, x.att, x.book, x.behavior from public.daily_scores x
         where x.day between p_from and p_to and x.student_id in (select id from st)),
  gs as (
    select s.id, public.yk_norm3(s.full_name) as nk, case when c.subject ~* '^matem' then 'm' else 'e' end as sj
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') <> '' and c.subject ~* '^(matem|ingliz|english)'
       and coalesce(btrim(s.full_name), '') <> ''),
  gk as (
    select gs.id as gid, gs.sj, l.kid::uuid as kid from gs join public.student_links l on l.gid = gs.id::text
    union
    select gs.id, gs.sj, st.id from gs join st on st.nk = gs.nk),
  g1 as (
    select gk.kid, x.day, gk.sj,
           (select avg(v) from unnest(array[x.hw, x.activity]) v where v is not null) as a, x.behavior as ob
      from gk join public.daily_scores x on x.student_id = gk.gid
     where x.day between p_from and p_to and gk.kid in (select id from st)),
  g2 as (
    select ss.student_id as kid, ss.day,
           case when ss.subject ~* '^matem' then 'm' else 'e' end as sj,
           (select avg(v) from unnest(array[ss.hw, ss.activity]) v where v is not null) as a, null::int as ob
      from public.subject_scores ss
     where ss.day between p_from and p_to and ss.subject ~* '^(matem|ingliz|english)' and ss.student_id in (select id from st)),
  sc as (select kid, day, sj, avg(a) as a from (select * from g1 union all select * from g2) u where a is not null group by kid, day, sj),
  days as (select student_id as sid, day from d union select kid, day from sc),
  calc as (
    select dd.sid, dd.day,
           case when d.att = 1 then 0.5 else 0 end as kelish,
           case when coalesce(d.book, 0) <= 0 then 0::numeric when d.book <= 5 then 1::numeric when d.book <= 8 then 1.5::numeric else 2::numeric end as kitob,
           least(2.5, coalesce(d.behavior, 0) * 0.25) as odob,
           case when d.behavior is null or d.behavior >= 8 then coalesce((select max(public.coin_g(sc.a)) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'm'), 0) else 0 end as mat,
           case when d.behavior is null or d.behavior >= 8 then coalesce((select max(public.coin_g(sc.a)) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'e'), 0) else 0 end as eng
      from days dd left join d on d.student_id = dd.sid and d.day = dd.day)
  select st.id, st.cid, st.fname, calc.day, calc.kelish, calc.kitob, calc.odob, calc.mat, calc.eng,
         least(10, calc.kelish + calc.kitob + calc.odob + calc.mat + calc.eng)
    from calc join st on st.id = calc.sid
$$;
revoke all on function public.coin_days(date, date, uuid[]) from public, anon, authenticated;

-- Haftalik so'rovnoma tangasi: javob bor → +2; tugagan haftada javob yo'q → −1 (ota-ona akkaunti bor o'quvchilar uchun)
create or replace function public.coin_weeks(p_from date, p_to date, p_sids uuid[] default null)
returns table (sid uuid, week date, coin numeric)
language sql stable security definer set search_path = public as $$
  with t as (select (now() at time zone 'Asia/Tashkent')::date d),
  st as (
    select s.id from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
       and coalesce(btrim(s.full_name), '') <> '' and public.yk_g2(s.class_id) and (p_sids is null or s.id = any(p_sids))),
  w as (select generate_series(date_trunc('week', p_from)::date, p_to, interval '7 days')::date as ws)
  select st.id, w.ws,
         case when exists (select 1 from public.parent_week pw where pw.student_id = st.id and pw.week = w.ws) then 2::numeric
              when w.ws + 6 < (select d from t)
                   and (exists (select 1 from public.student_private sp where sp.student_id = st.id and sp.claimed_by is not null)
                        or exists (select 1 from public.profiles p where p.student_id = st.id and p.role = 'parent')) then -1::numeric
              else 0::numeric end
    from st cross join w where w.ws >= date_trunc('week', p_from)::date and w.ws <= p_to
$$;
revoke all on function public.coin_weeks(date, date, uuid[]) from public, anon, authenticated;

-- Ichki: berilgan o'quvchilar (null = hammasi) uchun oylik tanga yig'indisi
create or replace function public.coin_totals(a date, b date, p_sids uuid[] default null)
returns table (sid uuid, class_id bigint, full_name text, days int, kelish numeric, kitob numeric, odob numeric, mat numeric, eng numeric, yax numeric, plus_ numeric, minus_ numeric, total numeric)
language sql stable security definer set search_path = public as $$
  with cd as (select * from public.coin_days(a, b, p_sids)),
  dsum as (select c.sid, max(c.cid) as cid, max(c.fname) as fname, count(*)::int as nd, sum(c.kelish) as k, sum(c.kitob) as kt, sum(c.odob) as od, sum(c.mat) as m, sum(c.eng) as e, sum(c.tot) as t from cd c group by c.sid),
  wk as (select w.sid, sum(w.coin) as y from public.coin_weeks(a, b, p_sids) w group by w.sid),
  ev as (select e.student_id as sid, coalesce(sum(e.amount) filter (where e.amount > 0), 0) as p, coalesce(sum(e.amount) filter (where e.amount < 0), 0) as mn
           from public.coin_events e where e.voided_at is null and e.day between a and b and (p_sids is null or e.student_id = any(p_sids)) group by e.student_id),
  st as (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)' and coalesce(btrim(s.full_name), '') <> ''
       and (p_sids is null or s.id = any(p_sids)))
  select st.id, st.cid, st.fname, coalesce(dsum.nd, 0), coalesce(dsum.k, 0), coalesce(dsum.kt, 0), coalesce(dsum.od, 0), coalesce(dsum.m, 0), coalesce(dsum.e, 0),
         coalesce(wk.y, 0), coalesce(ev.p, 0), coalesce(ev.mn, 0),
         coalesce(dsum.t, 0) + coalesce(wk.y, 0) + coalesce(ev.p, 0) + coalesce(ev.mn, 0)
    from st left join dsum on dsum.sid = st.id left join wk on wk.sid = st.id left join ev on ev.sid = st.id
   where dsum.sid is not null or wk.sid is not null or ev.sid is not null
$$;
revoke all on function public.coin_totals(date, date, uuid[]) from public, anon, authenticated;

-- Admin / kuzatuvchi: oylik tanga jadvali (butun maktab)
create or replace function public.coin_month(p_month date)
returns table (sid text, class_id bigint, full_name text, days int, kelish numeric, kitob numeric, odob numeric, mat numeric, eng numeric, yax numeric, plus_ numeric, minus_ numeric, total numeric)
language plpgsql stable security definer set search_path = public as $$
declare a date; b date;
begin
  if not (public.yk_role() = 'admin' or coalesce(public.yk_admin2(), false)) then raise exception 'Faqat admin yoki kuzatuvchi' using errcode = '42501'; end if;
  a := date_trunc('month', p_month)::date; b := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  return query select t.sid::text, t.class_id, t.full_name, t.days, t.kelish, t.kitob, t.odob, t.mat, t.eng, t.yax, t.plus_, t.minus_, t.total from public.coin_totals(a, b, null) t;
end $$;
revoke all on function public.coin_month(date) from public, anon;
grant execute on function public.coin_month(date) to authenticated;

-- O'qituvchi / sinf rahbari: o'z sinfi (yoki guruhi) o'quvchilarining oylik tangasi
create or replace function public.coin_class(p_class bigint, p_month date)
returns table (student_id text, kid text, full_name text, total numeric, plus_ numeric, minus_ numeric)
language plpgsql stable security definer set search_path = public as $$
declare a date; b date;
begin
  if not (public.yk_role() = 'admin' or coalesce(public.yk_admin2(), false)
          or exists (select 1 from public.teacher_classes t where t.user_id = auth.uid() and t.class_id = p_class)) then
    raise exception 'Bu sinf uchun ruxsat yo''q' using errcode = '42501'; end if;
  a := date_trunc('month', p_month)::date; b := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  return query
  with m as (select s.id as rid, s.full_name::text as nm, s.slot as sl, public.yk_coin_kid(s.id) as kk from public.students s
              where s.class_id = p_class and coalesce(btrim(s.full_name), '') <> ''),
  t as (select * from public.coin_totals(a, b, (select array_agg(m2.kk) from m m2 where m2.kk is not null)))
  select m.rid::text, m.kk::text, m.nm, coalesce(t.total, 0), coalesce(t.plus_, 0), coalesce(t.minus_, 0)
    from m left join t on t.sid = m.kk order by m.sl;
end $$;
revoke all on function public.coin_class(bigint, date) from public, anon;
grant execute on function public.coin_class(bigint, date) to authenticated;

-- Bitta o'quvchi: kunma-kun jadval, haftalik va qo'lda yozuvlar jurnali (ota-ona, o'qituvchi, admin)
create or replace function public.coin_student(p_sid uuid, p_month date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a date; b date; kid uuid;
begin
  kid := public.yk_coin_kid(p_sid);
  if kid is null then raise exception 'Asosiy sinfdagi yozuv topilmadi'; end if;
  if not (public.yk_coin_can(kid) or public.yk_coin_can(p_sid) or public.yk_is_my_kid(p_sid::text) or public.yk_is_my_kid(kid::text) or coalesce(public.yk_admin2(), false)) then
    raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  a := date_trunc('month', p_month)::date; b := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  return jsonb_build_object(
    'kid', kid,
    'days', coalesce((select jsonb_agg(jsonb_build_object('day', c.day, 'kelish', c.kelish, 'kitob', round(c.kitob, 2), 'odob', round(c.odob, 2), 'mat', round(c.mat, 2), 'eng', round(c.eng, 2), 'tot', round(c.tot, 2)) order by c.day desc)
                        from public.coin_days(a, b, array[kid]) c), '[]'::jsonb),
    'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', w.week, 'coin', w.coin) order by w.week desc) from public.coin_weeks(a, b, array[kid]) w where w.coin <> 0), '[]'::jsonb),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'day', e.day, 'code', e.code, 'label', d.label, 'amount', e.amount, 'note', e.note, 'by', e.by_name, 'at', e.created_at, 'voided', e.voided_at is not null, 'void_reason', e.void_reason) order by e.created_at desc)
                          from public.coin_events e join public.coin_defs d on d.code = e.code where e.student_id = kid and e.day between a and b), '[]'::jsonb),
    'total', (select coalesce(sum(t.total), 0) from public.coin_totals(a, b, array[kid]) t));
end $$;
revoke all on function public.coin_student(uuid, date) from public, anon;
grant execute on function public.coin_student(uuid, date) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — tanga tizimi yaratildi' as natija;
