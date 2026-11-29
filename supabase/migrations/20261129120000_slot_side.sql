-- ── Hvilken side står spilleren i? ───────────────────────────────────────
--
-- I padel har et par en venstre- og en højrespiller, og det er ikke en
-- detalje: de fleste kan kun det ene. Hidtil kendte appen godt spillerens
-- foretrukne side (profiles.spiller_side) og brugte den til at DANNE par
-- — men den gemte ikke, hvem der endte hvor. Et par var to rækker der
-- delte (runde, bane, par), og så var sandheden væk.
--
-- Det gør to ting umulige: at vise opstillingen som den faktisk er, og at
-- bytte om på venstre og højre i et par.
--
-- Null betyder "ikke angivet". Alle gamle rækker har null, og de tegnes
-- uændret — en runde fra oktober får ikke pludselig en side på sig som
-- ingen har valgt.
alter table public.training_round_slots
  add column if not exists side text;

-- To regler i én check: værdien skal være gyldig, og en spiller der
-- sidder over (bane og par er null) kan ikke stå i en side. num_nonnulls
-- frem for "is null and" — samme grund som i slot_plads_eller_baenk:
-- en CHECK der ender på NULL godkendes af Postgres.
alter table public.training_round_slots
  drop constraint if exists slot_side_gyldig;
alter table public.training_round_slots
  add constraint slot_side_gyldig
  check (
    side is null
    or (side in ('venstre', 'hoejre') and num_nonnulls(bane, par) = 2)
  );

-- Samme side to gange i ét par kan ikke forekomme. Partielt indeks, så de
-- gamle rækker med null ikke rammes — og Postgres regner i forvejen to
-- null-værdier som forskellige, så bænken er heller ikke i vejen.
create unique index if not exists training_round_slots_side_unik
  on public.training_round_slots (round_id, bane, par, side)
  where side is not null;

comment on column public.training_round_slots.side is
  'Banehalvdel i parret: venstre / hoejre. Null = ikke angivet (gamle '
  'runder) eller spilleren sidder over.';
