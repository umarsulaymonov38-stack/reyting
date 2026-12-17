-- Yangilanish 113: 1–4-sinf guruhlari (masalan, 3-sinf Arab tili) «baholanmagan» deb qizil chiqishini tuzatish.
-- Sabab: bu guruhlarda o'qituvchi faqat «Uyga vazifa» va «Sinfdagi faollik» ni qo'yadi (davomat va tartib-intizom yo'q),
--        lekin baza «to'liq baholandi» deb hisoblashi uchun davomat va tartib-intizomni ham talab qilar edi.
-- Endi 1–4-sinf guruhlari (va «Tabiiy» fanli guruhlar) uchun faqat uyga vazifa + faollik yetarli.
-- Supabase → SQL Editor: Ctrl+A, Delete → to'liq nusxalab qo'ying → Run. Qayta ishga tushirish xavfsiz.

create or replace function public.yk_mark_done() returns trigger
language plpgsql security definer set search_path = public as $$
declare g text; cid bigint; gr int; sj text; nm text; done boolean; j jsonb := to_jsonb(new);
begin
  new.updated_at := now();
  if tg_table_name = 'rep_daily' then
    done := new.att is not null and (new.att = 0 or j ->> 'task' is not null);
  else
    select c.grp, c.id, c.grade, c.subject, c.name into g, cid, gr, sj, nm
      from public.students s join public.classes c on c.id = s.class_id where s.id = new.student_id;
    if coalesce(g, '') <> '' then
      gr := coalesce(gr, nullif(substring(coalesce(nm, '') from '^\d+'), '')::int, 0);
      if (gr between 1 and 4) or coalesce(sj, '') ~* '^tabiiy' then
        done := new.hw is not null and new.activity is not null;   -- davomat va tartib-intizom yo'q
      else
        done := new.att is not null and (new.att = 0 or (new.hw is not null and new.activity is not null and new.behavior is not null));
      end if;
    elsif public.yk_g2(cid) and new.day >= date '2026-11-09' then
      new.sport := null;
      new.kindness := case when new.att = 1 then
        (select pw.score from public.parent_week pw where pw.student_id = new.student_id and pw.week = date_trunc('week', new.day)::date) end;
      done := new.att is not null and (new.att = 0 or (new.behavior is not null and (new.book is not null or coalesce(public.yk_g1(cid), false))));
    else
      done := new.att is not null and (new.att = 0 or (new.sport is not null and new.behavior is not null and new.kindness is not null
              and (new.book is not null or coalesce(public.yk_g1(cid), false))));
    end if;
  end if;
  if not done then new.done_at := null;
  elsif new.done_at is null then new.done_at := now();
  end if;
  return new;
end $$;

-- Eski yozuvlar: oxirgi 60 kundagi to'liq qo'yilgan, lekin «tugallanmagan» deb qolganlarni tuzatish (ota-onaga xabar ketmaydi)
alter table public.daily_scores disable trigger yk_push_daily;
update public.daily_scores d set done_at = coalesce(d.updated_at, now())
  from public.students s join public.classes c on c.id = s.class_id
 where s.id = d.student_id and d.done_at is null and d.hw is not null and d.activity is not null
   and d.day >= (now() at time zone 'Asia/Tashkent')::date - 60
   and coalesce(c.grp, '') <> '' and c.kind is distinct from 'rep'
   and ((coalesce(c.grade, nullif(substring(coalesce(c.name, '') from '^\d+'), '')::int, 0) between 1 and 4) or coalesce(c.subject, '') ~* '^tabiiy');
alter table public.daily_scores enable trigger yk_push_daily;

notify pgrst, 'reload schema';
select 'Tayyor — 1–4-sinf guruhlari endi to''g''ri hisoblanadi' as natija;
