-- Dokan Manager: initial production-oriented schema
-- Run this migration in a fresh Supabase project using the SQL editor or Supabase CLI.
-- Monetary values use NUMERIC, never floating point. Business timestamps use timestamptz.

begin;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists vector with schema extensions;
do $$
declare v_extension_schema text;
begin
  select n.nspname into v_extension_schema
  from pg_extension e join pg_namespace n on n.oid=e.extnamespace
  where e.extname='vector';
  if v_extension_schema is distinct from 'extensions' then
    execute 'alter extension vector set schema extensions';
  end if;
end $$;
grant usage on schema extensions to authenticated;
grant usage on type extensions.vector to authenticated;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.shops (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  logo_path text,
  phone text,
  address text,
  base_currency char(3) not null default 'YER' check (base_currency in ('YER','USD')),
  timezone text not null default 'Asia/Aden',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.shop_members (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('owner','manager','cashier','inventory')),
  permissions jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  invited_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, user_id)
);
create index shop_members_user_idx on public.shop_members(user_id, is_active);

create table public.product_categories (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null,
  parent_id uuid,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, name),
  unique (shop_id, id),
  foreign key (shop_id, parent_id) references public.product_categories(shop_id, id)
);

-- Public product table intentionally has no cost column.
create table public.products (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  sku text,
  idempotency_key uuid,
  name text not null,
  description text,
  category_id uuid,
  brand text,
  sale_price_yer numeric(18,4) not null check (sale_price_yer >= 0),
  low_stock_threshold integer not null default 0 check (low_stock_threshold >= 0),
  is_active boolean not null default true,
  is_archived boolean not null default false,
  created_by uuid not null default auth.uid() references auth.users(id),
  updated_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, id),
  unique (shop_id, sku),
  unique (shop_id, idempotency_key),
  foreign key (shop_id, category_id) references public.product_categories(shop_id, id)
);
create index products_shop_name_idx on public.products(shop_id, name) where not is_archived;
create index products_shop_created_idx on public.products(shop_id, created_at desc);

create table public.product_costs (
  product_id uuid primary key,
  shop_id uuid not null references public.shops(id) on delete cascade,
  average_cost_yer numeric(18,4) not null default 0 check (average_cost_yer >= 0),
  last_purchase_cost_yer numeric(18,4) not null default 0 check (last_purchase_cost_yer >= 0),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now(),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);

create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null,
  storage_path text not null,
  is_primary boolean not null default false,
  sort_order integer not null default 0,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);
create index product_images_product_idx on public.product_images(shop_id, product_id, sort_order);

create table public.product_barcodes (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null,
  barcode text not null,
  created_at timestamptz not null default now(),
  unique (shop_id, barcode),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);
create index product_barcodes_product_idx on public.product_barcodes(shop_id, product_id);

create table public.product_image_embeddings (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null,
  image_id uuid references public.product_images(id) on delete set null,
  model_name text not null,
  embedding extensions.vector(512),
  created_at timestamptz not null default now(),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete cascade
);
create index product_embedding_ivfflat_idx on public.product_image_embeddings using ivfflat (embedding extensions.vector_cosine_ops) with (lists = 100);

create table public.inventory_balances (
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null,
  on_hand integer not null default 0 check (on_hand >= 0),
  damaged_qty integer not null default 0 check (damaged_qty >= 0),
  inspection_qty integer not null default 0 check (inspection_qty >= 0),
  purchased_total bigint not null default 0 check (purchased_total >= 0),
  sold_total bigint not null default 0 check (sold_total >= 0),
  returned_total bigint not null default 0 check (returned_total >= 0),
  low_stock_threshold integer not null default 0 check (low_stock_threshold >= 0),
  updated_at timestamptz not null default now(),
  primary key (shop_id, product_id),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);
create index inventory_low_stock_idx on public.inventory_balances(shop_id, on_hand) where on_hand <= low_stock_threshold;

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null,
  phone text,
  address text,
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, id)
);
create index suppliers_shop_name_idx on public.suppliers(shop_id, name);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  name text not null,
  phone text,
  address text,
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, id)
);
create index customers_shop_name_idx on public.customers(shop_id, name);
create index customers_shop_phone_idx on public.customers(shop_id, phone);

create table public.purchases (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  supplier_id uuid,
  supplier_invoice_number text,
  invoice_number text not null,
  idempotency_key uuid not null,
  status text not null default 'received' check (status in ('received','voided')),
  currency char(3) not null check (currency in ('YER','USD')),
  fx_to_yer numeric(18,6) not null check (fx_to_yer > 0),
  subtotal numeric(18,4) not null default 0 check (subtotal >= 0),
  discount_amount numeric(18,4) not null default 0 check (discount_amount >= 0),
  total_amount numeric(18,4) not null default 0 check (total_amount >= 0),
  paid_amount numeric(18,4) not null default 0 check (paid_amount >= 0),
  balance_due numeric(18,4) not null default 0 check (balance_due >= 0),
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  unique (shop_id, id),
  unique (shop_id, invoice_number),
  unique (shop_id, idempotency_key),
  foreign key (shop_id, supplier_id) references public.suppliers(shop_id, id)
);

create table public.purchase_items (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  purchase_id uuid not null,
  product_id uuid not null,
  quantity integer not null check (quantity > 0),
  unit_cost numeric(18,4) not null check (unit_cost >= 0),
  line_total numeric(18,4) not null check (line_total >= 0),
  unit_cost_yer numeric(18,4) not null check (unit_cost_yer >= 0),
  created_at timestamptz not null default now(),
  foreign key (shop_id, purchase_id) references public.purchases(shop_id, id) on delete restrict,
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);
create index purchase_items_purchase_idx on public.purchase_items(shop_id, purchase_id);


create table public.purchase_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  purchase_id uuid not null,
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  method text not null check (method in ('cash','transfer','other')),
  idempotency_key uuid,
  received_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  unique (shop_id,idempotency_key),
  foreign key (shop_id,purchase_id) references public.purchases(shop_id,id) on delete restrict
);

create table public.supplier_ledger (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  supplier_id uuid not null,
  purchase_id uuid,
  payment_id uuid references public.purchase_payments(id) on delete restrict,
  entry_type text not null check (entry_type in ('purchase_credit','payment_debit','adjustment')),
  debit numeric(18,4) not null default 0 check (debit >= 0),
  credit numeric(18,4) not null default 0 check (credit >= 0),
  currency char(3) not null check (currency in ('YER','USD')),
  description text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  check ((debit = 0) <> (credit = 0) or (debit = 0 and credit = 0)),
  foreign key (shop_id,supplier_id) references public.suppliers(shop_id,id) on delete restrict,
  foreign key (shop_id,purchase_id) references public.purchases(shop_id,id) on delete restrict
);
create index supplier_ledger_idx on public.supplier_ledger(shop_id,supplier_id,created_at desc);

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  invoice_number text not null,
  idempotency_key uuid not null,
  customer_id uuid,
  status text not null default 'completed' check (status in ('completed','voided','partially_returned','returned')),
  currency char(3) not null check (currency in ('YER','USD')),
  fx_to_yer numeric(18,6) not null check (fx_to_yer > 0),
  subtotal numeric(18,4) not null check (subtotal >= 0),
  discount_amount numeric(18,4) not null default 0 check (discount_amount >= 0),
  total_amount numeric(18,4) not null check (total_amount >= 0),
  paid_amount numeric(18,4) not null default 0 check (paid_amount >= 0),
  balance_due numeric(18,4) not null default 0 check (balance_due >= 0),
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references auth.users(id),
  unique (shop_id, id),
  unique (shop_id, invoice_number),
  unique (shop_id, idempotency_key),
  foreign key (shop_id, customer_id) references public.customers(shop_id, id)
);
create index sales_shop_date_idx on public.sales(shop_id, created_at desc) where status <> 'voided';
create index sales_customer_idx on public.sales(shop_id, customer_id, created_at desc);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  sale_id uuid not null,
  product_id uuid not null,
  product_name_snapshot text not null,
  quantity integer not null check (quantity > 0),
  unit_price numeric(18,4) not null check (unit_price >= 0),
  discount_amount numeric(18,4) not null default 0 check (discount_amount >= 0),
  line_total numeric(18,4) not null check (line_total >= 0),
  returned_qty integer not null default 0 check (returned_qty >= 0 and returned_qty <= quantity),
  created_at timestamptz not null default now(),
  unique (shop_id, id),
  foreign key (shop_id, sale_id) references public.sales(shop_id, id) on delete restrict,
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);
create index sale_items_sale_idx on public.sale_items(shop_id, sale_id);
create index sale_items_product_idx on public.sale_items(shop_id, product_id);

-- Protected historical cost snapshot, separate from sale_items.
create table public.sale_item_costs (
  sale_item_id uuid primary key,
  shop_id uuid not null references public.shops(id) on delete cascade,
  cost_amount_yer numeric(18,4) not null check (cost_amount_yer >= 0),
  cost_amount_sale_currency numeric(18,4) not null check (cost_amount_sale_currency >= 0),
  created_at timestamptz not null default now(),
  foreign key (shop_id, sale_item_id) references public.sale_items(shop_id, id) on delete restrict
);

create table public.sale_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  sale_id uuid not null,
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  method text not null check (method in ('cash','transfer','other')),
  payment_type text not null default 'sale' check (payment_type in ('sale','debt_collection')),
  idempotency_key uuid,
  received_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (shop_id, sale_id) references public.sales(shop_id, id) on delete restrict
);
create index sale_payments_sale_idx on public.sale_payments(shop_id, sale_id, created_at);
create unique index sale_payments_idempotency_idx on public.sale_payments(shop_id,idempotency_key) where idempotency_key is not null;

create table public.customer_ledger (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  customer_id uuid not null,
  sale_id uuid,
  payment_id uuid,
  entry_type text not null check (entry_type in ('sale_debit','payment_credit','return_credit','adjustment')),
  debit numeric(18,4) not null default 0 check (debit >= 0),
  credit numeric(18,4) not null default 0 check (credit >= 0),
  currency char(3) not null check (currency in ('YER','USD')),
  description text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  check ((debit = 0) <> (credit = 0) or (debit = 0 and credit = 0)),
  foreign key (shop_id, customer_id) references public.customers(shop_id, id) on delete restrict,
  foreign key (shop_id, sale_id) references public.sales(shop_id, id) on delete restrict,
  foreign key (payment_id) references public.sale_payments(id) on delete restrict
);
create index customer_ledger_customer_idx on public.customer_ledger(shop_id, customer_id, created_at desc);

create table public.installment_plans (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  sale_id uuid not null,
  customer_id uuid not null,
  total_amount numeric(18,4) not null check (total_amount > 0),
  down_payment numeric(18,4) not null default 0 check (down_payment >= 0),
  currency char(3) not null check (currency in ('YER','USD')),
  installment_count integer not null check (installment_count > 0),
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  unique (shop_id,sale_id),
  foreign key (shop_id, sale_id) references public.sales(shop_id, id) on delete restrict,
  foreign key (shop_id, customer_id) references public.customers(shop_id, id) on delete restrict
);

