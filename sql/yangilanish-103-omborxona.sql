-- Yangilanish 103: OMBORXONA — kelgan yuklar (kirim, qancha summaga), avtomatik qoldiq va maktablarga yetkazilgan yuklar hisobi.
--   * Qabul qiluvchi omborga kelgan yukni yozadi: mahsulot, miqdor, jami summa, yetkazib beruvchi, hujjat raqami.
--   * «Yetkazildi» bosilganda buyurtmadagi mahsulotlar ombor qoldig'idan AVTOMATIK ayriladi.
--   * Omborda yetarli bo'lmasa — ogohlantiradi (xohlasa baribir yetkazadi, qoldiq minusga tushadi).
--   * Hisobot: kirim summasi, maktablarga yetkazilgan summa, qoldiq miqdori va qiymati — hammasi shaffof.
-- Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing. Avval 102 ishga tushgan bo'lsin. Qayta ishga tushirish xavfsiz.

alter table public.ord_orders add column if not exists delivered_at timestamptz;
update public.ord_orders o set delivered_at = coalesce(o.delivered_at, (select max(l.at) from public.ord_log l where l.order_id = o.id and l.status = 'yetkazildi'), o.updated_at)
 where o.status in ('yetkazildi', 'tasdiqlandi') and o.delivered_at is null;

create table if not exists public.ord_stock_in (
  id bigserial primary key,
  product_id bigint not null references public.ord_products(id) on delete cascade,
  qty numeric not null check (qty > 0),
  total numeric not null check (total >= 0),
  supplier text, doc_no text, note text,
  day date not null default (now() at time zone 'Asia/Tashkent')::date,
  by_name text, created_at timestamptz not null default now(),
  voided_at timestamptz, void_reason text);
create index if not exists ord_stock_in_prod_idx on public.ord_stock_in (product_id, day);
alter table public.ord_stock_in enable row level security;
revoke all on public.ord_stock_in from anon, authenticated;

-- Kirim yozish (qabul qiluvchi / admin)
create or replace function public.ord_stock_add(p_product bigint, p_qty numeric, p_total numeric, p_supplier text default null, p_doc text default null, p_note text default null, p_day date default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare w record; rid bigint;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  if not exists (select 1 from public.ord_products where id = p_product) then raise exception 'Mahsulot topilmadi'; end if;
  if coalesce(p_qty, 0) <= 0 then raise exception 'Miqdorni kiriting'; end if;
  if coalesce(p_total, -1) < 0 then raise exception 'Summani kiriting'; end if;
  insert into public.ord_stock_in (product_id, qty, total, supplier, doc_no, note, day, by_name)
  values (p_product, p_qty, p_total, nullif(btrim(p_supplier), ''), nullif(btrim(p_doc), ''), nullif(btrim(p_note), ''), coalesce(p_day, (now() at time zone 'Asia/Tashkent')::date), coalesce(w.nm, 'Qabul qiluvchi'))
  returning id into rid;
  return rid;
end $$;
revoke all on function public.ord_stock_add(bigint, numeric, numeric, text, text, text, date) from public, anon;
grant execute on function public.ord_stock_add(bigint, numeric, numeric, text, text, text, date) to authenticated;

create or replace function public.ord_stock_void(p_id bigint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'Bekor qilish sababini yozing'; end if;
  update public.ord_stock_in set voided_at = now(), void_reason = btrim(p_reason) where id = p_id and voided_at is null;
end $$;
revoke all on function public.ord_stock_void(bigint, text) from public, anon;
grant execute on function public.ord_stock_void(bigint, text) to authenticated;

-- Kirimlar ro'yxati
create or replace function public.ord_stock_list(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'product_id', s.product_id, 'name', p.name, 'unit', p.unit, 'qty', s.qty, 'total', s.total,
            'unit_cost', round(s.total / s.qty, 2), 'supplier', s.supplier, 'doc_no', s.doc_no, 'note', s.note, 'day', s.day, 'by', s.by_name,
            'voided', s.voided_at is not null, 'void_reason', s.void_reason, 'created_at', s.created_at) order by s.day desc, s.id desc)
           from (select * from public.ord_stock_in x where (p_from is null or x.day >= p_from) and (p_to is null or x.day <= p_to) order by x.day desc, x.id desc limit 400) s
           join public.ord_products p on p.id = s.product_id), '[]'::jsonb);
end $$;
revoke all on function public.ord_stock_list(date, date) from public, anon;
grant execute on function public.ord_stock_list(date, date) to authenticated;

