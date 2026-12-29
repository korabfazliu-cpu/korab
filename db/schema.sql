-- Wonder Club · skema e bazës së të dhënave (PostgreSQL / Neon)
-- Ekzekutohet automatikisht nga /api/rpc kur ndryshon versioni (shiko churros.meta).
-- E sigurt për t'u ekzekutuar shumë herë: krijon vetëm atë që mungon, funksionet zëvendësohen.

create schema if not exists churros;
create extension if not exists pgcrypto;

create table if not exists churros.meta(k text primary key, v text not null);

create table if not exists churros.products(
  id int primary key, name text not null, price numeric(8,2), active boolean not null default true);

create table if not exists churros.customers(
  id uuid primary key default gen_random_uuid(),
  mid text not null unique,
  email text not null unique check (email = lower(email)),
  name text not null, surname text not null,
  phone text,
  pin_hash text not null,
  bday date, bday_year int,
  fails int not null default 0, locked_until timestamptz,
  created_at timestamptz not null default now());

create table if not exists churros.staff(
  id uuid primary key default gen_random_uuid(),
  name text not null, pin_hash text not null,
  role text not null check (role in ('admin','staff')),
  fails int not null default 0, locked_until timestamptz,
  created_at timestamptz not null default now());
create unique index if not exists staff_name_uq on churros.staff(lower(name));
-- v7: three roles. admin = the owner (pronari), manager = menaxheri (everything the owner does except managing managers), staff = till only.
alter table churros.staff drop constraint if exists staff_role_check;
alter table churros.staff add constraint staff_role_check check (role in ('admin','manager','staff'));

create table if not exists churros.sessions(
  token_hash text primary key,
  customer_id uuid references churros.customers on delete cascade,
  staff_id uuid references churros.staff on delete cascade,
  expires_at timestamptz not null,
  check ((customer_id is null) <> (staff_id is null)));

create table if not exists churros.points(
  customer_id uuid references churros.customers on delete cascade,
  product_id int references churros.products,
  pts numeric(10,2) not null default 0,
  primary key(customer_id, product_id));

create table if not exists churros.vouchers(
  id bigint generated always as identity primary key,
  customer_id uuid not null references churros.customers on delete cascade,
  name text not null, value numeric(8,2) not null,
  kind text not null default 'gift',
  created_at timestamptz not null default now(),
  used_at timestamptz, used_by uuid references churros.staff on delete set null);

create table if not exists churros.offers(
  id bigint generated always as identity primary key,
  customer_id uuid not null references churros.customers on delete cascade,
  product_id int not null references churros.products, off numeric(8,2) not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz, used_at timestamptz, used_by uuid references churros.staff on delete set null);

create table if not exists churros.orders(
  id bigint generated always as identity primary key,
  customer_id uuid not null references churros.customers on delete cascade,
  product_id int not null references churros.products,
  qty int not null check (qty between 1 and 100),
  total numeric(10,2) not null, pts numeric(10,2) not null,
  staff_id uuid references churros.staff on delete set null,
  created_at timestamptz not null default now(),
  undone_at timestamptz);

create table if not exists churros.promos(
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('pct','gift')),
  pct int check (pct between 1 and 100),
  title text not null, descr text,
  from_date date, until_date date,
  active boolean not null default true,
  created_at timestamptz not null default now());

-- v3: every gift / discount has a secret code that the staff scans (QR) to use it
alter table churros.vouchers add column if not exists code text not null default encode(gen_random_bytes(4),'hex');
alter table churros.offers   add column if not exists code text not null default encode(gen_random_bytes(4),'hex');
create table if not exists churros.promo_uses(
  id bigint generated always as identity primary key,
  promo_id bigint not null references churros.promos on delete cascade,
  customer_id uuid not null references churros.customers on delete cascade,
  code text not null default encode(gen_random_bytes(4),'hex'),
  created_at timestamptz not null default now(),
  used_at timestamptz, used_by uuid references churros.staff on delete set null,
  unique (promo_id, customer_id));

-- v4: promotions for everyone or for selected customers; fixed-amount offers (€)
alter table churros.promos add column if not exists audience text not null default 'all';
alter table churros.promos add column if not exists amount numeric(8,2);
alter table churros.promos drop constraint if exists promos_kind_check;
alter table churros.promos add constraint promos_kind_check check (kind in ('pct','gift','eur'));
create table if not exists churros.promo_targets(
  promo_id bigint not null references churros.promos on delete cascade,
  customer_id uuid not null references churros.customers on delete cascade,
  primary key (promo_id, customer_id));
create index if not exists promo_targets_cust on churros.promo_targets(customer_id);

-- v5: the shop till (sales). A sale has items, optional customer, discounts from scanned codes, payment, and fiscal status.
create table if not exists churros.sales(
  id bigint generated always as identity primary key,
  staff_id uuid references churros.staff on delete set null,
  customer_id uuid references churros.customers on delete set null,
  subtotal numeric(10,2) not null, discount numeric(10,2) not null default 0, total numeric(10,2) not null,
  pay text not null check (pay in ('cash','card')), cash_given numeric(10,2), change_due numeric(10,2),
  fiscal_status text not null default 'pending' check (fiscal_status in ('pending','done','failed')),
  fiscal_no text, fiscal_at timestamptz, fiscal_error text,
  created_at timestamptz not null default now(),
  voided_at timestamptz, voided_by uuid references churros.staff on delete set null);
create table if not exists churros.sale_items(
  id bigint generated always as identity primary key,
  sale_id bigint not null references churros.sales on delete cascade,
  product_id int not null references churros.products,
  name text not null, price numeric(8,2) not null, qty int not null check (qty between 1 and 100), line_total numeric(10,2) not null);
create table if not exists churros.sale_discounts(
  id bigint generated always as identity primary key,
  sale_id bigint not null references churros.sales on delete cascade,
  kind text not null check (kind in ('V','P','O')), ref_id bigint not null, title text not null, amount numeric(10,2) not null);
alter table churros.orders add column if not exists sale_id bigint references churros.sales on delete set null;
-- v8: four payment channels: card = POS terminal, cash = cash at the fiscal till, wolt = Wolt order, kitchen = cash at the kitchen.
alter table churros.sales drop constraint if exists sales_pay_check;
alter table churros.sales add constraint sales_pay_check check (pay in ('cash','card','wolt','kitchen'));
create index if not exists sales_time on churros.sales(created_at);
create index if not exists sale_items_sale on churros.sale_items(sale_id);

-- Revenue = till sales (not voided) + older point-only scans that have no sale.
create or replace view churros.tickets as
  select s.id, 'S' as src, s.created_at, s.total, s.staff_id, s.customer_id, s.pay from churros.sales s where s.voided_at is null and s.pay <> 'owner'
  union all
  select o.id, 'O', o.created_at, o.total, o.staff_id, o.customer_id, null from churros.orders o where o.sale_id is null and o.undone_at is null;
create or replace view churros.lines as
  select i.product_id, i.qty, i.line_total, s.created_at from churros.sale_items i join churros.sales s on s.id = i.sale_id where s.voided_at is null and s.pay <> 'owner'
  union all
  select o.product_id, o.qty, o.total, o.created_at from churros.orders o where o.sale_id is null and o.undone_at is null;

create table if not exists churros.stock_items(
  id bigint generated always as identity primary key,
  name text not null, unit text not null default 'copë', qty numeric(12,3) not null default 0, min_qty numeric(12,3) not null default 0,
  active boolean not null default true, created_at timestamptz not null default now());
create table if not exists churros.stock_moves(
  id bigint generated always as identity primary key,
  item_id bigint not null references churros.stock_items on delete cascade,
  kind text not null check (kind in ('in','out','count','sale','void')),
  delta numeric(12,3) not null, qty_after numeric(12,3) not null, note text,
  sale_id bigint references churros.sales on delete set null, staff_id uuid references churros.staff on delete set null,
  created_at timestamptz not null default now());
create index if not exists stock_moves_time on churros.stock_moves(created_at desc);
create table if not exists churros.recipes(
  product_id int not null references churros.products on delete cascade,
  item_id bigint not null references churros.stock_items on delete cascade,
  qty numeric(12,3) not null check (qty > 0), primary key (product_id, item_id));

-- Takes (sign -1) or gives back (sign +1) the stock a sale used, by the products' recipes. Stock may go below zero: a sale is never blocked.
create or replace function churros.stock_apply(p_sale bigint, p_sign int, p_staff uuid) returns void language plpgsql as $$
declare x record;
begin
  for x in select r.item_id, sum(r.qty * i.qty) q from churros.sale_items i join churros.recipes r on r.product_id = i.product_id
           join churros.stock_items si on si.id = r.item_id and si.active where i.sale_id = p_sale group by r.item_id loop
    update churros.stock_items set qty = qty + p_sign * x.q where id = x.item_id;
    insert into churros.stock_moves(item_id,kind,delta,qty_after,sale_id,staff_id)
      select x.item_id, case when p_sign < 0 then 'sale' else 'void' end, p_sign * x.q, qty, p_sale, p_staff from churros.stock_items where id = x.item_id;
  end loop;
  -- the sauce flavours the customer picked: one piece each from 'Soser <flavour>'
  for x in select si.id item_id, count(*) q from churros.sale_items i cross join lateral unnest(i.sauces) f
           join churros.stock_items si on si.active and lower(si.name) in (lower('Dip ' || f), lower('Soser ' || f)) where i.sale_id = p_sale group by si.id loop
    update churros.stock_items set qty = qty + p_sign * x.q where id = x.item_id;
    insert into churros.stock_moves(item_id,kind,delta,qty_after,sale_id,staff_id)
      select x.item_id, case when p_sign < 0 then 'sale' else 'void' end, p_sign * x.q, qty, p_sale, p_staff from churros.stock_items where id = x.item_id;
  end loop;
end $$;

create or replace function churros.ptitle(p_kind text, p_pct int, p_amount numeric, p_title text) returns text language sql immutable as
$$ select case p_kind when 'pct' then p_pct||'% zbritje: '||p_title
                     when 'eur' then to_char(p_amount,'FM990.00')||' € zbritje: '||p_title else p_title end $$;

create index if not exists vouchers_open on churros.vouchers(customer_id) where used_at is null;
create index if not exists offers_open on churros.offers(customer_id) where used_at is null;
create index if not exists orders_cust on churros.orders(customer_id, created_at desc);
create index if not exists orders_time on churros.orders(created_at);
create index if not exists sessions_exp on churros.sessions(expires_at);

insert into churros.products(id,name,price) values
(1,'Churros Standard',2.5),(2,'Churros Large',4.9),(20,'Twist Churros',1.8),(3,'Wonder Duo',3.5),(6,'Party Box',12),
(21,'Uno Lotus',1.8),(22,'Uno Blueberry',1.8),(23,'Uno Raspberry',1.8),(24,'Uno Pistachio',1.8),(25,'Uno Bueno',1.8),(26,'Uno Caramel',1.8),
(4,'Mini Churros Cup',2.5),(5,'Wonder Bites',3.5),(39,'Uno Party Box',12),(40,'Party Box Mini & Uno',12),(41,'Kids Box',3.99),
(7,'Summer Box',13),(27,'Flavoured Latte',2),(28,'Americano',1.5),(29,'Espresso',1),(30,'Macchiato',1.5),(31,'Hot Choco',1.5),
(32,'Dip Raspberry',0.5),(33,'Dip Blueberry',0.5),(34,'Dip Hazelnut',0.5),(35,'Dip Vanilla',0.5),(36,'Dip Nutella',0.5),(37,'Dip Caramel',0.5),(38,'Dip Pistachio',0.5),(42,'Dip Lotus',0.5),(43,'Dip White Choco',0.5)
on conflict (id) do update set name = excluded.name, price = excluded.price;
-- v13: how many sauces the customer picks with each product (the till asks for the flavours).
alter table churros.products add column if not exists sauces int not null default 0;
update churros.products set sauces = case id when 1 then 1 when 2 then 2 when 6 then 4 when 39 then 4 when 40 then 4 when 7 then 4 else 0 end;
alter table churros.sale_items add column if not exists sauces text[];
create or replace function churros.sauce_ok(f text) returns boolean language sql immutable as $$
  select f in ('Caramel','Blueberry','Nutella','Lotus','Raspberry','Pistachio','Hazelnut','White Choco') $$;

-- ---------------------------------------------------------------- helpers
create or replace function churros.today() returns date language sql stable as
$$ select (now() at time zone 'Europe/Belgrade')::date $$;

create or replace function churros.new_token(p_customer uuid, p_staff uuid, p_ttl interval) returns text
language plpgsql as $$
declare t text := encode(gen_random_bytes(24),'hex');
begin
  delete from churros.sessions where expires_at < now();
  insert into churros.sessions values (encode(digest(t,'sha256'),'hex'), p_customer, p_staff, now()+p_ttl);
  return t;
end $$;

create or replace function churros.cust(p_token text) returns uuid language plpgsql stable as $$
declare c uuid;
begin
  select customer_id into c from churros.sessions
   where token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex') and expires_at > now() and customer_id is not null;
  if c is null then raise exception 'SESSION' using errcode='P0001'; end if;
  return c;
end $$;

create or replace function churros.staff_of(p_token text, p_admin boolean default false) returns churros.staff
language plpgsql stable as $$
declare s churros.staff;
begin
  select st.* into s from churros.sessions se join churros.staff st on st.id = se.staff_id
   where se.token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex') and se.expires_at > now();
  if s.id is null then raise exception 'SESSION' using errcode='P0001'; end if;
  if p_admin and s.role not in ('admin','manager') then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  return s;
end $$;

-- v23: live codes (see the functions further down)
create table if not exists churros.live_codes(
  code text primary key, customer_id uuid not null references churros.customers on delete cascade,
  kind text not null check (kind in ('C','V','P','O')), ref_id bigint,
  created_at timestamptz not null default now(), expires_at timestamptz not null,
  claimed_at timestamptz, claimed_by uuid references churros.staff on delete set null,
  used_at timestamptz, sale_id bigint references churros.sales on delete set null);
create index if not exists live_codes_cust on churros.live_codes(customer_id, kind, ref_id);
-- v25: marketing. Promotions can be limited to products, a minimum order and days/hours (happy hour);
-- the welcome offer, welcome gift and birthday gift are settings (churros.meta 'mkt'); offers may be € or % off one product.
alter table churros.promos add column if not exists products int[];
alter table churros.promos add column if not exists min_total numeric(8,2);
alter table churros.promos add column if not exists days int[];
alter table churros.promos add column if not exists from_hour int;
alter table churros.promos add column if not exists to_hour int;
alter table churros.offers add column if not exists pct int;
alter table churros.offers add column if not exists valid_until timestamptz;
alter table churros.offers add column if not exists secs int not null default 60;
create or replace function churros.promo_now(p_days int[], p_hf int, p_ht int) returns boolean language sql stable as $$
  select (p_days is null or extract(isodow from now() at time zone 'Europe/Belgrade')::int = any(p_days))
     and (p_hf is null or p_ht is null or (extract(hour from now() at time zone 'Europe/Belgrade')::int >= p_hf and extract(hour from now() at time zone 'Europe/Belgrade')::int < p_ht)) $$;
create or replace function churros.otitle(p_off numeric, p_pct int, p_name text) returns text language sql immutable as $$
  select case when p_pct is not null then '−' || p_pct || '% për ' || p_name else to_char(p_off,'FM990.00') || ' € zbritje për ' || p_name end $$;
create or replace function churros.mkt() returns jsonb language sql stable as $$
  select '{"welcomeGift":{"on":true,"product":1},"welcomeOffer":{"on":true,"product":2,"kind":"eur","value":1,"days":30,"secs":60},"bdayGift":{"on":true,"product":4}}'::jsonb
         || coalesce((select v::jsonb from churros.meta where k = 'mkt'), '{}'::jsonb) $$;
-- conditions of a promotion in words, for the customer and the till
create or replace function churros.pcond(p_products int[], p_min numeric, p_days int[], p_hf int, p_ht int) returns text language sql stable as $$
  select nullif(concat_ws(' · ',
    case when p_products is not null then 'Vetëm për: ' || (select string_agg(name, ', ' order by name) from churros.products where id = any(p_products)) end,
    case when p_min is not null then 'Porosi min. ' || to_char(p_min,'FM990.00') || ' €' end,
    case when p_days is not null then (select string_agg((array['E hënë','E martë','E mërkurë','E enjte','E premte','E shtunë','E diel'])[d], ', ' order by d) from unnest(p_days) d) end,
    case when p_hf is not null and p_ht is not null then lpad(p_hf::text,2,'0') || ':00–' || lpad(p_ht::text,2,'0') || ':00' end), '') $$;

