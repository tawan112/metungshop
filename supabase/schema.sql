-- MetungShop schema. Run in Supabase SQL Editor as postgres.
create extension if not exists pgcrypto;
create table if not exists public.profiles(
 id uuid primary key references auth.users(id) on delete cascade,
 username text not null check(username=lower(username)), created_at timestamptz not null default now()
);
create unique index if not exists profiles_username_lower_uidx on public.profiles(lower(username));
create table if not exists public.shop_settings(
 user_id uuid primary key references auth.users(id) on delete cascade,
 shop_name text not null default 'ร้านของฉัน', payment_qr_url text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.products(
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 name text not null check(length(trim(name))>0), description text, image_url text, price numeric(12,2) not null check(price>=0),
 is_active boolean not null default true, low_stock_threshold numeric(12,3) not null default 0 check(low_stock_threshold>=0), created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.business_days(
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 business_date date not null, created_at timestamptz not null default now(), unique(user_id,business_date)
);
create table if not exists public.sales(
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 business_day_id uuid not null references public.business_days(id) on delete restrict,
 client_request_id uuid not null, total numeric(14,2) not null default 0 check(total>=0), status text not null default 'completed' check(status in('completed','cancelled')),
 created_at timestamptz not null default now(), cancelled_at timestamptz, unique(user_id,client_request_id)
);
create table if not exists public.sale_items(
 id uuid primary key default gen_random_uuid(), sale_id uuid not null references public.sales(id) on delete cascade,
 product_id uuid not null references public.products(id) on delete restrict, product_name text not null,
 unit_price numeric(12,2) not null check(unit_price>=0), quantity numeric(12,3) not null check(quantity>0), line_total numeric(14,2) not null check(line_total>=0)
);
create table if not exists public.stock_movements(
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 product_id uuid not null references public.products(id) on delete restrict, quantity numeric(12,3) not null check(quantity<>0), note text,
 created_at timestamptz not null default now()
);
create index if not exists sales_day_idx on public.sales(user_id,business_day_id,created_at desc);
create index if not exists sale_items_sale_idx on public.sale_items(sale_id);
create index if not exists stock_product_time_idx on public.stock_movements(user_id,product_id,created_at desc);

create or replace function public.provision_metungshop_user() returns trigger language plpgsql security definer set search_path=public,auth as $$
declare v_username text;
begin
 v_username:=lower(coalesce(nullif(new.raw_user_meta_data->>'username',''),split_part(new.email,'@',1)));
 insert into public.profiles(id,username) values(new.id,v_username) on conflict(id) do nothing;
 insert into public.shop_settings(user_id,shop_name) values(new.id,coalesce(nullif(new.raw_user_meta_data->>'shop_name',''),'ร้านของฉัน')) on conflict(user_id) do nothing;
 return new;
end$$;
drop trigger if exists on_auth_user_created_metungshop on auth.users;
create trigger on_auth_user_created_metungshop after insert on auth.users for each row execute function public.provision_metungshop_user();

create or replace function public.touch_updated_at() returns trigger language plpgsql as $$begin new.updated_at=now();return new;end$$;
drop trigger if exists products_touch on public.products;
create trigger products_touch before update on public.products for each row execute function public.touch_updated_at();
drop trigger if exists settings_touch on public.shop_settings;
create trigger settings_touch before update on public.shop_settings for each row execute function public.touch_updated_at();

-- Sale and its item snapshots are created atomically. The unique client id makes retries idempotent.
create or replace function public.create_sale(p_business_day_id uuid,p_client_request_id uuid,p_items jsonb)
returns public.sales language plpgsql security invoker set search_path=public as $$
declare v_user uuid:=auth.uid();v_sale public.sales;v_item jsonb;v_product public.products;v_qty numeric;v_total numeric:=0;v_line numeric;v_inserted integer;
begin
 if v_user is null then raise exception 'ต้องเข้าสู่ระบบ';end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'กรุณาเลือกสินค้า';end if;
 insert into public.sales(user_id,business_day_id,client_request_id,total) values(v_user,p_business_day_id,p_client_request_id,0) on conflict(user_id,client_request_id) do nothing returning * into v_sale;
 get diagnostics v_inserted=row_count;
 if v_inserted=0 then select * into v_sale from public.sales where user_id=v_user and client_request_id=p_client_request_id;return v_sale;end if;
 if not exists(select 1 from public.business_days where id=p_business_day_id and user_id=v_user) then raise exception 'ไม่พบวันขาย';end if;
 for v_item in select value from jsonb_array_elements(p_items) loop
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and user_id=v_user and is_active for update;
   if not found then raise exception 'ไม่พบสินค้า หรือสินค้าถูกซ่อน';end if;
   v_qty:=(v_item->>'quantity')::numeric;
   if v_qty<=0 then raise exception 'จำนวนสินค้าต้องมากกว่า 0';end if;
   v_line:=round(v_product.price*v_qty,2);v_total:=v_total+v_line;
   insert into public.sale_items(sale_id,product_id,product_name,unit_price,quantity,line_total) values(v_sale.id,v_product.id,v_product.name,v_product.price,v_qty,v_line);
 end loop;
 update public.sales set total=round(v_total,2) where id=v_sale.id returning * into v_sale;
 return v_sale;
end$$;
create or replace function public.cancel_sale(p_sale_id uuid) returns public.sales language plpgsql security invoker set search_path=public as $$
declare v_sale public.sales;
begin
 update public.sales set status='cancelled',cancelled_at=now() where id=p_sale_id and user_id=auth.uid() and status='completed' returning * into v_sale;
 if not found then select * into v_sale from public.sales where id=p_sale_id and user_id=auth.uid();if not found then raise exception 'ไม่พบรายการขาย';end if;end if;
 return v_sale;
end$$;

alter table public.profiles enable row level security;
alter table public.shop_settings enable row level security;
alter table public.products enable row level security;
alter table public.business_days enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.stock_movements enable row level security;
drop policy if exists profiles_own on public.profiles;create policy profiles_own on public.profiles for all using(id=auth.uid()) with check(id=auth.uid());
drop policy if exists settings_own on public.shop_settings;create policy settings_own on public.shop_settings for all using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists products_own on public.products;create policy products_own on public.products for all using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists days_own on public.business_days;create policy days_own on public.business_days for all using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists sales_own on public.sales;create policy sales_own on public.sales for all using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists items_own on public.sale_items;create policy items_own on public.sale_items for all using(exists(select 1 from public.sales s where s.id=sale_id and s.user_id=auth.uid())) with check(exists(select 1 from public.sales s where s.id=sale_id and s.user_id=auth.uid()));
drop policy if exists movements_own on public.stock_movements;create policy movements_own on public.stock_movements for all using(user_id=auth.uid()) with check(user_id=auth.uid());
revoke all on function public.create_sale(uuid,uuid,jsonb) from public,anon;grant execute on function public.create_sale(uuid,uuid,jsonb) to authenticated;
revoke all on function public.cancel_sale(uuid) from public,anon;grant execute on function public.cancel_sale(uuid) to authenticated;

-- Buckets allow public image reads. All writes remain scoped to the authenticated owner's UUID path.
insert into storage.buckets(id,name,public) values('product-images','product-images',true),('shop-qr','shop-qr',true) on conflict(id) do update set public=true;
drop policy if exists product_images_read on storage.objects;create policy product_images_read on storage.objects for select to authenticated using(bucket_id='product-images' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists product_images_write on storage.objects;create policy product_images_write on storage.objects for insert to authenticated with check(bucket_id='product-images' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists product_images_update on storage.objects;create policy product_images_update on storage.objects for update to authenticated using(bucket_id='product-images' and (storage.foldername(name))[1]=auth.uid()::text) with check(bucket_id='product-images' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists product_images_delete on storage.objects;create policy product_images_delete on storage.objects for delete to authenticated using(bucket_id='product-images' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists shop_qr_read on storage.objects;create policy shop_qr_read on storage.objects for select to authenticated using(bucket_id='shop-qr' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists shop_qr_write on storage.objects;create policy shop_qr_write on storage.objects for insert to authenticated with check(bucket_id='shop-qr' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists shop_qr_update on storage.objects;create policy shop_qr_update on storage.objects for update to authenticated using(bucket_id='shop-qr' and (storage.foldername(name))[1]=auth.uid()::text) with check(bucket_id='shop-qr' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists shop_qr_delete on storage.objects;create policy shop_qr_delete on storage.objects for delete to authenticated using(bucket_id='shop-qr' and (storage.foldername(name))[1]=auth.uid()::text);
-- Realtime is enabled for live sales and product changes. Ignore duplicate publication membership.
do $$begin alter publication supabase_realtime add table public.products;exception when duplicate_object then null;when undefined_object then null;end$$;
do $$begin alter publication supabase_realtime add table public.sales;exception when duplicate_object then null;when undefined_object then null;end$$;