-- Ombor qoldig'i: har mahsulot bo'yicha kirim, chiqim (yetkazilgan), qoldiq va uning qiymati
create or replace function public.ord_stock() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('product_id', x.id, 'name', x.name, 'unit', x.unit, 'cat', x.cat, 'active', x.active, 'price', x.price,
             'in_qty', x.in_qty, 'in_sum', x.in_sum, 'out_qty', x.out_qty, 'out_sum', x.out_sum,
             'left_qty', x.in_qty - x.out_qty,
             'avg_cost', case when x.in_qty > 0 then round(x.in_sum / x.in_qty, 2) else 0 end,
             'left_value', case when x.in_qty > 0 then round((x.in_qty - x.out_qty) * x.in_sum / x.in_qty, 0) else 0 end) order by x.cat, x.sort, x.name)
    from (select p.id, p.name, p.unit, p.cat, p.active, p.price, p.sort,
                 coalesce((select sum(s.qty) from public.ord_stock_in s where s.product_id = p.id and s.voided_at is null), 0) as in_qty,
                 coalesce((select sum(s.total) from public.ord_stock_in s where s.product_id = p.id and s.voided_at is null), 0) as in_sum,
                 coalesce((select sum(i.qty) from public.ord_items i join public.ord_orders o on o.id = i.order_id where i.product_id = p.id and o.status in ('yetkazildi', 'tasdiqlandi')), 0) as out_qty,
                 coalesce((select sum(i.qty * i.price) from public.ord_items i join public.ord_orders o on o.id = i.order_id where i.product_id = p.id and o.status in ('yetkazildi', 'tasdiqlandi')), 0) as out_sum
            from public.ord_products p) x), '[]'::jsonb);
end $$;
revoke all on function public.ord_stock() from public, anon;
grant execute on function public.ord_stock() to authenticated;

