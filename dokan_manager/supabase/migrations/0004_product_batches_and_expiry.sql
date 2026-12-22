-- Product-level traceability fields for the currently active/default batch.
alter table public.products
  add column if not exists manufactured_on date,
  add column if not exists expires_on date,
  add column if not exists batch_number text;

alter table public.products
  drop constraint if exists products_dates_valid;
alter table public.products
  add constraint products_dates_valid
  check (manufactured_on is null or expires_on is null or expires_on >= manufactured_on);

-- The baseline schema grants product updates by column; explicitly grant these new fields.
grant update (manufactured_on, expires_on, batch_number) on public.products to authenticated;

-- Preserve date/batch information on each received purchase line as well.
alter table public.purchase_items
  add column if not exists manufactured_on date,
  add column if not exists expires_on date,
  add column if not exists batch_number text;

alter table public.purchase_items
  drop constraint if exists purchase_items_dates_valid;
alter table public.purchase_items
  add constraint purchase_items_dates_valid
  check (manufactured_on is null or expires_on is null or expires_on >= manufactured_on);

create index if not exists products_shop_expiry_idx
  on public.products(shop_id, expires_on)
  where expires_on is not null and not is_archived;

create index if not exists products_shop_batch_idx
  on public.products(shop_id, batch_number)
  where batch_number is not null;

create index if not exists purchase_items_batch_idx
  on public.purchase_items(shop_id, product_id, expires_on)
  where expires_on is not null;

-- Wrapper keeps the existing atomic purchase RPC and adds the supplied lot metadata
-- in the same database transaction. The Flutter purchase screen sends one product
-- per receiving document; this function also supports multiple items with shared dates.
create or replace function public.receive_purchase_with_batch(
  p_shop_id uuid,
  p_supplier_id uuid,
  p_supplier_invoice_number text,
  p_currency char(3),
  p_fx_to_yer numeric,
  p_items jsonb,
  p_paid_amount numeric,
  p_idempotency_key uuid,
  p_manufactured_on date default null,
  p_expires_on date default null,
  p_batch_number text default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_result jsonb;
  v_purchase_id uuid;
  v_item jsonb;
  v_product_id uuid;
begin
  if p_manufactured_on is not null and p_expires_on is not null and p_expires_on < p_manufactured_on then
    raise exception 'تاريخ الانتهاء لا يمكن أن يسبق تاريخ الإنتاج';
  end if;

  v_result := public.receive_purchase(
    p_shop_id,
    p_supplier_id,
    p_supplier_invoice_number,
    p_currency,
    p_fx_to_yer,
    p_items,
    p_paid_amount,
    p_idempotency_key
  );
  v_purchase_id := (v_result->>'purchase_id')::uuid;

  for v_item in select value from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_product_id := (v_item->>'product_id')::uuid;
    update public.purchase_items
      set manufactured_on = p_manufactured_on,
          expires_on = p_expires_on,
          batch_number = nullif(trim(coalesce(p_batch_number, '')), '')
      where shop_id = p_shop_id and purchase_id = v_purchase_id and product_id = v_product_id;

    update public.products
      set manufactured_on = coalesce(p_manufactured_on, manufactured_on),
          expires_on = coalesce(p_expires_on, expires_on),
          batch_number = coalesce(nullif(trim(coalesce(p_batch_number, '')), ''), batch_number),
          updated_at = now()
      where shop_id = p_shop_id and id = v_product_id;
  end loop;

  return v_result;
end;
$$;

revoke all on function public.receive_purchase_with_batch(uuid,uuid,text,char,numeric,jsonb,numeric,uuid,date,date,text) from public;
grant execute on function public.receive_purchase_with_batch(uuid,uuid,text,char,numeric,jsonb,numeric,uuid,date,date,text) to authenticated;
