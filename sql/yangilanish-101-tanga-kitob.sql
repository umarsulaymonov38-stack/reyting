-- Yangilanish 101: Kitobxonlik tangasi pog'onali: 1–5 ball → 1 tanga, 6–8 ball → 1,5 tanga, 9–10 ball → 2 tanga (test olinmaydigan sinflar uchun qulay).
-- Supabase → SQL Editor ga to'liq nusxalab Run bosing. Avval 100 ishga tushgan bo'lsin.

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

notify pgrst, 'reload schema';
select 'Tayyor — kitob tangasi yangilandi' as natija;