-- v22: a permanent discount for a customer, per product, set by an owner or manager. The till applies it by itself.
create table if not exists churros.cust_discounts(
  customer_id uuid not null references churros.customers on delete cascade,
  product_id int not null references churros.products on delete cascade,
  pct int not null check (pct between 1 and 100),
  set_by uuid references churros.staff on delete set null, set_at timestamptz not null default now(),
  primary key (customer_id, product_id));
alter table churros.sale_discounts drop constraint if exists sale_discounts_kind_check;
alter table churros.sale_discounts add constraint sale_discounts_kind_check check (kind in ('V','P','O','C'));

-- v24: notifications. What the customer was offered (promotions, gifts, the 1 € offer, their permanent discount) is listed in the app
-- under the bell; unread = newer than when they last opened it. Phones that allowed it also get a push notification (api/rpc.js).
alter table churros.customers add column if not exists notes_seen timestamptz;
create table if not exists churros.push_subs(
  endpoint text primary key, customer_id uuid not null references churros.customers on delete cascade,
  p256dh text not null, auth text not null, created_at timestamptz not null default now());
create index if not exists push_subs_cust on churros.push_subs(customer_id);
create or replace function churros.notes_rows(p_id uuid) returns table(k text, at timestamptz, title text, body text) language sql stable as $$
  select 'promo', p.created_at, churros.ptitle(p.kind, p.pct, p.amount, p.title),
         coalesce(nullif(p.descr,'') || coalesce(' · ' || churros.pcond(p.products,p.min_total,p.days,p.from_hour,p.to_hour), ''), churros.pcond(p.products,p.min_total,p.days,p.from_hour,p.to_hour) || '. ', '') || case when p.descr is not null and p.descr <> '' then '' else case when p.until_date is not null then 'Vlen deri më ' || to_char(p.until_date,'DD.MM.YYYY') || '. ' else '' end || 'Hape te Kuleta dhe tregoje në arkë.' end
    from churros.promos p
   where p.active and p.created_at > now() - interval '90 days' and (p.until_date is null or p.until_date >= churros.today())
     and (p.audience = 'all' or exists (select 1 from churros.promo_targets t where t.promo_id = p.id and t.customer_id = p_id))
  union all
  select 'gift', v.created_at, v.name, 'Dhuratë në kuletën tënde. Hape te Kuleta dhe tregoje në arkë.'
    from churros.vouchers v where v.customer_id = p_id and v.created_at > now() - interval '90 days'
  union all
  select 'offer', o.created_at, churros.otitle(o.off, o.pct, pr.name), 'Aktivizoje te Kuleta kur je në arkë' || case when o.valid_until is not null then ', deri më ' || to_char(o.valid_until at time zone 'Europe/Belgrade','DD.MM.YYYY') else '' end || '.'
    from churros.offers o join churros.products pr on pr.id = o.product_id where o.customer_id = p_id and o.used_at is null and (o.valid_until is null or o.valid_until > now())
  union all
  select 'disc', max(d.set_at), 'Zbritje e përhershme për ty', string_agg('−' || d.pct || '% ' || pr.name, ', ' order by pr.name) || '. Aplikohet vetë në arkë kur tregon QR-në.'
    from churros.cust_discounts d join churros.products pr on pr.id = d.product_id where d.customer_id = p_id group by d.customer_id $$;

create or replace function churros.card(p_id uuid) returns json language sql stable as $$
  select json_build_object(
    'id', c.id, 'mid', c.mid, 'name', c.name, 'surname', c.surname, 'email', c.email, 'phone', c.phone,
    'bday', c.bday, 'bdayY', c.bday_year, 'created', (extract(epoch from c.created_at)*1000)::bigint,
    'pp', coalesce((select json_object_agg(product_id, pts) from churros.points where customer_id = c.id and pts > 0), '{}'::json),
    'disc', coalesce((select json_object_agg(product_id, pct) from churros.cust_discounts where customer_id = c.id), '{}'::json),
    'unread', (select count(*) from churros.notes_rows(c.id) n where n.at > coalesce(c.notes_seen, c.created_at - interval '1 second')),
    'points', coalesce((select sum(pts) from churros.points where customer_id = c.id), 0),
    'vouchers', coalesce((select json_agg(json_build_object('id',id,'n',name,'v',value,'kind',kind,'code',code) order by id)
                 from churros.vouchers where customer_id = c.id and used_at is null), '[]'::json),
    'offers', coalesce((select json_agg(json_build_object('id',o.id,'item',o.product_id,'off',o.off,'pct',o.pct,'secs',o.secs,'code',o.code,
                 'title', churros.otitle(o.off, o.pct, pr.name),
                 'valid', case when o.valid_until is null then null else (extract(epoch from o.valid_until)*1000)::bigint end,
                 'exp', case when o.expires_at is null then null else (extract(epoch from o.expires_at)*1000)::bigint end,
                 'expired', o.expires_at is not null and o.expires_at <= now()) order by o.id)
               from churros.offers o join churros.products pr on pr.id = o.product_id
              where o.customer_id = c.id and o.used_at is null and (o.expires_at is not null or o.valid_until is null or o.valid_until > now())), '[]'::json),
    'orders', coalesce((select json_agg(x) from (
                 select json_build_object('id',r.id,'n',p.name,'q',r.qty,'total',r.total,'pts',r.pts,
                   'd',to_char(r.created_at at time zone 'Europe/Belgrade','DD.MM.YYYY HH24:MI')) x
                 from churros.orders r join churros.products p on p.id = r.product_id
                 where r.customer_id = c.id and r.undone_at is null order by r.created_at desc limit 10) q), '[]'::json),
    'promos', coalesce((select json_agg(json_build_object('id',p.id,'type',p.kind,'pct',p.pct,'amount',p.amount,'title',p.title,'desc',p.descr,
                 'from',p.from_date,'until',p.until_date,'personal',p.audience='some','code',u.code,'useId',u.id,
                 'products',p.products,'min',p.min_total,'cond',churros.pcond(p.products,p.min_total,p.days,p.from_hour,p.to_hour),'now',churros.promo_now(p.days,p.from_hour,p.to_hour)) order by p.id desc)
               from churros.promos p left join churros.promo_uses u on u.promo_id = p.id and u.customer_id = c.id
               where p.active and (p.from_date is null or p.from_date <= churros.today())
                 and (p.until_date is null or p.until_date >= churros.today()) and u.used_at is null
                 and (p.audience = 'all' or exists (select 1 from churros.promo_targets t where t.promo_id = p.id and t.customer_id = c.id))), '[]'::json),
    'used', coalesce((select json_agg(x order by x.t desc) from (
                 select v.name n, 'gift' k, v.used_at t from churros.vouchers v where v.customer_id = c.id and v.used_at is not null
                 union all select churros.ptitle(p.kind,p.pct,p.amount,p.title), 'promo', pu.used_at
                   from churros.promo_uses pu join churros.promos p on p.id = pu.promo_id where pu.customer_id = c.id and pu.used_at is not null
                 union all select churros.otitle(o.off, o.pct, pr.name), 'offer', o.used_at
                   from churros.offers o join churros.products pr on pr.id = o.product_id where o.customer_id = c.id and o.used_at is not null
                 order by 3 desc limit 10) x), '[]'::json),
    'now', (extract(epoch from now())*1000)::bigint)
  from churros.customers c where c.id = p_id $$;

-- v17: shifts (the till is opened and closed; each staff member sells in their own shift) and a daily order number.
create table if not exists churros.shifts(
  id bigint generated always as identity primary key,
  staff_id uuid references churros.staff on delete set null,
  opened_at timestamptz not null default now(), open_cash numeric(10,2) not null default 0,
  closed_at timestamptz, closed_by uuid references churros.staff on delete set null,
  counted_cash numeric(10,2), expected_cash numeric(10,2), note text, end_of_day boolean not null default false);
create unique index if not exists shifts_one_open on churros.shifts((true)) where closed_at is null;
alter table churros.sales add column if not exists shift_id bigint references churros.shifts on delete set null;
alter table churros.sales add column if not exists order_no int;
-- v18: closing the day needs the fiscal Z report (from the fiscal register) and the day report (thermal printer)
alter table churros.shifts add column if not exists z_no text;
alter table churros.shifts add column if not exists z_done_at timestamptz;
alter table churros.shifts add column if not exists day_report_at timestamptz;
-- v19: owner consumption (taken without paying, recorded at the till), void reasons, cash in/out of the drawer.
alter table churros.sales add column if not exists owner_id uuid references churros.staff on delete set null;
alter table churros.sales add column if not exists note text;
alter table churros.sales add column if not exists void_reason text;
alter table churros.sales drop constraint if exists sales_pay_check;
alter table churros.sales add constraint sales_pay_check check (pay in ('cash','card','wolt','kitchen','owner'));
alter table churros.sales drop constraint if exists sales_fiscal_status_check;
alter table churros.sales add constraint sales_fiscal_status_check check (fiscal_status in ('pending','done','failed','none'));
create index if not exists sales_owner on churros.sales(created_at) where pay = 'owner';
create table if not exists churros.cash_moves(
  id bigint generated always as identity primary key,
  shift_id bigint not null references churros.shifts on delete cascade,
  staff_id uuid references churros.staff on delete set null,
  kind text not null check (kind in ('in','out')),
  amount numeric(10,2) not null check (amount > 0 and amount <= 100000),
  note text not null, created_at timestamptz not null default now());
create index if not exists cash_moves_shift on churros.cash_moves(shift_id);
-- The business day: everything since the last day close. A shop open past midnight stays in one day.
create or replace function churros.bday_start() returns timestamptz language sql stable as
$$ select coalesce(max(closed_at), '-infinity'::timestamptz) from churros.shifts where end_of_day $$;
-- Order numbers start again at the day close, and at 05:00 if the day was not closed.
create or replace function churros.order_start() returns timestamptz language sql stable as
$$ select greatest(churros.bday_start(),
     (date_trunc('day', (now() at time zone 'Europe/Belgrade') - interval '5 hours') + interval '5 hours') at time zone 'Europe/Belgrade') $$;

create or replace function churros.sale_json(p_id bigint) returns json language sql stable as $$
  select json_build_object('id', s.id, 'no', 'S-'||lpad(s.id::text, 6, '0'),
    'd', to_char(s.created_at at time zone 'Europe/Belgrade','DD.MM.YYYY HH24:MI'),
    'staff', st.name, 'customer', case when c.id is null then null else json_build_object('id',c.id,'name',c.name||' '||c.surname,'mid',c.mid) end,
    'items', coalesce((select json_agg(json_build_object('id',i.product_id,'s',i.sauces,'n',i.name,'p',i.price,'q',i.qty,'t',i.line_total) order by i.id) from churros.sale_items i where i.sale_id = s.id), '[]'::json),
    'discounts', coalesce((select json_agg(json_build_object('n',x.title,'a',x.amount) order by x.id) from churros.sale_discounts x where x.sale_id = s.id), '[]'::json),
    'subtotal', s.subtotal, 'discount', s.discount, 'total', s.total, 'pay', s.pay, 'cash', s.cash_given, 'change', s.change_due,
    'points', (select coalesce(sum(o.pts),0) from churros.orders o where o.sale_id = s.id),
    'fiscal', s.fiscal_status, 'fiscalNo', s.fiscal_no, 'voided', s.voided_at is not null, 'order', s.order_no, 'shift', s.shift_id,
    'owner', case when ow.id is null then null when ow.role = 'admin' and lower(ow.name) = 'admin' then 'Pronari' else ow.name end, 'note', s.note, 'voidReason', s.void_reason)
  from churros.sales s left join churros.staff st on st.id = s.staff_id left join churros.customers c on c.id = s.customer_id left join churros.staff ow on ow.id = s.owner_id
  where s.id = p_id $$;

create or replace function churros.check_pin(p text) returns void language plpgsql immutable as $$
begin if coalesce(p,'') !~ '^\d{4,6}$' then raise exception 'PIN' using errcode='P0001'; end if; end $$;

-- ---------------------------------------------------------------- customer
create or replace function public.wc_exists(p_email text) returns json language sql stable as
$$ select json_build_object('exists', exists(select 1 from churros.customers where email = lower(trim(p_email)))) $$;

create or replace function public.wc_register(p_email text, p_name text, p_surname text, p_pin text) returns json
language plpgsql as $$
declare e text := lower(trim(p_email)); cid uuid; m text; cfg jsonb;
begin
  if e !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' or length(e) > 120 then raise exception 'EMAIL' using errcode='P0001'; end if;
  if coalesce(trim(p_name),'') = '' or coalesce(trim(p_surname),'') = '' or length(p_name) > 60 or length(p_surname) > 60 then
    raise exception 'NAME' using errcode='P0001'; end if;
  perform churros.check_pin(p_pin);
  if exists (select 1 from churros.customers where email = e) then raise exception 'EXISTS' using errcode='P0001'; end if;
  loop
    m := 'WC' || upper(substr(encode(gen_random_bytes(6),'hex'),1,6));
    exit when not exists (select 1 from churros.customers where mid = m);
  end loop;
  insert into churros.customers(mid,email,name,surname,pin_hash)
  values (m, e, initcap(trim(p_name)), initcap(trim(p_surname)), crypt(p_pin, gen_salt('bf'))) returning id into cid;
  cfg := churros.mkt();
  if coalesce((cfg->'welcomeGift'->>'on')::boolean, false) then
    insert into churros.vouchers(customer_id,name,value,kind)
      select cid, name || ' falas (dhuratë mirëseardhjeje)', price, 'welcome' from churros.products where id = (cfg->'welcomeGift'->>'product')::int and price is not null;
  end if;
  if coalesce((cfg->'welcomeOffer'->>'on')::boolean, false) and exists (select 1 from churros.products where id = (cfg->'welcomeOffer'->>'product')::int and price is not null) then
    insert into churros.offers(customer_id, product_id, off, pct, valid_until, secs)
    values (cid, (cfg->'welcomeOffer'->>'product')::int,
            case when cfg->'welcomeOffer'->>'kind' = 'pct' then 0 else (cfg->'welcomeOffer'->>'value')::numeric end,
            case when cfg->'welcomeOffer'->>'kind' = 'pct' then (cfg->'welcomeOffer'->>'value')::numeric::int end,
            case when coalesce((cfg->'welcomeOffer'->>'days')::int, 0) > 0 then now() + make_interval(days => (cfg->'welcomeOffer'->>'days')::int) end,
            coalesce((cfg->'welcomeOffer'->>'secs')::int, 60));
  end if;
  return json_build_object('token', churros.new_token(cid,null,interval '180 days'), 'card', churros.card(cid));
end $$;

create or replace function public.wc_login(p_email text, p_pin text) returns json language plpgsql as $$
declare c churros.customers;
begin
  select * into c from churros.customers where email = lower(trim(p_email));
  if c.id is null then return json_build_object('error','NOTFOUND'); end if;
  if c.locked_until > now() then return json_build_object('error','LOCKED'); end if;
  if c.pin_hash <> crypt(coalesce(p_pin,''), c.pin_hash) then
    update churros.customers set fails = case when fails + 1 >= 5 then 0 else fails + 1 end,
      locked_until = case when fails + 1 >= 5 then now() + interval '15 minutes' else locked_until end where id = c.id;
    return json_build_object('error','PIN');
  end if;
  update churros.customers set fails = 0, locked_until = null where id = c.id;
  return json_build_object('token', churros.new_token(c.id,null,interval '180 days'), 'card', churros.card(c.id));
end $$;

create or replace function public.wc_me(p_token text) returns json language sql stable as
$$ select churros.card(churros.cust(p_token)) $$;

create or replace function public.wc_logout(p_token text) returns json language sql as $$
  delete from churros.sessions where token_hash = encode(digest(coalesce(p_token,''),'sha256'),'hex');
  select json_build_object('ok',true) $$;

