-- Yangilanish 107: Matematika va Ingliz tili tangasi — har fan bo'yicha HAFTADA FAQAT 3 KUN hisoblanadi.
--   Dushanbadan boshlab shu fan bo'yicha baho qo'yilgan dastlabki 3 kun tangaga ta'sir qiladi; keyingi kunlar (4-, 5-) tangaga ta'sir qilmaydi.
--   Hamma sinf (1–10) uchun, ikkala fan alohida hisoblanadi. Dars jadvaliga ko'ra Matematika eng kami 3 kun, Ingliz tili 4 kun o'tiladi.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Avval 105 ishga tushgan bo'lsin.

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
     where x.day between date_trunc('week', p_from)::date and p_to and gk.kid in (select id from st)),
  g2 as (
    select ss.student_id as kid, ss.day, case when ss.subject ~* '^matem' then 'm' else 'e' end as sj, ss.hw, ss.activity, null::int as ob
      from public.subject_scores ss
     where ss.day between date_trunc('week', p_from)::date and p_to and ss.subject ~* '^(matem|ingliz|english)' and ss.student_id in (select id from st)),
  sc0 as (
    select u.kid, u.day, u.sj, st.gr >= 5 as nw,
           max(case when st.gr >= 5
                    then (case when u.hw = 5 then 2 when u.hw = 1 then -1 else 0 end)
                       + (case when u.activity = 5 then 2 else 0 end)
                       + (case when u.ob >= 4 then 1 when u.ob <= 2 then -1 else 0 end)
                    else public.coin_g((select avg(v) from unnest(array[u.hw, u.activity]) v where v is not null)) end)::numeric as coin
      from (select * from g1 union all select * from g2) u join st on st.id = u.kid
     where case when st.gr >= 5 then (u.hw is not null or u.activity is not null or u.ob is not null) else (u.hw is not null or u.activity is not null) end
     group by u.kid, u.day, u.sj, st.gr),
  sc as (select sc0.*, row_number() over (partition by sc0.kid, sc0.sj, date_trunc('week', sc0.day) order by sc0.day) as rn from sc0),
  days as (select student_id as sid, day from d union select kid, day from sc where rn <= 3 and day >= p_from),
  calc as (
    select dd.sid, dd.day,
           case when d.att = 1 then 0.5 else 0 end as kelish,
           case when coalesce(d.book, 0) <= 0 then 0::numeric when d.book <= 5 then 1::numeric when d.book <= 8 then 1.5::numeric else 2::numeric end as kitob,
           least(2.5, coalesce(d.behavior, 0) * 0.25) as odob,
           coalesce((select max(case when sc.nw or d.behavior is null or d.behavior >= 8 then sc.coin else 0 end) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'm' and sc.rn <= 3), 0) as mat,
           coalesce((select max(case when sc.nw or d.behavior is null or d.behavior >= 8 then sc.coin else 0 end) from sc where sc.kid = dd.sid and sc.day = dd.day and sc.sj = 'e' and sc.rn <= 3), 0) as eng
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
    select x.day, gk.sj, x.hw, x.activity, x.behavior as ob from gk join public.daily_scores x on x.student_id = gk.gid where x.day between date_trunc('week', p_from)::date and p_to
    union all
    select ss.day, case when ss.subject ~* '^matem' then 'm' else 'e' end, ss.hw, ss.activity, null::int
      from public.subject_scores ss where ss.student_id in (select id from st) and ss.day between date_trunc('week', p_from)::date and p_to and ss.subject ~* '^(matem|ingliz|english)'),
  r as (select u.day, case when u.sj = 'm' then 'Matematika' else 'Ingliz tili' end as subj, max(u.hw) filter (where u.hw is not null) as hw,
               max(u.activity) as ac, max(u.ob) as ob from u group by u.day, u.sj),
  rk as (select r0.*, row_number() over (partition by r0.subj, date_trunc('week', r0.day) order by r0.day) as rn from r r0 where r0.hw is not null or r0.ac is not null or r0.ob is not null),
  rr as (select * from rk where rk.day between p_from and p_to and rk.rn <= 3)
  select r.day, r.subj, 1, case when r.hw = 5 then 2 when r.hw = 1 then -1 else 0 end::numeric,
         case when r.hw = 5 then 'Uyga vazifani to''liq bajarib 5 baho olgani uchun 2 tanga qo''shildi'
              when r.hw = 1 then 'Uyga vazifa bajarilmagani uchun 1 tanga ayrildi'
              else 'Uyga vazifa ' || r.hw || ' baho bo''lgani uchun tanga qo''shilmadi' end
    from rr r where r.hw is not null
  union all
  select r.day, r.subj, 2, case when r.ac = 5 then 2 else 0 end::numeric,
         case when r.ac = 5 then 'Darsdagi faolligi uchun 2 tanga qo''shildi' else 'Darsdagi faolligi belgilanmagani yoki yetarli bo''lmagani uchun tanga qo''shilmadi' end
    from rr r where r.hw is not null or r.ac is not null
  union all
  select r.day, r.subj, 3, case when r.ob >= 4 then 1 when r.ob <= 2 then -1 else 0 end::numeric,
         case when r.ob >= 4 then 'Odobi yaxshi bo''lgani uchun 1 tanga qo''shildi'
              when r.ob <= 2 then 'Odobi yomon bo''lgani uchun 1 tanga ayrildi'
              else 'Odobi o''rtacha bo''lgani uchun tanga qo''shilmadi' end
    from rr r where r.ob is not null
  union all
  select k.day, k.subj, 0, 0::numeric, 'Bu hafta ' || k.subj || ' bo''yicha 3 kun allaqachon hisoblangan — bugungi baho tangaga ta''sir qilmadi'
    from rk k where k.day between p_from and p_to and k.rn > 3
$$;
revoke all on function public.coin_why(uuid, date, date) from public, anon, authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — haftasiga 3 kun qoidasi yoqildi' as natija;
