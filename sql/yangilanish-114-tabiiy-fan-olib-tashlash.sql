-- Yangilanish 114: 5- va 6-sinflardagi «Tabiiy fan» guruhlarini OLIB TASHLASH (rahbariyat topshirig'i).
--   Guruhlar, ulardagi o'quvchi nusxalari, o'qituvchi biriktirishlari, ota-ona bog'lanishlari va shu guruhlardagi baholar o'chadi.
--   Asosiy sinflar (5-A, 6-B ...) va ularning o'quvchilari, ota-ona profillari va baholari O'ZGARMAYDI.
--   Xavfsizlik uchun avval zaxira jadvallar yaratiladi: bak_tabiiy_classes / bak_tabiiy_students / bak_tabiiy_scores / bak_tabiiy_subject (kerak bo'lsa qaytarish mumkin).
--   «Tabiiy fan» guruhini yaratuvchi funksiya (yk_tabiiy_guruh) ham o'chiriladi — qayta paydo bo'lmaydi.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Qayta ishga tushirish xavfsiz.

do $$
declare gids bigint[]; sids text[]; t record; n_c int; n_s int;
begin
  select coalesce(array_agg(c.id), '{}') into gids from public.classes c
   where coalesce(c.subject, '') ~* '^tabiiy' and c.kind is distinct from 'rep'
     and coalesce(c.grade, nullif(substring(c.name from '^\s*(\d+)'), '')::int) between 5 and 6;
  n_c := coalesce(array_length(gids, 1), 0);
  if n_c = 0 then raise notice 'Tabiiy fan guruhlari topilmadi — olib tashlanadigan narsa yo''q.'; return; end if;
  select coalesce(array_agg(s.id::text), '{}') into sids from public.students s where s.class_id = any(gids);
  n_s := coalesce(array_length(sids, 1), 0);

  -- zaxira nusxalar (birinchi marta yaratiladi, keyingi ishga tushirishda to'ldiriladi)
  execute 'create table if not exists public.bak_tabiiy_classes as select * from public.classes where false';
  execute 'create table if not exists public.bak_tabiiy_students as select * from public.students where false';
  execute 'create table if not exists public.bak_tabiiy_scores as select * from public.daily_scores where false';
  execute 'insert into public.bak_tabiiy_classes select * from public.classes where id = any($1) and id::text not in (select id::text from public.bak_tabiiy_classes)' using gids;
  execute 'insert into public.bak_tabiiy_students select * from public.students where class_id = any($1) and id::text not in (select id::text from public.bak_tabiiy_students)' using gids;
  execute 'insert into public.bak_tabiiy_scores select d.* from public.daily_scores d join public.students s on s.id::text = d.student_id::text where s.class_id = any($1)' using gids;
  if to_regclass('public.subject_scores') is not null then
    execute 'create table if not exists public.bak_tabiiy_subject as select * from public.subject_scores where false';
    execute 'insert into public.bak_tabiiy_subject select d.* from public.subject_scores d join public.students s on s.id::text = d.student_id::text where s.class_id = any($1)' using gids;
  end if;
  alter table public.bak_tabiiy_classes enable row level security;
  alter table public.bak_tabiiy_students enable row level security;
  alter table public.bak_tabiiy_scores enable row level security;
  revoke all on public.bak_tabiiy_classes, public.bak_tabiiy_students, public.bak_tabiiy_scores from anon, authenticated;
  if to_regclass('public.bak_tabiiy_subject') is not null then
    alter table public.bak_tabiiy_subject enable row level security;
    revoke all on public.bak_tabiiy_subject from anon, authenticated;
  end if;

  -- ota-ona bog'lanishlari (guruh nusxasi → asosiy farzand)
  if to_regclass('public.student_links') is not null then execute 'delete from public.student_links where gid = any($1)' using sids; end if;
  -- student_id ustunli barcha jadvallar (profil bundan mustasno)
  for t in select c.table_name from information_schema.columns c join information_schema.tables x on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
            where c.table_schema = 'public' and c.column_name = 'student_id' and c.table_name not like 'bak\_tabiiy%' loop
    if t.table_name = 'profiles' then
      execute 'update public.profiles set student_id = null where student_id::text = any($1)' using sids;
    else
      execute format('delete from public.%I where student_id::text = any($1)', t.table_name) using sids;
    end if;
  end loop;
  delete from public.students where class_id = any(gids);
  -- class_id ustunli jadvallar (o'qituvchi biriktirishlari va h.k.)
  for t in select c.table_name from information_schema.columns c join information_schema.tables x on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
            where c.table_schema = 'public' and c.column_name = 'class_id' and c.table_name not in ('students', 'classes') and c.table_name not like 'bak\_tabiiy%' loop
    if t.table_name = 'profiles' then
      execute 'update public.profiles set class_id = null where class_id = any($1)' using gids;
    else
      execute format('delete from public.%I where class_id = any($1)', t.table_name) using gids;
    end if;
  end loop;
  delete from public.classes where id = any(gids);
  raise notice '% ta Tabiiy fan guruhi va % ta o''quvchi nusxasi olib tashlandi.', n_c, n_s;
end $$;

drop function if exists public.yk_tabiiy_guruh();

notify pgrst, 'reload schema';
select 'Tayyor — 5–6-sinf Tabiiy fan guruhlari olib tashlandi (zaxira: bak_tabiiy_* jadvallari)' as natija,
       (select count(*) from public.classes where coalesce(subject, '') ~* '^tabiiy') as qolgan_guruhlar;