create table public.installment_schedule (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  plan_id uuid not null references public.installment_plans(id) on delete restrict,
  installment_number integer not null check (installment_number > 0),
  due_date date not null,
  amount numeric(18,4) not null check (amount > 0),
  paid_amount numeric(18,4) not null default 0 check (paid_amount >= 0 and paid_amount <= amount),
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  unique (plan_id, installment_number)
);
create index installments_due_idx on public.installment_schedule(shop_id, due_date) where paid_amount < amount;

create table public.returns (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  return_number text not null,
  idempotency_key uuid not null,
  sale_id uuid not null,
  reason text not null,
  refund_amount numeric(18,4) not null default 0 check (refund_amount >= 0),
  currency char(3) not null check (currency in ('YER','USD')),
  refund_method text check (refund_method in ('cash','transfer','other')),
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  unique (shop_id, return_number),
  unique (shop_id, idempotency_key),
  foreign key (shop_id, sale_id) references public.sales(shop_id, id) on delete restrict
);

create table public.return_items (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  return_id uuid not null references public.returns(id) on delete restrict,
  sale_item_id uuid not null,
  product_id uuid not null,
  quantity integer not null check (quantity > 0),
  item_condition text not null check (item_condition in ('sellable','damaged','inspection')),
  refund_line_amount numeric(18,4) not null check (refund_line_amount >= 0),
  created_at timestamptz not null default now(),
  foreign key (shop_id, sale_item_id) references public.sale_items(shop_id, id) on delete restrict,
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict
);

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  title text not null,
  category text not null,
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  fx_to_yer numeric(18,6) check (fx_to_yer is null or fx_to_yer > 0),
  due_date date not null,
  status text not null default 'due' check (status in ('due','paid','cancelled')),
  paid_amount numeric(18,4) not null default 0 check (paid_amount >= 0 and paid_amount <= amount),
  paid_at timestamptz,
  payment_method text check (payment_method in ('cash','transfer','other')),
  source_template_id uuid,
  created_by uuid not null default auth.uid() references auth.users(id),
  paid_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, id)
);
create index expenses_due_idx on public.expenses(shop_id, due_date) where status = 'due';


create table public.expense_payments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  expense_id uuid not null,
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  fx_to_yer numeric(18,6) not null check (fx_to_yer > 0),
  method text not null check (method in ('cash','transfer','other')),
  idempotency_key uuid not null,
  paid_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  unique (shop_id,idempotency_key),
  foreign key (shop_id,expense_id) references public.expenses(shop_id,id) on delete restrict
);
create index expense_payments_expense_idx on public.expense_payments(shop_id,expense_id,created_at);

create table public.recurring_expense_templates (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  title text not null,
  category text not null,
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  fx_to_yer numeric(18,6) check (fx_to_yer is null or fx_to_yer > 0),
  recurrence text not null check (recurrence in ('daily','every_n_days','weekly','monthly','yearly','once')),
  interval_count integer not null default 1 check (interval_count > 0),
  start_date date not null,
  next_due_date date not null,
  is_active boolean not null default true,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id, id)
);
create index recurring_expenses_next_idx on public.recurring_expense_templates(shop_id, next_due_date) where is_active;


create table public.expense_occurrences (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  template_id uuid not null,
  expense_id uuid not null,
  due_date date not null,
  created_at timestamptz not null default now(),
  unique (shop_id,template_id,due_date),
  unique (expense_id),
  foreign key (shop_id,template_id) references public.recurring_expense_templates(shop_id,id) on delete restrict,
  foreign key (shop_id,expense_id) references public.expenses(shop_id,id) on delete restrict
);
alter table public.expenses add constraint expenses_template_fk foreign key (shop_id, source_template_id) references public.recurring_expense_templates(shop_id, id) on delete restrict;
create unique index expenses_template_due_unique on public.expenses(shop_id, source_template_id, due_date) where source_template_id is not null;

create table public.cash_sessions (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  opening_amount numeric(18,4) not null default 0 check (opening_amount >= 0),
  expected_amount numeric(18,4) not null default 0,
  counted_amount numeric(18,4),
  difference_amount numeric(18,4),
  status text not null default 'open' check (status in ('open','closed')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  notes text,
  unique (shop_id, id)
);
create unique index one_open_cash_session_per_user on public.cash_sessions(shop_id, user_id) where status = 'open';

create table public.cash_movements (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  session_id uuid,
  movement_type text not null check (movement_type in ('opening','sale_in','debt_in','expense_out','refund_out','deposit_in','withdrawal_out','adjustment')),
  direction text not null check (direction in ('in','out')),
  amount numeric(18,4) not null check (amount > 0),
  currency char(3) not null check (currency in ('YER','USD')),
  reference_table text,
  reference_id uuid,
  description text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (shop_id, session_id) references public.cash_sessions(shop_id, id) on delete restrict
);
create index cash_movements_session_idx on public.cash_movements(shop_id, session_id, created_at);

create table public.app_settings (
  shop_id uuid primary key references public.shops(id) on delete cascade,
  exchange_rate_yer_per_usd numeric(18,6) check (exchange_rate_yer_per_usd is null or exchange_rate_yer_per_usd > 0),
  invoice_prefix text not null default 'INV',
  invoice_footer text,
  receipt_width integer not null default 80 check (receipt_width in (58,80)),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

create table public.invoice_sequences (
  shop_id uuid not null references public.shops(id) on delete cascade,
  sequence_kind text not null check (sequence_kind in ('sale','return','purchase')),
  fiscal_year integer not null,
  next_number bigint not null default 1 check (next_number > 0),
  primary key (shop_id, sequence_kind, fiscal_year)
);

create table public.inventory_movements (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  product_id uuid not null,
  movement_type text not null check (movement_type in ('opening','purchase','sale','return_sellable','return_damaged','return_inspection','adjustment_in','adjustment_out','damage','loss')),
  quantity_delta integer not null,
  on_hand_after integer not null check (on_hand_after >= 0),
  damaged_after integer not null check (damaged_after >= 0),
  inspection_after integer not null check (inspection_after >= 0),
  reference_table text,
  reference_id uuid,
  idempotency_key uuid,
  reason text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (shop_id, product_id) references public.products(shop_id, id) on delete restrict,
  unique (shop_id, idempotency_key)
);
create index inventory_movements_product_date_idx on public.inventory_movements(shop_id, product_id, created_at desc);

create table public.audit_logs (
  id bigint generated always as identity primary key,
  shop_id uuid not null references public.shops(id) on delete cascade,
  actor_id uuid references auth.users(id),
  action text not null,
  table_name text not null,
  record_id text,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);
create index audit_logs_shop_date_idx on public.audit_logs(shop_id, created_at desc);
create index audit_logs_actor_idx on public.audit_logs(shop_id, actor_id, created_at desc);

-- Updated-at helper and profile bootstrap.
create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.handle_new_auth_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id, full_name, phone)
  values (new.id, nullif(new.raw_user_meta_data->>'full_name',''), nullif(new.phone,''))
  on conflict (id) do update set full_name = coalesce(excluded.full_name, public.profiles.full_name);
  return new;
end;
$$;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_auth_user();

-- Permission evaluation is done server-side and is safe to use from RLS policies.
create or replace function public.can_shop(p_shop_id uuid, p_permission text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.shop_members m
    where m.shop_id = p_shop_id
      and m.user_id = auth.uid()
      and m.is_active
      and case
        when m.role = 'owner' then true
        when m.permissions ? p_permission then coalesce((m.permissions->>p_permission)::boolean, false)
        when m.role = 'manager' then p_permission in (
          'shop.read','products.read','products.manage','inventory.read','inventory.adjust',
          'sales.read','sales.create','sales.discount','sales.price_override',
          'customers.read','customers.create','customers.manage','customers.collect',
          'suppliers.manage','purchases.read','purchases.create',
          'returns.create','returns.read','expenses.read','expenses.manage','expenses.pay',
          'cash.read','cash.open','cash.close','barcode.scan',
          'reports.sales','reports.inventory','reports.expenses'
        )
        when m.role = 'cashier' then p_permission in (
          'shop.read','products.read','inventory.read','sales.read','sales.create',
          'customers.read','customers.create','customers.collect','cash.read','cash.open','cash.close',
          'returns.create','returns.read','barcode.scan'
        )
        when m.role = 'inventory' then p_permission in (
          'shop.read','products.read','products.manage','inventory.read','inventory.adjust',
          'purchases.read','purchases.create','suppliers.manage','barcode.scan'
        )
        else false
      end
  );
$$;


create or replace function public.can_view_profile(p_user_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_user_id=auth.uid() or exists (
    select 1 from public.shop_members target
    join public.shop_members viewer on viewer.shop_id=target.shop_id
    where target.user_id=p_user_id and viewer.user_id=auth.uid()
      and viewer.is_active and target.is_active
      and public.can_shop(viewer.shop_id,'members.manage')
  );
$$;

create or replace function public.is_shop_member(p_shop_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_shop(p_shop_id, 'shop.read');
$$;

create or replace function public.bootstrap_shop(p_name text, p_timezone text default 'Asia/Aden')
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare v_shop_id uuid; v_timezone text; v_today date;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'اسم المحل غير صحيح'; end if;
  v_timezone := coalesce(nullif(trim(p_timezone),''),'Asia/Aden');
  if not exists (select 1 from pg_catalog.pg_timezone_names where name=v_timezone) then raise exception 'المنطقة الزمنية غير معروفة'; end if;
  v_today := (now() at time zone v_timezone)::date;
  insert into public.shops(name, timezone, created_by)
  values (trim(p_name), v_timezone, auth.uid())
  returning id into v_shop_id;
  insert into public.shop_members(shop_id,user_id,role)
  values (v_shop_id, auth.uid(), 'owner');
  insert into public.app_settings(shop_id, exchange_rate_yer_per_usd, updated_by)
  values (v_shop_id, null, auth.uid());
  -- Initial recurring expense templates live in the database and are editable in settings.
  insert into public.recurring_expense_templates(shop_id,title,category,amount,currency,fx_to_yer,recurrence,interval_count,start_date,next_due_date,created_by)
  values
    (v_shop_id,'الصرفة اليومية','مصروف يومي',4000,'YER',1,'daily',1,v_today,v_today,auth.uid()),
    (v_shop_id,'الكهرباء','خدمات',15000,'YER',1,'every_n_days',15,v_today,v_today,auth.uid()),
    (v_shop_id,'الإنترنت','اتصالات',10000,'YER',1,'monthly',1,v_today,v_today,auth.uid()),
    (v_shop_id,'لوازم المحل','تشغيل',5000,'YER',1,'monthly',1,v_today,v_today,auth.uid()),
    (v_shop_id,'الإيجار','إيجار',110,'USD',null,'monthly',1,v_today,v_today,auth.uid()),
    (v_shop_id,'الرواتب','رواتب',80000,'YER',1,'monthly',1,v_today,v_today,auth.uid());
  return v_shop_id;
end;
$$;

-- Audit log function: captures data changes but does not expose hidden cost columns.
create or replace function public.audit_row_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_row jsonb; v_shop_id uuid; v_id text;
begin
  if tg_op = 'DELETE' then v_row := to_jsonb(old); else v_row := to_jsonb(new); end if;
  v_shop_id := (v_row->>'shop_id')::uuid;
  v_id := coalesce(v_row->>'id', v_row->>'product_id', v_row->>'sale_id');
  if v_shop_id is not null then
    insert into public.audit_logs(shop_id, actor_id, action, table_name, record_id, old_data, new_data)
    values (v_shop_id, auth.uid(), tg_op, tg_table_name, v_id,
      case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) else null end,
      case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) else null end);
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

-- RPC: create a product, its protected cost row, optional barcode and opening stock atomically.
create or replace function public.create_product(
  p_shop_id uuid,
  p_name text,
  p_sale_price_yer numeric,
  p_cost_yer numeric,
  p_opening_qty integer,
  p_barcode text,
  p_low_stock_threshold integer,
  p_idempotency_key uuid,
  p_sku text default null,
  p_description text default null,
  p_brand text default null,
  p_category_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_product_id uuid; v_existing uuid; v_balance public.inventory_balances%rowtype;
begin
  if not public.can_shop(p_shop_id,'products.manage') then raise exception 'ليس لديك صلاحية إدارة المنتجات'; end if;
  if not public.can_shop(p_shop_id,'products.cost_edit') and (coalesce(p_cost_yer,0)>0 or coalesce(p_opening_qty,0)>0) then raise exception 'إدخال تكلفة أو رصيد افتتاحي يتطلب صلاحية تعديل التكلفة؛ اطلب من المالك إنشاء المنتج بهذه البيانات'; end if;
  if p_opening_qty>0 and not public.can_shop(p_shop_id,'inventory.adjust') then raise exception 'ليس لديك صلاحية إدخال الرصيد الافتتاحي'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if length(trim(coalesce(p_name,'')))<2 or p_sale_price_yer is null or p_sale_price_yer<0
     or p_cost_yer is null or p_cost_yer<0 or coalesce(p_opening_qty,-1)<0
     or coalesce(p_low_stock_threshold,-1)<0 then raise exception 'بيانات المنتج أو الكمية غير صحيحة'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||p_idempotency_key::text,0));
  select id into v_existing from public.products where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('product_id',v_existing,'replayed',true); end if;
  insert into public.products(shop_id,sku,idempotency_key,name,description,category_id,brand,sale_price_yer,low_stock_threshold,created_by)
  values(p_shop_id,nullif(trim(coalesce(p_sku,'')),''),p_idempotency_key,trim(p_name),p_description,p_category_id,p_brand,p_sale_price_yer,p_low_stock_threshold,auth.uid())
  returning id into v_product_id;
  insert into public.product_costs(product_id,shop_id,average_cost_yer,last_purchase_cost_yer,updated_by)
  values(v_product_id,p_shop_id,p_cost_yer,p_cost_yer,auth.uid());
  insert into public.inventory_balances(shop_id,product_id,on_hand,low_stock_threshold)
  values(p_shop_id,v_product_id,p_opening_qty,p_low_stock_threshold)
  returning * into v_balance;
  if nullif(trim(coalesce(p_barcode,'')),'') is not null then
    insert into public.product_barcodes(shop_id,product_id,barcode)
    values(p_shop_id,v_product_id,trim(p_barcode));
  end if;
  if p_opening_qty>0 then
    insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reason,idempotency_key)
    values(p_shop_id,v_product_id,'opening',p_opening_qty,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'رصيد افتتاحي عند إنشاء المنتج',p_idempotency_key);
  end if;
  return jsonb_build_object('product_id',v_product_id,'replayed',false);
