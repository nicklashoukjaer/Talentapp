-- ── Lunar-makkere ───────────────────────────────────────────────────────
--
-- Afløser `faste_par`. Et fast par bandt én spiller til ÉN makker, og det
-- svarede ikke til virkeligheden: i Lunar Ligaen har hver spiller typisk
-- to-tre makkere, og pointen med træningen er at skifte mellem dem.
--
-- Derfor et loft på tre i stedet for et krav om præcis én.
--
-- Forholdet er gensidigt og gemmes derfor ÉN gang, sorteret — som
-- par_kemi og faste_par. Er Fuglsang Kesses Lunar-makker, er Kesse også
-- Fuglsangs; to rækker kunne nå at være uenige om det.
--
-- Pr. hold, fordi de samme to spillere godt kan være Lunar-makkere på T2
-- uden at være det på T1.
create table if not exists public.lunar_makkere (
  group_id     uuid not null references public.groups(id)   on delete cascade,
  spiller_lav  uuid not null references public.profiles(id) on delete cascade,
  spiller_hoej uuid not null references public.profiles(id) on delete cascade,

  oprettet_af  uuid references public.profiles(id) on delete set null,
  oprettet_at  timestamptz not null default now(),

  primary key (group_id, spiller_lav, spiller_hoej),
  constraint lunar_makkere_sorteret check (spiller_lav < spiller_hoej)
);

comment on table public.lunar_makkere is
  'Hvem er Lunar-makkere på et hold. Gensidigt, højst tre pr. spiller. '
  'Afløser faste_par.';

-- ── Højst tre makkere pr. spiller pr. hold ──────────────────────────────
--
-- Spilleren kan stå som `lav` i den ene række og `hoej` i den næste, så
-- et unikt indeks kan ikke tælle det. Samme greb som
-- tjek_fast_par_entydigt: en trigger der tæller begge kolonner.
create or replace function public.tjek_lunar_makker_loft()
returns trigger
language plpgsql
as $$
declare
  v_id    uuid;
  v_antal int;
  v_navn  text;
begin
  foreach v_id in array array[new.spiller_lav, new.spiller_hoej] loop
    select count(*) into v_antal
      from public.lunar_makkere m
     where m.group_id = new.group_id
       and (m.spiller_lav = v_id or m.spiller_hoej = v_id)
       -- Ved UPDATE tæller rækken ikke sig selv med.
       and (m.group_id, m.spiller_lav, m.spiller_hoej)
           is distinct from (new.group_id, new.spiller_lav, new.spiller_hoej);

    if v_antal >= 3 then
      select p.navn into v_navn from public.profiles p where p.id = v_id;
      raise exception
        '% har allerede tre Lunar-makkere på holdet. Fjern en først.',
        coalesce(v_navn, 'Spilleren')
        using errcode = '23505';
    end if;
  end loop;
  return new;
end;
$$;

drop trigger if exists trg_lunar_makker_loft on public.lunar_makkere;
create trigger trg_lunar_makker_loft
  before insert or update on public.lunar_makkere
  for each row execute function public.tjek_lunar_makker_loft();

-- ── Adgang ──────────────────────────────────────────────────────────────
-- Som faste_par: alle indloggede må se dem, kun trænere, admins og
-- kaptajner må ændre dem.
alter table public.lunar_makkere enable row level security;

drop policy if exists "lunar_makkere_laes" on public.lunar_makkere;
create policy "lunar_makkere_laes" on public.lunar_makkere
  for select using (auth.uid() is not null);

drop policy if exists "lunar_makkere_styr" on public.lunar_makkere;
create policy "lunar_makkere_styr" on public.lunar_makkere
  for all using (public.is_staff() or public.is_captain())
      with check (public.is_staff() or public.is_captain());

-- ── Overflytning af faste par ───────────────────────────────────────────
--
-- Der er nul aktive faste par i produktionen, så dette flytter i praksis
-- ingenting. Det står her alligevel: skulle nogen oprette et fast par
-- mellem at migrationen skrives og køres, må det ikke falde på gulvet.
-- faste_par-rækkerne slettes IKKE.
insert into public.lunar_makkere
       (group_id, spiller_lav, spiller_hoej, oprettet_af, oprettet_at)
select f.group_id, f.spiller_lav, f.spiller_hoej, f.oprettet_af, f.oprettet_at
  from public.faste_par f
 where f.aktiv
on conflict do nothing;
