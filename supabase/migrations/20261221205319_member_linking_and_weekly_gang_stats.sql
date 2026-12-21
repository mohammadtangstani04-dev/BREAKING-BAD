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