end;
$$;

-- RPC: adjust on-hand quantity with a journal entry and idempotency key.
create or replace function public.adjust_stock(
  p_shop_id uuid, p_product_id uuid, p_quantity_delta integer,
  p_reason text, p_movement_type text, p_idempotency_key uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_balance public.inventory_balances%rowtype; v_existing public.inventory_movements%rowtype;
begin
  if not public.can_shop(p_shop_id,'inventory.adjust') then raise exception 'ليس لديك صلاحية تعديل المخزون'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_quantity_delta = 0 then raise exception 'الكمية لا يمكن أن تكون صفراً'; end if;
  if p_movement_type not in ('adjustment_in','adjustment_out','damage','loss') then raise exception 'نوع حركة المخزون غير مسموح'; end if;
  if (p_movement_type='adjustment_in' and p_quantity_delta<=0)
     or (p_movement_type in ('adjustment_out','damage','loss') and p_quantity_delta>=0) then
    raise exception 'اتجاه كمية التسوية لا يطابق نوع الحركة';
  end if;
  if length(trim(coalesce(p_reason,'')))=0 then raise exception 'سبب التسوية مطلوب'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text || p_idempotency_key::text, 0));
  select * into v_existing from public.inventory_movements where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('movement_id',v_existing.id,'on_hand',v_existing.on_hand_after,'replayed',true); end if;
  if not exists(select 1 from public.products where shop_id=p_shop_id and id=p_product_id and not is_archived) then
    raise exception 'المنتج غير موجود أو مؤرشف';
  end if;
  insert into public.inventory_balances(shop_id,product_id,low_stock_threshold)
  select p_shop_id,p_product_id,low_stock_threshold from public.products where shop_id=p_shop_id and id=p_product_id
  on conflict (shop_id,product_id) do nothing;
  select * into v_balance from public.inventory_balances where shop_id=p_shop_id and product_id=p_product_id for update;
  if v_balance.on_hand + p_quantity_delta < 0 then raise exception 'لا يمكن أن يصبح المخزون سالباً'; end if;
  update public.inventory_balances set on_hand=on_hand+p_quantity_delta, updated_at=now()
  where shop_id=p_shop_id and product_id=p_product_id returning * into v_balance;
  insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reason,idempotency_key)
  values(p_shop_id,p_product_id,p_movement_type,p_quantity_delta,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,p_reason,p_idempotency_key)
  returning * into v_existing;
  return jsonb_build_object('movement_id',v_existing.id,'on_hand',v_balance.on_hand,'replayed',false);
end;
$$;

-- RPC: atomic sale. All requested stock rows are locked before any stock is changed.
create or replace function public.create_sale(
  p_shop_id uuid,
  p_customer_id uuid,
  p_currency char(3),
  p_fx_to_yer numeric,
  p_discount_amount numeric,
  p_items jsonb,
  p_payments jsonb,
  p_idempotency_key uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_sale_id uuid; v_invoice_number text; v_year integer;
  v_item jsonb; v_product public.products%rowtype; v_balance public.inventory_balances%rowtype;
  v_qty integer; v_price numeric(18,4); v_line numeric(18,4); v_subtotal numeric(18,4) := 0;
  v_discount numeric(18,4) := coalesce(p_discount_amount,0); v_total numeric(18,4); v_cost_yer numeric(18,4);
  v_cost_sale numeric(18,4); v_avg_cost numeric(18,4); v_sale_item_id uuid;
  v_paid numeric(18,4) := 0; v_payment jsonb; v_amount numeric(18,4); v_method text;
  v_balance_due numeric(18,4); v_seq bigint; v_existing public.sales%rowtype; v_session_id uuid; v_configured_fx numeric(18,6);
begin
  if not public.can_shop(p_shop_id,'sales.create') then raise exception 'ليس لديك صلاحية إنشاء فاتورة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_currency not in ('YER','USD') or p_fx_to_yer is null or p_fx_to_yer <= 0 then raise exception 'العملة أو سعر الصرف غير صحيح'; end if;
  if p_currency='YER' and p_fx_to_yer<>1 then raise exception 'يجب أن يكون معامل تحويل الريال اليمني 1'; end if;
  if p_currency='USD' then
    select exchange_rate_yer_per_usd into v_configured_fx from public.app_settings where shop_id=p_shop_id;
    if v_configured_fx is null then raise exception 'يجب على المالك ضبط سعر صرف الدولار أولاً'; end if;
    if round(p_fx_to_yer,6)<>round(v_configured_fx,6) then raise exception 'سعر الصرف المرسل لا يطابق سعر الصرف المعتمد في إعدادات المحل'; end if;
    p_fx_to_yer := v_configured_fx;
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items)=0 then raise exception 'أضف منتجاً واحداً على الأقل'; end if;
  if p_discount_amount < 0 then raise exception 'الخصم غير صحيح'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text || p_idempotency_key::text, 0));
  select * into v_existing from public.sales where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('sale_id',v_existing.id,'invoice_number',v_existing.invoice_number,'total',v_existing.total_amount,'replayed',true); end if;

  -- Stable lock order prevents concurrent checkout deadlocks.
  for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')::uuid loop
    v_qty := (v_item->>'quantity')::integer;
    if v_qty <= 0 then raise exception 'كمية المنتج غير صحيحة'; end if;
    select * into v_product from public.products
      where shop_id=p_shop_id and id=(v_item->>'product_id')::uuid and is_active and not is_archived;
    if not found then raise exception 'يوجد منتج غير متاح أو غير موجود'; end if;
    insert into public.inventory_balances(shop_id,product_id,low_stock_threshold)
    values(p_shop_id,v_product.id,v_product.low_stock_threshold) on conflict do nothing;
    select * into v_balance from public.inventory_balances
      where shop_id=p_shop_id and product_id=v_product.id for update;
    if v_balance.on_hand < v_qty then raise exception 'المخزون غير كافٍ للمنتج: % (المتاح %)',v_product.name,v_balance.on_hand; end if;

    v_price := round(v_product.sale_price_yer / p_fx_to_yer,4);
    if v_item ? 'unit_price' and (v_item->>'unit_price')::numeric <> v_price then
      if not public.can_shop(p_shop_id,'sales.price_override') then raise exception 'لا تملك صلاحية تغيير سعر البيع'; end if;
      v_price := (v_item->>'unit_price')::numeric;
      if v_price < 0 then raise exception 'سعر البيع غير صحيح'; end if;
    end if;
    v_line := v_price * v_qty;
    v_subtotal := v_subtotal + v_line;
  end loop;
  if v_discount > 0 and not public.can_shop(p_shop_id,'sales.discount') then raise exception 'ليس لديك صلاحية منح الخصم'; end if;
  if v_discount > v_subtotal then raise exception 'الخصم أكبر من الإجمالي'; end if;
  v_total := v_subtotal - v_discount;

  if p_payments is not null and jsonb_typeof(p_payments) <> 'array' then raise exception 'بيانات الدفع غير صحيحة'; end if;
  for v_payment in select value from jsonb_array_elements(coalesce(p_payments,'[]'::jsonb)) loop
    v_amount := (v_payment->>'amount')::numeric;
    v_method := v_payment->>'method';
    if v_amount <= 0 or v_method not in ('cash','transfer','other') then raise exception 'طريقة أو مبلغ الدفع غير صحيح'; end if;
    v_paid := v_paid + v_amount;
  end loop;
  if v_paid > v_total then raise exception 'المبلغ المدفوع أكبر من إجمالي الفاتورة'; end if;
  v_balance_due := v_total - v_paid;
  if v_balance_due > 0 and p_customer_id is null then raise exception 'يجب اختيار عميل عند البيع الآجل أو الجزئي'; end if;
  if p_customer_id is not null and not exists(select 1 from public.customers where shop_id=p_shop_id and id=p_customer_id) then raise exception 'العميل غير موجود'; end if;

  v_year := extract(year from (now() at time zone coalesce((select timezone from public.shops where id=p_shop_id),'Asia/Aden')))::integer;
  insert into public.invoice_sequences(shop_id,sequence_kind,fiscal_year,next_number)
  values(p_shop_id,'sale',v_year,1)
  on conflict(shop_id,sequence_kind,fiscal_year) do update set next_number=public.invoice_sequences.next_number+1
  returning next_number into v_seq;
  v_invoice_number := 'INV-' || v_year::text || '-' || lpad(v_seq::text,6,'0');

  insert into public.sales(shop_id,invoice_number,idempotency_key,customer_id,currency,fx_to_yer,subtotal,discount_amount,total_amount,paid_amount,balance_due,created_by)
  values(p_shop_id,v_invoice_number,p_idempotency_key,p_customer_id,p_currency,p_fx_to_yer,v_subtotal,v_discount,v_total,v_paid,v_balance_due,auth.uid())
  returning id into v_sale_id;

  for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')::uuid loop
    v_qty := (v_item->>'quantity')::integer;
    select * into v_product from public.products where shop_id=p_shop_id and id=(v_item->>'product_id')::uuid;
    select * into v_balance from public.inventory_balances where shop_id=p_shop_id and product_id=v_product.id for update;
    v_price := round(v_product.sale_price_yer / p_fx_to_yer,4);
    if v_item ? 'unit_price' then v_price := (v_item->>'unit_price')::numeric; end if;
    v_line := v_price * v_qty;
    insert into public.sale_items(shop_id,sale_id,product_id,product_name_snapshot,quantity,unit_price,line_total)
    values(p_shop_id,v_sale_id,v_product.id,v_product.name,v_qty,v_price,v_line)
    returning id into v_sale_item_id;
    select coalesce(average_cost_yer,0) into v_avg_cost from public.product_costs where shop_id=p_shop_id and product_id=v_product.id;
    v_avg_cost := coalesce(v_avg_cost,0);
    v_cost_yer := v_avg_cost * v_qty;
    v_cost_sale := round(v_cost_yer / p_fx_to_yer,4);
    insert into public.sale_item_costs(sale_item_id,shop_id,cost_amount_yer,cost_amount_sale_currency)
    values(v_sale_item_id,p_shop_id,v_cost_yer,v_cost_sale);
    update public.inventory_balances set on_hand=on_hand-v_qty,sold_total=sold_total+v_qty,updated_at=now()
    where shop_id=p_shop_id and product_id=v_product.id returning * into v_balance;
    insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reference_table,reference_id,reason)
    values(p_shop_id,v_product.id,'sale',-v_qty,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'sales',v_sale_id,'بيع رقم '||v_invoice_number);
  end loop;

  if p_customer_id is not null then
    insert into public.customer_ledger(shop_id,customer_id,sale_id,entry_type,debit,currency,description)
    values(p_shop_id,p_customer_id,v_sale_id,'sale_debit',v_total,p_currency,'فاتورة بيع '||v_invoice_number);
  end if;
  for v_payment in select value from jsonb_array_elements(coalesce(p_payments,'[]'::jsonb)) loop
    v_amount := (v_payment->>'amount')::numeric; v_method := v_payment->>'method';
    insert into public.sale_payments(shop_id,sale_id,amount,currency,method,payment_type)
    values(p_shop_id,v_sale_id,v_amount,p_currency,v_method,'sale') returning id into v_sale_item_id;
    if p_customer_id is not null then
      insert into public.customer_ledger(shop_id,customer_id,sale_id,payment_id,entry_type,credit,currency,description)
      values(p_shop_id,p_customer_id,v_sale_id,v_sale_item_id,'payment_credit',v_amount,p_currency,'دفعة عند البيع '||v_invoice_number);
    end if;
    if v_method='cash' then
      select id into v_session_id from public.cash_sessions where shop_id=p_shop_id and user_id=auth.uid() and status='open' limit 1;
      insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,reference_table,reference_id,description)
      values(p_shop_id,v_session_id,'sale_in','in',v_amount,p_currency,'sales',v_sale_id,'تحصيل فاتورة '||v_invoice_number);
    end if;
  end loop;
  return jsonb_build_object('sale_id',v_sale_id,'invoice_number',v_invoice_number,'subtotal',v_subtotal,'discount',v_discount,'total',v_total,'paid',v_paid,'balance_due',v_balance_due,'currency',p_currency,'replayed',false);
