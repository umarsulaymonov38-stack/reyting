-- Yangilanish 99: Har oylik natijalar jadvali — Kitob o'qish, Odob, Ota-onaga yaxshilik, Matematika va Ingliz tili bo'yicha
--   (butun maktab reytingi va har bir sinf alohida). Admin, kuzatuvchi va 2-darajali admin ko'radi.
-- Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing (loyiha: YUKSALISH-REYTING). Avval 69 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

create index if not exists daily_scores_day_idx on public.daily_scores (day);
create index if not exists subject_scores_day_idx on public.subject_scores (day);

create or replace function public.monthly_report(p_month date)
returns table (sid text, class_id bigint, full_name text, slot int,
               book_sum int, book_days int, beh_sum int, beh_days int, kind_sum int, kind_days int,
               mat_avg numeric, mat_n int, eng_avg numeric, eng_n int)
language plpgsql stable security definer set search_path = public as $$
declare a date; b date;
begin
  if not (public.yk_role() = 'admin' or coalesce(public.yk_admin2(), false)) then
    raise exception 'Faqat admin yoki kuzatuvchi' using errcode = '42501';
  end if;
  a := date_trunc('month', p_month)::date;
  b := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  return query
  with st as materialized (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname, s.slot, public.yk_norm3(s.full_name) as nk
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
       and coalesce(btrim(s.full_name), '') <> ''),
  d as (
    select x.student_id,
           coalesce(sum(x.book), 0)::int as bs, count(x.book)::int as bd,
           coalesce(sum(x.behavior), 0)::int as hs, count(x.behavior)::int as hd,
           coalesce(sum(x.kindness), 0)::int as ks, count(x.kindness)::int as kd
      from public.daily_scores x where x.day between a and b and x.student_id in (select id from st) group by x.student_id),
  fan as (  -- asosiy sinfdagi fan baholari
    select ss.student_id as kid,
           case when ss.subject ~* '^matem' then 'm' when ss.subject ~* '^(ingliz|english)' then 'e' end as sj,
           ss.grade::numeric as val
      from public.subject_scores ss
     where ss.day between a and b and ss.grade is not null and ss.subject ~* '^(matem|ingliz|english)'
       and ss.student_id in (select id from st)),
  gs as (  -- Matematika va Ingliz tili guruhlari o'quvchilari
    select s.id, public.yk_norm3(s.full_name) as nk, c.grade as gr,
           case when c.subject ~* '^matem' then 'm' else 'e' end as sj
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') <> '' and c.subject ~* '^(matem|ingliz|english)'
       and coalesce(btrim(s.full_name), '') <> ''),
  gk as (   -- guruh o'quvchisi -> asosiy sinfdagi farzand
    select gs.id as gid, gs.sj, l.kid::uuid as kid
      from gs join public.student_links l on l.gid = gs.id::text
    union
    select gs.id, gs.sj, st.id from gs join st on st.nk = gs.nk),
  grp as (
    select gk.kid, gk.sj,
           (select avg(v) from unnest(array[x.hw, x.activity, x.behavior]) v where v is not null) as val
      from gk join public.daily_scores x on x.student_id = gk.gid
     where x.day between a and b and gk.kid in (select id from st)),
  gm as (
    select u.kid,
           round(avg(u.val) filter (where u.sj = 'm'), 1) as ma, count(u.val) filter (where u.sj = 'm')::int as mn,
           round(avg(u.val) filter (where u.sj = 'e'), 1) as ea, count(u.val) filter (where u.sj = 'e')::int as en
      from (select * from fan union all select * from grp) u where u.val is not null and u.sj is not null group by u.kid)
  select st.id::text, st.cid, st.fname, st.slot,
         coalesce(d.bs, 0), coalesce(d.bd, 0), coalesce(d.hs, 0), coalesce(d.hd, 0), coalesce(d.ks, 0), coalesce(d.kd, 0),
         gm.ma, coalesce(gm.mn, 0), gm.ea, coalesce(gm.en, 0)
    from st left join d on d.student_id = st.id left join gm on gm.kid = st.id;
end $$;
revoke all on function public.monthly_report(date) from public, anon;
grant execute on function public.monthly_report(date) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — monthly_report yaratildi' as natija;