create or replace function public.wc_set_phone(p_token text, p_phone text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token); v text := nullif(regexp_replace(trim(coalesce(p_phone,'')),'\s+',' ','g'),'');
begin
  if v is not null and v !~ '^\+?[0-9 ()-]{6,20}$' then raise exception 'PHONE' using errcode='P0001'; end if;
  update churros.customers set phone = v where id = cid;
  return churros.card(cid);
end $$;

create or replace function public.wc_set_bday(p_token text, p_bday date) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin
  if p_bday is null or p_bday > churros.today() or p_bday < date '1900-01-01' then raise exception 'DATE' using errcode='P0001'; end if;
  update churros.customers set bday = p_bday where id = cid and bday is null;
  return churros.card(cid);
end $$;

create or replace function public.wc_claim_bday(p_token text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token); y int := extract(year from churros.today())::int;
begin
  update churros.customers set bday_year = y
   where id = cid and bday is not null and coalesce(bday_year,0) <> y
     and extract(month from bday) = extract(month from churros.today());
  if found and coalesce((churros.mkt()->'bdayGift'->>'on')::boolean, false) then
    insert into churros.vouchers(customer_id,name,value,kind)
      select cid, name || ' falas (ditëlindje)', price, 'bday' from churros.products where id = (churros.mkt()->'bdayGift'->>'product')::int and price is not null;
  end if;
  return churros.card(cid);
end $$;

create or replace function public.wc_activate_offer(p_token text, p_offer bigint) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin
  update churros.offers set expires_at = now() + make_interval(secs => greatest(15, least(secs, 3600)))
   where id = p_offer and customer_id = cid and expires_at is null and used_at is null and (valid_until is null or valid_until > now());
  return churros.card(cid);
end $$;

create or replace function public.wc_promo_activate(p_token text, p_promo bigint) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin
  if not exists (select 1 from churros.promos p where p.id = p_promo and p.active
                   and (p.from_date is null or p.from_date <= churros.today()) and (p.until_date is null or p.until_date >= churros.today())
                   and (p.audience = 'all' or exists (select 1 from churros.promo_targets t where t.promo_id = p.id and t.customer_id = cid))) then
    raise exception 'EXPIRED' using errcode='P0001'; end if;
  if exists (select 1 from churros.promo_uses where promo_id = p_promo and customer_id = cid and used_at is not null) then
    raise exception 'USED' using errcode='P0001'; end if;
  insert into churros.promo_uses(promo_id, customer_id) values (p_promo, cid) on conflict (promo_id, customer_id) do nothing;
  return churros.card(cid);
end $$;

-- Staff scans a gift / discount QR: WONDER-G:<V|P|O><id>.<code>. The item is marked used at once.
create or replace function public.wc_redeem_code(p_token text, p_code text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); lc churros.live_codes; k text; i bigint; cid uuid; title text; expd timestamptz; was timestamptz;
begin
  lc := churros.live_claim(p_code, s.id);
  if lc.kind = 'C' then raise exception 'CODE' using errcode='P0001'; end if;
  k := lc.kind; i := lc.ref_id;
  if k = 'V' then
    select customer_id, name, used_at into cid, title, was from churros.vouchers where id = i for update;
    if cid is null then raise exception 'CODE' using errcode='P0001'; end if;
    if was is not null then raise exception 'USED' using errcode='P0001'; end if;
    update churros.vouchers set used_at = now(), used_by = s.id where id = i;
  elsif k = 'P' then
    select pu.customer_id, churros.ptitle(p.kind,p.pct,p.amount,p.title), pu.used_at
      into cid, title, was from churros.promo_uses pu join churros.promos p on p.id = pu.promo_id where pu.id = i for update of pu;
    if cid is null then raise exception 'CODE' using errcode='P0001'; end if;
    if was is not null then raise exception 'USED' using errcode='P0001'; end if;
    update churros.promo_uses set used_at = now(), used_by = s.id where id = i;
  else
    select o.customer_id, churros.otitle(o.off, o.pct, pr.name), o.used_at, o.expires_at into cid, title, was, expd
      from churros.offers o join churros.products pr on pr.id = o.product_id where o.id = i for update of o;
    if cid is null then raise exception 'CODE' using errcode='P0001'; end if;
    if was is not null then raise exception 'USED' using errcode='P0001'; end if;
    if expd is null or expd <= now() - interval '5 minutes' then raise exception 'EXPIRED' using errcode='P0001'; end if;
    update churros.offers set used_at = now(), used_by = s.id where id = i;
  end if;
  update churros.live_codes set used_at = now() where code = lc.code;
  return json_build_object('kind', k, 'title', title, 'card', churros.card(cid));
end $$;

create or replace function public.wc_redeem(p_token text, p_product int) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token); pr churros.products;
begin
  select * into pr from churros.products where id = p_product and price is not null;
  update churros.points set pts = pts - pr.price*9 where customer_id = cid and product_id = p_product and pts >= pr.price*9;
  if found then insert into churros.vouchers(customer_id,name,value,kind) values (cid, pr.name||' falas', pr.price,'reward'); end if;
  return churros.card(cid);
end $$;

-- ---------------------------------------------------------------- staff
create or replace function public.wc_has_admin() returns json language sql stable as
$$ select json_build_object('admin', exists(select 1 from churros.staff where role='admin')) $$;

create or replace function public.wc_setup_admin(p_pin text) returns json language plpgsql as $$
declare sid uuid;
begin
  perform churros.check_pin(p_pin);
  perform pg_advisory_xact_lock(4242);
  if exists (select 1 from churros.staff where role='admin') then raise exception 'DONE' using errcode='P0001'; end if;
  insert into churros.staff(name,pin_hash,role) values ('admin', crypt(p_pin, gen_salt('bf')), 'admin') returning id into sid;
  return json_build_object('token', churros.new_token(null,sid,interval '14 hours'), 'role','admin', 'name','admin');
end $$;

-- Forgotten owner PIN: called only by the API after it checks SETUP_CODE. Sets a new PIN, clears the lock and old sessions, signs in.
create or replace function public.wc_reset_owner(p_pin text) returns json language plpgsql as $$
declare s churros.staff;
begin
  perform churros.check_pin(p_pin);
  select * into s from churros.staff where role = 'admin' order by created_at limit 1;
  if s.id is null then raise exception 'NOTFOUND' using errcode='P0001'; end if;
  update churros.staff set pin_hash = crypt(p_pin, gen_salt('bf')), fails = 0, locked_until = null where id = s.id;
  delete from churros.sessions where staff_id = s.id;
  return json_build_object('token', churros.new_token(null, s.id, interval '14 hours'), 'role', 'admin', 'name', s.name);
end $$;

-- Owner sets a new PIN for a manager or staff member; a manager does it for staff. Their sessions end.
create or replace function public.wc_staff_set_pin(p_token text, p_id uuid, p_pin text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); v churros.staff;
begin
  perform churros.check_pin(p_pin);
  select * into v from churros.staff where id = p_id;
  if v.id is null or v.id = s.id or (v.role in ('manager','admin') and s.role <> 'admin') then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  update churros.staff set pin_hash = crypt(p_pin, gen_salt('bf')), fails = 0, locked_until = null where id = v.id;
  delete from churros.sessions where staff_id = v.id;
  return public.wc_staff_list(p_token);
end $$;

create or replace function public.wc_staff_login(p_name text, p_pin text) returns json language plpgsql as $$
declare s churros.staff;
begin
  select * into s from churros.staff where lower(name) = lower(trim(p_name));
  if s.id is null then return json_build_object('error','PIN'); end if;
  if s.locked_until > now() then return json_build_object('error','LOCKED'); end if;
  if s.pin_hash <> crypt(coalesce(p_pin,''), s.pin_hash) then
    update churros.staff set fails = case when fails + 1 >= 5 then 0 else fails + 1 end,
      locked_until = case when fails + 1 >= 5 then now() + interval '15 minutes' else locked_until end where id = s.id;
    return json_build_object('error','PIN');
  end if;
  update churros.staff set fails = 0, locked_until = null where id = s.id;
  return json_build_object('token', churros.new_token(null, s.id, interval '14 hours'), 'role', s.role, 'name', s.name);
end $$;

create or replace function public.wc_staff_me(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token);
begin return json_build_object('role', s.role, 'name', s.name); end $$;

create or replace function public.wc_find(p_token text, p_q text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token); q text := lower(trim(coalesce(p_q,''))); cid uuid;
begin
  q := regexp_replace(q, '^wonder:([a-z0-9]+).*$', '\1');
  select id into cid from churros.customers
   where lower(mid) = q or email = q or (q ~ '^\+?[0-9 ()-]{6,}$' and regexp_replace(coalesce(phone,''),'\D','','g') = regexp_replace(q,'\D','','g'))
   limit 1;
  if cid is null then return null; end if;
  return churros.card(cid);
end $$;

create or replace function public.wc_card(p_token text, p_customer uuid) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token);
begin return churros.card(p_customer); end $$;

create or replace function public.wc_add_purchase(p_token text, p_customer uuid, p_product int, p_qty int) returns json
language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); pr churros.products; v_add numeric; oid bigint;
begin
  select * into pr from churros.products where id = p_product and active and price is not null;
  if pr.id is null or p_qty is null or p_qty < 1 or p_qty > 100 then raise exception 'INPUT' using errcode='P0001'; end if;
  if not exists (select 1 from churros.customers where id = p_customer) then raise exception 'NOTFOUND' using errcode='P0001'; end if;
  v_add := round(pr.price * p_qty, 2);
  insert into churros.points(customer_id,product_id,pts) values (p_customer, p_product, v_add)
    on conflict (customer_id,product_id) do update set pts = churros.points.pts + excluded.pts;
  insert into churros.orders(customer_id,product_id,qty,total,pts,staff_id) values (p_customer,p_product,p_qty,v_add,v_add,s.id) returning id into oid;
  return json_build_object('order', json_build_object('id',oid,'n',pr.name,'q',p_qty,'pts',v_add,'price',pr.price), 'card', churros.card(p_customer));
end $$;

create or replace function public.wc_undo_order(p_token text, p_order bigint) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); o churros.orders;
begin
  select * into o from churros.orders where id = p_order and undone_at is null
     and created_at > now() - interval '30 minutes' and (staff_id = s.id or s.role in ('admin','manager')) for update;
  if o.id is null then raise exception 'UNDO' using errcode='P0001'; end if;
  update churros.orders set undone_at = now() where id = o.id;
  update churros.points set pts = greatest(0, pts - o.pts) where customer_id = o.customer_id and product_id = o.product_id;
  return churros.card(o.customer_id);
end $$;

create or replace function public.wc_use_voucher(p_token text, p_voucher bigint) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); cid uuid;
begin
  update churros.vouchers set used_at = now(), used_by = s.id where id = p_voucher and used_at is null returning customer_id into cid;
  if cid is null then raise exception 'USED' using errcode='P0001'; end if;
  return churros.card(cid);
end $$;

create or replace function public.wc_validate_offer(p_token text, p_offer bigint) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); cid uuid;
begin
  update churros.offers set used_at = now(), used_by = s.id
   where id = p_offer and used_at is null and expires_at > now() returning customer_id into cid;
  if cid is null then raise exception 'EXPIRED' using errcode='P0001'; end if;
  return churros.card(cid);
end $$;

create or replace function public.wc_change_pin(p_token text, p_old text, p_new text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token);
begin
  if s.pin_hash <> crypt(coalesce(p_old,''), s.pin_hash) then raise exception 'OLDPIN' using errcode='P0001'; end if;
  perform churros.check_pin(p_new);
  update churros.staff set pin_hash = crypt(p_new, gen_salt('bf')) where id = s.id;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------- v23: live codes
-- What the customer's phone shows at the till (their QR and every gift/discount) is a live code from the server:
-- valid 60 seconds, replaced by a new one, and used once. The till claims it when scanning; the sale uses it up.
-- A screenshot is useless: it expires, and once scanned it belongs to that till and that sale only.
-- (table churros.live_codes: created with the other tables, above)

-- Customer: the live code for their QR ('C') or for one gift ('V' voucher, 'P' promotion, 'O' offer). p_old: the code the phone shows now.
create or replace function public.wc_live_code(p_token text, p_kind text, p_ref bigint, p_old text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token); k text := upper(coalesce(p_kind,'')); c churros.live_codes; o churros.live_codes; okk boolean; oexp timestamptz;
begin
  if k not in ('C','V','P','O') then raise exception 'INPUT' using errcode='P0001'; end if;
  if k = 'C' then p_ref := null;
  elsif k = 'V' then okk := exists (select 1 from churros.vouchers where id = p_ref and customer_id = cid and used_at is null);
  elsif k = 'P' then okk := exists (select 1 from churros.promo_uses where id = p_ref and customer_id = cid and used_at is null);
  else select expires_at into oexp from churros.offers where id = p_ref and customer_id = cid and used_at is null; okk := oexp is not null and oexp > now();
  end if;
  if k <> 'C' and not coalesce(okk,false) then raise exception 'CODE' using errcode='P0001'; end if;
  if p_old is not null then select * into o from churros.live_codes where code = lower(trim(p_old)) and customer_id = cid; end if;
  delete from churros.live_codes where created_at < now() - interval '2 days';
  select * into c from churros.live_codes where customer_id = cid and kind = k and ref_id is not distinct from p_ref
     and claimed_at is null and used_at is null and expires_at > now() + interval '20 seconds' order by created_at desc limit 1;
  if c.code is null then
    -- one live code at a time: older unscanned ones stop working
    update churros.live_codes set expires_at = least(expires_at, now())
     where customer_id = cid and kind = k and ref_id is not distinct from p_ref and claimed_at is null and used_at is null;
    insert into churros.live_codes(code, customer_id, kind, ref_id, expires_at)
      values (encode(gen_random_bytes(8),'hex'), cid, k, p_ref, case when k = 'O' then least(now() + interval '60 seconds', oexp) else now() + interval '60 seconds' end)
      returning * into c;
  end if;
  return json_build_object('qr', case when k = 'C' then 'WONDER-C:' else 'WONDER-G:' end || c.code, 'code', c.code,
    'exp', (extract(epoch from c.expires_at)*1000)::bigint, 'now', (extract(epoch from now())*1000)::bigint,
    'old', case when o.code is null then null when o.used_at is not null then 'used' when o.claimed_at is not null then 'claimed' end);
end $$;

-- The till claims a live code: still valid, not scanned by another till. A claimed code serves this staff member's sale for 30 minutes.
create or replace function churros.live_claim(p_code text, p_staff uuid) returns churros.live_codes language plpgsql as $$
declare m text[]; c churros.live_codes;
begin
  m := regexp_match(trim(coalesce(p_code,'')), '^WONDER-([CG]):([0-9a-f]{16})$', 'i');
  if m is null then raise exception 'OLDCODE' using errcode='P0001'; end if;
  select * into c from churros.live_codes where code = lower(m[2]) for update;
  if c.code is null or ((upper(m[1]) = 'C') <> (c.kind = 'C')) then raise exception 'CODE' using errcode='P0001'; end if;
  if c.used_at is not null then raise exception 'USED' using errcode='P0001'; end if;
  if c.claimed_at is not null then
    if c.claimed_by is distinct from p_staff then raise exception 'CLAIMED' using errcode='P0001'; end if;
    if c.claimed_at < now() - interval '30 minutes' then raise exception 'LEXPIRED' using errcode='P0001'; end if;
    return c;
  end if;
  if c.expires_at <= now() then raise exception 'LEXPIRED' using errcode='P0001'; end if;
  update churros.live_codes set claimed_at = now(), claimed_by = p_staff where code = c.code returning * into c;
  return c;
end $$;