end;
$$;

-- RPC: record a stock receipt and recompute weighted average cost in base YER.
create or replace function public.receive_purchase(
  p_shop_id uuid, p_supplier_id uuid, p_supplier_invoice_number text,
  p_currency char(3), p_fx_to_yer numeric, p_items jsonb,
  p_paid_amount numeric default 0, p_idempotency_key uuid default gen_random_uuid()
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_purchase_id uuid; v_invoice text; v_year int; v_seq bigint; v_item jsonb;
  v_product public.products%rowtype; v_balance public.inventory_balances%rowtype;
  v_qty int; v_unit numeric(18,4); v_cost_yer numeric(18,4); v_old_value numeric(18,4);
  v_new_avg numeric(18,4); v_subtotal numeric(18,4):=0; v_total numeric(18,4); v_due numeric(18,4); v_payment_id uuid; v_session_id uuid; v_configured_fx numeric(18,6);
begin
  if not public.can_shop(p_shop_id,'purchases.create') then raise exception 'ليس لديك صلاحية تسجيل مشتريات'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_currency not in ('YER','USD') or p_fx_to_yer is null or p_fx_to_yer <= 0 then raise exception 'العملة أو سعر الصرف غير صحيح'; end if;
  if p_currency='YER' and p_fx_to_yer<>1 then raise exception 'يجب أن يكون معامل تحويل الريال اليمني 1'; end if;
  if p_currency='USD' then
    select exchange_rate_yer_per_usd into v_configured_fx from public.app_settings where shop_id=p_shop_id;
    if v_configured_fx is null then raise exception 'يجب على المالك ضبط سعر صرف الدولار أولاً'; end if;
    if round(p_fx_to_yer,6)<>round(v_configured_fx,6) then raise exception 'سعر الصرف المرسل لا يطابق سعر الصرف المعتمد في إعدادات المحل'; end if;
    p_fx_to_yer := v_configured_fx;
  end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'أضف أصناف المشتريات'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text || p_idempotency_key::text,0));
  -- Purchases use the idempotency key in a separate advisory lock namespace.
  select id into v_purchase_id from public.purchases where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('purchase_id',v_purchase_id,'replayed',true); end if;
  v_year := extract(year from (now() at time zone coalesce((select timezone from public.shops where id=p_shop_id),'Asia/Aden')))::int;
  insert into public.invoice_sequences(shop_id,sequence_kind,fiscal_year,next_number) values(p_shop_id,'purchase',v_year,1)
  on conflict(shop_id,sequence_kind,fiscal_year) do update set next_number=public.invoice_sequences.next_number+1 returning next_number into v_seq;
  v_invoice := 'PUR-'||v_year::text||'-'||lpad(v_seq::text,6,'0');
  for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')::uuid loop
    v_qty := (v_item->>'quantity')::int; v_unit := (v_item->>'unit_cost')::numeric;
    if v_qty<=0 or v_unit<0 then raise exception 'كمية أو تكلفة شراء غير صحيحة'; end if;
    if not exists(select 1 from public.products where shop_id=p_shop_id and id=(v_item->>'product_id')::uuid and not is_archived) then raise exception 'منتج المشتريات غير موجود'; end if;
    insert into public.inventory_balances(shop_id,product_id) values(p_shop_id,(v_item->>'product_id')::uuid) on conflict do nothing;
    perform 1 from public.inventory_balances where shop_id=p_shop_id and product_id=(v_item->>'product_id')::uuid for update;
    v_subtotal := v_subtotal + (v_qty*v_unit);
  end loop;
  v_total := v_subtotal; v_due := v_total-coalesce(p_paid_amount,0);
  if p_paid_amount<0 or p_paid_amount>v_total then raise exception 'المبلغ المدفوع غير صحيح'; end if;
  insert into public.purchases(shop_id,supplier_id,supplier_invoice_number,invoice_number,idempotency_key,currency,fx_to_yer,subtotal,total_amount,paid_amount,balance_due,created_by)
  values(p_shop_id,p_supplier_id,p_supplier_invoice_number,v_invoice,p_idempotency_key,p_currency,p_fx_to_yer,v_subtotal,v_total,p_paid_amount,v_due,auth.uid()) returning id into v_purchase_id;
  for v_item in select value from jsonb_array_elements(p_items) order by (value->>'product_id')::uuid loop
    v_qty := (v_item->>'quantity')::int; v_unit := (v_item->>'unit_cost')::numeric; v_cost_yer := v_unit*p_fx_to_yer;
    select * into v_product from public.products where shop_id=p_shop_id and id=(v_item->>'product_id')::uuid;
    select * into v_balance from public.inventory_balances where shop_id=p_shop_id and product_id=v_product.id for update;
    select average_cost_yer* v_balance.on_hand into v_old_value from public.product_costs where shop_id=p_shop_id and product_id=v_product.id;
    v_old_value := coalesce(v_old_value,0);
    v_new_avg := case when v_balance.on_hand+v_qty=0 then v_cost_yer else (v_old_value+(v_cost_yer*v_qty))/(v_balance.on_hand+v_qty) end;
    insert into public.product_costs(product_id,shop_id,average_cost_yer,last_purchase_cost_yer,updated_by)
    values(v_product.id,p_shop_id,v_new_avg,v_cost_yer,auth.uid())
    on conflict(product_id) do update set average_cost_yer=excluded.average_cost_yer,last_purchase_cost_yer=excluded.last_purchase_cost_yer,updated_by=auth.uid(),updated_at=now();
    insert into public.purchase_items(shop_id,purchase_id,product_id,quantity,unit_cost,line_total,unit_cost_yer)
    values(p_shop_id,v_purchase_id,v_product.id,v_qty,v_unit,v_qty*v_unit,v_cost_yer);
    update public.inventory_balances set on_hand=on_hand+v_qty,purchased_total=purchased_total+v_qty,updated_at=now()
    where shop_id=p_shop_id and product_id=v_product.id returning * into v_balance;
    insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reference_table,reference_id,reason)
    values(p_shop_id,v_product.id,'purchase',v_qty,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'purchases',v_purchase_id,'استلام فاتورة شراء '||v_invoice);
  end loop;
  if p_supplier_id is not null then
    insert into public.supplier_ledger(shop_id,supplier_id,purchase_id,entry_type,credit,currency,description)
    values(p_shop_id,p_supplier_id,v_purchase_id,'purchase_credit',v_total,p_currency,'فاتورة مشتريات '||v_invoice);
  end if;
  if p_paid_amount>0 then
    insert into public.purchase_payments(shop_id,purchase_id,amount,currency,method,idempotency_key)
    values(p_shop_id,v_purchase_id,p_paid_amount,p_currency,'cash',p_idempotency_key) returning id into v_payment_id;
    if p_supplier_id is not null then
      insert into public.supplier_ledger(shop_id,supplier_id,purchase_id,payment_id,entry_type,debit,currency,description)
      values(p_shop_id,p_supplier_id,v_purchase_id,v_payment_id,'payment_debit',p_paid_amount,p_currency,'دفعة عند الشراء');
    end if;
    select id into v_session_id from public.cash_sessions where shop_id=p_shop_id and user_id=auth.uid() and status='open' limit 1;
    insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,reference_table,reference_id,description)
    values(p_shop_id,v_session_id,'withdrawal_out','out',p_paid_amount,p_currency,'purchases',v_purchase_id,'دفع مشتريات '||v_invoice);
  end if;
  return jsonb_build_object('purchase_id',v_purchase_id,'invoice_number',v_invoice,'total',v_total,'balance_due',v_due);
