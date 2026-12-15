-- Yangilanish 108: Matematika va Ingliz tili ustozlari — kunlik baholash hisoboti.
--   1) fan_hisobot(kun): qaysi ustoz, qaysi sinfda — «Baholagan» yoki «Baholamagan» (faqat shu kuni dars bo'lgan sinflar).
--   2) Har kuni soat 20:00 (Toshkent) da BOSH ADMINGA telefon bildirishnomasi (dushanba–shanba).
--   3) Admin profilida yangi bo'lim: «Matematika va Ingliz tili hisoboti» (istalgan kunni ko'rish va PDF).
--   Dars bo'lgan kun — O'qituvchilar bo'limidagi «Dars kunlari» bo'yicha (kunlar kiritilmagan guruhda — o'sha kuni biror baho bor bo'lsa).
-- Bildirishnoma kelishi uchun admin platformada «Eslatmalarni yoqish» tugmasini bosgan bo'lishi kerak.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Avval 77 va 81 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

create or replace function public.yk_fan_rows(p_day date)
returns table (teacher text, class_name text, subject text, n int, done int, status text)
language sql stable security definer set search_path = public as $$
  select g.teacher, g.class_name, coalesce(nullif(btrim(g.subject), ''), c.subject)::text as subject, g.n, g.done,
         case when g.n > 0 and g.done >= g.n then 'Baholagan' when g.done = 0 then 'Baholamagan' else 'Qisman baholagan' end
    from public.yk_gaps_all(p_day) g join public.classes c on c.id = g.class_id
   where g.role is distinct from 'rahbar' and g.n > 0
     and coalesce(nullif(btrim(g.subject), ''), c.subject, '') ~* '^(matem|ingliz|english)'
   order by (case when g.done >= g.n then 2 when g.done = 0 then 0 else 1 end), g.teacher, g.class_name
$$;
revoke all on function public.yk_fan_rows(date) from public, anon, authenticated;

-- Admin: istalgan kun uchun hisobot
create or replace function public.fan_hisobot(p_day date default null)
returns table (teacher text, class_name text, subject text, n int, done int, status text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.yk_role() = 'admin' or coalesce(public.yk_admin2(), false)) then raise exception 'Faqat admin' using errcode = '42501'; end if;
  return query select * from public.yk_fan_rows(coalesce(p_day, (now() at time zone 'Asia/Tashkent')::date));
end $$;
revoke all on function public.fan_hisobot(date) from public, anon;
grant execute on function public.fan_hisobot(date) to authenticated;

-- Har kuni 20:00: bosh adminga qisqa hisobot (bildirishnoma)
create or replace function public.yk_fan_push() returns int
language plpgsql security definer set search_path = public as $$
declare t date := (now() at time zone 'Asia/Tashkent')::date; tot int; ok int; bad text; nb int; n int;
begin
  if extract(isodow from t) = 7 then return 0; end if;
  select count(*), count(*) filter (where status = 'Baholagan') into tot, ok from public.yk_fan_rows(t);
  if tot = 0 then return 0; end if;
  select count(*) into nb from public.yk_fan_rows(t) where status <> 'Baholagan';
  select string_agg(x.teacher || ' (' || x.class_name || ', ' || x.status || ')', '; ') into bad
    from (select * from public.yk_fan_rows(t) where status <> 'Baholagan' limit 12) x;
  insert into public.push_queue (user_id, kind, student_id, title, body, day)
  select p.id, 'tk', 'fan:' || t, '📋 Matematika va Ingliz tili — kunlik hisobot',
         'Dars bo''lgan ' || tot || ' ta sinfdan baholangan: ' || ok || ', baholanmagan: ' || nb || '.'
         || case when nb > 0 then ' ' || bad || case when nb > 12 then ' … va yana ' || (nb - 12) || ' ta (to''liq ro''yxat — platformada).' else '.' end else ' Hammasi baholangan ✅' end, t
    from public.profiles p
   where p.role = 'admin' and exists (select 1 from public.push_subs s where s.user_id = p.id)
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.yk_fan_push() from public, anon, authenticated;

-- Jadval: har kuni 20:00 Toshkent = 15:00 UTC, dushanba–shanba
do $$ begin perform cron.unschedule('yk-fan-hisobot'); exception when others then null; end $$;
do $$ begin
  perform cron.schedule('yk-fan-hisobot', '0 15 * * 1-6', 'select public.yk_fan_push()');
exception when others then raise notice 'pg_cron topilmadi — jadval qo''yilmadi: %', sqlerrm;
end $$;

notify pgrst, 'reload schema';
select jobname as "Jadval", schedule as "vaqt (UTC)" from cron.job where jobname = 'yk-fan-hisobot';