-- ---------------------------------------------------------------- till (sales)
-- Look at a gift/discount code without using it (the till shows it in the cart; it is used when the sale is completed).
drop function if exists public.wc_code_peek(text, text);
create or replace function public.wc_code_peek(p_token text, p_code text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); lc churros.live_codes; k text; i bigint; r record;
begin
  lc := churros.live_claim(p_code, s.id);
  if lc.kind = 'C' then
    return json_build_object('code', trim(p_code), 'kind', 'C', 'card', churros.card(lc.customer_id));
  end if;
  k := lc.kind; i := lc.ref_id;
  if k = 'V' then
    select v.customer_id cid, v.name title, v.used_at used, 'gift'::text typ, v.value val, null::int pct, null::timestamptz exp,
           null::int[] prods, null::numeric mint, null::text cond, true nowok, null::int item into r
      from churros.vouchers v where v.id = i;
  elsif k = 'P' then
    select pu.customer_id cid, churros.ptitle(p.kind,p.pct,p.amount,p.title) title, pu.used_at used, p.kind typ,
           case when p.kind='eur' then p.amount else 0 end val, p.pct pct, null::timestamptz exp,
           p.products prods, p.min_total mint, churros.pcond(p.products,p.min_total,p.days,p.from_hour,p.to_hour) cond, churros.promo_now(p.days,p.from_hour,p.to_hour) nowok, null::int item into r
      from churros.promo_uses pu join churros.promos p on p.id = pu.promo_id where pu.id = i;
  else
    select o.customer_id cid, churros.otitle(o.off, o.pct, pr.name) title, o.used_at used, 'offer'::text typ, o.off val, o.pct pct, o.expires_at exp,
           null::int[] prods, null::numeric mint, null::text cond, true nowok, o.product_id item into r
      from churros.offers o join churros.products pr on pr.id = o.product_id where o.id = i;
  end if;
  if r.cid is null or r.cid <> lc.customer_id then raise exception 'CODE' using errcode='P0001'; end if;
  if r.used is not null then raise exception 'USED' using errcode='P0001'; end if;
  if k = 'O' and (r.exp is null or r.exp <= now() - interval '5 minutes') then raise exception 'EXPIRED' using errcode='P0001'; end if;
  return json_build_object('code', trim(p_code), 'kind', k, 'id', i, 'title', r.title, 'type', r.typ,
    'value', r.val, 'pct', r.pct, 'exp', case when r.exp is null then null else (extract(epoch from r.exp)*1000)::bigint end,
    'products', case when k = 'P' then r.prods end, 'min', case when k = 'P' then r.mint end, 'cond', case when k = 'P' then r.cond end,
    'now', case when k = 'P' then r.nowok else true end, 'item', case when k = 'O' then r.item end,
    'card', churros.card(r.cid));
end $$;

-- Complete a sale. Prices come from the database; codes are used here, all in one transaction.
-- p_items: [{"id":1,"qty":2}, ...]   p_codes: [{"code":"WONDER-G:V1.ab12cd34","amount":2.5}, ...] (amount only for gifts without a value)
drop function if exists public.wc_sale_create(text, uuid, json, json, text, numeric);
create or replace function public.wc_sale_create(p_token text, p_customer uuid, p_items json, p_codes json, p_pay text, p_cash numeric, p_live text) returns json
language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); sh churros.shifts; ono int; sid bigint; sub numeric := 0; disc numeric := 0; tot numeric; cust uuid := p_customer;
  it record; cd record; m text[]; k text; i bigint; c text; r record; amt numeric; bas numeric; n int := 0; lc churros.live_codes; verified boolean := false;
begin
  if p_pay not in ('cash','card','wolt','kitchen') and not (p_pay = 'owner' and coalesce(current_setting('wc.owner_ok', true), '') = '1') then raise exception 'PAY' using errcode='P0001'; end if;
  if p_pay = 'owner' and (p_customer is not null or json_array_length(coalesce(p_codes,'[]'::json)) > 0) then raise exception 'INPUT' using errcode='P0001'; end if;
  if p_items is null or json_array_length(p_items) = 0 then raise exception 'EMPTY' using errcode='P0001'; end if;
  if json_array_length(p_items) > 60 or json_array_length(coalesce(p_codes,'[]'::json)) > 10 then raise exception 'INPUT' using errcode='P0001'; end if;
  if cust is not null and not exists (select 1 from churros.customers where id = cust) then raise exception 'NOTFOUND' using errcode='P0001'; end if;
  -- a sale belongs to the open shift; staff sell only in their own shift
  select * into sh from churros.shifts where closed_at is null;
  if sh.id is null then raise exception 'NOSHIFT' using errcode='P0001'; end if;
  if sh.staff_id is distinct from s.id and s.role = 'staff' then raise exception 'SHIFTOTHER' using errcode='P0001'; end if;
  -- the order number starts again at 1 every day (after the day close, or at 05:00)
  perform pg_advisory_xact_lock(7171);
  select coalesce(max(order_no), 0) + 1 into ono from churros.sales where created_at > churros.order_start();
  insert into churros.sales(staff_id, customer_id, subtotal, discount, total, pay, shift_id, order_no) values (s.id, cust, 0, 0, 0, p_pay, sh.id, ono) returning id into sid;
  for it in select (x->>'id')::int pid, (x->>'qty')::int q,
      case when json_typeof(x->'sauces') = 'array' then array(select json_array_elements_text(x->'sauces')) end sc from json_array_elements(p_items) x loop
    select * into r from churros.products where id = it.pid and active and price is not null;
    if r.id is null or it.q is null or it.q < 1 or it.q > 100 then raise exception 'INPUT' using errcode='P0001'; end if;
    if r.sauces > 0 then
      if coalesce(cardinality(it.sc),0) <> it.q * r.sauces or exists (select 1 from unnest(it.sc) f where not churros.sauce_ok(f)) then raise exception 'SAUCES' using errcode='P0001'; end if;
    elsif coalesce(cardinality(it.sc),0) > 0 then raise exception 'INPUT' using errcode='P0001'; end if;
    insert into churros.sale_items(sale_id, product_id, name, price, qty, line_total, sauces) values (sid, r.id, r.name, r.price, it.q, round(r.price*it.q,2), case when r.sauces > 0 then it.sc end);
    sub := sub + round(r.price*it.q,2);
  end loop;
  for cd in select trim(x->>'code') code, nullif(x->>'amount','')::numeric camt from json_array_elements(coalesce(p_codes,'[]'::json)) x loop
    lc := churros.live_claim(cd.code, s.id);
    if lc.kind = 'C' then raise exception 'CODE' using errcode='P0001'; end if;
    k := lc.kind; i := lc.ref_id;
    update churros.live_codes set used_at = now(), sale_id = sid where code = lc.code;
    if k = 'V' then
      select v.customer_id cid, v.name title, v.used_at used, v.value val into r from churros.vouchers v where v.id = i for update;
      if r.cid is null then raise exception 'CODE' using errcode='P0001'; end if;
      if r.used is not null then raise exception 'USED' using errcode='P0001'; end if;
      amt := case when coalesce(r.val,0) > 0 then r.val else coalesce(cd.camt,0) end;
      update churros.vouchers set used_at = now(), used_by = s.id where id = i;
    elsif k = 'P' then
      select pu.customer_id cid, churros.ptitle(p.kind,p.pct,p.amount,p.title) title, pu.used_at used, p.kind typ, p.pct pct, p.amount pamt,
             p.products prods, p.min_total mint, p.days pdays, p.from_hour hf, p.to_hour ht into r
        from churros.promo_uses pu join churros.promos p on p.id = pu.promo_id where pu.id = i for update of pu;
      if r.cid is null then raise exception 'CODE' using errcode='P0001'; end if;
      if r.used is not null then raise exception 'USED' using errcode='P0001'; end if;
      -- the promotion's conditions: days/hours, minimum order, products
      if not churros.promo_now(r.pdays, r.hf, r.ht) then raise exception 'PROMOTIME' using errcode='P0001'; end if;
      if r.mint is not null and sub < r.mint then raise exception 'PROMOMIN' using errcode='P0001'; end if;
      bas := case when r.prods is null then sub else (select coalesce(sum(line_total),0) from churros.sale_items where sale_id = sid and product_id = any(r.prods)) end;
      if r.prods is not null and bas = 0 then raise exception 'PROMOPROD' using errcode='P0001'; end if;
      amt := case r.typ when 'pct' then round(bas * r.pct / 100.0, 2) when 'eur' then least(r.pamt, bas) else coalesce(cd.camt,0) end;
      update churros.promo_uses set used_at = now(), used_by = s.id where id = i;
    else
      select o.customer_id cid, churros.otitle(o.off, o.pct, pr.name) title, o.used_at used, o.off val, o.pct pct, o.product_id item, o.expires_at exp into r
        from churros.offers o join churros.products pr on pr.id = o.product_id where o.id = i for update of o;
      if r.cid is null then raise exception 'CODE' using errcode='P0001'; end if;
      if r.used is not null then raise exception 'USED' using errcode='P0001'; end if;
      -- the offer's 60 seconds count until the till scanned it; the sale may follow a few minutes later
      if r.exp is null or lc.claimed_at > r.exp or now() > lc.claimed_at + interval '5 minutes' then raise exception 'EXPIRED' using errcode='P0001'; end if;
      -- the offer is for one piece of its product, which must be in the bill
      bas := (select max(price) from churros.sale_items where sale_id = sid and product_id = r.item);
      if bas is null then raise exception 'OFFERPROD' using errcode='P0001'; end if;
      amt := case when r.pct is not null then round(bas * r.pct / 100.0, 2) else least(r.val, bas) end;
      update churros.offers set used_at = now(), used_by = s.id where id = i;
    end if;
    if r.cid <> lc.customer_id then raise exception 'CODE' using errcode='P0001'; end if;
    if cust is null then cust := r.cid; elsif cust <> r.cid then raise exception 'OTHERCUST' using errcode='P0001'; end if;
    verified := true;
    amt := greatest(0, least(coalesce(amt,0), 500));
    insert into churros.sale_discounts(sale_id, kind, ref_id, title, amount) values (sid, k, i, r.title, amt);
    disc := disc + amt;
  end loop;
  -- the customer's own live QR, scanned from their phone: proves the customer is here
  if p_live is not null then
    lc := churros.live_claim(p_live, s.id);
    if lc.kind <> 'C' then raise exception 'CODE' using errcode='P0001'; end if;
    if cust is null then cust := lc.customer_id; elsif cust <> lc.customer_id then raise exception 'OTHERCUST' using errcode='P0001'; end if;
    update churros.live_codes set used_at = now(), sale_id = sid where code = lc.code;
    verified := true;
  end if;
  -- the customer's permanent discount, per product, from the database only (staff cannot change it),
  -- and only for a customer verified by a live code from their phone (not a name typed at the till)
  if cust is not null and verified and p_pay <> 'owner' then
    for cd in select i.product_id pid, min(i.name) pname, sum(i.line_total) lt, d.pct from churros.sale_items i
               join churros.cust_discounts d on d.customer_id = cust and d.product_id = i.product_id
              where i.sale_id = sid group by i.product_id, d.pct loop
      amt := round(cd.lt * cd.pct / 100.0, 2);
      if amt > 0 then
        insert into churros.sale_discounts(sale_id, kind, ref_id, title, amount) values (sid, 'C', cd.pid, '−' || cd.pct || '% ' || cd.pname || ' (zbritje e klientit)', amt);
        disc := disc + amt;
      end if;
    end loop;
  end if;
  disc := least(disc, sub);
  tot := sub - disc;
  perform churros.stock_apply(sid, -1, s.id);
  if p_pay in ('cash','kitchen') and p_cash is not null and p_cash < tot then raise exception 'CASH' using errcode='P0001'; end if;
  update churros.sales set customer_id = cust, subtotal = sub, discount = disc, total = tot,
    cash_given = case when p_pay in ('cash','kitchen') then coalesce(p_cash, tot) end,
    change_due = case when p_pay in ('cash','kitchen') then coalesce(p_cash, tot) - tot end where id = sid;
  -- loyalty points for the customer: 1 € = 1 point per product, as before
  if cust is not null then
    -- points on what the customer actually paid: each product's share of the total after discounts
    -- each product's own customer discount first, then the other discounts shared in proportion
    for it in with cdx as (select ref_id pid, sum(amount) a from churros.sale_discounts where sale_id = sid and kind = 'C' group by ref_id),
                   ct as (select coalesce(sum(a),0) a from cdx)
               select i.product_id pid, sum(i.qty)::int q, sum(i.line_total) lt,
                      round((sum(i.line_total) - coalesce(max(cdx.a),0)) * tot / nullif(sub - (select a from ct), 0), 2) pp
               from churros.sale_items i left join cdx on cdx.pid = i.product_id where i.sale_id = sid group by i.product_id loop
      if coalesce(it.pp,0) > 0 then
        insert into churros.points(customer_id,product_id,pts) values (cust, it.pid, it.pp)
          on conflict (customer_id,product_id) do update set pts = churros.points.pts + excluded.pts;
      end if;
      insert into churros.orders(customer_id,product_id,qty,total,pts,staff_id,sale_id) values (cust, it.pid, it.q, it.lt, coalesce(it.pp,0), s.id, sid);
    end loop;
  end if;
  return json_build_object('sale', churros.sale_json(sid), 'card', case when cust is null then null else churros.card(cust) end);
end $$;

create or replace function public.wc_sales(p_token text, p_day date) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); d date := coalesce(p_day, churros.today());
begin
  return json_build_object('day', d,
    'sum', (select json_build_object('count', count(*) filter (where voided_at is null and pay <> 'owner'),
              'total', coalesce(sum(total) filter (where voided_at is null and pay <> 'owner'),0),
              'cash', coalesce(sum(total) filter (where voided_at is null and pay='cash'),0),
              'card', coalesce(sum(total) filter (where voided_at is null and pay='card'),0),
              'wolt', coalesce(sum(total) filter (where voided_at is null and pay='wolt'),0),
              'kitchen', coalesce(sum(total) filter (where voided_at is null and pay='kitchen'),0),
              'discount', coalesce(sum(discount) filter (where voided_at is null and pay <> 'owner'),0),
              'owner', coalesce(sum(total) filter (where voided_at is null and pay='owner'),0),
              'ownerN', count(*) filter (where voided_at is null and pay='owner'),
              'voided', count(*) filter (where voided_at is not null),
              'fiscalPending', count(*) filter (where voided_at is null and fiscal_status not in ('done','none')))
            from churros.sales where (created_at at time zone 'Europe/Belgrade')::date = d),
    'list', coalesce((select json_agg(churros.sale_json(id) order by created_at desc) from churros.sales
            where (created_at at time zone 'Europe/Belgrade')::date = d), '[]'::json));
end $$;

drop function if exists public.wc_sale_void(text, bigint);
create or replace function public.wc_sale_void(p_token text, p_id bigint, p_reason text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); sl churros.sales; o record; dsc record;
begin
  if length(trim(coalesce(p_reason,''))) < 3 or length(p_reason) > 200 then raise exception 'REASON' using errcode='P0001'; end if;
  select * into sl from churros.sales where id = p_id for update;
  if sl.id is null or sl.voided_at is not null then raise exception 'INPUT' using errcode='P0001'; end if;
  update churros.sales set voided_at = now(), voided_by = s.id, void_reason = trim(p_reason) where id = sl.id;
  perform churros.stock_apply(sl.id, 1, s.id);
  for o in select * from churros.orders where sale_id = sl.id and undone_at is null loop
    update churros.orders set undone_at = now() where id = o.id;
    update churros.points set pts = greatest(0, pts - o.pts) where customer_id = o.customer_id and product_id = o.product_id;
  end loop;
  -- gifts and discounts used in this sale become usable again
  for dsc in select * from churros.sale_discounts where sale_id = sl.id loop
    if dsc.kind = 'V' then update churros.vouchers set used_at = null, used_by = null where id = dsc.ref_id;
    elsif dsc.kind = 'P' then update churros.promo_uses set used_at = null, used_by = null where id = dsc.ref_id;
    elsif dsc.kind = 'C' then null;
    else update churros.offers set used_at = null, used_by = null, expires_at = null where id = dsc.ref_id; end if;
  end loop;
  return churros.sale_json(sl.id);
end $$;

create or replace function public.wc_sale_fiscal(p_token text, p_id bigint, p_no text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token);
begin
  if length(coalesce(p_no,'')) > 60 then raise exception 'INPUT' using errcode='P0001'; end if;
  update churros.sales set fiscal_status = 'done', fiscal_no = nullif(trim(coalesce(p_no,'')),''), fiscal_at = now(), fiscal_error = null
   where id = p_id and voided_at is null;
  if not found then raise exception 'INPUT' using errcode='P0001'; end if;
  return churros.sale_json(p_id);
end $$;

