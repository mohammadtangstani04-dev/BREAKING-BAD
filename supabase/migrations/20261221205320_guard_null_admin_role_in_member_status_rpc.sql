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
