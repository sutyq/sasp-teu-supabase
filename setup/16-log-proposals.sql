-- =====================================================
-- SASP TEU — návrhy response / nových aut v activity_log
-- =====================================================
-- Navazuje na 14 a 15. Už nasazeno.
-- action 'suggest'  — officer odeslal návrh (changes.before/after = auto před a po návrhu,
--                     u nového auta before = null)
-- action 'approve'  — admin návrh schválil (changes.proposed_by = jméno navrhovatele)
-- action 'reject'   — admin návrh zamítl
-- Samotná změna vozidla po schválení se loguje jako dřív (create/update od admina).
-- =====================================================

create or replace function public.log_response_suggestion() returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v vehicles%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_id text;
  v_name text;
begin
  if new.new_vehicle is not null then
    v_id := new.new_vehicle->>'id';
    v_name := new.new_vehicle->>'vehicle';
    v_before := null;
    v_after := new.new_vehicle || jsonb_build_object('responses', new.responses);
  else
    select * into v from vehicles where id = new.vehicle_id;
    v_id := new.vehicle_id;
    v_name := v.vehicle;
    v_before := to_jsonb(v);
    v_after := to_jsonb(v) || jsonb_build_object('responses', new.responses);
  end if;
  insert into activity_log (actor_email, action, entity_type, entity_id, entity_name, changes)
  values (new.created_by, 'suggest', 'vehicle', v_id, v_name,
          jsonb_build_object('before', v_before, 'after', v_after));
  return new;
end;
$$;

drop trigger if exists response_suggestions_log on public.response_suggestions;
create trigger response_suggestions_log
  after insert on public.response_suggestions
  for each row execute function public.log_response_suggestion();

create or replace function public.resolve_response_suggestion(p_id uuid, p_approve boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s response_suggestions%rowtype;
  me text := auth.jwt() ->> 'email';
  v_id text;
  v_name text;
  v_by text;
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

  v_id := coalesce(s.vehicle_id, s.new_vehicle->>'id');
  v_name := coalesce(s.new_vehicle->>'vehicle', (select vehicle from vehicles where id = s.vehicle_id));
  select coalesce(display_name, email) into v_by from officers where email = s.created_by;
  insert into activity_log (actor_email, action, entity_type, entity_id, entity_name, changes)
  values (me, case when p_approve then 'approve' else 'reject' end, 'vehicle', v_id, v_name,
          jsonb_build_object('proposed_by', coalesce(v_by, s.created_by)));
end;
$$;
