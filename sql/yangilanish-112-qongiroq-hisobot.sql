-- Yangilanish 112: qo'ng'iroq natijalari hisoboti (kunlik / haftalik, sabab bilan) + kelmaganlar PDF'iga aloqa natijasi + qat'iy rejim sanasini ko'rsatish.
-- Avval 109 va 110 ishga tushgan bo'lsin. Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Qayta ishga tushirish xavfsiz.

-- Qat'iy rejim boshlanish sanasi: kechagi kun (2026-12-15). Undan oldingi kunlar «baho qo'yilmagan» ro'yxatlariga kirmaydi.
update public.app_cfg set d = date '2026-12-15', updated_at = now() where key = 'strict_from';

create or replace function public.strict_from_get() returns date
language sql stable security definer set search_path = public as $$ select public.yk_strict_from() $$;
revoke all on function public.strict_from_get() from public, anon;
grant execute on function public.strict_from_get() to authenticated;

-- Qo'ng'iroqlar hisoboti: berilgan oraliqdagi barcha qo'ng'iroq va natijalar (sabab bilan)
create or replace function public.call_report(p_from date, p_to date)
returns table (called_at timestamptz, class_name text, full_name text, phone text, by_name text, result text, note text, days_absent int)
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.call_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return query
  select l.called_at, c.name::text, s.full_name::text, coalesce(nullif(btrim(sp.parent_phone), ''), '')::text, l.by_name::text, l.result::text, l.note::text,
         (select count(*) from public.daily_scores d where d.student_id = l.student_id and d.att = 0 and d.day >= l.since and d.day <= (l.called_at at time zone 'Asia/Tashkent')::date)::int
    from public.call_log l join public.students s on s.id = l.student_id join public.classes c on c.id = s.class_id
    left join public.student_private sp on sp.student_id = l.student_id
   where (l.called_at at time zone 'Asia/Tashkent')::date between p_from and p_to
   order by l.called_at;
end $$;
revoke all on function public.call_report(date, date) from public, anon;
grant execute on function public.call_report(date, date) to authenticated;

-- Kunlik kelmaganlar hisobotiga: o'quvchi bilan bog'lanish natijasi (oxirgi izoh)
create or replace function public.call_reasons(p_ids uuid[]) returns table (student_id uuid, result text, note text, called_at timestamptz, by_name text)
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.call_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return query
  select distinct on (l.student_id) l.student_id, l.result::text, l.note::text, l.called_at, l.by_name::text
    from public.call_log l where l.student_id = any(p_ids) and l.called_at >= now() - interval '30 days'
   order by l.student_id, (l.note is not null) desc, l.called_at desc;
end $$;
revoke all on function public.call_reasons(uuid[]) from public, anon;
grant execute on function public.call_reasons(uuid[]) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — qo''ng''iroq hisoboti yoqildi, qat''iy rejim sanasi 2026-12-15' as natija;
