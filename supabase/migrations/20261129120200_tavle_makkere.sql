-- ── Makkere: Lunar eller frit ───────────────────────────────────────────
--
-- "Mixet / Opdelt" betød ikke noget for dem der brugte det. Det reelle
-- valg er, HVEM man spiller med: sine Lunar-makkere eller frit — og det
-- er noget andet end om holdene blandes, som nu ligger pr. runde.
--
-- brug_faste_par bliver stående. Den er ikke i brug (nul aktive faste par
-- i basen), men en kolonne der har stået i produktionen fjernes ikke for
-- at spare plads.
alter table public.training_boards
  add column if not exists makkere text not null default 'lunar';

alter table public.training_boards
  drop constraint if exists training_boards_makkere_check;
alter table public.training_boards
  add constraint training_boards_makkere_check
  check (makkere in ('lunar', 'frit'));

-- Planen er sendt til holdet. Null = kladde. Det er hele forskellen
-- mellem 'draft' og 'sent': der skal ikke en parallel plan-tabel til,
-- når runderne allerede kan forberedes på forhånd.
alter table public.training_boards
  add column if not exists plan_sendt_at timestamptz;

comment on column public.training_boards.makkere is
  'lunar = makkeren vælges blandt spillerens Lunar-makkere. frit = alle '
  'kan spille med alle.';
comment on column public.training_boards.plan_sendt_at is
  'Hvornår planen blev sendt til holdet. Null = kladde.';
