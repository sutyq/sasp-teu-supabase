-- =====================================================
-- SASP TEU — Vrácení změny vozidla z activity logu
-- =====================================================
-- revert_vehicle_change(log_id, force) — jen admin. Podle záznamu v activity_log:
--   update -> vrátí vozidlo do stavu "before" (včetně updated_at a verified_at)
--   delete -> znovu vytvoří smazané vozidlo
--   create -> smaže vytvořené vozidlo
-- Pokud se vozidlo od té změny ještě měnilo, skončí chybou KONFLIKT (appka se zeptá
-- a zavolá znovu s force = true). Samotné vrácení se zapíše do logu jako běžná změna.
-- Trigger set_updated_at() jinak vždy nastavuje updated_at = now(); během vrácení se
-- přepne přes transakční nastavení app.restore_updated_at (klient ho nastavit nemůže).
-- Už nasazeno. Vyžaduje current_user_is_admin() ze setup/06-roster-privacy.sql.
-- =====================================================

create or replace function public.set_updated_at() returns trigger language plpgsql as $$
begin
  -- revert_vehicle_change() obnovuje i původní updated_at; jinak se vždy nastaví na now()
  if coalesce(current_setting('app.restore_updated_at', true), '') = '1' then
    return new;
  end if;
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.revert_vehicle_change(p_log_id uuid, p_force boolean default false)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  l activity_log%rowtype;
  b jsonb;
  a jsonb;
  cur vehicles%rowtype;
  skip text[] := array['updated_at', 'updated_by', 'verified_at'];
  cur_cmp jsonb;
begin
  if not current_user_is_admin() then
    raise exception 'Pouze admin';
  end if;

  select * into l from activity_log where id = p_log_id;
  if not found then raise exception 'Záznam v logu neexistuje'; end if;
  if l.entity_type <> 'vehicle' then raise exception 'Vrátit lze jen změny vozidel'; end if;

  b := l.changes -> 'before';
  a := l.changes -> 'after';

  if l.action = 'update' then
    if b is null or a is null then raise exception 'Záznam neobsahuje data pro vrácení'; end if;
    select * into cur from vehicles where id = l.entity_id;
    if not found then raise exception 'Vozidlo už neexistuje'; end if;

    select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) into cur_cmp
      from jsonb_each(to_jsonb(cur)) as e(k, v)
     where a ? k and not (k = any (skip));
    if not p_force and cur_cmp is distinct from (a - skip) then
      raise exception 'KONFLIKT: vozidlo se od této změny ještě měnilo';
    end if;

    perform set_config('app.restore_updated_at', '1', true);
    update vehicles set
      vehicle      = case when b ? 'vehicle'      then b ->> 'vehicle'                          else vehicle end,
      tier         = case when b ? 'tier'         then b ->> 'tier'                             else tier end,
      responses    = case when b ? 'responses'    then coalesce(b -> 'responses', '[]'::jsonb)  else responses end,
      notes        = case when b ? 'notes'        then b ->> 'notes'                            else notes end,
      image        = case when b ? 'image'        then b ->> 'image'                            else image end,
      non_locator  = case when b ? 'non_locator'  then coalesce((b ->> 'non_locator')::boolean, false) else non_locator end,
      updated_by   = case when b ? 'updated_by'   then b ->> 'updated_by'                       else updated_by end,
      verified_at  = case when b ? 'verified_at'  then (b ->> 'verified_at')::timestamptz       else verified_at end,
      updated_at   = case when b ? 'updated_at'   then (b ->> 'updated_at')::timestamptz        else updated_at end
    where id = l.entity_id;
    perform set_config('app.restore_updated_at', '', true);
    return 'restored';

  elsif l.action = 'delete' then
    if b is null then raise exception 'Záznam neobsahuje data pro obnovení'; end if;
    if exists (select 1 from vehicles where id = l.entity_id) then
      raise exception 'Vozidlo s tímto ID už existuje';
    end if;
    insert into vehicles (id, vehicle, tier, responses, notes, image, non_locator, updated_by, verified_at, created_at, updated_at)
    values (
      l.entity_id, b ->> 'vehicle', b ->> 'tier', coalesce(b -> 'responses', '[]'::jsonb),
      coalesce(b ->> 'notes', ''), b ->> 'image', coalesce((b ->> 'non_locator')::boolean, false),
      b ->> 'updated_by', (b ->> 'verified_at')::timestamptz,
      coalesce((b ->> 'created_at')::timestamptz, now()), coalesce((b ->> 'updated_at')::timestamptz, now())
    );
    return 'recreated';

  elsif l.action = 'create' then
    select * into cur from vehicles where id = l.entity_id;
    if not found then raise exception 'Vozidlo už neexistuje'; end if;
    if not p_force and (to_jsonb(cur) - skip - 'created_at') is distinct from (a - skip - 'created_at') then
      raise exception 'KONFLIKT: vozidlo se od vytvoření ještě měnilo';
    end if;
    delete from vehicles where id = l.entity_id;
    return 'removed';
  end if;

  raise exception 'Neznámá akce %', l.action;
end;
$$;

revoke all on function public.revert_vehicle_change(uuid, boolean) from public, anon;
grant execute on function public.revert_vehicle_change(uuid, boolean) to authenticated;
