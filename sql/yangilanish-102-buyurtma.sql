-- Yangilanish 102: BUYURTMA — maktablar oziq-ovqat va sanitariya mahsulotlariga buyurtma beradi,
-- alohida «Buyurtma qabul qiluvchi» profili qabul qilib, holatini yangilaydi.
--   * Maktab mas'uli («buyurtmachi») — admin biriktiradi (har maktabga bittadan yoki bir nechta).
--   * Qabul qiluvchi — bitta alohida profil (mahsulot va narxlarni ham shu boshqaradi).
--   * Hamma narsa faqat himoyalangan funksiyalar orqali ishlaydi: boshqa jadvallarga (o'quvchilar, ball) kirish YO'Q.
-- Supabase → SQL Editor ga to'liq nusxalab, "Run" bosing. Qayta ishga tushirish xavfsiz.

create table if not exists public.ord_schools (
  id bigserial primary key, name text not null unique, address text, phone text,
  active boolean not null default true, created_at timestamptz not null default now());
create table if not exists public.ord_members (
  user_id uuid primary key, kind text not null check (kind in ('buyer', 'receiver')),
  school_id bigint references public.ord_schools(id) on delete cascade,
  full_name text, phone text, active boolean not null default true, created_at timestamptz not null default now());
create table if not exists public.ord_products (
  id bigserial primary key, cat text not null check (cat in ('food', 'sanitary')), name text not null,
  unit text not null default 'dona', price numeric not null default 0, active boolean not null default true, sort int not null default 0);
create table if not exists public.ord_orders (
  id bigserial primary key, school_id bigint not null references public.ord_schools(id) on delete cascade,
  by_user uuid, by_name text,
  status text not null default 'yangi' check (status in ('yangi', 'qabul', 'tayyor', 'yetkazildi', 'tasdiqlandi', 'bekor')),
  note text, due date, total numeric not null default 0,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create table if not exists public.ord_items (
  id bigserial primary key, order_id bigint not null references public.ord_orders(id) on delete cascade,
  product_id bigint, name text not null, unit text, price numeric not null default 0, qty numeric not null);
create table if not exists public.ord_log (
  id bigserial primary key, order_id bigint not null references public.ord_orders(id) on delete cascade,
  status text not null, by_name text, note text, at timestamptz not null default now());
create index if not exists ord_orders_school_idx on public.ord_orders (school_id, created_at desc);
create index if not exists ord_items_order_idx on public.ord_items (order_id);
create index if not exists ord_log_order_idx on public.ord_log (order_id);

do $$ declare t text; begin
  foreach t in array array['ord_schools', 'ord_members', 'ord_products', 'ord_orders', 'ord_items', 'ord_log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- Kim bu? admin / receiver (qabul qiluvchi) / buyer (maktab mas'uli)
create or replace function public.ord_who(out kind text, out school_id bigint, out nm text)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.yk_role() = 'admin' then
    kind := 'admin'; school_id := null; select p.full_name into nm from public.profiles p where p.id = auth.uid(); return;
  end if;
  select m.kind, m.school_id, m.full_name into kind, school_id, nm from public.ord_members m where m.user_id = auth.uid() and m.active;
end $$;
revoke all on function public.ord_who() from public, anon;
grant execute on function public.ord_who() to authenticated;

create or replace function public.ord_me() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record; sn text;
begin
  select * into w from public.ord_who();
  if w.kind is null then return null; end if;
  select s.name into sn from public.ord_schools s where s.id = w.school_id;
  return jsonb_build_object('kind', w.kind, 'school_id', w.school_id, 'school', sn, 'name', w.nm);
end $$;
revoke all on function public.ord_me() from public, anon;
grant execute on function public.ord_me() to authenticated;

create or replace function public.ord_catalog(p_all boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'cat', p.cat, 'name', p.name, 'unit', p.unit, 'price', p.price, 'active', p.active, 'sort', p.sort) order by p.cat, p.sort, p.name)
                     from public.ord_products p where (p_all and w.kind in ('admin', 'receiver')) or p.active), '[]'::jsonb);
end $$;
revoke all on function public.ord_catalog(boolean) from public, anon;
grant execute on function public.ord_catalog(boolean) to authenticated;

