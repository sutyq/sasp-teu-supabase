-- =====================================================
-- SASP TEU — Response u lokátorů mění jen admin, officeři navrhují
-- =====================================================
-- 1) Trigger vehicles_responses_admin_only: u lokátorů (non_locator = false) smí sloupec
--    "responses" měnit jen admin. Officer může vozidlo upravovat dál, ale nový lokátor
--    musí mít responses = [] a u existujícího se responses nesmí změnit.
--    Non-lokátory (non_locator = true) se netýkají. Bez JWT (SQL editor, service role) se
--    trigger přeskočí.
-- 2) Tabulka response_suggestions: officer navrhne novou podobu response, admin ji schválí
--    nebo zamítne přes resolve_response_suggestion().
-- Už nasazeno. Vyžaduje current_user_is_admin() ze setup/06-roster-privacy.sql.
-- =====================================================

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
    if new.responses is distinct from '[]'::jsonb then
      raise exception 'Response lokátorů mohou měnit jen admini' using errcode = '42501';
    end if;
  elsif new.responses is distinct from old.responses then
    raise exception 'Response lokátorů mohou měnit jen admini' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists vehicles_responses_admin_only on public.vehicles;
create trigger vehicles_responses_admin_only
  before insert or update on public.vehicles
  for each row execute function public.vehicles_responses_admin_only();

create table if not exists public.response_suggestions (
  id uuid primary key default gen_random_uuid(),
  vehicle_id text not null references public.vehicles(id) on delete cascade,
  responses jsonb not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_by text not null,
  created_at timestamptz not null default now(),
  resolved_by text,
  resolved_at timestamptz
);

alter table public.response_suggestions enable row level security;

create policy response_suggestions_read on public.response_suggestions
  for select using ((auth.jwt() ->> 'email') in (select email from public.officers));

create policy response_suggestions_insert on public.response_suggestions
  for insert with check (
    (auth.jwt() ->> 'email') in (select email from public.officers)
    and created_by = (auth.jwt() ->> 'email')
    and status = 'pending'
  );

create policy response_suggestions_delete_own_pending on public.response_suggestions
  for delete using (created_by = (auth.jwt() ->> 'email') and status = 'pending');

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
    update vehicles set responses = s.responses, updated_by = me where id = s.vehicle_id;
  end if;
  update response_suggestions
     set status = case when p_approve then 'approved' else 'rejected' end,
         resolved_by = me, resolved_at = now()
   where id = p_id;
end;
$$;

revoke all on function public.resolve_response_suggestion(uuid, boolean) from public, anon;
grant execute on function public.resolve_response_suggestion(uuid, boolean) to authenticated;

alter publication supabase_realtime add table public.response_suggestions;
