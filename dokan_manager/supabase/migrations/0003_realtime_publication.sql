-- Expose shop-scoped table changes through Supabase Realtime.
-- RLS still applies to Realtime subscriptions; publication membership alone grants no row access.
begin;

do $$
declare
  v_table text;
  v_tables text[] := array[
    'products', 'inventory_balances', 'inventory_movements', 'sales', 'sale_items',
    'sale_payments', 'customers', 'returns', 'expenses', 'expense_payments',
    'purchases', 'cash_sessions', 'cash_movements'
  ];
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'create publication supabase_realtime';
  end if;

  foreach v_table in array v_tables loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = v_table
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
end $$;

commit;