create or replace function public.ord_product_save(p_id bigint, p_cat text, p_name text, p_unit text, p_price numeric, p_active boolean, p_sort int default 0) returns bigint
language plpgsql security definer set search_path = public as $$
declare w record; rid bigint;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  if coalesce(btrim(p_name), '') = '' then raise exception 'Mahsulot nomi bo''sh'; end if;
  if p_id is null then
    insert into public.ord_products (cat, name, unit, price, active, sort) values (p_cat, btrim(p_name), coalesce(nullif(btrim(p_unit), ''), 'dona'), coalesce(p_price, 0), coalesce(p_active, true), coalesce(p_sort, 0)) returning id into rid;
  else
    update public.ord_products set cat = p_cat, name = btrim(p_name), unit = coalesce(nullif(btrim(p_unit), ''), 'dona'), price = coalesce(p_price, 0), active = coalesce(p_active, true), sort = coalesce(p_sort, 0) where id = p_id returning id into rid;
  end if;
  return rid;
end $$;
revoke all on function public.ord_product_save(bigint, text, text, text, numeric, boolean, int) from public, anon;
grant execute on function public.ord_product_save(bigint, text, text, text, numeric, boolean, int) to authenticated;

create or replace function public.ord_product_del(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null or w.kind not in ('admin', 'receiver') then raise exception 'Faqat qabul qiluvchi yoki admin' using errcode = '42501'; end if;
  delete from public.ord_products where id = p_id;
end $$;
revoke all on function public.ord_product_del(bigint) from public, anon;
grant execute on function public.ord_product_del(bigint) to authenticated;

-- Buyurtma berish (faqat maktab mas'uli). p_items: [{"product_id":1,"qty":5}, ...]
create or replace function public.ord_place(p_items jsonb, p_note text default null, p_due date default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare w record; oid bigint; it jsonb; pr record; q numeric; tot numeric := 0; n int := 0;
begin
  select * into w from public.ord_who();
  if w.kind is distinct from 'buyer' or w.school_id is null then raise exception 'Buyurtma faqat maktab mas''uli tomonidan beriladi' using errcode = '42501'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Mahsulot tanlanmagan'; end if;
  insert into public.ord_orders (school_id, by_user, by_name, note, due) values (w.school_id, auth.uid(), w.nm, nullif(btrim(p_note), ''), p_due) returning id into oid;
  for it in select * from jsonb_array_elements(p_items) loop
    q := coalesce((it ->> 'qty')::numeric, 0);
    if q <= 0 then continue; end if;
    select * into pr from public.ord_products where id = (it ->> 'product_id')::bigint and active;
    if not found then continue; end if;
    insert into public.ord_items (order_id, product_id, name, unit, price, qty) values (oid, pr.id, pr.name, pr.unit, pr.price, q);
    tot := tot + pr.price * q; n := n + 1;
  end loop;
  if n = 0 then raise exception 'Mahsulot tanlanmagan'; end if;
  update public.ord_orders set total = tot where id = oid;
  insert into public.ord_log (order_id, status, by_name, note) values (oid, 'yangi', w.nm, nullif(btrim(p_note), ''));
  return oid;
end $$;
revoke all on function public.ord_place(jsonb, text, date) from public, anon;
grant execute on function public.ord_place(jsonb, text, date) to authenticated;

-- Buyurtmalar ro'yxati (maktab mas'uli — faqat o'z maktabiniki; qabul qiluvchi/admin — hammasi)
create or replace function public.ord_list(p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare w record;
begin
  select * into w from public.ord_who();
  if w.kind is null then raise exception 'Ruxsat yo''q' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(x.j order by x.cr desc) from (
      select o.created_at as cr, jsonb_build_object('id', o.id, 'school_id', o.school_id, 'school', s.name, 'by', o.by_name, 'status', o.status, 'note', o.note, 'due', o.due, 'total', o.total,
        'created_at', o.created_at, 'updated_at', o.updated_at,
        'items', coalesce((select jsonb_agg(jsonb_build_object('name', i.name, 'unit', i.unit, 'price', i.price, 'qty', i.qty) order by i.id) from public.ord_items i where i.order_id = o.id), '[]'::jsonb),
        'log', coalesce((select jsonb_agg(jsonb_build_object('status', l.status, 'by', l.by_name, 'note', l.note, 'at', l.at) order by l.at, l.id) from public.ord_log l where l.order_id = o.id), '[]'::jsonb)) as j
        from public.ord_orders o join public.ord_schools s on s.id = o.school_id
       where (w.kind in ('admin', 'receiver') or o.school_id = w.school_id)
       order by o.created_at desc limit greatest(1, least(coalesce(p_limit, 200), 500))) x), '[]'::jsonb);
end $$;
revoke all on function public.ord_list(int) from public, anon;
grant execute on function public.ord_list(int) to authenticated;

-- Holatni o'zgartirish
create or replace function public.ord_set_status(p_id bigint, p_status text, p_note text default null) returns void
language plpgsql security definer set search_path = public as $$
declare w record; o record;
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
  end if;
  update public.ord_orders set status = p_status, updated_at = now() where id = p_id;
  insert into public.ord_log (order_id, status, by_name, note) values (p_id, p_status, coalesce(w.nm, case w.kind when 'receiver' then 'Qabul qiluvchi' when 'admin' then 'Admin' else 'Maktab' end), nullif(btrim(p_note), ''));
end $$;
revoke all on function public.ord_set_status(bigint, text, text) from public, anon;
grant execute on function public.ord_set_status(bigint, text, text) to authenticated;

-- Admin: maktablar va mas'ul shaxslar
create or replace function public.ord_school_save(p_id bigint, p_name text, p_address text, p_phone text, p_active boolean default true) returns bigint
language plpgsql security definer set search_path = public as $$
declare rid bigint;
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  if coalesce(btrim(p_name), '') = '' then raise exception 'Maktab nomi bo''sh'; end if;
  if p_id is null then insert into public.ord_schools (name, address, phone, active) values (btrim(p_name), nullif(btrim(p_address), ''), nullif(btrim(p_phone), ''), coalesce(p_active, true)) returning id into rid;
  else update public.ord_schools set name = btrim(p_name), address = nullif(btrim(p_address), ''), phone = nullif(btrim(p_phone), ''), active = coalesce(p_active, true) where id = p_id returning id into rid; end if;
  return rid;
end $$;
revoke all on function public.ord_school_save(bigint, text, text, text, boolean) from public, anon;
grant execute on function public.ord_school_save(bigint, text, text, text, boolean) to authenticated;

create or replace function public.ord_admin_list() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  return jsonb_build_object(
    'schools', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'address', s.address, 'phone', s.phone, 'active', s.active) order by s.name) from public.ord_schools s), '[]'::jsonb),
    'members', coalesce((select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'kind', m.kind, 'school_id', m.school_id, 'name', m.full_name, 'phone', m.phone, 'active', m.active,
                         'last_sign_in', (select u.last_sign_in_at from auth.users u where u.id = m.user_id)) order by m.kind, m.full_name) from public.ord_members m), '[]'::jsonb));
