-- ── Hvad svarede OneSignal? ──────────────────────────────────────────────
--
-- Push-notifikationer fejlede TAVST. Edge-funktionen skrev fejl med
-- console.error, og de kan kun ses ved at åbne funktionens logvindue i
-- Supabase. Imens svarede OneSignal på hvert eneste kald:
--
--   {"id":"…","external_id":null,
--    "errors":{"invalid_aliases":{"external_id":[…]}}}
--
-- Ingen `recipients` i svaret overhovedet — altså nul leveringer, hver
-- gang, i ugevis. Ingen opdagede det, fordi man kun opdager en udeblevet
-- notifikation hvis man ved at den skulle være kommet.
--
-- Her gemmes svaret, så en udeblevet levering kan ses frem for at skulle
-- gættes.
create table if not exists public.push_log (
  id          bigint generated always as identity primary key,
  kind        text not null,
  -- Hvor mange abonnementer blev der sendt til, og hvor mange tog
  -- OneSignal imod.
  antal_maal  int not null default 0,
  antal_ok    int,
  -- Abonnementer OneSignal afviste. Typisk afmeldte eller slettede.
  afviste     text[] not null default '{}',
  status      int,
  svar        text,
  oprettet_at timestamptz not null default now()
);

create index if not exists push_log_tid_idx
  on public.push_log (oprettet_at desc);

comment on table public.push_log is
  'Svaret fra OneSignal på hvert push. Uden den fejler leveringer tavst.';

-- ── Adgang ──────────────────────────────────────────────────────────────
-- Kun staff må læse den. Selve skrivningen sker fra edge-funktionen med
-- service role, som går uden om RLS.
alter table public.push_log enable row level security;

drop policy if exists "push_log_staff" on public.push_log;
create policy "push_log_staff" on public.push_log
  for select using (public.is_staff());

-- ── Rydder op efter sig selv ────────────────────────────────────────────
-- Loggen er til fejlsøgning, ikke til historik. Uden en grænse vokser den
-- for evigt.
create or replace function public.ryd_push_log()
returns void
language sql
security definer
set search_path to 'public'
as $$
  delete from public.push_log
   where oprettet_at < now() - interval '30 days';
$$;

comment on function public.ryd_push_log() is
  'Sletter push-log ældre end 30 dage. Loggen er til fejlsøgning.';