end;
$$;

-- RPC: customer debt collection is a payment, never a new sale.
create or replace function public.collect_customer_payment(
  p_shop_id uuid,p_customer_id uuid,p_sale_id uuid,p_amount numeric,p_currency char(3),p_method text,p_idempotency_key uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_sale public.sales%rowtype; v_payment_id uuid; v_existing_payment uuid; v_session_id uuid; v_remaining numeric(18,4); v_sched record; v_apply numeric(18,4);
begin
  if not public.can_shop(p_shop_id,'customers.collect') then raise exception 'ليس لديك صلاحية تحصيل الديون'; end if;
  if p_amount<=0 or p_method is null or p_method not in ('cash','transfer','other') then raise exception 'مبلغ أو طريقة التحصيل غير صحيحة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||p_idempotency_key::text,0));
  select id into v_existing_payment from public.sale_payments where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('payment_id',v_existing_payment,'replayed',true); end if;
  select * into v_sale from public.sales where shop_id=p_shop_id and id=p_sale_id and customer_id=p_customer_id for update;
  if not found then raise exception 'الفاتورة غير مرتبطة بهذا العميل'; end if;
  if v_sale.currency<>p_currency then raise exception 'عملة الدفعة يجب أن تطابق عملة الفاتورة'; end if;
  if v_sale.balance_due<p_amount then raise exception 'المبلغ أكبر من رصيد الفاتورة المتبقي'; end if;
  insert into public.sale_payments(shop_id,sale_id,amount,currency,method,payment_type,idempotency_key)
  values(p_shop_id,p_sale_id,p_amount,p_currency,p_method,'debt_collection',p_idempotency_key) returning id into v_payment_id;
  update public.sales set paid_amount=paid_amount+p_amount,balance_due=balance_due-p_amount where id=p_sale_id;
  v_remaining:=p_amount;
  for v_sched in
    select s.* from public.installment_schedule s
    join public.installment_plans ip on ip.id=s.plan_id
    where ip.shop_id=p_shop_id and ip.sale_id=p_sale_id and s.paid_amount<s.amount
    order by s.due_date,s.installment_number for update of s
  loop
    exit when v_remaining<=0;
    v_apply:=least(v_remaining,v_sched.amount-v_sched.paid_amount);
    update public.installment_schedule set paid_amount=paid_amount+v_apply,
      paid_at=case when paid_amount+v_apply=amount then now() else paid_at end
    where id=v_sched.id;
    v_remaining:=v_remaining-v_apply;
  end loop;
  insert into public.customer_ledger(shop_id,customer_id,sale_id,payment_id,entry_type,credit,currency,description)
  values(p_shop_id,p_customer_id,p_sale_id,v_payment_id,'payment_credit',p_amount,p_currency,'تحصيل دين سابق');
  if p_method='cash' then
    select id into v_session_id from public.cash_sessions where shop_id=p_shop_id and user_id=auth.uid() and status='open' limit 1;
    insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,reference_table,reference_id,description)
    values(p_shop_id,v_session_id,'debt_in','in',p_amount,p_currency,'sale_payments',v_payment_id,'تحصيل دين سابق');
  end if;
  return jsonb_build_object('payment_id',v_payment_id,'new_balance',v_sale.balance_due-p_amount);
end;
$$;

-- RPC: partial/full return tied to the original sale line; quantities cannot exceed sold units.
create or replace function public.process_return(
  p_shop_id uuid,p_sale_id uuid,p_reason text,p_items jsonb,
  p_refund_amount numeric,p_refund_method text,p_idempotency_key uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_sale public.sales%rowtype; v_return_id uuid; v_return_no text; v_year int; v_seq bigint;
  v_item jsonb; v_sale_item public.sale_items%rowtype; v_balance public.inventory_balances%rowtype;
  v_qty int; v_line numeric(18,4); v_return_total numeric(18,4):=0; v_session_id uuid; v_discount_ratio numeric(18,8):=0;
  v_all_returned boolean; v_existing uuid; v_return_unit_cost numeric(18,4); v_stock_before integer;
begin
  if not public.can_shop(p_shop_id,'returns.create') then raise exception 'ليس لديك صلاحية اعتماد المرتجعات'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if length(trim(coalesce(p_reason,'')))=0 then raise exception 'سبب المرتجع مطلوب'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'اختر الأصناف المرتجعة'; end if;
  if p_refund_amount is null or p_refund_amount<0 or (p_refund_amount>0 and (p_refund_method is null or p_refund_method not in ('cash','transfer','other')))  then raise exception 'بيانات الاسترداد غير صحيحة'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||p_idempotency_key::text,0));
  select id into v_existing from public.returns where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('return_id',v_existing,'replayed',true); end if;
  select * into v_sale from public.sales where shop_id=p_shop_id and id=p_sale_id and status<>'voided' for update;
  if not found then raise exception 'الفاتورة الأصلية غير موجودة أو ملغاة'; end if;
  if v_sale.subtotal>0 then v_discount_ratio:=v_sale.discount_amount/v_sale.subtotal; end if;
  for v_item in select value from jsonb_array_elements(p_items) order by (select product_id from public.sale_items where id=(value->>'sale_item_id')::uuid), (value->>'sale_item_id')::uuid loop
    v_qty := (v_item->>'quantity')::int;
    if v_qty<=0 then raise exception 'كمية المرتجع غير صحيحة'; end if;
    select * into v_sale_item from public.sale_items where shop_id=p_shop_id and sale_id=p_sale_id and id=(v_item->>'sale_item_id')::uuid for update;
    if not found then raise exception 'الصنف المحدد لا يتبع الفاتورة'; end if;
    if v_sale_item.returned_qty+v_qty>v_sale_item.quantity then raise exception 'كمية الإرجاع أكبر من الكمية المباعة المتبقية'; end if;
    if v_item->>'item_condition' not in ('sellable','damaged','inspection') then raise exception 'حالة السلعة المرتجعة غير صحيحة'; end if;
    v_line := round((v_sale_item.line_total/v_sale_item.quantity)*v_qty*(1-v_discount_ratio),4);
    v_return_total := v_return_total+v_line;
  end loop;
  if p_refund_amount>v_return_total then raise exception 'مبلغ الاسترداد أكبر من قيمة السلع المرتجعة'; end if;
  v_year := extract(year from (now() at time zone coalesce((select timezone from public.shops where id=p_shop_id),'Asia/Aden')))::int;
  insert into public.invoice_sequences(shop_id,sequence_kind,fiscal_year,next_number) values(p_shop_id,'return',v_year,1)
  on conflict(shop_id,sequence_kind,fiscal_year) do update set next_number=public.invoice_sequences.next_number+1 returning next_number into v_seq;
  v_return_no := 'RET-'||v_year::text||'-'||lpad(v_seq::text,6,'0');
  insert into public.returns(shop_id,return_number,idempotency_key,sale_id,reason,refund_amount,currency,refund_method)
  values(p_shop_id,v_return_no,p_idempotency_key,p_sale_id,trim(p_reason),p_refund_amount,v_sale.currency,case when p_refund_amount=0 then null else p_refund_method end)
  returning id into v_return_id;
  for v_item in select value from jsonb_array_elements(p_items) order by (select product_id from public.sale_items where id=(value->>'sale_item_id')::uuid), (value->>'sale_item_id')::uuid loop
    v_qty := (v_item->>'quantity')::int;
    select * into v_sale_item from public.sale_items where shop_id=p_shop_id and sale_id=p_sale_id and id=(v_item->>'sale_item_id')::uuid for update;
    v_line := round((v_sale_item.line_total/v_sale_item.quantity)*v_qty*(1-v_discount_ratio),4);
    insert into public.return_items(shop_id,return_id,sale_item_id,product_id,quantity,item_condition,refund_line_amount)
    values(p_shop_id,v_return_id,v_sale_item.id,v_sale_item.product_id,v_qty,v_item->>'item_condition',v_line);
    update public.sale_items set returned_qty=returned_qty+v_qty where id=v_sale_item.id;
    select * into v_balance from public.inventory_balances where shop_id=p_shop_id and product_id=v_sale_item.product_id for update;
    if v_item->>'item_condition'='sellable' then
      v_stock_before:=v_balance.on_hand;
      select coalesce(c.cost_amount_yer/nullif(v_sale_item.quantity,0),pc.average_cost_yer)
      into v_return_unit_cost
      from public.product_costs pc
      left join public.sale_item_costs c on c.shop_id=pc.shop_id and c.sale_item_id=v_sale_item.id
      where pc.shop_id=p_shop_id and pc.product_id=v_sale_item.product_id;
      update public.inventory_balances set on_hand=on_hand+v_qty,returned_total=returned_total+v_qty,updated_at=now()
      where shop_id=p_shop_id and product_id=v_sale_item.product_id returning * into v_balance;
      -- Re-enter sellable returned units at their original historical cost in weighted-average stock cost.
      if v_return_unit_cost is not null then
        update public.product_costs
        set average_cost_yer=case when v_stock_before+v_qty>0
              then round((average_cost_yer*v_stock_before+v_return_unit_cost*v_qty)/(v_stock_before+v_qty),4)
              else v_return_unit_cost end,
            updated_by=auth.uid(),updated_at=now()
        where shop_id=p_shop_id and product_id=v_sale_item.product_id;
      end if;
      insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reference_table,reference_id,reason)
      values(p_shop_id,v_sale_item.product_id,'return_sellable',v_qty,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'returns',v_return_id,p_reason);
    elsif v_item->>'item_condition'='damaged' then
      update public.inventory_balances set damaged_qty=damaged_qty+v_qty,returned_total=returned_total+v_qty,updated_at=now()
      where shop_id=p_shop_id and product_id=v_sale_item.product_id returning * into v_balance;
      insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reference_table,reference_id,reason)
      values(p_shop_id,v_sale_item.product_id,'return_damaged',0,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'returns',v_return_id,p_reason);
    else
      update public.inventory_balances set inspection_qty=inspection_qty+v_qty,returned_total=returned_total+v_qty,updated_at=now()
      where shop_id=p_shop_id and product_id=v_sale_item.product_id returning * into v_balance;
      insert into public.inventory_movements(shop_id,product_id,movement_type,quantity_delta,on_hand_after,damaged_after,inspection_after,reference_table,reference_id,reason)
      values(p_shop_id,v_sale_item.product_id,'return_inspection',0,v_balance.on_hand,v_balance.damaged_qty,v_balance.inspection_qty,'returns',v_return_id,p_reason);
    end if;
  end loop;
  if v_sale.customer_id is not null then
    insert into public.customer_ledger(shop_id,customer_id,sale_id,entry_type,credit,currency,description)
    values(p_shop_id,v_sale.customer_id,p_sale_id,'return_credit',v_return_total,v_sale.currency,'مرتجع الفاتورة '||v_sale.invoice_number);
    update public.sales set balance_due=greatest(0,balance_due-v_return_total) where id=p_sale_id;
  end if;
  if p_refund_amount>0 and p_refund_method='cash' then
    select id into v_session_id from public.cash_sessions where shop_id=p_shop_id and user_id=auth.uid() and status='open' limit 1;
    insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,reference_table,reference_id,description)
    values(p_shop_id,v_session_id,'refund_out','out',p_refund_amount,v_sale.currency,'returns',v_return_id,'استرداد مرتجع '||v_return_no);
  end if;
  select not exists(select 1 from public.sale_items where shop_id=p_shop_id and sale_id=p_sale_id and returned_qty<quantity) into v_all_returned;
  update public.sales set status=case when v_all_returned then 'returned' else 'partially_returned' end where id=p_sale_id;
  return jsonb_build_object('return_id',v_return_id,'return_number',v_return_no,'returned_value',v_return_total,'refunded',p_refund_amount,'replayed',false);
