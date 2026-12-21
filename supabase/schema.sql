create extension if not exists pgcrypto;
create table if not exists public.crew_profiles(id uuid primary key references auth.users(id) on delete cascade,display_name text not null default 'عضو جدید',email text,role text not null default 'member' check(role in('member','admin','leader')),status text not null default 'pending' check(status in('pending','active','rejected','suspended')),created_at timestamptz not null default now());
create table if not exists public.weekly_reports(id uuid primary key default gen_random_uuid(),user_id uuid not null references public.crew_profiles(id) on delete cascade,title text not null,body text not null,points integer not null default 0 check(points>=0),events_count integer not null default 0 check(events_count>=0),created_at timestamptz not null default now());
create table if not exists public.crew_transactions(id uuid primary key default gen_random_uuid(),note text not null,amount bigint not null check(amount>0),type text not null check(type in('income','expense')),created_by uuid not null references public.crew_profiles(id),created_at timestamptz not null default now());
create table if not exists public.crew_media(id uuid primary key default gen_random_uuid(),user_id uuid not null references public.crew_profiles(id) on delete cascade,title text not null,storage_path text not null,public_url text not null,mime_type text not null,created_at timestamptz not null default now());
create or replace function public.is_crew_admin() returns boolean language sql stable security definer set search_path=public as $$select exists(select 1 from public.crew_profiles where id=auth.uid() and status='active' and role in('admin','leader'));$$;
create or replace function public.is_crew_active() returns boolean language sql stable security definer set search_path=public as $$select exists(select 1 from public.crew_profiles where id=auth.uid() and status='active');$$;
create or replace function public.create_crew_profile() returns trigger language plpgsql security definer set search_path=public as $$begin insert into public.crew_profiles(id,display_name,email) values(new.id,coalesce(new.raw_user_meta_data->>'display_name','عضو جدید'),new.email) on conflict(id) do nothing;return new;end;$$;
drop trigger if exists on_auth_user_created_crew on auth.users;
create trigger on_auth_user_created_crew after insert on auth.users for each row execute procedure public.create_crew_profile();
alter table public.crew_profiles enable row level security;
alter table public.weekly_reports enable row level security;
alter table public.crew_transactions enable row level security;
alter table public.crew_media enable row level security;
drop policy if exists "crew profiles select" on public.crew_profiles;
create policy "crew profiles select" on public.crew_profiles for select to authenticated using(public.is_crew_admin() or id=auth.uid());
drop policy if exists "crew profiles admin update" on public.crew_profiles;
create policy "crew profiles admin update" on public.crew_profiles for update to authenticated using(public.is_crew_admin()) with check(public.is_crew_admin());
drop policy if exists "crew reports read" on public.weekly_reports;
create policy "crew reports read" on public.weekly_reports for select to authenticated using(public.is_crew_active());
drop policy if exists "crew reports insert" on public.weekly_reports;
create policy "crew reports insert" on public.weekly_reports for insert to authenticated with check(user_id=auth.uid() and public.is_crew_active());
drop policy if exists "crew media read" on public.crew_media;
create policy "crew media read" on public.crew_media for select to authenticated using(public.is_crew_active());
drop policy if exists "crew media insert" on public.crew_media;
create policy "crew media insert" on public.crew_media for insert to authenticated with check(user_id=auth.uid() and public.is_crew_active());
drop policy if exists "crew transactions admin read" on public.crew_transactions;
create policy "crew transactions admin read" on public.crew_transactions for select to authenticated using(public.is_crew_admin());
drop policy if exists "crew transactions admin insert" on public.crew_transactions;
create policy "crew transactions admin insert" on public.crew_transactions for insert to authenticated with check(created_by=auth.uid() and public.is_crew_admin());
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('crew-media','crew-media',true,31457280,array['image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm']) on conflict(id) do update set public=true,file_size_limit=31457280,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists "crew media upload" on storage.objects;
create policy "crew media upload" on storage.objects for insert to authenticated with check(bucket_id='crew-media' and public.is_crew_active() and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "crew media public read" on storage.objects;
create policy "crew media public read" on storage.objects for select to public using(bucket_id='crew-media');
grant select,insert,update on public.crew_profiles to authenticated;
grant select,insert on public.weekly_reports to authenticated;
grant select,insert on public.crew_transactions to authenticated;
grant select,insert on public.crew_media to authenticated;
-- پس از اولین ثبت‌نام، ایمیل خودت را جایگزین کن و این دستور را اجرا کن:
-- update public.crew_profiles set role='leader',status='active' where email='YOUR_EMAIL';
-- اجازه تست اتصال API برای کاربران ناشناس؛ RLS هیچ ردیفی به anon نمایش نمی‌دهد.
grant usage on schema public to anon;
grant select on public.crew_profiles to anon;


-- Latest production upgrade (also saved under supabase/migrations/)
-- BREAKING BAD crew management: safe admin workflows
alter table public.weekly_reports
  add column if not exists status text not null default 'pending',
  add column if not exists reviewed_by uuid references public.crew_profiles(id) on delete set null,
  add column if not exists reviewed_at timestamptz;
do $$ begin
  alter table public.weekly_reports add constraint weekly_reports_status_check
  check (status in ('pending','approved','rejected'));
exception when duplicate_object then null; end $$;
create index if not exists weekly_reports_status_created_idx on public.weekly_reports(status,created_at desc);

create table if not exists public.crew_announcements (
 id uuid primary key default gen_random_uuid(),
 title text not null check(length(trim(title)) between 2 and 120),
 body text not null check(length(trim(body)) between 2 and 5000),
 is_pinned boolean not null default false,
 is_active boolean not null default true,
 created_by uuid not null references public.crew_profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists crew_announcements_active_created_idx on public.crew_announcements(is_active,is_pinned desc,created_at desc);
alter table public.crew_announcements enable row level security;

create table if not exists public.crew_audit_logs (
 id uuid primary key default gen_random_uuid(),
 actor_id uuid references public.crew_profiles(id) on delete set null,
 action text not null,
 target_type text not null,
 target_id text,
 details jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now()
);
create index if not exists crew_audit_logs_created_idx on public.crew_audit_logs(created_at desc);
alter table public.crew_audit_logs enable row level security;

create or replace function public.review_crew_report(p_report_id uuid,p_status text,p_points integer default 0)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_user uuid; v_title text;
begin
 if not public.is_crew_admin() then raise exception 'اجازه بررسی گزارش را ندارید'; end if;
 if p_status not in ('approved','rejected') or p_points<0 or p_points>10000 then raise exception 'وضعیت یا امتیاز معتبر نیست'; end if;
 update public.weekly_reports set status=p_status,points=case when p_status='approved' then p_points else 0 end,reviewed_by=auth.uid(),reviewed_at=now()
 where id=p_report_id and status='pending' returning user_id,title into v_user,v_title;
 if v_user is null then raise exception 'گزارش پیدا نشد یا قبلاً بررسی شده است'; end if;
 insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
 values(auth.uid(),'report_'||p_status,'weekly_reports',p_report_id::text,jsonb_build_object('title',v_title,'points',case when p_status='approved' then p_points else 0 end));
 return jsonb_build_object('success',true,'status',p_status);
end; $$;

create or replace function public.set_crew_member_role(p_user_id uuid,p_role text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_old_role text;
begin
 if not exists(select 1 from public.crew_profiles where id=auth.uid() and status='active' and role='leader') then raise exception 'فقط رهبر گروه می‌تواند نقش مدیران را تغییر دهد'; end if;
 if p_role not in ('member','admin') or p_user_id=auth.uid() then raise exception 'نقش انتخاب‌شده مجاز نیست'; end if;
 select role into v_old_role from public.crew_profiles where id=p_user_id for update;
 if v_old_role is null or v_old_role='leader' then raise exception 'عضو پیدا نشد یا نقش رهبر قابل تغییر نیست'; end if;
 update public.crew_profiles set role=p_role where id=p_user_id;
 insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
 values(auth.uid(),'member_role_changed','crew_profiles',p_user_id::text,jsonb_build_object('from',v_old_role,'to',p_role));
 return jsonb_build_object('success',true,'role',p_role);
end; $$;

create or replace function public.set_crew_member_status(p_user_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_target_role text; v_actor_role text;
begin
 select role into v_actor_role from public.crew_profiles where id=auth.uid() and status='active';
 if v_actor_role not in ('leader','admin') then raise exception 'اجازه مدیریت اعضا را ندارید'; end if;
 if p_status not in ('active','rejected','suspended') or p_user_id=auth.uid() then raise exception 'وضعیت انتخاب‌شده مجاز نیست'; end if;
 select role into v_target_role from public.crew_profiles where id=p_user_id for update;
 if v_target_role is null or v_target_role='leader' or (v_actor_role='admin' and v_target_role='admin') then raise exception 'این عضو قابل تغییر توسط حساب شما نیست'; end if;
 update public.crew_profiles set status=p_status where id=p_user_id;
 insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
 values(auth.uid(),'member_status_'||p_status,'crew_profiles',p_user_id::text,jsonb_build_object('previous_role',v_target_role));
 return jsonb_build_object('success',true,'status',p_status);
end; $$;

create or replace function public.record_crew_transaction(p_note text,p_amount bigint,p_type text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_balance bigint;
begin
 if not public.is_crew_admin() then raise exception 'اجازه ثبت تراکنش بودجه را ندارید'; end if;
 if length(trim(coalesce(p_note,'')))<2 or p_amount<=0 or p_amount>1000000000000 or p_type not in ('income','expense') then raise exception 'شرح، مبلغ یا نوع تراکنش معتبر نیست'; end if;
 perform pg_advisory_xact_lock(16962,17218);
 select coalesce(sum(case when type='income' then amount else -amount end),0) into v_balance from public.crew_transactions;
 if p_type='expense' and p_amount>v_balance then raise exception 'موجودی بودجه برای این هزینه کافی نیست'; end if;
 insert into public.crew_transactions(note,amount,type,created_by) values(trim(p_note),p_amount,p_type,auth.uid());
 v_balance:=v_balance+case when p_type='income' then p_amount else -p_amount end;
 insert into public.crew_audit_logs(actor_id,action,target_type,details)
 values(auth.uid(),'finance_'||p_type,'crew_transactions',jsonb_build_object('note',trim(p_note),'amount',p_amount,'balance_after',v_balance));
 return jsonb_build_object('success',true,'balance',v_balance);
end; $$;

revoke all on function public.create_crew_profile() from public,anon,authenticated;
revoke all on function public.is_crew_admin() from public,anon;
revoke all on function public.is_crew_active() from public,anon;
grant execute on function public.is_crew_admin() to authenticated;
grant execute on function public.is_crew_active() to authenticated;
revoke all on function public.review_crew_report(uuid,text,integer) from public,anon;
revoke all on function public.set_crew_member_role(uuid,text) from public,anon;
revoke all on function public.set_crew_member_status(uuid,text) from public,anon;
revoke all on function public.record_crew_transaction(text,bigint,text) from public,anon;
grant execute on function public.review_crew_report(uuid,text,integer) to authenticated;
grant execute on function public.set_crew_member_role(uuid,text) to authenticated;
grant execute on function public.set_crew_member_status(uuid,text) to authenticated;
grant execute on function public.record_crew_transaction(text,bigint,text) to authenticated;

drop policy if exists "crew announcements active read" on public.crew_announcements;
drop policy if exists "crew announcements admin manage" on public.crew_announcements;
create policy "crew announcements active read" on public.crew_announcements for select to authenticated using ((select public.is_crew_active()) and is_active);
create policy "crew announcements admin insert" on public.crew_announcements for insert to authenticated with check ((select public.is_crew_admin()) and created_by=(select auth.uid()));
create policy "crew announcements admin update" on public.crew_announcements for update to authenticated using ((select public.is_crew_admin())) with check ((select public.is_crew_admin()) and created_by=(select auth.uid()));
create policy "crew announcements admin delete" on public.crew_announcements for delete to authenticated using ((select public.is_crew_admin()));

drop policy if exists "crew profiles select" on public.crew_profiles;
create policy "crew profiles select" on public.crew_profiles for select to authenticated using ((select public.is_crew_admin()) or id=(select auth.uid()));
drop policy if exists "crew profiles admin update" on public.crew_profiles;
drop policy if exists "crew media insert" on public.crew_media;
create policy "crew media insert" on public.crew_media for insert to authenticated with check (user_id=(select auth.uid()) and (select public.is_crew_active()));
drop policy if exists "crew media read" on public.crew_media;
create policy "crew media read" on public.crew_media for select to authenticated using ((select public.is_crew_active()));
drop policy if exists "crew media admin delete" on public.crew_media;
create policy "crew media admin delete" on public.crew_media for delete to authenticated using ((select public.is_crew_admin()));
drop policy if exists "crew transactions admin read" on public.crew_transactions;
create policy "crew transactions admin read" on public.crew_transactions for select to authenticated using ((select public.is_crew_admin()));
drop policy if exists "crew transactions admin insert" on public.crew_transactions;
drop policy if exists "crew reports read" on public.weekly_reports;
create policy "crew reports read" on public.weekly_reports for select to authenticated using ((select public.is_crew_active()));
drop policy if exists "crew reports insert" on public.weekly_reports;
create policy "crew reports insert" on public.weekly_reports for insert to authenticated with check (user_id=(select auth.uid()) and (select public.is_crew_active()));

drop policy if exists "crew media storage admin delete" on storage.objects;
create policy "crew media storage admin delete" on storage.objects for delete to authenticated using (bucket_id='crew-media' and (select public.is_crew_admin()));
drop policy if exists "crew media upload" on storage.objects;
create policy "crew media upload" on storage.objects for insert to authenticated with check (bucket_id='crew-media' and (select public.is_crew_active()) and (storage.foldername(name))[1]=(select auth.uid())::text);
drop policy if exists "crew media public read" on storage.objects;
create policy "crew media public read" on storage.objects for select to public using (bucket_id='crew-media');
drop policy if exists "proof upload own folder" on storage.objects;
create policy "proof upload own folder" on storage.objects for insert to authenticated with check (bucket_id='activity-proofs' and (storage.foldername(name))[1]=(select auth.uid())::text and (select public.is_active_member()));
drop policy if exists "proof view own or managers" on storage.objects;
create policy "proof view own or managers" on storage.objects for select to authenticated using (bucket_id='activity-proofs' and ((storage.foldername(name))[1]=(select auth.uid())::text or (select public.current_role()) in ('leader','coleader','moderator')));

revoke all on table public.crew_profiles from anon,authenticated;
revoke all on table public.weekly_reports from anon,authenticated;
revoke all on table public.crew_transactions from anon,authenticated;
revoke all on table public.crew_media from anon,authenticated;
revoke all on table public.crew_announcements from anon,authenticated;
revoke all on table public.crew_audit_logs from anon,authenticated;
grant select on table public.crew_profiles to authenticated;
grant select,insert on table public.weekly_reports to authenticated;
grant select on table public.crew_transactions to authenticated;
grant select,insert,delete on table public.crew_media to authenticated;
grant select,insert,update,delete on table public.crew_announcements to authenticated;
grant select on table public.crew_audit_logs to authenticated;


-- Follow-up hardening applied after initial rollout
create or replace function public.set_crew_member_status(p_user_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_target_role text; v_actor_role text;
begin
 select role into v_actor_role from public.crew_profiles where id=auth.uid() and status='active';
 if coalesce(v_actor_role,'') not in ('leader','admin') then raise exception 'اجازه مدیریت اعضا را ندارید'; end if;
 if p_status not in ('active','rejected','suspended') or p_user_id=auth.uid() then raise exception 'وضعیت انتخاب‌شده مجاز نیست'; end if;
 select role into v_target_role from public.crew_profiles where id=p_user_id for update;
 if v_target_role is null or v_target_role='leader' or (v_actor_role='admin' and v_target_role='admin') then raise exception 'این عضو قابل تغییر توسط حساب شما نیست'; end if;
 update public.crew_profiles set status=p_status where id=p_user_id;
 insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
 values(auth.uid(),'member_status_'||p_status,'crew_profiles',p_user_id::text,jsonb_build_object('previous_role',v_target_role));
 return jsonb_build_object('success',true,'status',p_status);
end; $$;
create or replace function public.set_crew_member_role(p_user_id uuid,p_role text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_old_role text; v_target_status text;
begin
 if not exists(select 1 from public.crew_profiles where id=auth.uid() and status='active' and role='leader') then raise exception 'فقط رهبر گروه می‌تواند نقش مدیران را تغییر دهد'; end if;
 if p_role not in ('member','admin') or p_user_id=auth.uid() then raise exception 'نقش انتخاب‌شده مجاز نیست'; end if;
 select role,status into v_old_role,v_target_status from public.crew_profiles where id=p_user_id for update;
 if v_old_role is null or v_old_role='leader' then raise exception 'عضو پیدا نشد یا نقش رهبر قابل تغییر نیست'; end if;
 if p_role='admin' and v_target_status<>'active' then raise exception 'ابتدا عضو را فعال کنید، سپس دسترسی مدیریت بدهید'; end if;
 update public.crew_profiles set role=p_role where id=p_user_id;
 insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
 values(auth.uid(),'member_role_changed','crew_profiles',p_user_id::text,jsonb_build_object('from',v_old_role,'to',p_role));
 return jsonb_build_object('success',true,'role',p_role);
end; $$;
revoke all on function public.adjust_material(text,bigint,text,text) from public,anon,authenticated;
revoke all on function public.record_finance_transaction(bigint,text,uuid) from public,anon,authenticated;
revoke all on function public.review_activity_report(uuid,boolean,integer) from public,anon,authenticated;


-- Added member linking and weekly activity fields
-- Member sponsor linking and weekly in-game activity stats
alter table public.crew_profiles
  add column if not exists game_character text,
  add column if not exists requested_sponsor text,
  add column if not exists linked_member_id uuid references public.crew_profiles(id) on delete set null,
  add column if not exists linked_member_name text;

alter table public.weekly_reports
  add column if not exists wins_count integer not null default 0,
  add column if not exists resource_summary text not null default '';

do $$ begin
  alter table public.weekly_reports add constraint weekly_reports_wins_count_check check (wins_count >= 0);
exception when duplicate_object then null; end $$;

do $$ begin
  alter table public.weekly_reports add constraint weekly_reports_resource_summary_length_check check (length(resource_summary) <= 2000);
exception when duplicate_object then null; end $$;

create or replace function public.create_crew_profile()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.crew_profiles(id, display_name, email, game_character, requested_sponsor)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'display_name',''), 'عضو جدید'),
    new.email,
    nullif(trim(coalesce(new.raw_user_meta_data->>'game_character','')), ''),
    nullif(trim(coalesce(new.raw_user_meta_data->>'requested_sponsor','')), '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create or replace function public.approve_crew_member(p_user_id uuid, p_linked_member_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_target_status text; v_target_role text; v_linked_name text;
begin
  if not public.is_crew_admin() then raise exception 'اجازه تأیید عضویت را ندارید'; end if;
  if p_user_id is null or p_linked_member_id is null or p_user_id = p_linked_member_id then
    raise exception 'عضو و معرف معتبر انتخاب کنید';
  end if;
  select status, role into v_target_status, v_target_role
  from public.crew_profiles where id = p_user_id for update;
  if v_target_status is distinct from 'pending' or v_target_role is distinct from 'member' then
    raise exception 'این درخواست در انتظار تأیید نیست';
  end if;
  select display_name into v_linked_name from public.crew_profiles
  where id = p_linked_member_id and status = 'active' and role in ('member','admin','leader');
  if v_linked_name is null then raise exception 'عضو معرف باید یک عضو فعال گنگ باشد'; end if;
  update public.crew_profiles set status='active', linked_member_id=p_linked_member_id,
    linked_member_name=v_linked_name where id=p_user_id;
  insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
  values(auth.uid(),'member_approved_and_linked','crew_profiles',p_user_id::text,
    jsonb_build_object('linked_member_id',p_linked_member_id,'linked_member_name',v_linked_name));
  return jsonb_build_object('success',true,'linked_member_name',v_linked_name);
end;
$$;

create or replace function public.set_crew_member_status(p_user_id uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_target_role text; v_actor_role text; v_linked_member_id uuid;
begin
  select role into v_actor_role from public.crew_profiles
  where id=auth.uid() and status='active';
  if v_actor_role not in ('leader','admin') then raise exception 'اجازه مدیریت اعضا را ندارید'; end if;
  if p_status not in ('active','rejected','suspended') or p_user_id=auth.uid() then
    raise exception 'وضعیت انتخاب‌شده مجاز نیست';
  end if;
  select role,linked_member_id into v_target_role,v_linked_member_id
  from public.crew_profiles where id=p_user_id for update;
  if v_target_role is null or v_target_role='leader'
     or (v_actor_role='admin' and v_target_role='admin') then
    raise exception 'این عضو قابل تغییر توسط حساب شما نیست';
  end if;
  if p_status='active' and v_linked_member_id is null then
    raise exception 'ابتدا عضو معرف را به این حساب متصل کنید';
  end if;
  update public.crew_profiles set status=p_status where id=p_user_id;
  insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
  values(auth.uid(),'member_status_'||p_status,'crew_profiles',p_user_id::text,
    jsonb_build_object('previous_role',v_target_role));
  return jsonb_build_object('success',true,'status',p_status);
end;
$$;

revoke all on function public.create_crew_profile() from public, anon, authenticated;
revoke all on function public.approve_crew_member(uuid,uuid) from public, anon;
grant execute on function public.approve_crew_member(uuid,uuid) to authenticated;
revoke all on function public.set_crew_member_status(uuid,text) from public, anon;
grant execute on function public.set_crew_member_status(uuid,text) to authenticated;


-- Authorization hardening: reject null or inactive actor roles.
-- Close the NULL-role authorization edge case in member status changes.
create or replace function public.set_crew_member_status(p_user_id uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_target_role text; v_actor_role text; v_linked_member_id uuid;
begin
  select role into v_actor_role from public.crew_profiles
  where id=auth.uid() and status='active';
  if v_actor_role is null or v_actor_role not in ('leader','admin') then
    raise exception 'اجازه مدیریت اعضا را ندارید';
  end if;
  if p_status not in ('active','rejected','suspended') or p_user_id=auth.uid() then
    raise exception 'وضعیت انتخاب‌شده مجاز نیست';
  end if;
  select role,linked_member_id into v_target_role,v_linked_member_id
  from public.crew_profiles where id=p_user_id for update;
  if v_target_role is null or v_target_role='leader'
     or (v_actor_role='admin' and v_target_role='admin') then
    raise exception 'این عضو قابل تغییر توسط حساب شما نیست';
  end if;
  if p_status='active' and v_linked_member_id is null then
    raise exception 'ابتدا عضو معرف را به این حساب متصل کنید';
  end if;
  update public.crew_profiles set status=p_status where id=p_user_id;
  insert into public.crew_audit_logs(actor_id,action,target_type,target_id,details)
  values(auth.uid(),'member_status_'||p_status,'crew_profiles',p_user_id::text,
    jsonb_build_object('previous_role',v_target_role));
  return jsonb_build_object('success',true,'status',p_status);
end;
$$;
revoke all on function public.set_crew_member_status(uuid,text) from public, anon;
grant execute on function public.set_crew_member_status(uuid,text) to authenticated;
