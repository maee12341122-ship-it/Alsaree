-- Private product and shop assets bucket. Files use paths: <shop_uuid>/products/<filename>
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('shop-assets','shop-assets',false,10485760,array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set public=false,file_size_limit=10485760,
  allowed_mime_types=array['image/jpeg','image/png','image/webp','application/pdf'];

create policy shop_assets_read_member
on storage.objects for select to authenticated
using (
  bucket_id='shop-assets'
  and public.is_shop_member((storage.foldername(name))[1]::uuid)
);

create policy shop_assets_insert_product_manager
on storage.objects for insert to authenticated
with check (
  bucket_id='shop-assets'
  and public.can_shop((storage.foldername(name))[1]::uuid,'products.manage')
);

create policy shop_assets_update_product_manager
on storage.objects for update to authenticated
using (
  bucket_id='shop-assets'
  and public.can_shop((storage.foldername(name))[1]::uuid,'products.manage')
)
with check (
  bucket_id='shop-assets'
  and public.can_shop((storage.foldername(name))[1]::uuid,'products.manage')
);

create policy shop_assets_delete_product_manager
on storage.objects for delete to authenticated
using (
  bucket_id='shop-assets'
  and public.can_shop((storage.foldername(name))[1]::uuid,'products.manage')
);