end;
$$;

-- RPC: one-off or generated expenses are payable separately from their due date.
create or replace function public.pay_expense(p_shop_id uuid,p_expense_id uuid,p_amount numeric,p_method text,p_idempotency_key uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_expense public.expenses%rowtype; v_session_id uuid; v_existing uuid; v_fx_to_yer numeric(18,6):=1;
begin
  if not public.can_shop(p_shop_id,'expenses.pay') then raise exception 'ليس لديك صلاحية دفع المصروفات'; end if;
  if p_method is null or p_method not in ('cash','transfer','other') or p_amount is null or p_amount<=0 then raise exception 'طريقة أو مبلغ الدفع غير صحيح'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||p_idempotency_key::text,0));
  select id into v_existing from public.expense_payments where shop_id=p_shop_id and idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('payment_id',v_existing,'replayed',true); end if;
  select * into v_expense from public.expenses where shop_id=p_shop_id and id=p_expense_id for update;
  if not found or v_expense.status='cancelled' then raise exception 'المصروف غير موجود أو ملغي'; end if;
  if v_expense.paid_amount+p_amount>v_expense.amount then raise exception 'المبلغ يتجاوز المتبقي للمصروف'; end if;
  -- Capture the shop's approved exchange rate at the moment each payment is made.
  -- A recurring template or an older partial payment must not freeze today's conversion.
  if v_expense.currency='USD' then
    select exchange_rate_yer_per_usd into v_fx_to_yer from public.app_settings where shop_id=p_shop_id;
    if v_fx_to_yer is null or v_fx_to_yer<=0 then raise exception 'أدخل سعر صرف الدولار في إعدادات المحل قبل تسجيل الدفع'; end if;
  end if;
  update public.expenses set paid_amount=paid_amount+p_amount,
    status=case when paid_amount+p_amount=amount then 'paid' else 'due' end,
    paid_at=case when paid_amount+p_amount=amount then now() else paid_at end,
    payment_method=p_method,paid_by=auth.uid(),updated_at=now()
  where id=p_expense_id returning * into v_expense;
  insert into public.expense_payments(shop_id,expense_id,amount,currency,fx_to_yer,method,idempotency_key)
  values(p_shop_id,p_expense_id,p_amount,v_expense.currency,v_fx_to_yer,p_method,p_idempotency_key);
  if p_method='cash' then
    select id into v_session_id from public.cash_sessions where shop_id=p_shop_id and user_id=auth.uid() and status='open' limit 1;
    insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,reference_table,reference_id,description)
    values(p_shop_id,v_session_id,'expense_out','out',p_amount,v_expense.currency,'expenses',p_expense_id,'دفع مصروف: '||v_expense.title);
  end if;
  return jsonb_build_object('expense_id',p_expense_id,'status',v_expense.status,'paid_amount',v_expense.paid_amount,'remaining',v_expense.amount-v_expense.paid_amount,'replayed',false);
end;
$$;