-- ---------------------------------------------------------------- admin
create or replace function public.wc_dashboard(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); d date := churros.today();
begin
  return json_build_object(
   'kpi', json_build_object(
     'customers', (select count(*) from churros.customers),
     'newWeek', (select count(*) from churros.customers where (created_at at time zone 'Europe/Belgrade')::date > d - 7),
     'ordersToday', (select count(*) from churros.tickets where (created_at at time zone 'Europe/Belgrade')::date = d),
     'salesToday', (select coalesce(sum(total),0) from churros.tickets where (created_at at time zone 'Europe/Belgrade')::date = d),
     'cashToday', (select coalesce(sum(total),0) from churros.tickets where pay='cash' and (created_at at time zone 'Europe/Belgrade')::date = d),
     'cardToday', (select coalesce(sum(total),0) from churros.tickets where pay='card' and (created_at at time zone 'Europe/Belgrade')::date = d),
     'fiscalPending', (select count(*) from churros.sales where voided_at is null and fiscal_status not in ('done','none')),
     'lowStock', (select count(*) from churros.stock_items where active and qty <= min_qty),
     'salesMonth', (select coalesce(sum(total),0) from churros.tickets where date_trunc('month',(created_at at time zone 'Europe/Belgrade')) = date_trunc('month', d::timestamp)),
     'activeMonth', (select count(distinct customer_id) from churros.tickets where customer_id is not null and (created_at at time zone 'Europe/Belgrade')::date > d - 30),
     'giftsUsed', (select count(*) from churros.vouchers where used_at is not null)
                  + (select count(*) from churros.promo_uses where used_at is not null)
                  + (select count(*) from churros.offers where used_at is not null),
     'giftsOpen', (select count(*) from churros.vouchers where used_at is null),
     'pointsOpen', (select coalesce(sum(pts),0) from churros.points),
     'ownerMonth', (select coalesce(sum(total),0) from churros.sales where pay = 'owner' and voided_at is null and date_trunc('month',(created_at at time zone 'Europe/Belgrade')) = date_trunc('month', d::timestamp))),
   -- today, live: by hour and channel, by channel, by product, and every sale in order
   'live', (select json_build_object(
      'hour', extract(hour from now() at time zone 'Europe/Belgrade')::int,
      'hours', (select json_agg(json_build_object('h', h, 'card', coalesce(x.card,0), 'cash', coalesce(x.cash,0), 'wolt', coalesce(x.wolt,0), 'kitchen', coalesce(x.kit,0), 'other', coalesce(x.oth,0), 'n', coalesce(x.n,0)) order by h)
         from generate_series(0,23) h left join (select extract(hour from created_at at time zone 'Europe/Belgrade')::int hh,
           sum(total) filter (where pay='card') card, sum(total) filter (where pay='cash') cash, sum(total) filter (where pay='wolt') wolt,
           sum(total) filter (where pay='kitchen') kit, sum(total) filter (where pay is null) oth, count(*) n
           from churros.tickets where (created_at at time zone 'Europe/Belgrade')::date = d group by 1) x on x.hh = h),
      'pays', (select json_build_object(
           'today', (select json_object_agg(coalesce(pay,'other'), json_build_object('t', amt, 'n', cnt)) from (select pay, sum(total) amt, count(*) cnt from churros.tickets where (created_at at time zone 'Europe/Belgrade')::date = d group by pay) z),
           'month', (select json_object_agg(coalesce(pay,'other'), json_build_object('t', amt, 'n', cnt)) from (select pay, sum(total) amt, count(*) cnt from churros.tickets where date_trunc('month',(created_at at time zone 'Europe/Belgrade')) = date_trunc('month', d::timestamp) group by pay) z))),
      'products', coalesce((select json_agg(json_build_object('id', product_id, 'q', qq, 's', amt)) from (select product_id, sum(qty) qq, sum(line_total) amt from churros.lines where (created_at at time zone 'Europe/Belgrade')::date = d group by product_id) z), '[]'::json),
      'feed', coalesce((select json_agg(f) from (select json_build_object('id', k.id, 'src', k.src, 'order', case when k.src='S' then (select order_no from churros.sales where id=k.id) end, 't', to_char(k.created_at at time zone 'Europe/Belgrade','HH24:MI'), 'total', k.total, 'pay', k.pay,
            'by', st.name, 'c', case when c.id is null then null else c.name||' '||left(c.surname,1)||'.' end, 'cid', k.customer_id,
            'n', case when k.src='S' then (select string_agg(i.qty||' × '||i.name||coalesce(' ('||array_to_string(i.sauces,', ')||')',''), ', ' order by i.id) from churros.sale_items i where i.sale_id=k.id)
                      else (select o.qty||' × '||p.name from churros.orders o join churros.products p on p.id=o.product_id where o.id=k.id) end,
            'fiscal', case when k.src='S' then (select fiscal_status from churros.sales where id=k.id) end,
            'disc', case when k.src='S' then (select discount from churros.sales where id=k.id) end) f
          from churros.tickets k left join churros.customers c on c.id=k.customer_id left join churros.staff st on st.id=k.staff_id
          where (k.created_at at time zone 'Europe/Belgrade')::date = d order by k.created_at desc limit 60) y), '[]'::json))),
   'days', (select json_agg(json_build_object('d', to_char(g,'DD.MM'), 'sales', coalesce(x.s,0), 'orders', coalesce(x.n,0)) order by g)
            from generate_series(d - 13, d, interval '1 day') g
            left join (select (created_at at time zone 'Europe/Belgrade')::date dd, sum(total) s, count(*) n
                       from churros.tickets group by 1) x on x.dd = g::date),
   'top', coalesce((select json_agg(t) from (select json_build_object('n',p.name,'q',sum(l.qty),'sales',sum(l.line_total)) t
            from churros.lines l join churros.products p on p.id=l.product_id
            where (l.created_at at time zone 'Europe/Belgrade')::date > d - 30
            group by p.name order by sum(l.qty) desc limit 6) z), '[]'::json),
   'recent', coalesce((select json_agg(r) from (select json_build_object('id',k.id,'src',k.src,'cid',k.customer_id,
              'c',coalesce(c.name||' '||c.surname,'Klient pa llogari'),
              'n',case when k.src='S' then (select string_agg(i.qty||' × '||i.name||coalesce(' ('||array_to_string(i.sauces,', ')||')',''), ', ' order by i.id) from churros.sale_items i where i.sale_id=k.id)
                       else (select o.qty||' × '||p.name from churros.orders o join churros.products p on p.id=o.product_id where o.id=k.id) end,
              'total',k.total,'pay',k.pay,'by',st.name,'undone',false,
              'd',to_char(k.created_at at time zone 'Europe/Belgrade','DD.MM HH24:MI')) r
            from churros.tickets k left join churros.customers c on c.id=k.customer_id
            left join churros.staff st on st.id=k.staff_id order by k.created_at desc limit 12) z), '[]'::json),
   'staffToday', coalesce((select json_agg(z) from (select json_build_object('n',st.name,'orders',count(k.id),'sales',coalesce(sum(k.total),0)) z
            from churros.staff st left join churros.tickets k on k.staff_id=st.id and (k.created_at at time zone 'Europe/Belgrade')::date = d
            group by st.name order by count(k.id) desc) y), '[]'::json));
end $$;

create or replace function public.wc_customers(p_token text, p_q text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); q text := '%'||lower(trim(coalesce(p_q,'')))||'%';
begin
  return coalesce((select json_agg(z) from (select json_build_object('id',c.id,'mid',c.mid,'name',c.name,'surname',c.surname,'email',c.email,'phone',c.phone,
      'points',(select coalesce(sum(pts),0) from churros.points where customer_id=c.id),
      'orders',(select count(*) from churros.orders where customer_id=c.id and undone_at is null),
      'spent',(select coalesce(sum(total),0) from churros.orders where customer_id=c.id and undone_at is null),
      'last',(select to_char(max(created_at) at time zone 'Europe/Belgrade','DD.MM.YYYY') from churros.orders where customer_id=c.id and undone_at is null),
      'created',to_char(c.created_at at time zone 'Europe/Belgrade','DD.MM.YYYY'),
      'disc',(select max(pct) from churros.cust_discounts where customer_id=c.id),
      'dn',(select count(*) from churros.cust_discounts where customer_id=c.id)) z
    from churros.customers c
    where lower(c.name||' '||c.surname||' '||c.email||' '||c.mid||' '||coalesce(c.phone,'')) like q
    order by c.created_at desc limit 300) y), '[]'::json);
end $$;

create or replace function public.wc_customer(p_token text, p_id uuid) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  return json_build_object('card', churros.card(p_id),
    'discs', coalesce((select json_agg(json_build_object('id', d.product_id, 'n', p.name, 'pct', d.pct, 'by', st.name,
        'd', to_char(d.set_at at time zone 'Europe/Belgrade','DD.MM.YYYY')) order by p.name)
      from churros.cust_discounts d join churros.products p on p.id = d.product_id left join churros.staff st on st.id = d.set_by where d.customer_id = p_id), '[]'::json),
    'history', coalesce((select json_agg(z) from (select json_build_object('id',o.id,'n',p.name,'q',o.qty,'total',o.total,'by',st.name,
        'undone',o.undone_at is not null,'d',to_char(o.created_at at time zone 'Europe/Belgrade','DD.MM.YYYY HH24:MI')) z
      from churros.orders o join churros.products p on p.id=o.product_id left join churros.staff st on st.id=o.staff_id
      where o.customer_id=p_id order by o.created_at desc limit 100) y), '[]'::json),
    'spent', (select coalesce(sum(total),0) from churros.orders where customer_id=p_id and undone_at is null),
    'redeemed', coalesce((select json_agg(json_build_object('n',x.n,'by',x.by,'d',to_char(x.t at time zone 'Europe/Belgrade','DD.MM.YYYY HH24:MI')) order by x.t desc) from (
        select v.name n, st.name by, v.used_at t from churros.vouchers v left join churros.staff st on st.id=v.used_by where v.customer_id=p_id and v.used_at is not null
        union all select churros.ptitle(p.kind,p.pct,p.amount,p.title), st.name, pu.used_at
          from churros.promo_uses pu join churros.promos p on p.id=pu.promo_id left join churros.staff st on st.id=pu.used_by where pu.customer_id=p_id and pu.used_at is not null
        union all select churros.otitle(o.off, o.pct, pr.name), st.name, o.used_at
          from churros.offers o join churros.products pr on pr.id=o.product_id left join churros.staff st on st.id=o.used_by where o.customer_id=p_id and o.used_at is not null) x), '[]'::json),
    'giftsUsed', (select count(*) from churros.vouchers where customer_id=p_id and used_at is not null)
               + (select count(*) from churros.promo_uses where customer_id=p_id and used_at is not null)
               + (select count(*) from churros.offers where customer_id=p_id and used_at is not null));
end $$;