-- Hisobot: davr bo'yicha kirim summasi, maktablarga yetkazilgan summa (maktab mas'uli faqat o'zinikini ko'radi)
create or replace function public.ord_report(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record; ins numeric; leftv numeric;
begin
  select * into w from public.ord_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  if w.kind in ('admin', 'receiver') then
    select coalesce(sum(s.total), 0) into ins from public.ord_stock_in s where s.voided_at is null and (p_from is null or s.day >= p_from) and (p_to is null or s.day <= p_to);
    select coalesce(sum(x.q), 0) into leftv from (
      select greatest(0, coalesce((select sum(s.qty) from public.ord_stock_in s where s.product_id = p.id and s.voided_at is null), 0)
                       - coalesce((select sum(i.qty) from public.ord_items i join public.ord_orders o on o.id = i.order_id where i.product_id = p.id and o.status in ('yetkazildi', 'tasdiqlandi')), 0))
             * case when coalesce((select sum(s.qty) from public.ord_stock_in s where s.product_id = p.id and s.voided_at is null), 0) > 0
                    then (select sum(s.total) / sum(s.qty) from public.ord_stock_in s where s.product_id = p.id and s.voided_at is null) else 0 end as q
        from public.ord_products p) x;
  end if;
  return jsonb_build_object(
    'in_sum', case when w.kind in ('admin', 'receiver') then ins end,
    'left_value', case when w.kind in ('admin', 'receiver') then round(leftv, 0) end,
    'schools', coalesce((
      select jsonb_agg(r.j order by r.sm desc) from (
        select coalesce(sum(o.total), 0) as sm, jsonb_build_object('school_id', s.id, 'school', s.name,
             'orders', count(o.id), 'sum', coalesce(sum(o.total), 0),
             'food', coalesce(sum((select sum(i.qty * i.price) from public.ord_items i join public.ord_products p on p.id = i.product_id where i.order_id = o.id and p.cat = 'food')), 0),
             'sanitary', coalesce(sum((select sum(i.qty * i.price) from public.ord_items i join public.ord_products p on p.id = i.product_id where i.order_id = o.id and p.cat = 'sanitary')), 0),
             'last', max(o.delivered_at)) as j
          from public.ord_schools s
          left join public.ord_orders o on o.school_id = s.id and o.status in ('yetkazildi', 'tasdiqlandi')
               and (p_from is null or (o.delivered_at at time zone 'Asia/Tashkent')::date >= p_from) and (p_to is null or (o.delivered_at at time zone 'Asia/Tashkent')::date <= p_to)
         where (w.kind in ('admin', 'receiver') or s.id = w.school_id)
         group by s.id, s.name) r), '[]'::jsonb));
end $$;
revoke all on function public.ord_report(date, date) from public, anon;
grant execute on function public.ord_report(date, date) to authenticated;

-- Holatni o'zgartirish: «yetkazildi» bosilganda ombor qoldig'i tekshiriladi va hisob avtomatik yuritiladi
drop function if exists public.ord_set_status(bigint, text, text);
create or replace function public.ord_set_status(p_id bigint, p_status text, p_note text default null, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare w record; o record; sh text := '';
begin
  select * into w from public.ord_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  select * into o from public.ord_orders where id = p_id for update;
  if not found then raise exception 'Buyurtma topilmadi'; end if;
  if o.status in ('tasdiqlandi', 'bekor') then raise exception 'Buyurtma yakunlangan'; end if;
  if w.kind = 'buyer' then
    if o.school_id is distinct from w.school_id then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
    if not ((p_status = 'bekor' and o.status = 'yangi') or (p_status = 'tasdiqlandi' and o.status = 'yetkazildi')) then
      raise exception 'Bu holatga o''tkazib bo''lmaydi'; end if;
  else
    if p_status not in ('qabul', 'tayyor', 'yetkazildi', 'bekor') then raise exception 'Noto''g''ri holat'; end if;
    if p_status = 'bekor' and coalesce(btrim(p_note), '') = '' then raise exception 'Bekor qilish sababini yozing'; end if;
    if p_status = 'yetkazildi' and o.status <> 'yetkazildi' and not coalesce(p_force, false) then
      select string_agg(x.name || ': kerak ' || x.need::text || ' ' || coalesce(x.unit, '') || ', omborda ' || x.have::text, '; ') into sh from (
        select i.name, i.unit, sum(i.qty) as need,
               coalesce((select sum(s.qty) from public.ord_stock_in s where s.product_id = i.product_id and s.voided_at is null), 0)
               - coalesce((select sum(i2.qty) from public.ord_items i2 join public.ord_orders o2 on o2.id = i2.order_id where i2.product_id = i.product_id and o2.status in ('yetkazildi', 'tasdiqlandi')), 0) as have
          from public.ord_items i where i.order_id = p_id and i.product_id is not null group by i.name, i.unit, i.product_id) x
       where x.need > x.have;
      if sh is not null then raise exception 'OMBOR_YETARLI_EMAS: %', sh; end if;
    end if;
  end if;
  update public.ord_orders set status = p_status, updated_at = now(), delivered_at = case when p_status = 'yetkazildi' then now() else delivered_at end where id = p_id;
  insert into public.ord_log (order_id, status, by_name, note) values (p_id, p_status, coalesce(w.nm, case w.kind when 'receiver' then 'Qabul qiluvchi' when 'admin' then 'Admin' else 'Maktab' end), nullif(btrim(p_note), ''));
end $$;
revoke all on function public.ord_set_status(bigint, text, text, boolean) from public, anon;
grant execute on function public.ord_set_status(bigint, text, text, boolean) to authenticated;

-- ord_list: har buyurtmada yetkazilgan vaqt ham qaytsin
create or replace function public.ord_list(p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(x.j order by x.cr desc) from (
      select o.created_at as cr, jsonb_build_object('id', o.id, 'school_id', o.school_id, 'school', s.name, 'by', o.by_name, 'status', o.status, 'note', o.note, 'due', o.due, 'total', o.total,
        'created_at', o.created_at, 'updated_at', o.updated_at, 'delivered_at', o.delivered_at,
        'items', coalesce((select jsonb_agg(jsonb_build_object('name', i.name, 'unit', i.unit, 'price', i.price, 'qty', i.qty, 'product_id', i.product_id) order by i.id) from public.ord_items i where i.order_id = o.id), '[]'::jsonb),
        'log', coalesce((select jsonb_agg(jsonb_build_object('status', l.status, 'by', l.by_name, 'note', l.note, 'at', l.at) order by l.at, l.id) from public.ord_log l where l.order_id = o.id), '[]'::jsonb)) as j
        from public.ord_orders o join public.ord_schools s on s.id = o.school_id
       where (w.kind in ('admin', 'receiver') or o.school_id = w.school_id)
       order by o.created_at desc limit greatest(1, least(coalesce(p_limit, 200), 500))) x), '[]'::jsonb);
end $$;
revoke all on function public.ord_list(int) from public, anon;
grant execute on function public.ord_list(int) to authenticated;

notify pgrst, 'reload schema';
select 'Tayyor — omborxona va hisobot yaratildi' as natija;
