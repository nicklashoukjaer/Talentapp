-- ── gem_runde skal også gemme siden ─────────────────────────────────────
--
-- Funktionen indsætter en fast kolonneliste fra jsonb'et. Sendte appen en
-- `side` med uden dette, blev den tavst smidt væk — opstillingen ville se
-- rigtig ud på skærmen og komme tilbage uden sider efter en genindlæsning.
--
-- Resten af funktionen er ordret den samme: versionstjek, adgangstjek og
-- sletning-plus-indsættelse i én transaktion.
create or replace function public.gem_runde(
  p_round_id uuid,
  p_slots    jsonb,
  p_version  int default null
)
returns int
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_training uuid;
  v_version  int;
begin
  select training_id, version
    into v_training, v_version
    from public.training_rounds
   where id = p_round_id
   for update;

  if not found then
    raise exception 'Runden findes ikke' using errcode = 'P0002';
  end if;

  if not public.can_manage_training(v_training) then
    raise exception 'Du må ikke ændre denne trænings tavle'
      using errcode = '42501';
  end if;

  if p_version is not null and p_version <> v_version then
    raise exception
      'Tavlen er ændret af en anden imens. Hent den forfra og prøv igen.'
      using errcode = '40001';
  end if;

  delete from public.training_round_slots where round_id = p_round_id;

  insert into public.training_round_slots
         (round_id, bane, par, laast, user_id, guest_id, side)
  select p_round_id,
         nullif(e->>'bane', '')::int,
         nullif(e->>'par',  '')::int,
         coalesce((e->>'laast')::boolean, false),
         nullif(e->>'user_id',  '')::uuid,
         nullif(e->>'guest_id', '')::uuid,
         nullif(e->>'side', '')
    from jsonb_array_elements(coalesce(p_slots, '[]'::jsonb)) e;

  update public.training_rounds
     set version = version + 1
   where id = p_round_id
   returning version into v_version;

  return v_version;
end;
$$;

comment on function public.gem_runde(uuid, jsonb, int) is
  'Erstatter alle pladser i en runde atomart, med versionstjek. Gemmer '
  'også hvilken side hver spiller står i.';