create or replace function public.wc_reset_pin(p_token text, p_id uuid, p_pin text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  perform churros.check_pin(p_pin);
  update churros.customers set pin_hash = crypt(p_pin, gen_salt('bf')), fails = 0, locked_until = null where id = p_id;
  delete from churros.sessions where customer_id = p_id;
  return json_build_object('ok', true);
end $$;

create or replace function public.wc_give_gift(p_token text, p_id uuid, p_name text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  if coalesce(trim(p_name),'') = '' or length(p_name) > 80 then raise exception 'NAME' using errcode='P0001'; end if;
  insert into churros.vouchers(customer_id,name,value,kind) values (p_id, trim(p_name), 0, 'admin');
  return churros.card(p_id);
end $$;

create or replace function public.wc_promos(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  return coalesce((select json_agg(json_build_object('id',p.id,'type',p.kind,'pct',p.pct,'amount',p.amount,'title',p.title,'desc',p.descr,'from',p.from_date,'until',p.until_date,
      'audience',p.audience, 'cond', churros.pcond(p.products,p.min_total,p.days,p.from_hour,p.to_hour), 'nowok', churros.promo_now(p.days,p.from_hour,p.to_hour),
      'targets',(select count(*) from churros.promo_targets t where t.promo_id=p.id),
      'names',(select string_agg(x.n, ', ') from (select c.name||' '||left(c.surname,1)||'.' n from churros.promo_targets t join churros.customers c on c.id=t.customer_id
               where t.promo_id=p.id order by c.name limit 4) x),
      -- how it did: who could use it, who opened it, who used it, the discount given and the sales it brought
      'reach', case when p.audience = 'all' then (select count(*) from churros.customers) else (select count(*) from churros.promo_targets t where t.promo_id=p.id) end,
      'opened',(select count(*) from churros.promo_uses u where u.promo_id=p.id),
      'uses',(select count(*) from churros.promo_uses u where u.promo_id=p.id and u.used_at is not null),
      'disc',(select coalesce(sum(d.amount),0) from churros.sale_discounts d join churros.sales sl on sl.id = d.sale_id and sl.voided_at is null
               where d.kind = 'P' and d.ref_id in (select u.id from churros.promo_uses u where u.promo_id = p.id)),
      'rev',(select coalesce(sum(sl.total),0) from churros.sales sl where sl.voided_at is null and exists (select 1 from churros.sale_discounts d where d.sale_id = sl.id and d.kind = 'P'
               and d.ref_id in (select u.id from churros.promo_uses u where u.promo_id = p.id))),
      'live', p.active and (p.from_date is null or p.from_date <= churros.today()) and (p.until_date is null or p.until_date >= churros.today())) order by p.id desc)
    from churros.promos p where p.active), '[]'::json);
end $$;

drop function if exists public.wc_promo_add(text,text,int,text,text,date,date);
-- p_customers: null = all customers; otherwise only the listed customers see it.
drop function if exists public.wc_promo_add(text, text, int, numeric, text, text, date, date, uuid[]);
create or replace function public.wc_promo_add(p_token text, p_kind text, p_pct int, p_amount numeric, p_title text, p_desc text,
  p_from date, p_until date, p_customers uuid[], p_products int[], p_min numeric, p_days int[], p_hfrom int, p_hto int) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); pid bigint;
begin
  if p_kind not in ('pct','gift','eur') then raise exception 'INPUT' using errcode='P0001'; end if;
  if p_kind = 'pct' and (p_pct is null or p_pct < 1 or p_pct > 100) then raise exception 'PCT' using errcode='P0001'; end if;
  if p_kind = 'eur' and (p_amount is null or p_amount <= 0 or p_amount > 500) then raise exception 'AMOUNT' using errcode='P0001'; end if;
  if coalesce(trim(p_title),'') = '' or length(p_title) > 80 or length(coalesce(p_desc,'')) > 200 then raise exception 'NAME' using errcode='P0001'; end if;
  if p_from is not null and p_until is not null and p_until < p_from then raise exception 'DATE' using errcode='P0001'; end if;
  if p_customers is not null and (cardinality(p_customers) = 0 or cardinality(p_customers) > 5000) then raise exception 'TARGETS' using errcode='P0001'; end if;
  if p_products is not null and (cardinality(p_products) = 0 or cardinality(p_products) > 100
     or exists (select 1 from unnest(p_products) x where not exists (select 1 from churros.products where id = x and price is not null))) then raise exception 'INPUT' using errcode='P0001'; end if;
  if p_min is not null and (p_min <= 0 or p_min > 500) then raise exception 'AMOUNT' using errcode='P0001'; end if;
  if p_days is not null and (cardinality(p_days) = 0 or exists (select 1 from unnest(p_days) d where d < 1 or d > 7)) then raise exception 'INPUT' using errcode='P0001'; end if;
  if (p_hfrom is null) <> (p_hto is null) or (p_hfrom is not null and (p_hfrom < 0 or p_hto > 24 or p_hfrom >= p_hto)) then raise exception 'HOURS' using errcode='P0001'; end if;
  insert into churros.promos(kind,pct,amount,title,descr,from_date,until_date,audience,products,min_total,days,from_hour,to_hour)
  values (p_kind, case when p_kind='pct' then p_pct end, case when p_kind='eur' then round(p_amount,2) end,
          trim(p_title), nullif(trim(coalesce(p_desc,'')),''), p_from, p_until, case when p_customers is null then 'all' else 'some' end,
          (select array_agg(distinct x order by x) from unnest(p_products) x), round(p_min,2), (select array_agg(distinct d order by d) from unnest(p_days) d), p_hfrom, p_hto)
  returning id into pid;
  if p_customers is not null then
    insert into churros.promo_targets(promo_id, customer_id)
    select pid, c.id from churros.customers c where c.id = any(p_customers) on conflict do nothing;
    if not found then raise exception 'TARGETS' using errcode='P0001'; end if;
  end if;
  return public.wc_promos(p_token);
end $$;

create or replace function public.wc_promo_del(p_token text, p_id bigint) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  update churros.promos set active = false where id = p_id;
  return public.wc_promos(p_token);
end $$;

create or replace function public.wc_staff_list(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  return coalesce((select json_agg(json_build_object('id',id,'name',name,'role',role,'me',id = s.id)
    order by case role when 'admin' then 0 when 'manager' then 1 else 2 end, name) from churros.staff), '[]'::json);
end $$;

drop function if exists public.wc_add_staff(text,text,text);
create or replace function public.wc_add_staff(p_token text, p_name text, p_pin text, p_role text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); r text := coalesce(nullif(p_role,''),'staff');
begin
  if r not in ('staff','manager','admin') then raise exception 'INPUT' using errcode='P0001'; end if;
  if r in ('manager','admin') and s.role <> 'admin' then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if coalesce(trim(p_name),'') = '' or length(p_name) > 40 or lower(trim(p_name)) = 'admin' then raise exception 'NAME' using errcode='P0001'; end if;
  perform churros.check_pin(p_pin);
  if exists (select 1 from churros.staff where lower(name) = lower(trim(p_name))) then raise exception 'EXISTS' using errcode='P0001'; end if;
  insert into churros.staff(name,pin_hash,role) values (trim(p_name), crypt(p_pin, gen_salt('bf')), r);
  return public.wc_staff_list(p_token);
end $$;

-- Rename a user (the name is also what they log in with). Owners rename anyone, themselves too; managers rename staff.
create or replace function public.wc_staff_rename(p_token text, p_id uuid, p_name text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); v churros.staff; n text := trim(coalesce(p_name,''));
begin
  select * into v from churros.staff where id = p_id;
  if v.id is null or (s.role <> 'admin' and (v.role <> 'staff')) then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if n = '' or length(n) > 40 or lower(n) = 'admin' then raise exception 'NAME' using errcode='P0001'; end if;
  if exists (select 1 from churros.staff where lower(name) = lower(n) and id <> v.id) then raise exception 'EXISTS' using errcode='P0001'; end if;
  update churros.staff set name = n where id = v.id;
  return public.wc_staff_list(p_token);
end $$;

create or replace function public.wc_del_staff(p_token text, p_id uuid) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); v churros.staff;
begin
  select * into v from churros.staff where id = p_id;
  if v.id is null or v.id = s.id then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if v.role in ('manager','admin') and s.role <> 'admin' then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if v.role = 'admin' and (select count(*) from churros.staff where role = 'admin') < 2 then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  delete from churros.sessions where staff_id = v.id;
  delete from churros.staff where id = v.id;
  return public.wc_staff_list(p_token);
end $$;

-- ---------------------------------------------------------------- stock (manager / owner)
create or replace function public.wc_stock(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  return json_build_object(
    'items', coalesce((select json_agg(json_build_object('id',i.id,'name',i.name,'unit',i.unit,'sauce',(i.name ilike 'Dip %' and churros.sauce_ok(substr(i.name,5))) or (i.name ilike 'Soser %' and churros.sauce_ok(substr(i.name,7))),'qty',i.qty,'min',i.min_qty,'low',i.qty <= i.min_qty,
        'uses', coalesce((select json_agg(json_build_object('p',p.name,'q',r.qty) order by p.name) from churros.recipes r join churros.products p on p.id=r.product_id where r.item_id=i.id), '[]'::json))
      order by (i.qty <= i.min_qty) desc, i.name) from churros.stock_items i where i.active), '[]'::json),
    'products', coalesce((select json_agg(json_build_object('id',p.id,'name',p.name,'sauces',p.sauces,
        'recipe', coalesce((select json_agg(json_build_object('item',r.item_id,'q',r.qty)) from churros.recipes r join churros.stock_items i on i.id=r.item_id and i.active where r.product_id=p.id), '[]'::json))
      order by p.id) from churros.products p where p.active and p.price is not null), '[]'::json),
    'moves', coalesce((select json_agg(z) from (select json_build_object('d',to_char(m.created_at at time zone 'Europe/Belgrade','DD.MM HH24:MI'),'item',i.name,'unit',i.unit,
        'kind',m.kind,'delta',m.delta,'after',m.qty_after,'note',m.note,'by',st.name,'sale',m.sale_id) z
      from churros.stock_moves m join churros.stock_items i on i.id=m.item_id left join churros.staff st on st.id=m.staff_id
      order by m.created_at desc, m.id desc limit 40) y), '[]'::json));
end $$;

create or replace function public.wc_stock_save(p_token text, p_id bigint, p_name text, p_unit text, p_min numeric) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  if coalesce(trim(p_name),'') = '' or length(p_name) > 60 then raise exception 'NAME' using errcode='P0001'; end if;
  if p_unit not in ('copë','kg','g','l','ml','pako') or coalesce(p_min,0) < 0 then raise exception 'INPUT' using errcode='P0001'; end if;
  if exists (select 1 from churros.stock_items where active and lower(name)=lower(trim(p_name)) and id is distinct from p_id) then raise exception 'EXISTS' using errcode='P0001'; end if;
  if p_id is null then insert into churros.stock_items(name,unit,min_qty) values (trim(p_name), p_unit, coalesce(p_min,0));
  else update churros.stock_items set name=trim(p_name), unit=p_unit, min_qty=coalesce(p_min,0) where id=p_id and active;
    if not found then raise exception 'INPUT' using errcode='P0001'; end if; end if;
  return public.wc_stock(p_token);
end $$;

create or replace function public.wc_stock_move(p_token text, p_item bigint, p_kind text, p_qty numeric, p_note text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); i churros.stock_items; d numeric;
begin
  select * into i from churros.stock_items where id=p_item and active for update;
  if i.id is null or p_kind not in ('in','out','count') or p_qty is null or p_qty < 0 or p_qty > 1000000 or length(coalesce(p_note,'')) > 120 then raise exception 'INPUT' using errcode='P0001'; end if;
  if p_kind <> 'count' and p_qty = 0 then raise exception 'INPUT' using errcode='P0001'; end if;
  d := case p_kind when 'in' then p_qty when 'out' then -p_qty else p_qty - i.qty end;
  update churros.stock_items set qty = qty + d where id=i.id;
  insert into churros.stock_moves(item_id,kind,delta,qty_after,note,staff_id) values (i.id,p_kind,d,i.qty+d,nullif(trim(coalesce(p_note,'')),''),s.id);
  return public.wc_stock(p_token);
end $$;

create or replace function public.wc_stock_del(p_token text, p_id bigint) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  update churros.stock_items set active=false where id=p_id;
  delete from churros.recipes where item_id=p_id;
  return public.wc_stock(p_token);
end $$;

-- What one piece of a product uses from stock. p_items: [{"item":1,"q":0.15}, ...]; an empty list clears it.
create or replace function public.wc_recipe_set(p_token text, p_product int, p_items json) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); x record;
begin
  if not exists (select 1 from churros.products where id=p_product) then raise exception 'INPUT' using errcode='P0001'; end if;
  delete from churros.recipes where product_id=p_product;
  for x in select (e->>'item')::bigint item, (e->>'q')::numeric q from json_array_elements(coalesce(p_items,'[]'::json)) e loop
    if x.q is null or x.q <= 0 then continue; end if;
    if x.q > 10000 or not exists (select 1 from churros.stock_items where id=x.item and active) then raise exception 'INPUT' using errcode='P0001'; end if;
    insert into churros.recipes(product_id,item_id,qty) values (p_product,x.item,x.q);
  end loop;
  return public.wc_stock(p_token);
end $$;

-- Which products use one stock item, and how much per piece sold. p_items: [{"product":1,"q":5}, ...]; empty clears it.
create or replace function public.wc_recipe_item_set(p_token text, p_item bigint, p_items json) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); x record;
begin
  if not exists (select 1 from churros.stock_items where id=p_item and active) then raise exception 'INPUT' using errcode='P0001'; end if;
  delete from churros.recipes where item_id=p_item;
  for x in select (e->>'product')::int pid, (e->>'q')::numeric q from json_array_elements(coalesce(p_items,'[]'::json)) e loop
    if x.q is null or x.q <= 0 then continue; end if;
    if x.q > 10000 or not exists (select 1 from churros.products where id=x.pid) then raise exception 'INPUT' using errcode='P0001'; end if;
    insert into churros.recipes(product_id,item_id,qty) values (x.pid,p_item,x.q);
  end loop;
  return public.wc_stock(p_token);
end $$;

-- v12: stock as the shop keeps it. Runs once per database (meta 'stock_v12'), so later edits in the app are never overwritten.
--  * Churros: ONE pool in pieces, taken by every kind of churros. Older 'Mini churros' / 'Uno churros' items are merged into it.
--  * Sosera (sauces) and the packaging: cups 8/7/5 oz, Party box, Standard, sauce, Twist and Uno boxes. Coffee is not stocked.
do $$
declare pool bigint; it record; r record; n bigint;
begin
  if exists (select 1 from churros.meta where k = 'stock_v12') then return; end if;
  select id into pool from churros.stock_items where active and lower(name) = 'churros';
  if pool is null then
    select id into pool from churros.stock_items where active and lower(name) = 'mini churros';
    if pool is not null then update churros.stock_items set name = 'Churros' where id = pool;
    else
      insert into churros.stock_items(name, unit, min_qty) values ('Churros', 'copë', 50) returning id into pool;
      insert into churros.recipes(product_id, item_id, qty)
        select v.p, pool, v.q from (values (1,5),(2,10),(6,25),(39,6),(7,40),(20,1),(3,5),(4,15),(5,20),(21,1),(22,1),(23,1),(24,1),(25,1),(26,1)) v(p,q)
        where exists (select 1 from churros.products where id = v.p) on conflict do nothing;
    end if;
  end if;
  for it in select * from churros.stock_items where active and id <> pool and lower(name) in ('mini churros','uno churros') loop
    insert into churros.recipes(product_id, item_id, qty) select product_id, pool, qty from churros.recipes where item_id = it.id on conflict do nothing;
    if it.qty <> 0 then
      update churros.stock_items set qty = qty + it.qty where id = pool;
      insert into churros.stock_moves(item_id, kind, delta, qty_after, note) select pool, 'in', it.qty, qty, 'Bashkuar nga ' || it.name from churros.stock_items where id = pool;
    end if;
    delete from churros.recipes where item_id = it.id;
    update churros.stock_items set active = false where id = it.id;
  end loop;
  for r in select * from (values
      ('Sosera',            '[[1,1],[2,2],[6,4],[39,4],[40,4],[7,4]]'),
      ('Kutia e soserave',  '[[1,1],[2,2],[6,4],[39,4],[40,4],[7,4]]'),
      ('Kuti Party Box',    '[[6,1],[39,1],[40,1],[7,1]]'),
      ('Kuti Standard',     '[[1,1]]'),
      ('Kutia e Twist',     '[[20,1]]'),
      ('Kutia Uno',         '[[21,1],[22,1],[23,1],[24,1],[25,1],[26,1]]'),
      ('Gota 8 oz', '[]'), ('Gota 7 oz', '[]'), ('Gota 5 oz', '[]')) v(nm, links) loop
    if not exists (select 1 from churros.stock_items where active and lower(name) = lower(r.nm)) then
      insert into churros.stock_items(name, unit, min_qty) values (r.nm, 'copë', 20) returning id into n;
      insert into churros.recipes(product_id, item_id, qty)
        select (l->>0)::int, n, (l->>1)::numeric from json_array_elements(r.links::json) l
        where exists (select 1 from churros.products where id = (l->>0)::int) on conflict do nothing;
    end if;
  end loop;
  delete from churros.recipes where product_id in (27, 28, 29, 30, 31);
  insert into churros.meta(k, v) values ('stock_v12', '1');
end $$;

-- v13: one stock item per sauce flavour ('Soser <flavour>'); each dip takes one piece of its sauce. Once per database.
do $$
declare r record; n bigint;
begin
  if exists (select 1 from churros.meta where k = 'stock_v13') then return; end if;
  for r in select * from (values ('Caramel',37),('Blueberry',33),('Nutella',36),('Lotus',42),('Raspberry',32),('Pistachio',38),('Hazelnut',34),('White Choco',43)) v(f,dip) loop
    select id into n from churros.stock_items where active and lower(name) = lower('Soser ' || r.f);
    if n is null then insert into churros.stock_items(name, unit, min_qty) values ('Soser ' || r.f, 'copë', 20) returning id into n; end if;
    insert into churros.recipes(product_id, item_id, qty) select r.dip, n, 1 where exists (select 1 from churros.products where id = r.dip) on conflict do nothing;
  end loop;
  insert into churros.meta(k, v) values ('stock_v13', '1');
end $$;

-- v14: the sauces are stocked per flavour (taken by the customer's pick), so the one 'Sosera' total item goes. Once per database.
do $$
begin
  if exists (select 1 from churros.meta where k = 'stock_v14') then return; end if;
  delete from churros.recipes where item_id in (select id from churros.stock_items where active and lower(name) = 'sosera');
  update churros.stock_items set active = false where active and lower(name) = 'sosera';
  insert into churros.meta(k, v) values ('stock_v14', '1');
end $$;

-- v15: "sos" means dip: the flavour stock items are named 'Dip <flavour>'. Once per database.
do $$
begin
  if exists (select 1 from churros.meta where k = 'stock_v15') then return; end if;
  update churros.stock_items si set name = 'Dip ' || substr(si.name, 7)
   where si.active and si.name ilike 'Soser %' and churros.sauce_ok(substr(si.name, 7))
     and not exists (select 1 from churros.stock_items x where x.active and lower(x.name) = lower('Dip ' || substr(si.name, 7)));
  update churros.stock_items set name = 'Kutia e dip-eve' where active and lower(name) = 'kutia e soserave'
     and not exists (select 1 from churros.stock_items x where x.active and lower(x.name) = 'kutia e dip-eve');
  insert into churros.meta(k, v) values ('stock_v15', '1');
end $$;

-- ---------------------------------------------------------------- shifts
create or replace function churros.shift_json(p_id bigint) returns json language sql stable as $$
  with x as (select * from churros.sales where shift_id = p_id),
       m as (select coalesce(sum(amount) filter (where kind='in'),0) cin, coalesce(sum(amount) filter (where kind='out'),0) cout from churros.cash_moves where shift_id = p_id)
  select json_build_object('id', h.id, 'staff', st.name, 'staffId', h.staff_id,
    'opened', to_char(h.opened_at at time zone 'Europe/Belgrade','DD.MM HH24:MI'), 'closed', to_char(h.closed_at at time zone 'Europe/Belgrade','DD.MM HH24:MI'),
    'closedBy', cb.name, 'zNo', h.z_no, 'zDone', h.z_done_at is not null, 'openCash', h.open_cash, 'counted', h.counted_cash, 'note', h.note, 'endOfDay', h.end_of_day,
    'count', (select count(*) from x where voided_at is null and pay <> 'owner'),
    'voided', (select count(*) from x where voided_at is not null),
    'total', (select coalesce(sum(total),0) from x where voided_at is null and pay <> 'owner'),
    'discount', (select coalesce(sum(discount),0) from x where voided_at is null and pay <> 'owner'),
    'pays', (select json_build_object('card', coalesce(sum(total) filter (where pay='card'),0), 'wolt', coalesce(sum(total) filter (where pay='wolt'),0),
             'cash', coalesce(sum(total) filter (where pay='cash'),0), 'kitchen', coalesce(sum(total) filter (where pay='kitchen'),0),
             'owner', coalesce(sum(total) filter (where pay='owner'),0), 'ownerN', count(*) filter (where pay='owner'))
             from x where voided_at is null),
    'cashIn', m.cin, 'cashOut', m.cout,
    'moves', coalesce((select json_agg(json_build_object('k', c.kind, 'a', c.amount, 'n', c.note, 'by', cs.name, 't', to_char(c.created_at at time zone 'Europe/Belgrade','HH24:MI')) order by c.id)
             from churros.cash_moves c left join churros.staff cs on cs.id = c.staff_id where c.shift_id = h.id), '[]'::json),
    'expected', h.open_cash + m.cin - m.cout + (select coalesce(sum(total),0) from x where voided_at is null and pay = 'cash'),
    'fiscalPending', (select count(*) from x where voided_at is null and fiscal_status not in ('done','none')))
  from churros.shifts h cross join m left join churros.staff st on st.id = h.staff_id left join churros.staff cb on cb.id = h.closed_by where h.id = p_id $$;

-- The open shift (if any) and what this person may do with it.
create or replace function public.wc_shift_current(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token); h churros.shifts;
begin
  select * into h from churros.shifts where closed_at is null;
  return json_build_object('shift', case when h.id is null then null else churros.shift_json(h.id) end,
    'mine', h.id is not null and h.staff_id = s.id,
    'lastCounted', (select counted_cash from churros.shifts where closed_at is not null order by closed_at desc limit 1));
end $$;

create or replace function public.wc_shift_open(p_token text, p_cash numeric) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token);
begin
  if p_cash is null or p_cash < 0 or p_cash > 100000 then raise exception 'INPUT' using errcode='P0001'; end if;
  perform pg_advisory_xact_lock(7172);
  if exists (select 1 from churros.shifts where closed_at is null) then raise exception 'SHIFTOPEN' using errcode='P0001'; end if;
  insert into churros.shifts(staff_id, open_cash) values (s.id, p_cash);
  return public.wc_shift_current(p_token);
end $$;

-- The day in one report: the fiscal part (receipts, Wolt, POS: what the Z report of the fiscal register holds) and every sale.
create or replace function public.wc_day_report(p_token text, p_day date) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token); d date := p_day; t0 timestamptz := churros.bday_start(); lbl text;
begin
  if d is not null and d <> churros.today() and s.role = 'staff' then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if d is null then
    -- the open business day: from the last day close until now (a shop open past midnight stays one day)
    select case when f is null or f = churros.today() then to_char(churros.today(),'DD.MM.YYYY') else to_char(f,'DD.MM')||'–'||to_char(churros.today(),'DD.MM.YYYY') end into lbl
      from (select min((opened_at at time zone 'Europe/Belgrade')::date) f from churros.shifts where opened_at > t0) z;
  else lbl := to_char(d,'DD.MM.YYYY'); end if;
  return (with x as (select * from churros.sales where case when d is null then created_at > t0 else (created_at at time zone 'Europe/Belgrade')::date = d end)
    select json_build_object('day', lbl, 'now', to_char(now() at time zone 'Europe/Belgrade','DD.MM.YYYY HH24:MI'),
      'pays', (select json_build_object(
          'card', json_build_object('t', coalesce(sum(total) filter (where pay='card'),0), 'n', count(*) filter (where pay='card')),
          'wolt', json_build_object('t', coalesce(sum(total) filter (where pay='wolt'),0), 'n', count(*) filter (where pay='wolt')),
          'cash', json_build_object('t', coalesce(sum(total) filter (where pay='cash'),0), 'n', count(*) filter (where pay='cash')),
          'kitchen', json_build_object('t', coalesce(sum(total) filter (where pay='kitchen'),0), 'n', count(*) filter (where pay='kitchen')),
          'owner', json_build_object('t', coalesce(sum(total) filter (where pay='owner'),0), 'n', count(*) filter (where pay='owner')))
        from x where voided_at is null),
      'count', (select count(*) from x where voided_at is null and pay <> 'owner'),
      'total', (select coalesce(sum(total),0) from x where voided_at is null and pay <> 'owner'),
      'discount', (select coalesce(sum(discount),0) from x where voided_at is null and pay <> 'owner'),
      'voided', (select count(*) from x where voided_at is not null),
      'orders', (select count(*) from x),
      'cashIn', (select coalesce(sum(c.amount),0) from churros.cash_moves c join churros.shifts h on h.id = c.shift_id where c.kind = 'in' and case when d is null then h.opened_at > t0 else (h.opened_at at time zone 'Europe/Belgrade')::date = d end),
      'cashOut', (select coalesce(sum(c.amount),0) from churros.cash_moves c join churros.shifts h on h.id = c.shift_id where c.kind = 'out' and case when d is null then h.opened_at > t0 else (h.opened_at at time zone 'Europe/Belgrade')::date = d end),
      'items', coalesce((select json_agg(json_build_object('n', n, 'q', q) order by q desc, n) from
          (select i.name n, sum(i.qty)::int q from churros.sale_items i join x on x.id = i.sale_id where x.voided_at is null and x.pay <> 'owner' group by i.name) z), '[]'::json),
      'ownerItems', coalesce((select json_agg(json_build_object('n', n, 'q', q, 'by', b) order by b, n) from
          (select i.name n, sum(i.qty)::int q, coalesce(x.owner_name,'') b from churros.sale_items i
             join (select x.*, case when ow.role = 'admin' and lower(ow.name) = 'admin' then 'Pronari' else ow.name end owner_name from x left join churros.staff ow on ow.id = x.owner_id) x on x.id = i.sale_id
            where x.voided_at is null and x.pay = 'owner' group by i.name, x.owner_name) z), '[]'::json),
      'shifts', coalesce((select json_agg(churros.shift_json(id) order by opened_at) from churros.shifts
          where case when d is null then opened_at > t0 or closed_at is null else (opened_at at time zone 'Europe/Belgrade')::date = d end), '[]'::json)));
