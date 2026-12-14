-- Yangilanish 105: 5–10-sinflar uchun Matematika va Ingliz tili tangasi YANGI qoida + har bir tanga sababi ota-ona profilida.
--   Uyga vazifa: 5 baho → +2 tanga; bajarilmagan (1 baho) → −1 tanga; 2–4 baho → tanga yo'q.
--   Darsdagi faollik: 5 baho (belgilangan) → +2 tanga; belgilanmasa yoki past bo'lsa → tanga yo'q.
--   Odob (tartib-intizom): yaxshi (4–5) → +1 tanga; yomon (1–2) → −1 tanga; 3 → tanga yo'q.
--   1–4-sinflar eski qoidada qoladi. Kunlik jami eng ko'pi 10 tanga.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Avval 100 va 101 ishga tushgan bo'lsin.

create or replace function public.coin_days(p_from date, p_to date, p_sids uuid[] default null)
returns table (sid uuid, cid bigint, fname text, day date, kelish numeric, kitob numeric, odob numeric, mat numeric, eng numeric, tot numeric)
language sql stable security definer set search_path = public as $$
  with st as materialized (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname, public.yk_norm3(s.full_name) as nk, coalesce(c.grade, 0) as gr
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
    select gk.kid, x.day, gk.sj, x.hw, x.activity, x.behavior as ob
      from gk join public.daily_scores x on x.student_id = gk.gid
     where x.day between p_from and p_to and gk.kid in (select id from st)),
  g2 as (
    select ss.student_id as kid, ss.day, case when ss.subject ~* '^matem' then 'm' else 'e' end as sj, ss.hw, ss.activity, null::int as ob
      from public.subject_scores ss
     where ss.day between p_from and p_to and ss.subject ~* '^(matem|ingliz|english)' and ss.student_id in (select id from st)),
  sc as (
    select u.kid, u.day, u.sj, st.gr >= 5 as nw,
           max(case when st.gr >= 5
                    then (case when u.hw = 5 then 2 when u.hw = 1 then -1 else 0 end)
                       + (case when u.activity = 5 then 2 else 0 end)
                       + (case when u.ob >= 4 then 1 when u.ob <= 2 then -1 else 0 end)
                    else public.coin_g((select avg(v) from unnest(array[u.hw, u.activity]) v where v is not null)) end)::numeric as coin
      from (select * from g1 union all select * from g2) u join st on st.id = u.kid
     where case when st.gr >= 5 then (u.hw is not null or u.activity is not null or u.ob is not null) else (u.hw is not null or u.activity is not null) end
     group by u.kid, u.day, u.sj, st.gr),
  days as (select student_id as sid, day from d union select kid, day from sc),
  calc as (
    select dd.sid, dd.day,
           case when d.att = 1 then 0.5 else 0 end as kelish,
           case when coalesce(d.book, 0) <= 0 then 0::numeric when d.book <= 5 then 1::numeric when d.book <= 8 then 1.5::numeric else 2::numeric end as kitob,
           least(2.5, coalesce(d.behavior, 0) * 0.25) as odob,
           coalesce((select max(case when sc.nw or d.behavior is null or d.behavior >= 8 then sc.coin else 0 end) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'm'), 0) as mat,
           coalesce((select max(case when sc.nw or d.behavior is null or d.behavior >= 8 then sc.coin else 0 end) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'e'), 0) as eng
      from days dd left join d on d.student_id = dd.sid and d.day = dd.day)
  select st.id, st.cid, st.fname, calc.day, calc.kelish, calc.kitob, calc.odob, calc.mat, calc.eng,
         least(10, calc.kelish + calc.kitob + calc.odob + calc.mat + calc.eng)
    from calc join st on st.id = calc.sid
$$;
revoke all on function public.coin_days(date, date, uuid[]) from public, anon, authenticated;

