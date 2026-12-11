-- Yangilanish 104: Omborga kelgan yuk yozuvini TAHRIRLASH va O'CHIRISH.
-- Avval 103 ishga tushgan bo'lsin. Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing. Qayta ishga tushirish xavfsiz.

create or replace function public.ord_stock_edit(p_id bigint, p_product bigint, p_qty numeric, p_total numeric, p_supplier text default null, p_doc text default null, p_note text default null, p_day date default null) returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  if not exists (select 1 from public.ord_products where id = p_product) then raise exception 'Mahsulot topilmadi'; end if;
  if coalesce(p_qty, 0) <= 0 then raise exception 'Miqdorni kiriting'; end if;
  if coalesce(p_total, -1) < 0 then raise exception 'Summani kiriting'; end if;
  update public.ord_stock_in set product_id = p_product, qty = p_qty, total = p_total, supplier = nullif(btrim(p_supplier), ''), doc_no = nullif(btrim(p_doc), ''),
         note = nullif(btrim(p_note), ''), day = coalesce(p_day, day) where id = p_id;
  if not found then raise exception 'Yozuv topilmadi'; end if;
end $$;
revoke all on function public.ord_stock_edit(bigint, bigint, numeric, numeric, text, text, text, date) from public, anon;
grant execute on function public.ord_stock_edit(bigint, bigint, numeric, numeric, text, text, text, date) to authenticated;

create or replace function public.ord_stock_del(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  delete from public.ord_stock_in where id = p_id;
end $$;
revoke all on function public.ord_stock_del(bigint) from public, anon;
grant execute on function public.ord_stock_del(bigint) to authenticated;

-- Ro'yxatda bekor qilingan (eski) yozuvlar ko'rinmasin
create or replace function public.ord_stock_list(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'product_id', s.product_id, 'name', p.name, 'unit', p.unit, 'qty', s.qty, 'total', s.total,
            'unit_cost', round(s.total / s.qty, 2), 'supplier', s.supplier, 'doc_no', s.doc_no, 'note', s.note, 'day', s.day, 'by', s.by_name,
            'voided', s.voided_at is not null, 'void_reason', s.void_reason, 'created_at', s.created_at) order by s.day desc, s.id desc)
           from (select * from public.ord_stock_in x where x.voided_at is null and (p_from is null or x.day >= p_from) and (p_to is null or x.day <= p_to) order by x.day desc, x.id desc limit 500) s
           join public.ord_products p on p.id = s.product_id), '[]'::jsonb);
end $$;
revoke all on function public.ord_stock_list(date, date) from public, anon;
grant execute on function public.ord_stock_list(date, date) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — kirimni tahrirlash va o''chirish yoqildi' as natija;
