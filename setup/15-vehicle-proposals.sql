-- =====================================================
-- SASP TEU — nový lokátor navrhuje officer, objeví se až po schválení adminem
-- =====================================================
-- Navazuje na 14-admin-only-responses.sql. Už nasazeno.
-- 1) response_suggestions může nést celé nové auto (sloupec new_vehicle, vehicle_id je pak NULL).
--    Auto se do tabulky vehicles zapíše až při schválení (resolve_response_suggestion).
-- 2) Trigger: neadmin nesmí vložit nový lokátor ani přepnout non-lokátor na lokátor.
-- =====================================================

alter table public.response_suggestions alter column vehicle_id drop not null;
alter table public.response_suggestions add column if not exists new_vehicle jsonb;
alter table public.response_suggestions drop constraint if exists response_suggestions_target_check;
alter table public.response_suggestions add constraint response_suggestions_target_check
  check ((vehicle_id is not null) <> (new_vehicle is not null));

create or replace function public.vehicles_responses_admin_only() returns trigger
language plpgsql
set search_path = public
as $$
begin
  if (auth.jwt() ->> 'email') is null or current_user_is_admin() then
    return new;
  end if;
  if new.non_locator then
    return new;
  end if;
  if tg_op = 'INSERT' or old.non_locator then
    raise exception 'Nový lokátor smí vytvořit jen admin (officer ho navrhne)' using errcode = '42501';
  elsif new.responses is distinct from old.responses then
    raise exception 'Response lokátorů mohou měnit jen admini' using errcode = '42501';
  end if;
  return new;
end;
$$;

create or replace function public.resolve_response_suggestion(p_id uuid, p_approve boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s response_suggestions%rowtype;
  me text := auth.jwt() ->> 'email';
begin
  if not current_user_is_admin() then
    raise exception 'Jen admin' using errcode = '42501';
  end if;
  select * into s from response_suggestions where id = p_id and status = 'pending' for update;
  if not found then
    raise exception 'Návrh už neexistuje nebo byl vyřízen';
  end if;
  if p_approve then
    if s.new_vehicle is not null then
      if exists (select 1 from vehicles where id = s.new_vehicle->>'id') then
        raise exception 'Vozidlo s tímto ID už existuje';
      end if;
      insert into vehicles (id, vehicle, tier, responses, notes, image, non_locator, updated_by)
      values (s.new_vehicle->>'id', s.new_vehicle->>'vehicle', s.new_vehicle->>'tier', s.responses,
              coalesce(s.new_vehicle->>'notes', ''), s.new_vehicle->>'image', false, s.created_by);
    else
      update vehicles set responses = s.responses, updated_by = me where id = s.vehicle_id;
    end if;
  end if;
  update response_suggestions
     set status = case when p_approve then 'approved' else 'rejected' end,
         resolved_by = me, resolved_at = now()
   where id = p_id;
end;
$$;
