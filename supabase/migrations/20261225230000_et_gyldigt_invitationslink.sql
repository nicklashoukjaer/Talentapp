-- ── Ét gyldigt invitationslink pr. hold ─────────────────────────────────
--
-- "Inviter til hold" lavede et `insert` hver gang, og de gamle links blev
-- ved med at virke. Tre tryk gav tre nøgler til holdet, der alle sammen
-- flød rundt — og troede man at det gamle var erstattet og sendte det nye,
-- virkede BEGGE.
--
-- Nu annulleres holdets tidligere ubrugte links, når der laves et nyt. Der
-- er altid præcis ét gyldigt: det nyeste.
--
-- Annulleret frem for slettet. Det sker automatisk og usynligt, og så er
-- det værd at kunne se bagefter at linket fandtes, hvem der lavede det, og
-- hvornår det holdt op med at gælde. `brugt_at` ville være forkert at
-- bruge: den betyder "nogen oprettede sig med den".
alter table public.invites
  add column if not exists annulleret_at timestamptz;

comment on column public.invites.annulleret_at is
  'Hvornår linket blev sat ud af kraft, fordi der blev lavet et nyt til '
  'holdet. Null = ikke annulleret.';

-- ── Et link er kun gyldigt hvis det hverken er brugt eller annulleret ────
create or replace function public.invite_info(p_token uuid)
returns table (gyldig boolean, hold text)
language sql
stable
security definer
set search_path to 'public'
as $$
  select (i.brugt_at is null and i.annulleret_at is null) as gyldig,
         g.navn as hold
    from public.invites i
    join public.groups g on g.id = i.group_id
   where i.token = p_token;
$$;

grant execute on function public.invite_info(uuid) to anon, authenticated;

-- ── Indløsningen skal respektere annulleringen ──────────────────────────
-- Resten er ordret som før, inklusive at staff og dem der allerede er på
-- holdet ikke bruger linket op.
create or replace function public.indloes_invite(p_token uuid)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_group uuid;
  v_navn  text;
begin
  if auth.uid() is null then
    raise exception 'Du skal være logget ind' using errcode = '42501';
  end if;

  select i.group_id into v_group
    from public.invites i
   where i.token = p_token
     and i.brugt_at is null
     and i.annulleret_at is null
   for update;

  if v_group is null then
    raise exception 'Invitationen er brugt eller findes ikke'
      using errcode = 'P0002';
  end if;

  select navn into v_navn from public.groups where id = v_group;

  if exists (select 1 from public.group_members gm
              where gm.group_id = v_group and gm.user_id = auth.uid()) then
    return v_navn;
  end if;

  if public.is_staff() then
    return v_navn;
  end if;

  insert into public.group_members (group_id, user_id, is_captain, is_trainer)
  values (v_group, auth.uid(), false, false)
  on conflict do nothing;

  update public.invites
     set brugt_at = now(), brugt_af = auth.uid()
   where token = p_token;

  return v_navn;
end;
$$;

-- ── Opret et link, og sæt de gamle ud af kraft ──────────────────────────
--
-- De to ting hører sammen og sker derfor i ÉT kald. Gjorde skærmen det i
-- to trin, kunne den nå at oprette det nye og fejle på annulleringen — og
-- så stod vi med to gyldige links og troede der var ét.
create or replace function public.opret_invite(p_group_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_token uuid;
begin
  -- Samme regel som RLS på tabellen: kun staff.
  if not public.is_staff() then
    raise exception 'Du må ikke oprette invitationer'
      using errcode = '42501';
  end if;

  if not exists (select 1 from public.groups g where g.id = p_group_id) then
    raise exception 'Holdet findes ikke' using errcode = 'P0002';
  end if;

  update public.invites
     set annulleret_at = now()
   where group_id = p_group_id
     and brugt_at is null
     and annulleret_at is null;

  insert into public.invites (group_id, oprettet_af)
  values (p_group_id, auth.uid())
  returning token into v_token;

  return v_token;
end;
$$;

revoke all on function public.opret_invite(uuid) from public;
grant execute on function public.opret_invite(uuid) to authenticated;

comment on function public.opret_invite(uuid) is
  'Laver et nyt invitationslink til holdet og annullerer holdets '
  'tidligere ubrugte, så der kun er ét gyldigt ad gangen.';