-- RPC: recurrence uses interval arithmetic anchored to the template's due date.
create or replace function public.generate_expense_occurrences(p_shop_id uuid,p_until date default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_template public.recurring_expense_templates%rowtype; v_due date; v_count int:=0; v_expense_id uuid; v_period_index int; v_until date; v_timezone text;
begin
  if not public.can_shop(p_shop_id,'expenses.manage') then raise exception 'ليس لديك صلاحية إدارة المصروفات الدورية'; end if;
  select timezone into v_timezone from public.shops where id=p_shop_id;
  v_until := coalesce(p_until,(now() at time zone coalesce(v_timezone,'Asia/Aden'))::date);
  for v_template in select * from public.recurring_expense_templates where shop_id=p_shop_id and is_active and next_due_date<=v_until for update loop
    v_due := v_template.next_due_date;
    if v_template.recurrence='monthly' then
      v_period_index := greatest(0, ((extract(year from v_due)::int-extract(year from v_template.start_date)::int)*12
        + extract(month from v_due)::int-extract(month from v_template.start_date)::int) / v_template.interval_count);
    elsif v_template.recurrence='yearly' then
      v_period_index := greatest(0, (extract(year from v_due)::int-extract(year from v_template.start_date)::int) / v_template.interval_count);
    else
      v_period_index := 0;
    end if;
    while v_due<=v_until loop
      insert into public.expenses(shop_id,title,category,amount,currency,fx_to_yer,due_date,source_template_id,created_by)
      values(p_shop_id,v_template.title,v_template.category,v_template.amount,v_template.currency,v_template.fx_to_yer,v_due,v_template.id,auth.uid())
      on conflict (shop_id,source_template_id,due_date) where source_template_id is not null do nothing
      returning id into v_expense_id;
      if v_expense_id is not null then
        insert into public.expense_occurrences(shop_id,template_id,expense_id,due_date)
        values(p_shop_id,v_template.id,v_expense_id,v_due) on conflict (shop_id,template_id,due_date) do nothing;
        v_count:=v_count+1;
      else
        select id into v_expense_id from public.expenses where shop_id=p_shop_id and source_template_id=v_template.id and due_date=v_due;
        insert into public.expense_occurrences(shop_id,template_id,expense_id,due_date)
        values(p_shop_id,v_template.id,v_expense_id,v_due) on conflict (shop_id,template_id,due_date) do nothing;
      end if;
      if v_template.recurrence='once' then
        update public.recurring_expense_templates set is_active=false where id=v_template.id;
        exit;
      elsif v_template.recurrence='daily' then v_due:=v_due+1;
      elsif v_template.recurrence='every_n_days' then v_due:=v_due+v_template.interval_count;
      elsif v_template.recurrence='weekly' then v_due:=v_due+(7*v_template.interval_count);
      elsif v_template.recurrence='monthly' then
        v_period_index:=v_period_index+1;
        v_due:=(v_template.start_date+make_interval(months=>v_period_index*v_template.interval_count))::date;
      elsif v_template.recurrence='yearly' then
        v_period_index:=v_period_index+1;
        v_due:=(v_template.start_date+make_interval(years=>v_period_index*v_template.interval_count))::date;
      end if;
    end loop;
    if v_template.recurrence<>'once' then update public.recurring_expense_templates set next_due_date=v_due,updated_at=now() where id=v_template.id; end if;
  end loop;
  return v_count;
end;
$$;

-- RPC: open/close cash session for a cashier.
create or replace function public.open_cash_session(p_shop_id uuid,p_opening_amount numeric default 0)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.can_shop(p_shop_id,'cash.open') then raise exception 'ليس لديك صلاحية فتح الوردية'; end if;
  if p_opening_amount<0 then raise exception 'الرصيد الافتتاحي غير صحيح'; end if;
  insert into public.cash_sessions(shop_id,user_id,opening_amount,expected_amount)
  values(p_shop_id,auth.uid(),p_opening_amount,p_opening_amount) returning id into v_id;
  if p_opening_amount>0 then
    insert into public.cash_movements(shop_id,session_id,movement_type,direction,amount,currency,description)
    values(p_shop_id,v_id,'opening','in',p_opening_amount,'YER','رصيد افتتاحي للوردية');
  end if;
  return v_id;
end;
$$;

create or replace function public.close_cash_session(p_shop_id uuid,p_session_id uuid,p_counted_amount numeric,p_notes text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_session public.cash_sessions%rowtype; v_in numeric(18,4); v_out numeric(18,4); v_expected numeric(18,4); v_diff numeric(18,4);
begin
  if not public.can_shop(p_shop_id,'cash.close') then raise exception 'ليس لديك صلاحية إغلاق الوردية'; end if;
  select * into v_session from public.cash_sessions where shop_id=p_shop_id and id=p_session_id and status='open' and (user_id=auth.uid() or public.can_shop(p_shop_id,'cash.manage')) for update;
  if not found then raise exception 'الوردية غير موجودة أو مغلقة'; end if;
  select coalesce(sum(amount) filter(where direction='in'),0),coalesce(sum(amount) filter(where direction='out'),0)
  into v_in,v_out from public.cash_movements where shop_id=p_shop_id and session_id=p_session_id and currency='YER';
  v_expected:=v_in-v_out; v_diff:=p_counted_amount-v_expected;
  update public.cash_sessions set expected_amount=v_expected,counted_amount=p_counted_amount,difference_amount=v_diff,status='closed',closed_at=now(),notes=p_notes where id=p_session_id;
  return jsonb_build_object('session_id',p_session_id,'expected',v_expected,'counted',p_counted_amount,'difference',v_diff);
end;
$$;

-- Dashboard uses Yemen-local day boundaries and aggregates only completed sales.
create or replace function public.dashboard_summary(p_shop_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_tz text; v_start timestamptz; v_end timestamptz; v_sales numeric(18,4); v_expenses numeric(18,4); v_invoices int; v_due numeric(18,4); v_low int; v_out int;
begin
  if not public.can_shop(p_shop_id,'sales.read') then raise exception 'ليس لديك صلاحية عرض لوحة التحكم'; end if;
  select timezone into v_tz from public.shops where id=p_shop_id;
  v_start:=date_trunc('day',now() at time zone v_tz) at time zone v_tz;
  v_end:=v_start+interval '1 day';
  select coalesce(sum(total_amount),0),count(*) into v_sales,v_invoices from public.sales where shop_id=p_shop_id and status<>'voided' and created_at>=v_start and created_at<v_end and currency='YER';
  select coalesce(sum(ep.amount),0) into v_expenses from public.expense_payments ep where ep.shop_id=p_shop_id and ep.created_at>=v_start and ep.created_at<v_end and ep.currency='YER';
  select coalesce(sum(balance_due),0) into v_due from public.sales where shop_id=p_shop_id and status<>'voided' and balance_due>0 and currency='YER';
  select count(*) filter(where on_hand<=low_stock_threshold and on_hand>0),count(*) filter(where on_hand=0) into v_low,v_out from public.inventory_balances where shop_id=p_shop_id;
  return jsonb_build_object('sales_today_yer',v_sales,'expenses_paid_today_yer',v_expenses,'invoice_count_today',v_invoices,'customer_debt_yer',v_due,'low_stock_products',v_low,'out_of_stock_products',v_out,'day_start',v_start,'day_end',v_end);
end;
$$;

-- Creates an installment schedule for the remaining balance of a customer sale.
create or replace function public.create_installment_plan(
  p_shop_id uuid,p_sale_id uuid,p_installment_count integer,p_first_due_date date
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_sale public.sales%rowtype; v_plan_id uuid; v_amount numeric(18,4); v_piece numeric(18,4); v_sum numeric(18,4):=0; i integer;
begin
  if not public.can_shop(p_shop_id,'customers.manage') then raise exception 'ليس لديك صلاحية إنشاء جدول أقساط'; end if;
  if p_installment_count<1 or p_installment_count>120 then raise exception 'عدد الأقساط يجب أن يكون بين 1 و120'; end if;
  select * into v_sale from public.sales where shop_id=p_shop_id and id=p_sale_id for update;
  if not found or v_sale.customer_id is null then raise exception 'الفاتورة غير موجودة أو لا ترتبط بعميل'; end if;
  if v_sale.balance_due<=0 then raise exception 'لا يوجد رصيد متبقٍ لتقسيطه'; end if;
  if exists(select 1 from public.installment_plans where shop_id=p_shop_id and sale_id=p_sale_id) then raise exception 'يوجد جدول أقساط لهذه الفاتورة بالفعل'; end if;
  insert into public.installment_plans(shop_id,sale_id,customer_id,total_amount,down_payment,currency,installment_count)
  values(p_shop_id,p_sale_id,v_sale.customer_id,v_sale.total_amount,v_sale.paid_amount,v_sale.currency,p_installment_count)
  returning id into v_plan_id;
  v_amount:=v_sale.balance_due;
  v_piece:=round(v_amount/p_installment_count,4);
  for i in 1..p_installment_count loop
    if i=p_installment_count then v_piece:=v_amount-v_sum; end if;
    insert into public.installment_schedule(shop_id,plan_id,installment_number,due_date,amount)
    values(p_shop_id,v_plan_id,i,(p_first_due_date+((i-1)*interval '1 month'))::date,v_piece);
    v_sum:=v_sum+v_piece;
  end loop;
  return v_plan_id;
end;
$$;

-- Similarity lookup endpoint for embeddings generated by an actual on-device/server model.
create or replace function public.match_product_image_embeddings(
  p_shop_id uuid,p_embedding extensions.vector(512),p_limit integer default 5
)
returns table(product_id uuid,product_name text,similarity double precision)
language sql stable security definer set search_path = '' as $$
  select e.product_id,p.name,1-(e.embedding OPERATOR(extensions.<=>) p_embedding) as similarity
  from public.product_image_embeddings e
  join public.products p on p.shop_id=e.shop_id and p.id=e.product_id
  where e.shop_id=p_shop_id and p.is_active and not p.is_archived
    and public.can_shop(p_shop_id,'products.read')
  order by e.embedding OPERATOR(extensions.<=>) p_embedding
  limit greatest(1,least(coalesce(p_limit,5),20));
$$;

-- Financial report in a requested currency. Debt collection is not counted as revenue.
create or replace function public.report_financial_summary(
  p_shop_id uuid,p_from timestamptz,p_to timestamptz,p_report_currency char(3),p_report_fx_to_yer numeric
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_gross_base numeric(18,4); v_discount_base numeric(18,4); v_returns_base numeric(18,4);
  v_cogs_base numeric(18,4); v_return_cogs_base numeric(18,4);
  v_expenses_base numeric(18,4); v_collections_base numeric(18,4);
  v_unknown_fx bigint; v_divisor numeric(18,6);
begin
  if not public.can_shop(p_shop_id,'reports.profit') then raise exception 'ليس لديك صلاحية عرض تقرير الأرباح'; end if;
  if p_from is null or p_to is null or p_to<=p_from then raise exception 'الفترة الزمنية غير صحيحة'; end if;
  if p_report_currency not in ('YER','USD') or p_report_fx_to_yer is null or p_report_fx_to_yer<=0 then raise exception 'عملة التقرير أو سعر الصرف غير صحيح'; end if;
  if p_report_currency='YER' and p_report_fx_to_yer<>1 then raise exception 'عملة تقرير YER يجب أن تستخدم معامل تحويل 1'; end if;
  v_divisor:=p_report_fx_to_yer;
  select coalesce(sum(s.subtotal*s.fx_to_yer),0),coalesce(sum(s.discount_amount*s.fx_to_yer),0)
  into v_gross_base,v_discount_base
  from public.sales s where s.shop_id=p_shop_id and s.status<>'voided' and s.created_at>=p_from and s.created_at<p_to;
  select coalesce(sum(ri.refund_line_amount*s.fx_to_yer),0)
  into v_returns_base
  from public.return_items ri join public.returns r on r.id=ri.return_id
  join public.sales s on s.id=r.sale_id
  where r.shop_id=p_shop_id and r.created_at>=p_from and r.created_at<p_to;
  select coalesce(sum(c.cost_amount_yer),0) into v_cogs_base
  from public.sale_items si
  join public.sales s on s.id=si.sale_id and s.shop_id=si.shop_id
  join public.sale_item_costs c on c.sale_item_id=si.id
  where si.shop_id=p_shop_id and s.status<>'voided' and s.created_at>=p_from and s.created_at<p_to;
  -- A sellable return reverses the original cost in the return period, even when its sale was in an earlier period.
  select coalesce(sum((c.cost_amount_yer/nullif(si.quantity,0))*ri.quantity),0)
  into v_return_cogs_base
  from public.return_items ri
  join public.returns r on r.id=ri.return_id
  join public.sale_items si on si.id=ri.sale_item_id
  join public.sale_item_costs c on c.sale_item_id=si.id
  where r.shop_id=p_shop_id and r.created_at>=p_from and r.created_at<p_to and ri.item_condition='sellable';
  v_cogs_base:=v_cogs_base-v_return_cogs_base;
  select coalesce(sum(ep.amount*ep.fx_to_yer),0),count(*) filter(where e.currency='USD' and ep.fx_to_yer is null)
  into v_expenses_base,v_unknown_fx
  from public.expense_payments ep join public.expenses e on e.id=ep.expense_id
  where ep.shop_id=p_shop_id and ep.created_at>=p_from and ep.created_at<p_to;
  select coalesce(sum(sp.amount*s.fx_to_yer),0) into v_collections_base
  from public.sale_payments sp join public.sales s on s.id=sp.sale_id
  where sp.shop_id=p_shop_id and sp.created_at>=p_from and sp.created_at<p_to;
  return jsonb_build_object(
    'currency',p_report_currency,
    'gross_sales_before_discount',round(v_gross_base/v_divisor,4),
    'discounts',round(v_discount_base/v_divisor,4),
    'sales_after_discount',round((v_gross_base-v_discount_base)/v_divisor,4),
    'returns',round(v_returns_base/v_divisor,4),
    'net_sales',round((v_gross_base-v_discount_base-v_returns_base)/v_divisor,4),
    'cost_of_goods_sold',round(v_cogs_base/v_divisor,4),
    'gross_profit',round((v_gross_base-v_discount_base-v_returns_base-v_cogs_base)/v_divisor,4),
    'operating_expenses_paid',round(v_expenses_base/v_divisor,4),
    'net_profit',round((v_gross_base-v_discount_base-v_returns_base-v_cogs_base-v_expenses_base)/v_divisor,4),
    'collections_in_period',round(v_collections_base/v_divisor,4),
    'expenses_missing_exchange_rate',v_unknown_fx
  );
end;
$$;

-- RLS on all exposed business tables.
-- Explicit API grants; RLS below is the row-level boundary for every exposed table.
grant usage on schema public to authenticated;
grant select on all tables in schema public to authenticated;
grant update on public.profiles, public.shops, public.app_settings to authenticated;
grant insert, update, delete on public.product_categories, public.shop_members,
  public.product_images, public.product_barcodes, public.product_image_embeddings,
  public.suppliers, public.customers, public.recurring_expense_templates to authenticated;

alter table public.profiles enable row level security;
alter table public.shops enable row level security;
alter table public.shop_members enable row level security;
alter table public.product_categories enable row level security;
alter table public.products enable row level security;
alter table public.product_costs enable row level security;
alter table public.product_images enable row level security;
alter table public.product_barcodes enable row level security;
alter table public.product_image_embeddings enable row level security;
alter table public.inventory_balances enable row level security;
alter table public.suppliers enable row level security;
alter table public.customers enable row level security;
alter table public.purchases enable row level security;
alter table public.purchase_items enable row level security;
alter table public.purchase_payments enable row level security;
alter table public.supplier_ledger enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.sale_item_costs enable row level security;
alter table public.sale_payments enable row level security;
alter table public.customer_ledger enable row level security;
alter table public.installment_plans enable row level security;
alter table public.installment_schedule enable row level security;
alter table public.returns enable row level security;
alter table public.return_items enable row level security;
alter table public.expenses enable row level security;
alter table public.expense_payments enable row level security;
alter table public.expense_occurrences enable row level security;
alter table public.recurring_expense_templates enable row level security;
alter table public.cash_sessions enable row level security;
alter table public.cash_movements enable row level security;
alter table public.app_settings enable row level security;
alter table public.invoice_sequences enable row level security;
alter table public.inventory_movements enable row level security;
alter table public.audit_logs enable row level security;

create policy profiles_read_self on public.profiles for select to authenticated using (public.can_view_profile(id));
create policy profiles_update_self on public.profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

create policy shops_read_member on public.shops for select to authenticated using (public.is_shop_member(id));
create policy shops_update_admin on public.shops for update to authenticated using (public.can_shop(id,'shop.manage')) with check (public.can_shop(id,'shop.manage'));

create policy members_read_member on public.shop_members for select to authenticated using (public.is_shop_member(shop_id));
create policy members_insert_admin on public.shop_members for insert to authenticated with check (public.can_shop(shop_id,'members.manage') and role in ('manager','cashier','inventory') and user_id<>auth.uid());
create policy members_update_admin on public.shop_members for update to authenticated using (public.can_shop(shop_id,'members.manage') and role<>'owner') with check (public.can_shop(shop_id,'members.manage') and role in ('manager','cashier','inventory'));
create policy members_delete_admin on public.shop_members for delete to authenticated using (public.can_shop(shop_id,'members.manage') and role<>'owner');

create policy categories_select on public.product_categories for select to authenticated using (public.can_shop(shop_id,'products.read'));
create policy categories_write on public.product_categories for all to authenticated using (public.can_shop(shop_id,'products.manage')) with check (public.can_shop(shop_id,'products.manage'));

create policy products_select on public.products for select to authenticated using (public.can_shop(shop_id,'products.read'));
create policy products_insert on public.products for insert to authenticated with check (public.can_shop(shop_id,'products.manage'));
create policy products_update on public.products for update to authenticated using (public.can_shop(shop_id,'products.manage')) with check (public.can_shop(shop_id,'products.manage'));
-- No direct delete policy: archive products instead.

create policy product_costs_select on public.product_costs for select to authenticated using (public.can_shop(shop_id,'products.cost_view'));
create policy product_costs_insert on public.product_costs for insert to authenticated with check (public.can_shop(shop_id,'products.cost_edit'));
create policy product_costs_update on public.product_costs for update to authenticated using (public.can_shop(shop_id,'products.cost_edit')) with check (public.can_shop(shop_id,'products.cost_edit'));

drop policy if exists product_images_all on public.product_images;
create policy product_images_select on public.product_images for select to authenticated using (public.can_shop(shop_id,'products.read'));
create policy product_images_insert on public.product_images for insert to authenticated with check (public.can_shop(shop_id,'products.manage'));
create policy product_images_update on public.product_images for update to authenticated using (public.can_shop(shop_id,'products.manage')) with check (public.can_shop(shop_id,'products.manage'));
create policy product_images_delete on public.product_images for delete to authenticated using (public.can_shop(shop_id,'products.manage'));
create policy product_barcodes_select on public.product_barcodes for select to authenticated using (public.can_shop(shop_id,'products.read'));
create policy product_barcodes_manage on public.product_barcodes for all to authenticated using (public.can_shop(shop_id,'products.manage')) with check (public.can_shop(shop_id,'products.manage'));
create policy embeddings_manage on public.product_image_embeddings for all to authenticated using (public.can_shop(shop_id,'products.manage')) with check (public.can_shop(shop_id,'products.manage'));

create policy inventory_balances_select on public.inventory_balances for select to authenticated using (public.can_shop(shop_id,'inventory.read'));
-- Inventory balance writes must go through RPCs only.
create policy inventory_movements_select on public.inventory_movements for select to authenticated using (public.can_shop(shop_id,'inventory.read'));

create policy suppliers_all on public.suppliers for all to authenticated using (public.can_shop(shop_id,'suppliers.manage')) with check (public.can_shop(shop_id,'suppliers.manage'));
create policy customers_select on public.customers for select to authenticated using (public.can_shop(shop_id,'customers.read'));
create policy customers_insert on public.customers for insert to authenticated with check (public.can_shop(shop_id,'customers.create'));
create policy customers_update on public.customers for update to authenticated using (public.can_shop(shop_id,'customers.manage')) with check (public.can_shop(shop_id,'customers.manage'));

create policy purchases_select on public.purchases for select to authenticated using (public.can_shop(shop_id,'purchases.read'));
create policy purchase_items_select on public.purchase_items for select to authenticated using (public.can_shop(shop_id,'purchases.read'));
create policy purchase_payments_select on public.purchase_payments for select to authenticated using (public.can_shop(shop_id,'purchases.read'));
create policy supplier_ledger_select on public.supplier_ledger for select to authenticated using (public.can_shop(shop_id,'purchases.read'));
create policy sales_select on public.sales for select to authenticated using (public.can_shop(shop_id,'sales.read'));
create policy sale_items_select on public.sale_items for select to authenticated using (public.can_shop(shop_id,'sales.read'));
create policy sale_costs_select on public.sale_item_costs for select to authenticated using (public.can_shop(shop_id,'products.cost_view'));
create policy sale_payments_select on public.sale_payments for select to authenticated using (public.can_shop(shop_id,'sales.read'));
create policy ledger_select on public.customer_ledger for select to authenticated using (public.can_shop(shop_id,'customers.read'));
create policy installments_select on public.installment_plans for select to authenticated using (public.can_shop(shop_id,'customers.read'));
create policy installment_schedule_select on public.installment_schedule for select to authenticated using (public.can_shop(shop_id,'customers.read'));
create policy returns_select on public.returns for select to authenticated using (public.can_shop(shop_id,'returns.read'));
create policy return_items_select on public.return_items for select to authenticated using (public.can_shop(shop_id,'returns.read'));

create policy expenses_select on public.expenses for select to authenticated using (public.can_shop(shop_id,'expenses.read'));
create policy expense_payments_select on public.expense_payments for select to authenticated using (public.can_shop(shop_id,'expenses.read'));
create policy expense_occurrences_select on public.expense_occurrences for select to authenticated using (public.can_shop(shop_id,'expenses.read'));
create policy expenses_insert on public.expenses for insert to authenticated with check (public.can_shop(shop_id,'expenses.manage'));
create policy expenses_update on public.expenses for update to authenticated using (public.can_shop(shop_id,'expenses.manage')) with check (public.can_shop(shop_id,'expenses.manage'));

-- Prevent clients from forging an already-paid expense or modifying the paid ledger fields.
revoke insert, update, delete on public.expenses from anon, authenticated;
grant insert (shop_id,title,category,amount,currency,due_date) on public.expenses to authenticated;
grant update (title,category,amount,currency,due_date) on public.expenses to authenticated;

create policy recurring_expenses_all on public.recurring_expense_templates for all to authenticated using (public.can_shop(shop_id,'expenses.manage')) with check (public.can_shop(shop_id,'expenses.manage'));

create policy cash_sessions_select on public.cash_sessions for select to authenticated using (public.can_shop(shop_id,'cash.read') and (user_id=auth.uid() or public.can_shop(shop_id,'cash.manage')));
create policy cash_movements_select on public.cash_movements for select to authenticated using (public.can_shop(shop_id,'cash.read') and (created_by=auth.uid() or public.can_shop(shop_id,'cash.manage')));
create policy settings_read on public.app_settings for select to authenticated using (public.is_shop_member(shop_id));
create policy settings_update on public.app_settings for update to authenticated using (public.can_shop(shop_id,'shop.manage')) with check (public.can_shop(shop_id,'shop.manage'));
create policy invoice_sequences_select on public.invoice_sequences for select to authenticated using (public.is_shop_member(shop_id));
create policy audit_logs_select on public.audit_logs for select to authenticated using (public.can_shop(shop_id,'audit.read'));

-- Once a payment is recorded, preserve the historical amount, currency and conversion rate.
create or replace function public.set_product_actor()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;
create trigger set_product_actor_before_update
before update on public.products for each row execute function public.set_product_actor();

create or replace function public.set_product_cost_actor()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_by := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;
create trigger set_product_cost_actor_before_update
before update on public.product_costs for each row execute function public.set_product_cost_actor();

create or replace function public.guard_paid_expense_amount()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (new.amount is distinct from old.amount
      or new.currency is distinct from old.currency
      or new.fx_to_yer is distinct from old.fx_to_yer)
     and exists (select 1 from public.expense_payments ep where ep.shop_id=old.shop_id and ep.expense_id=old.id) then
    raise exception 'لا يمكن تغيير قيمة أو عملة أو سعر صرف مصروف بعد تسجيل دفعة له';
  end if;
  return new;
end;
$$;
create trigger guard_paid_expense_amount_before_update
before update on public.expenses for each row execute function public.guard_paid_expense_amount();

-- Trigger timestamps and audit trails.
do $$
declare t text;
begin
  foreach t in array array['profiles','shops','shop_members','product_categories','products','suppliers','customers','expenses','recurring_expense_templates','app_settings'] loop
    execute format('create trigger %I before update on public.%I for each row execute function public.set_updated_at()', 'set_updated_at_'||t, t);
  end loop;
end $$;
create trigger audit_products after insert or update or delete on public.products for each row execute function public.audit_row_change();
create trigger audit_sales after insert or update or delete on public.sales for each row execute function public.audit_row_change();
create trigger audit_purchases after insert or update or delete on public.purchases for each row execute function public.audit_row_change();
create trigger audit_expenses after insert or update or delete on public.expenses for each row execute function public.audit_row_change();
create trigger audit_customers after insert or update or delete on public.customers for each row execute function public.audit_row_change();

-- Prevent direct writes to ledger-like tables from authenticated clients.
revoke insert, update, delete on public.inventory_balances, public.inventory_movements,
  public.sales, public.sale_items, public.sale_item_costs, public.sale_payments,
  public.customer_ledger, public.purchases, public.purchase_items,
  public.returns, public.return_items, public.cash_movements, public.invoice_sequences,
  public.purchase_payments, public.supplier_ledger, public.expense_payments, public.expense_occurrences
from anon, authenticated;

-- Product creation must use the atomic RPC so a product cannot exist without its cost/balance rows.
revoke insert, update, delete on public.products from anon, authenticated;
grant select on public.products to authenticated;
grant update (sku,name,description,category_id,brand,sale_price_yer,low_stock_threshold,is_active,is_archived) on public.products to authenticated;

-- Cost rows cannot be inserted or moved by the client; only an authorized cost editor can change cost fields.
revoke insert, update, delete on public.product_costs from anon, authenticated;
grant select on public.product_costs to authenticated;
grant update (average_cost_yer,last_purchase_cost_yer) on public.product_costs to authenticated;

-- RPC execution grants. Security-definer functions still check auth.uid() and membership.
revoke all on function public.can_view_profile(uuid) from public;
grant execute on function public.can_view_profile(uuid) to authenticated;
revoke all on function public.can_shop(uuid,text) from public;
grant execute on function public.can_shop(uuid,text) to authenticated;
revoke all on function public.is_shop_member(uuid) from public;
grant execute on function public.is_shop_member(uuid) to authenticated;
revoke all on function public.bootstrap_shop(text,text) from public;
grant execute on function public.bootstrap_shop(text,text) to authenticated;
revoke all on function public.create_product(uuid,text,numeric,numeric,integer,text,integer,uuid,text,text,text,uuid) from public;
grant execute on function public.create_product(uuid,text,numeric,numeric,integer,text,integer,uuid,text,text,text,uuid) to authenticated;
revoke all on function public.adjust_stock(uuid,uuid,integer,text,text,uuid) from public;
grant execute on function public.adjust_stock(uuid,uuid,integer,text,text,uuid) to authenticated;
revoke all on function public.create_sale(uuid,uuid,char,numeric,numeric,jsonb,jsonb,uuid) from public;
grant execute on function public.create_sale(uuid,uuid,char,numeric,numeric,jsonb,jsonb,uuid) to authenticated;
revoke all on function public.receive_purchase(uuid,uuid,text,char,numeric,jsonb,numeric,uuid) from public;
grant execute on function public.receive_purchase(uuid,uuid,text,char,numeric,jsonb,numeric,uuid) to authenticated;
revoke all on function public.collect_customer_payment(uuid,uuid,uuid,numeric,char,text,uuid) from public;
grant execute on function public.collect_customer_payment(uuid,uuid,uuid,numeric,char,text,uuid) to authenticated;
revoke all on function public.process_return(uuid,uuid,text,jsonb,numeric,text,uuid) from public;
grant execute on function public.process_return(uuid,uuid,text,jsonb,numeric,text,uuid) to authenticated;
revoke all on function public.pay_expense(uuid,uuid,numeric,text,uuid) from public;
grant execute on function public.pay_expense(uuid,uuid,numeric,text,uuid) to authenticated;
revoke all on function public.generate_expense_occurrences(uuid,date) from public;
grant execute on function public.generate_expense_occurrences(uuid,date) to authenticated;
revoke all on function public.open_cash_session(uuid,numeric) from public;
grant execute on function public.open_cash_session(uuid,numeric) to authenticated;
revoke all on function public.close_cash_session(uuid,uuid,numeric,text) from public;
grant execute on function public.close_cash_session(uuid,uuid,numeric,text) to authenticated;
revoke all on function public.report_financial_summary(uuid,timestamptz,timestamptz,char,numeric) from public;
grant execute on function public.report_financial_summary(uuid,timestamptz,timestamptz,char,numeric) to authenticated;
revoke all on function public.create_installment_plan(uuid,uuid,integer,date) from public;
grant execute on function public.create_installment_plan(uuid,uuid,integer,date) to authenticated;
revoke all on function public.match_product_image_embeddings(uuid,extensions.vector,integer) from public;
grant execute on function public.match_product_image_embeddings(uuid,extensions.vector,integer) to authenticated;
revoke all on function public.dashboard_summary(uuid) from public;
grant execute on function public.dashboard_summary(uuid) to authenticated;

commit;
