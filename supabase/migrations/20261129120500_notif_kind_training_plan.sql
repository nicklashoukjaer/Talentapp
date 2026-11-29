-- TRIN 1 ── Ny beskedtype. SKAL køres helt alene ─────────────────────────
-- Postgres tillader ikke at BRUGE en ny enum-værdi i samme transaktion som
-- den oprettes. Derfor står den her som den eneste sætning i sin egen
-- kørsel, præcis som training_svar og de øvrige.

alter type public.notif_kind add value if not exists 'training_plan';
