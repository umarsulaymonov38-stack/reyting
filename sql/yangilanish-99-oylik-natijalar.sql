-- Yangilanish 99: Har oylik natijalar jadvali — Kitob o'qish, Odob, Ota-onaga yaxshilik, Matematika va Ingliz tili bo'yicha
--   (butun maktab reytingi va har bir sinf alohida). Admin, kuzatuvchi va 2-darajali admin ko'radi.
-- Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing (loyiha: YUKSALISH-REYTING). Avval 69 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

create or replace function public.monthly_report(p_month date)
returns table (sid text, class_id bigint, full_name text, slot int,
               book_sum int, book_days int, beh_sum int, beh_days int, kind_sum int, kind_days int,
               mat_avg numeric, mat_n int, eng_avg numeric, eng_n int)
language plpgsql stable security definer set search_path = public as $$
declare a date; b date; ids text[];
begin
  if not (public.yk_role() = 'admin' or coalesce(public.yk_admin2(), false)) then
    raise exception 'Faqat admin yoki kuzatuvchi' using errcode = '42501';
  end if;
  a := date_trunc('month', p_month)::date;
  b := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  select array_agg(s.id::text) into ids
    from public.students s join public.classes c on c.id = s.class_id
   where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
     and coalesce(btrim(s.full_name), '') <> '';
  return query
  with st as (
    select s.id, s.class_id::bigint as cid, s.full_name::text as fname, s.slot
      from public.students s join public.classes c on c.id = s.class_id
     where c.kind is distinct from 'rep' and coalesce(c.grp, '') = '' and coalesce(c.subject, '') !~* '^(arab|koreys)'
       and coalesce(btrim(s.full_name), '') <> ''),
  d as (
    select x.student_id,
           coalesce(sum(x.book), 0)::int as bs, count(x.book)::int as bd,
           coalesce(sum(x.behavior), 0)::int as hs, count(x.behavior)::int as hd,
           coalesce(sum(x.kindness), 0)::int as ks, count(x.kindness)::int as kd
      from public.daily_scores x where x.day between a and b group by x.student_id),
  g as (
    select r.student_id,
           case when r.subject ~* '^matem' then 'm' when r.subject ~* '^(ingliz|english)' then 'e' end as sj,
           case when r.src = 'fan' then r.grade::numeric
                when r.src = 'guruh' then (select avg(v) from unnest(array[r.hw, r.activity, r.behavior]) v where v is not null)
           end as val
      from public.yk_grades_of(coalesce(ids, '{}'), a, b) r
     where r.src in ('fan', 'guruh')),
  gm as (
    select g.student_id,
           round(avg(g.val) filter (where g.sj = 'm'), 1) as ma, count(g.val) filter (where g.sj = 'm')::int as mn,
           round(avg(g.val) filter (where g.sj = 'e'), 1) as ea, count(g.val) filter (where g.sj = 'e')::int as en
      from g where g.sj is not null and g.val is not null group by g.student_id)
  select st.id::text, st.cid, st.fname, st.slot,
         coalesce(d.bs, 0), coalesce(d.bd, 0), coalesce(d.hs, 0), coalesce(d.hd, 0), coalesce(d.ks, 0), coalesce(d.kd, 0),
         gm.ma, coalesce(gm.mn, 0), gm.ea, coalesce(gm.en, 0)
    from st left join d on d.student_id = st.id left join gm on gm.student_id::uuid = st.id;
end $$;
revoke all on function public.monthly_report(date) from public, anon;
grant execute on function public.monthly_report(date) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — monthly_report yaratildi' as natija;
