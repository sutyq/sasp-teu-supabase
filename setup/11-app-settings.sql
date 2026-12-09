-- =====================================================
-- SASP TEU — Nastavení appky (datum pro štítek "Neověřeno")
-- =====================================================
-- Tabulka klíč/hodnota. Čtou ji officeři, měnit smí jen admin.
-- Klíč stale_before = datum (RRRR-MM-DD): vozidla s poslední úpravou před tímto
-- datem dostanou na kartě štítek "Neověřeno". Prázdná hodnota = štítek vypnutý.
-- Už nasazeno jako migrace add_app_settings_stale_before. Bezpečné spustit opakovaně.
-- Vyžaduje current_user_is_admin() ze setup/06-roster-privacy.sql.
-- =====================================================

create table if not exists public.app_settings (
  key        text primary key,
  value      text,
  updated_at timestamptz default now(),
  updated_by text
);
alter table public.app_settings enable row level security;

drop policy if exists app_settings_read_officers on public.app_settings;
create policy app_settings_read_officers on public.app_settings for select to authenticated
  using ((auth.jwt() ->> 'email') in (select email from public.officers));

drop policy if exists app_settings_admin_insert on public.app_settings;
create policy app_settings_admin_insert on public.app_settings for insert to authenticated
  with check (public.current_user_is_admin());

drop policy if exists app_settings_admin_update on public.app_settings;
create policy app_settings_admin_update on public.app_settings for update to authenticated
  using (public.current_user_is_admin()) with check (public.current_user_is_admin());

drop policy if exists app_settings_admin_delete on public.app_settings;
create policy app_settings_admin_delete on public.app_settings for delete to authenticated
  using (public.current_user_is_admin());

insert into public.app_settings (key, value, updated_by) values ('stale_before', '2026-11-05', 'system')
  on conflict (key) do nothing;

do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'app_settings') then
    alter publication supabase_realtime add table public.app_settings;
  end if;
end $$;