-- Sabablar: 5–10-sinf o'quvchisi uchun Matematika / Ingliz tili tanga qo'shilgan yoki ayrilgan har bir holat matni
drop function if exists public.coin_why(uuid, date, date);
create or replace function public.coin_why(p_kid uuid, p_from date, p_to date)
returns table (day date, subject text, ord int, amount numeric, txt text)
language sql stable security definer set search_path = public as $$
  with st as (select s.id, public.yk_norm3(s.full_name) as nk from public.students s join public.classes c on c.id = s.class_id
               where s.id = p_kid and coalesce(c.grade, 0) >= 5 and coalesce(c.grp, '') = ''),
  gs as (
    select s.id, public.yk_norm3(s.full_name) as nk, case when c.subject ~* '^matem' then 'm' else 'e' end as sj
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') <> '' and c.subject ~* '^(matem|ingliz|english)' and coalesce(btrim(s.full_name), '') <> ''),
  gk as (
    select gs.id as gid, gs.sj from gs join public.student_links l on l.gid = gs.id::text where l.kid::uuid in (select id from st)
    union
    select gs.id, gs.sj from gs join st on st.nk = gs.nk),
  u as (
    select x.day, gk.sj, x.hw, x.activity, x.behavior as ob from gk join public.daily_scores x on x.student_id = gk.gid where x.day between p_from and p_to
    union all
    select ss.day, case when ss.subject ~* '^matem' then 'm' else 'e' end, ss.hw, ss.activity, null::int
      from public.subject_scores ss where ss.student_id in (select id from st) and ss.day between p_from and p_to and ss.subject ~* '^(matem|ingliz|english)'),
  r as (select u.day, case when u.sj = 'm' then 'Matematika' else 'Ingliz tili' end as subj, max(u.hw) filter (where u.hw is not null) as hw,
               max(u.activity) as ac, max(u.ob) as ob from u group by u.day, u.sj)
  select r.day, r.subj, 1, case when r.hw = 5 then 2 when r.hw = 1 then -1 else 0 end::numeric,
         case when r.hw = 5 then 'Uyga vazifani to''liq bajarib 5 baho olgani uchun 2 tanga qo''shildi'
              when r.hw = 1 then 'Uyga vazifa bajarilmagani uchun 1 tanga ayrildi'
              else 'Uyga vazifa ' || r.hw || ' baho bo''lgani uchun tanga qo''shilmadi' end
    from r where r.hw is not null
  union all
  select r.day, r.subj, 2, case when r.ac = 5 then 2 else 0 end::numeric,
         case when r.ac = 5 then 'Darsdagi faolligi uchun 2 tanga qo''shildi' else 'Darsdagi faolligi belgilanmagani yoki yetarli bo''lmagani uchun tanga qo''shilmadi' end
    from r where r.hw is not null or r.ac is not null
  union all
  select r.day, r.subj, 3, case when r.ob >= 4 then 1 when r.ob <= 2 then -1 else 0 end::numeric,
         case when r.ob >= 4 then 'Odobi yaxshi bo''lgani uchun 1 tanga qo''shildi'
              when r.ob <= 2 then 'Odobi yomon bo''lgani uchun 1 tanga ayrildi'
              else 'Odobi o''rtacha bo''lgani uchun tanga qo''shilmadi' end
    from r where r.ob is not null
$$;
revoke all on function public.coin_why(uuid, date, date) from public, anon, authenticated;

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
    'why', coalesce((select jsonb_agg(jsonb_build_object('day', w.day, 'subject', w.subject, 'amount', w.amount, 'txt', w.txt) order by w.day desc, w.subject, w.ord) from public.coin_why(kid, a, b) w), '[]'::jsonb),
    'total', (select coalesce(sum(t.total), 0) from public.coin_totals(a, b, array[kid]) t));
end $$;
revoke all on function public.coin_student(uuid, date) from public, anon;
grant execute on function public.coin_student(uuid, date) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — 5–10-sinf tanga qoidasi va sabablar yoqildi' as natija;
