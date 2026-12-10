-- =====================================================
-- SASP TEU — Sloupec verified_at (tlačítko Ověřit)
-- =====================================================
-- Čas posledního ověření vozidla tlačítkem Ověřit. Díky němu se v historii
-- pozná "Ověřeno" (změnil se verified_at) od běžné úpravy (verified_at beze změny).
-- Už nasazeno jako migrace add_vehicles_verified_at. Bezpečné spustit opakovaně.
-- =====================================================

alter table public.vehicles add column if not exists verified_at timestamptz;
