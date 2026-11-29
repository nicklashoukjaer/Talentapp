-- ── Blandet eller holdvis — pr. runde ───────────────────────────────────
--
-- Tilstanden sad hidtil på tavlen: hele træningen var enten "mixet" eller
-- "opdelt". Men det er netop runde for runde, det er interessant — øv
-- Lunar-opstillingerne i runde 1, bland holdene i runde 2.
--
-- Den gamle training_boards.tilstand bliver stående urørt. Tre af de fem
-- tavler i basen står på 'opdelt', og de skal kunne læses som de blev
-- gemt; der skrives bare ikke til den mere.
--
-- 'blandet' som standard svarer til 'mixet', så de elleve runder der
-- findes i forvejen opfører sig uændret.
alter table public.training_rounds
  add column if not exists tilstand text not null default 'blandet';

alter table public.training_rounds
  drop constraint if exists training_rounds_tilstand_check;
alter table public.training_rounds
  add constraint training_rounds_tilstand_check
  check (tilstand in ('blandet', 'holdvis'));

comment on column public.training_rounds.tilstand is
  'blandet = holdene fordeles på tværs. holdvis = hvert hold på sin egen '
  'bane (øvelse af Lunar-opstillinger).';