end $$;

-- Close the open shift: one's own, or anyone's for a manager / the owner. p_end closes the day, and needs the Z report
-- printed from the fiscal register and the day report printed on the thermal printer.
drop function if exists public.wc_shift_close(text, numeric, text, boolean);
create or replace function public.wc_shift_close(p_token text, p_counted numeric, p_note text, p_end boolean, p_zdone boolean, p_zno text, p_report boolean) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); h churros.shifts;
begin
  if coalesce(p_end,false) and not (coalesce(p_zdone,false) and coalesce(p_report,false)) then raise exception 'ZREPORT' using errcode='P0001'; end if;
  if length(coalesce(p_zno,'')) > 40 then raise exception 'INPUT' using errcode='P0001'; end if;
  select * into h from churros.shifts where closed_at is null for update;
  if h.id is null then raise exception 'NOSHIFT' using errcode='P0001'; end if;
  if h.staff_id is distinct from s.id and s.role not in ('admin','manager') then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  if p_counted is null or p_counted < 0 or p_counted > 100000 or length(coalesce(p_note,'')) > 200 then raise exception 'INPUT' using errcode='P0001'; end if;
  update churros.shifts set closed_at = now(), closed_by = s.id, counted_cash = p_counted, note = nullif(trim(coalesce(p_note,'')),''),
    end_of_day = coalesce(p_end,false),
    z_no = case when p_end then nullif(trim(coalesce(p_zno,'')),'') end, z_done_at = case when p_end then now() end, day_report_at = case when p_end then now() end,
    expected_cash = (churros.shift_json(h.id)->>'expected')::numeric where id = h.id;
  return churros.shift_json(h.id);
end $$;

create or replace function public.wc_shifts(p_token text, p_day date) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); d date := coalesce(p_day, churros.today());
begin
  return coalesce((select json_agg(churros.shift_json(id) order by opened_at desc) from churros.shifts
    where (opened_at at time zone 'Europe/Belgrade')::date = d or (closed_at is null)), '[]'::json);
end $$;

-- ---------------------------------------------------------------- v19: owner consumption, cash in/out, the shift's sales
-- v20: the owner's QR code. An owner or manager opens "Kodi im" in /admin on their phone; the till scans it and the bill is 0 €.
-- The code changes by itself (valid 5 minutes) and works once, so a photo of it cannot be used again.
drop function if exists public.wc_owners(text);
drop function if exists public.wc_owner_take(text, uuid, text, json, text);
create table if not exists churros.owner_codes(
  code text primary key, staff_id uuid not null references churros.staff on delete cascade,
  created_at timestamptz not null default now(), expires_at timestamptz not null,
  used_at timestamptz, sale_id bigint references churros.sales on delete set null);
create index if not exists owner_codes_staff on churros.owner_codes(staff_id, created_at desc);

-- The owner's current code (a new one when it is used or about to expire). p_old: the code the phone shows; if it was used, the order comes back.
create or replace function public.wc_owner_qr(p_token text, p_old text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); c churros.owner_codes; o churros.owner_codes;
begin
  delete from churros.owner_codes where expires_at < now() - interval '2 days';
  if p_old is not null then select * into o from churros.owner_codes where code = lower(trim(p_old)) and staff_id = s.id; end if;
  select * into c from churros.owner_codes where staff_id = s.id and used_at is null and expires_at > now() + interval '90 seconds' order by created_at desc limit 1;
  if c.code is null then
    insert into churros.owner_codes(code, staff_id, expires_at) values (encode(gen_random_bytes(8),'hex'), s.id, now() + interval '5 minutes') returning * into c;
  end if;
  return json_build_object('qr', 'WONDER-O:' || c.code, 'code', c.code,
    'exp', (extract(epoch from c.expires_at)*1000)::bigint, 'now', (extract(epoch from now())*1000)::bigint,
    'name', case when s.role = 'admin' and lower(s.name) = 'admin' then 'Pronari' else s.name end,
    'used', case when o.used_at is not null and o.sale_id is not null then churros.sale_json(o.sale_id) end);
end $$;

create or replace function churros.owner_code_check(p_code text) returns churros.owner_codes language plpgsql as $$
declare m text[]; c churros.owner_codes;
begin
  m := regexp_match(trim(coalesce(p_code,'')), '^WONDER-O:([0-9a-f]{16})$', 'i');
  if m is null then raise exception 'OCODE' using errcode='P0001'; end if;
  select * into c from churros.owner_codes where code = lower(m[1]) for update;
  if c.code is null or not exists (select 1 from churros.staff where id = c.staff_id and role in ('admin','manager')) then raise exception 'OCODE' using errcode='P0001'; end if;
  if c.used_at is not null then raise exception 'OUSED' using errcode='P0001'; end if;
  if c.expires_at <= now() then raise exception 'OEXPIRED' using errcode='P0001'; end if;
  return c;
end $$;

-- The till scanned an owner's code: whose it is.
create or replace function public.wc_owner_peek(p_token text, p_code text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); c churros.owner_codes := churros.owner_code_check(p_code); o churros.staff;
begin
  select * into o from churros.staff where id = c.staff_id;
  return json_build_object('name', case when o.role = 'admin' and lower(o.name) = 'admin' then 'Pronari' else o.name end,
    'exp', (extract(epoch from c.expires_at)*1000)::bigint);
end $$;

-- The bill for an owner: 0 € to pay. Recorded at the till like a sale (order number, stock) with the products' value,
-- but not revenue, not fiscal, without points. The code is used up.
create or replace function public.wc_owner_take(p_token text, p_code text, p_items json, p_note text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); c churros.owner_codes; r json; sid bigint;
begin
  if length(coalesce(p_note,'')) > 200 then raise exception 'INPUT' using errcode='P0001'; end if;
  c := churros.owner_code_check(p_code);
  perform set_config('wc.owner_ok', '1', true);
  r := public.wc_sale_create(p_token, null, p_items, '[]'::json, 'owner', null, null);
  perform set_config('wc.owner_ok', '', true);
  sid := (r->'sale'->>'id')::bigint;
  update churros.sales set owner_id = c.staff_id, note = nullif(trim(coalesce(p_note,'')),''), fiscal_status = 'none' where id = sid;
  update churros.owner_codes set used_at = now(), sale_id = sid where code = c.code;
  return churros.sale_json(sid);
end $$;

-- What the owners took in a period (default: this month): by person, by product, every entry.
create or replace function public.wc_owner_use(p_token text, p_from date, p_to date) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); f date := coalesce(p_from, date_trunc('month', churros.today())::date); t date := coalesce(p_to, churros.today());
begin
  if t < f or t - f > 366 then raise exception 'INPUT' using errcode='P0001'; end if;
  return (with x as (select sl.*, case when ow.role = 'admin' and lower(ow.name) = 'admin' then 'Pronari' else coalesce(ow.name,'—') end who
                     from churros.sales sl left join churros.staff ow on ow.id = sl.owner_id
                     where sl.pay = 'owner' and sl.voided_at is null and (sl.created_at at time zone 'Europe/Belgrade')::date between f and t)
    select json_build_object('from', f, 'to', t,
      'total', (select coalesce(sum(total),0) from x), 'count', (select count(*) from x),
      'people', coalesce((select json_agg(json_build_object('n', who, 'c', c, 't', tt) order by tt desc) from (select who, count(*) c, sum(total) tt from x group by who) z), '[]'::json),
      'items', coalesce((select json_agg(json_build_object('n', n, 'q', q, 't', tt) order by q desc, n) from
          (select i.name n, sum(i.qty)::int q, sum(i.line_total) tt from churros.sale_items i join x on x.id = i.sale_id group by i.name) z), '[]'::json),
      'list', coalesce((select json_agg(churros.sale_json(id) order by created_at desc) from (select id, created_at from x order by created_at desc limit 300) z), '[]'::json),
      'voided', (select count(*) from churros.sales where pay = 'owner' and voided_at is not null and (created_at at time zone 'Europe/Belgrade')::date between f and t)));
end $$;

-- The open shift's sales, for the person at the till: reprint a ticket, mark a sale as fiscal.
create or replace function public.wc_shift_sales(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token); h churros.shifts;
begin
  select * into h from churros.shifts where closed_at is null;
  if h.id is null then return '[]'::json; end if;
  if h.staff_id is distinct from s.id and s.role = 'staff' then raise exception 'FORBIDDEN' using errcode='P0001'; end if;
  return coalesce((select json_agg(churros.sale_json(id) order by created_at desc) from churros.sales where shift_id = h.id), '[]'::json);
end $$;

-- Cash put into or taken out of the drawer during a shift (change from the bank, paying a supplier, to the safe), with a reason.
create or replace function public.wc_cash_move(p_token text, p_kind text, p_amount numeric, p_note text) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token); h churros.shifts;
begin
  if p_kind not in ('in','out') or p_amount is null or p_amount <= 0 or p_amount > 100000 then raise exception 'INPUT' using errcode='P0001'; end if;
  if length(trim(coalesce(p_note,''))) < 3 or length(p_note) > 200 then raise exception 'REASON' using errcode='P0001'; end if;
  select * into h from churros.shifts where closed_at is null for update;
  if h.id is null then raise exception 'NOSHIFT' using errcode='P0001'; end if;
  if h.staff_id is distinct from s.id and s.role = 'staff' then raise exception 'SHIFTOTHER' using errcode='P0001'; end if;
  insert into churros.cash_moves(shift_id, staff_id, kind, amount, note) values (h.id, s.id, p_kind, round(p_amount, 2), trim(p_note));
  return public.wc_shift_current(p_token);
end $$;

-- v19 stock: the Mini Churros Cup takes one 8 oz cup, if it has no cup yet. Once per database.
do $$
declare g bigint;
begin
  if exists (select 1 from churros.meta where k = 'stock_v19') then return; end if;
  select id into g from churros.stock_items where active and lower(name) = 'gota 8 oz';
  if g is not null and exists (select 1 from churros.products where id = 4)
     and not exists (select 1 from churros.recipes r join churros.stock_items si on si.id = r.item_id where r.product_id = 4 and si.name ilike 'gota%') then
    insert into churros.recipes(product_id, item_id, qty) values (4, g, 1);
  end if;
  insert into churros.meta(k, v) values ('stock_v19', '1');
end $$;

-- Owner / manager: replace a customer's permanent discounts. p_items: [{"id":28,"pct":30}, ...]; [] removes them all.
create or replace function public.wc_cust_disc_set(p_token text, p_customer uuid, p_items json) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); x record;
begin
  if not exists (select 1 from churros.customers where id = p_customer) then raise exception 'NOTFOUND' using errcode='P0001'; end if;
  if p_items is null or json_typeof(p_items) <> 'array' or json_array_length(p_items) > 100 then raise exception 'INPUT' using errcode='P0001'; end if;
  delete from churros.cust_discounts where customer_id = p_customer;
  for x in select (e->>'id')::int pid, (e->>'pct')::int pct from json_array_elements(p_items) e loop
    if x.pct is null or x.pct < 1 or x.pct > 100 or not exists (select 1 from churros.products where id = x.pid and price is not null) then raise exception 'PCT' using errcode='P0001'; end if;
    insert into churros.cust_discounts(customer_id, product_id, pct, set_by) values (p_customer, x.pid, x.pct, s.id)
      on conflict (customer_id, product_id) do update set pct = excluded.pct, set_by = excluded.set_by, set_at = now();
  end loop;
  return public.wc_customer(p_token, p_customer);