end $$;
revoke all on function public.ord_admin_list() from public, anon;
grant execute on function public.ord_admin_list() to authenticated;

create or replace function public.ord_member_add(p_user uuid, p_kind text, p_school bigint, p_name text, p_phone text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  if p_kind not in ('buyer', 'receiver') then raise exception 'Noto''g''ri tur'; end if;
  if p_kind = 'buyer' and p_school is null then raise exception 'Maktabni tanlang'; end if;
  insert into public.ord_members (user_id, kind, school_id, full_name, phone) values (p_user, p_kind, case when p_kind = 'buyer' then p_school end, nullif(btrim(p_name), ''), p_phone)
  on conflict (user_id) do update set kind = excluded.kind, school_id = excluded.school_id, full_name = excluded.full_name, phone = excluded.phone, active = true;
end $$;
revoke all on function public.ord_member_add(uuid, text, bigint, text, text) from public, anon;
grant execute on function public.ord_member_add(uuid, text, bigint, text, text) to authenticated;

create or replace function public.ord_member_set(p_user uuid, p_active boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.yk_role() is distinct from 'admin' then raise exception 'Faqat bosh admin' using errcode = '42501'; end if;
  update public.ord_members set active = p_active where user_id = p_user;
end $$;
revoke all on function public.ord_member_set(uuid, boolean) from public, anon;
grant execute on function public.ord_member_set(uuid, boolean) to authenticated;

-- Boshlang'ich mahsulotlar (qabul qiluvchi keyin o'zgartiradi)
insert into public.ord_products (cat, name, unit, price, sort)
select * from (values
  ('food', 'Guruch', 'kg', 15000, 1), ('food', 'Kungaboqar yog''i', 'litr', 17000, 2), ('food', 'Kartoshka', 'kg', 6000, 3),
  ('food', 'Piyoz', 'kg', 5000, 4), ('food', 'Makaron', 'kg', 12000, 5), ('food', 'Shakar', 'kg', 13000, 6),
  ('sanitary', 'Suyuq sovun', 'dona', 12000, 1), ('sanitary', 'Hojatxona qog''ozi', 'dona', 3000, 2), ('sanitary', 'Yuvish vositasi', 'litr', 18000, 3), ('sanitary', 'Axlat paketi', 'dona', 15000, 4)
) v(cat, name, unit, price, sort)
where not exists (select 1 from public.ord_products);

notify pgrst, 'reload schema';
select 'Tayyor — buyurtma tizimi yaratildi' as natija;