end $$;

-- Customer: notifications (newest first) and "seen".
create or replace function public.wc_notes(p_token text) returns json language plpgsql stable as $$
declare cid uuid := churros.cust(p_token); seen timestamptz;
begin
  select coalesce(notes_seen, created_at - interval '1 second') into seen from churros.customers where id = cid;
  return coalesce((select json_agg(json_build_object('k', k, 't', (extract(epoch from at)*1000)::bigint, 'title', title, 'body', body, 'new', at > seen) order by at desc)
    from (select * from churros.notes_rows(cid) order by at desc limit 40) z), '[]'::json);
end $$;
create or replace function public.wc_notes_seen(p_token text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin update churros.customers set notes_seen = now() where id = cid; return json_build_object('ok', true); end $$;
-- Customer: this phone wants push notifications (or not any more). One phone belongs to the customer last signed in on it.
create or replace function public.wc_push_sub(p_token text, p_endpoint text, p_p256dh text, p_auth text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin
  if coalesce(p_endpoint,'') !~ '^https://' or length(p_endpoint) > 1000 or coalesce(p_p256dh,'') !~ '^[A-Za-z0-9_-]{40,200}$' or coalesce(p_auth,'') !~ '^[A-Za-z0-9_-]{10,100}$' then
    raise exception 'INPUT' using errcode='P0001'; end if;
  insert into churros.push_subs(endpoint, customer_id, p256dh, auth) values (p_endpoint, cid, p_p256dh, p_auth)
    on conflict (endpoint) do update set customer_id = excluded.customer_id, p256dh = excluded.p256dh, auth = excluded.auth, created_at = now();
  return json_build_object('ok', true);
end $$;
create or replace function public.wc_push_unsub(p_token text, p_endpoint text) returns json language plpgsql as $$
declare cid uuid := churros.cust(p_token);
begin delete from churros.push_subs where endpoint = p_endpoint and customer_id = cid; return json_build_object('ok', true); end $$;

-- Owner / manager: the welcome offer, welcome gift and birthday gift, and how they did (last 30 days).
create or replace function public.wc_mkt_get(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true);
begin
  return json_build_object('cfg', churros.mkt(),
    'stats', json_build_object(
      'newCustomers', (select count(*) from churros.customers where created_at > now() - interval '30 days'),
      'offerUsed', (select count(*) from churros.offers where used_at > now() - interval '30 days'),
      'offerOpen', (select count(*) from churros.offers where used_at is null and (valid_until is null or valid_until > now())),
      'giftUsed', (select count(*) from churros.vouchers where kind = 'welcome' and used_at > now() - interval '30 days'),
      'bdayUsed', (select count(*) from churros.vouchers where kind = 'bday' and used_at > now() - interval '30 days')));
end $$;
create or replace function public.wc_mkt_set(p_token text, p_cfg json) returns json language plpgsql as $$
declare s churros.staff := churros.staff_of(p_token, true); c jsonb := p_cfg::jsonb; o jsonb; g jsonb; b jsonb;
begin
  o := c->'welcomeOffer'; g := c->'welcomeGift'; b := c->'bdayGift';
  if o is null or g is null or b is null then raise exception 'INPUT' using errcode='P0001'; end if;
  if jsonb_typeof(o->'on') <> 'boolean' or jsonb_typeof(g->'on') <> 'boolean' or jsonb_typeof(b->'on') <> 'boolean' then raise exception 'INPUT' using errcode='P0001'; end if;
  if not exists (select 1 from churros.products where id = (o->>'product')::int and price is not null)
     or not exists (select 1 from churros.products where id = (g->>'product')::int and price is not null)
     or not exists (select 1 from churros.products where id = (b->>'product')::int and price is not null) then raise exception 'INPUT' using errcode='P0001'; end if;
  if o->>'kind' not in ('eur','pct') then raise exception 'INPUT' using errcode='P0001'; end if;
  if o->>'kind' = 'pct' and ((o->>'value')::numeric <> round((o->>'value')::numeric) or (o->>'value')::int not between 1 and 100) then raise exception 'PCT' using errcode='P0001'; end if;
  if o->>'kind' = 'eur' and ((o->>'value')::numeric <= 0 or (o->>'value')::numeric > 50) then raise exception 'AMOUNT' using errcode='P0001'; end if;
  if (o->>'days')::int not between 0 and 365 or (o->>'secs')::int not between 15 and 600 then raise exception 'INPUT' using errcode='P0001'; end if;
  insert into churros.meta(k, v) values ('mkt', jsonb_build_object(
      'welcomeGift', jsonb_build_object('on', (g->>'on')::boolean, 'product', (g->>'product')::int),
      'welcomeOffer', jsonb_build_object('on', (o->>'on')::boolean, 'product', (o->>'product')::int, 'kind', o->>'kind', 'value', case when o->>'kind' = 'pct' then to_jsonb((o->>'value')::numeric::int) else to_jsonb(round((o->>'value')::numeric, 2)) end, 'days', (o->>'days')::int, 'secs', (o->>'secs')::int),
      'bdayGift', jsonb_build_object('on', (b->>'on')::boolean, 'product', (b->>'product')::int))::text)
    on conflict (k) do update set v = excluded.v;
  return public.wc_mkt_get(p_token);
end $$;

-- Owner / manager: this week's advice from the shop's own numbers (last 28 days), each with an offer ready to send.
create or replace function public.wc_advice(p_token text) returns json language plpgsql stable as $$
declare s churros.staff := churros.staff_of(p_token, true); out jsonb := '[]'::jsonb; d0 date := churros.today();
  n int; tot numeric; h record; best record; slow record; x record; ids uuid[]; avgh numeric; coffee int[] := array[27,28,29,30,31];
  cshare numeric; topn text; topp numeric; wk numeric; we numeric;
begin
  select count(*), coalesce(sum(total),0) into n, tot from churros.tickets where created_at > now() - interval '28 days';
  -- 1) the quietest hours: a happy hour on drinks
  select avg(v) into avgh from (select extract(hour from created_at at time zone 'Europe/Belgrade') hh, sum(total) v from churros.tickets
     where created_at > now() - interval '28 days' group by 1) z;
  -- only hours when the shop sells (open hours), two in a row
  select hh, v into slow from (select hh, v, v + case when lead(hh) over (order by hh) = hh + 1 then lead(v) over (order by hh) else 1e9 end v2 from
     (select extract(hour from created_at at time zone 'Europe/Belgrade')::int hh, sum(total) v from churros.tickets
       where created_at > now() - interval '28 days' group by 1) a) b order by v2, hh limit 1;
  if n >= 10 and slow.hh is not null and coalesce(avgh,0) > 0 and slow.v < avgh * 0.8
     and (select count(distinct extract(hour from created_at at time zone 'Europe/Belgrade')) from churros.tickets where created_at > now() - interval '28 days') >= 4 then
    out := out || jsonb_build_object('id','happy','icon','⏰','title','Happy hour në orët më të qeta',
      'why', 'Ora ' || lpad(slow.hh::text,2,'0') || ':00–' || lpad((slow.hh+2)::text,2,'0') || ':00 sjell më pak shitje (' || to_char(slow.v,'FM9990.00') || ' € në 4 javë, mesatarja për orë ' || to_char(avgh,'FM9990.00') || ' €).',
      'action', '−20% në kafe dhe pije të nxehta, e hënë–e premte, ' || lpad(slow.hh::text,2,'0') || ':00–' || lpad((slow.hh+2)::text,2,'0') || ':00, për të gjithë.',
      'draft', jsonb_build_object('kind','pct','pct',20,'title','Happy hour: −20% kafe','desc','Çdo ditë pune ' || lpad(slow.hh::text,2,'0') || ':00–' || lpad((slow.hh+2)::text,2,'0') || ':00',
        'products', to_jsonb(coffee), 'days', '[1,2,3,4,5]'::jsonb, 'hfrom', slow.hh::int, 'hto', least(24, slow.hh::int + 2), 'until', to_char(d0 + 28,'YYYY-MM-DD')));
  end if;
  -- 2) customers who stopped coming: bring them back
  select array_agg(id), count(*) into ids, n from (select c.id from churros.customers c join churros.orders o on o.customer_id = c.id and o.undone_at is null
     group by c.id having max(o.created_at) between now() - interval '120 days' and now() - interval '21 days' limit 1000) z;
  if n > 0 then
    out := out || jsonb_build_object('id','winback','icon','💌','title','Ktheji klientët që s''kanë ardhur',
      'why', n || ' klientë kanë blerë më parë, por jo në 3 javët e fundit.',
      'action', '1.50 € zbritje vetëm për ta, e vlefshme 7 ditë, me njoftim në telefon.',
      'draft', jsonb_build_object('kind','eur','amount',1.5,'title','Na ke munguar! 1.50 € zbritje','desc','Vetëm për ty, këtë javë','until', to_char(d0 + 7,'YYYY-MM-DD'),
        'customers', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'surname',c.surname,'email',c.email)),'[]'::jsonb) from churros.customers c where c.id = any(ids))));
  end if;
  -- 3) registered but never bought: a first-purchase push
  select array_agg(id), count(*) into ids, n from (select c.id from churros.customers c where c.created_at < now() - interval '2 days'
     and not exists (select 1 from churros.orders o where o.customer_id = c.id and o.undone_at is null) limit 1000) z;
  if n > 0 then
    out := out || jsonb_build_object('id','first','icon','🌱','title','Blerja e parë për klientët e rinj',
      'why', n || ' klientë kanë hapur llogari, por ende s''kanë blerë.',
      'action', '−20% në blerjen e parë, vetëm për ta, 10 ditë.',
      'draft', jsonb_build_object('kind','pct','pct',20,'title','−20% në blerjen tënde të parë','desc','Të presim në Wonder Churros','until', to_char(d0 + 10,'YYYY-MM-DD'),
        'customers', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'surname',c.surname,'email',c.email)),'[]'::jsonb) from churros.customers c where c.id = any(ids))));
  end if;
  -- 4) best seller + a drink: a combo that raises the bill
  select p.name, p.price into topn, topp from churros.lines l join churros.products p on p.id = l.product_id
   where l.created_at > now() - interval '28 days' and not (l.product_id = any(coffee)) and p.price is not null group by p.name, p.price order by sum(l.qty) desc limit 1;
  select coalesce(sum(qty) filter (where product_id = any(coffee)),0)::numeric / nullif(sum(qty),0) into cshare from churros.lines where created_at > now() - interval '28 days';
  if topn is not null and coalesce(cshare,0) < 0.35 then
    out := out || jsonb_build_object('id','combo','icon','☕','title','Kombo: ' || topn || ' + kafe',
      'why', 'Produkti më i shitur është ' || topn || '; kafet janë vetëm ' || round(coalesce(cshare,0)*100) || '% e produkteve të shitura.',
      'action', '−50% në kafe kur porosia është të paktën ' || to_char(topp,'FM990.00') || ' €. Rrit faturën mesatare.',
      'draft', jsonb_build_object('kind','pct','pct',50,'title','Kafe me gjysmë çmimi me churros-in tënd','desc','Me çdo porosi nga ' || to_char(topp,'FM990.00') || ' €',
        'products', to_jsonb(coffee), 'min', topp, 'until', to_char(d0 + 14,'YYYY-MM-DD')));
  end if;
  -- 5) the strongest days: a family deal on the weekend
  select avg(v) filter (where dw between 1 and 5), avg(v) filter (where dw in (6,7)) into wk, we from
    (select extract(isodow from created_at at time zone 'Europe/Belgrade') dw, (created_at at time zone 'Europe/Belgrade')::date dd, sum(total) v
       from churros.tickets where created_at > now() - interval '28 days' group by 1, 2) z;
  if coalesce(we,0) > coalesce(wk,0) * 1.2 or n < 10 then
    out := out || jsonb_build_object('id','weekend','icon','🎉','title','Fundjava e familjes',
      'why', case when n >= 10 and coalesce(wk,0) > 0 and coalesce(we,0) > wk then 'Fundjava shet ' || round((we/wk - 1)*100) || '% më shumë se ditët e punës: aty janë familjet dhe grupet.' else 'Fundjava sjell grupe dhe familje: koha për kutitë e mëdha.' end,
      'action', '−10% në Party Box, të shtunën dhe të dielën, për të gjithë.',
      'draft', jsonb_build_object('kind','pct','pct',10,'title','Fundjavë: −10% Party Box','desc','Për familjen dhe shoqërinë',
        'products', (select coalesce(jsonb_agg(id),'[6]'::jsonb) from churros.products where id in (6,39,40,7) and price is not null), 'days','[6,7]'::jsonb, 'until', to_char(d0 + 28,'YYYY-MM-DD')));
  end if;
  -- 6) close to a free product: a small push to come back sooner
  select array_agg(distinct pt.customer_id), count(distinct pt.customer_id) into ids, n from churros.points pt join churros.products p on p.id = pt.product_id
   where p.price is not null and pt.pts >= p.price * 9 * 0.7 and pt.pts < p.price * 9;
  if n > 0 then
    out := out || jsonb_build_object('id','near','icon','🎯','title','Afër produktit falas',
      'why', n || ' klientë janë mbi 70% të rrugës deri te produkti falas.',
      'action', '−10% këtë javë vetëm për ta: vijnë më shpejt dhe e marrin dhuratën.',
      'draft', jsonb_build_object('kind','pct','pct',10,'title','Edhe pak dhe e merr falas!','desc','−10% këtë javë','until', to_char(d0 + 7,'YYYY-MM-DD'),
        'customers', (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'surname',c.surname,'email',c.email)),'[]'::jsonb) from churros.customers c where c.id = any(ids))));
  end if;
  -- 7) the season (December–February: hot chocolate; June–August: Summer Box)
  if extract(month from d0) in (12,1,2) then
    out := out || jsonb_build_object('id','season','icon','❄️','title','Dimri: çokolatë e nxehtë',
      'why', 'Në muajt e ftohtë pijet e nxehta shiten më shumë dhe tërheqin klientë në dyqan.',
      'action', 'Hot Choco 0.50 € më lirë me çdo porosi nga 2.50 €, për të gjithë, 2 javë.',
      'draft', jsonb_build_object('kind','eur','amount',0.5,'title','Dimër i ëmbël: Hot Choco me zbritje','desc','Me çdo porosi churros','products','[31]'::jsonb,'min',2.5,'until', to_char(d0 + 14,'YYYY-MM-DD')));
  elsif extract(month from d0) in (6,7,8) then
    out := out || jsonb_build_object('id','season','icon','☀️','title','Vera: Summer Box',
      'why', 'Vera sjell më shumë shëtitës dhe porosi për shoqërinë.',
      'action', '−10% në Summer Box, për të gjithë, 2 javë.',
      'draft', jsonb_build_object('kind','pct','pct',10,'title','Verë: −10% Summer Box','products','[7]'::jsonb,'until', to_char(d0 + 14,'YYYY-MM-DD')));
  end if;
  -- always at least three: a small gift that lifts the order to the bigger box
  if jsonb_array_length(out) < 3 and exists (select 1 from churros.products where id = 2 and price is not null) then
    out := out || jsonb_build_object('id','dip','icon','🍫','title','Dip falas me Churros Large',
      'why', 'Një dhuratë e vogël e çon klientin te produkti më i madh dhe rrit faturën.',
      'action', 'Një dip falas (0.50 €) kur porosia ka të paktën ' || (select to_char(price,'FM990.00') from churros.products where id = 2) || ' €, për të gjithë, 2 javë.',
      'draft', jsonb_build_object('kind','eur','amount',0.5,'title','Dip falas me Churros Large','desc','Zgjidh dip-in që të pëlqen',
        'products', (select coalesce(jsonb_agg(id order by id),'[]'::jsonb) from churros.products where id in (32,33,34,35,36,37,38,42,43) and price is not null),
        'min', (select price from churros.products where id = 2), 'until', to_char(d0 + 14,'YYYY-MM-DD')));
  end if;
  return json_build_object('week', to_char(d0 - (extract(isodow from d0)::int - 1),'DD.MM') || '–' || to_char(d0 - (extract(isodow from d0)::int - 1) + 6,'DD.MM.YYYY'),
    'sales28', tot, 'list', out);
end $$;

insert into churros.meta(k,v) values ('version','25') on conflict (k) do update set v = excluded.v;
