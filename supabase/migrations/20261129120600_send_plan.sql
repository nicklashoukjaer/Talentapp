-- ── Send planen til holdet ──────────────────────────────────────────────
--
-- To ting i ét kald, så de ikke kan komme fra hinanden: planen markeres
-- som sendt, og de tilmeldte får besked. Blev beskeden sendt uden at
-- planen blev markeret, kunne træneren sende den igen og igen.
--
-- Kun den der må styre træningen kan sende. SECURITY DEFINER går uden om
-- RLS, så adgangen tjekkes udtrykkeligt her.
--
-- Beskedtypen 'training_plan' er en enum-værdi, og den SKAL tilføjes i sin
-- egen kørsel (se 20261129120500). Mangler den, markeres planen som sendt
-- og der returneres -1, så skærmen kan sige det som det er frem for at
-- kalde en halv handling for en succes.
--
-- @returns Antal der fik besked, eller -1 hvis beskedtypen mangler.
create or replace function public.send_plan(p_training_id uuid)
returns int
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_titel     text;
  v_antal     int;
  v_kan_sende boolean;
begin
  if not public.can_manage_training(p_training_id) then
    raise exception 'Du må ikke sende planen for denne træning'
      using errcode = '42501';
  end if;

  select t.titel into v_titel
    from public.trainings t where t.id = p_training_id;
  if not found then
    raise exception 'Træningen findes ikke' using errcode = 'P0002';
  end if;

  -- Der skal være noget at sende. Ellers ville holdet få en besked om en
  -- plan der ikke findes.
  if not exists (select 1 from public.training_rounds r
                  where r.training_id = p_training_id) then
    raise exception 'Der er ingen runder at sende endnu'
      using errcode = 'P0001';
  end if;

  update public.training_boards
     set plan_sendt_at = now()
   where training_id = p_training_id;

  -- Tavlen behøver ikke findes: planen kan være lagt af en træner der
  -- aldrig åbnede opsætningen.
  if not found then
    insert into public.training_boards (training_id, plan_sendt_at, oprettet_af)
    values (p_training_id, now(), auth.uid())
    on conflict (training_id) do update set plan_sendt_at = now();
  end if;

  select exists (
    select 1 from pg_enum e
      join pg_type t on t.oid = e.enumtypid
     where t.typname = 'notif_kind' and e.enumlabel = 'training_plan')
    into v_kan_sende;

  if not v_kan_sende then
    return -1;
  end if;

  insert into public.notifications (recipient_id, kind, titel, body, data)
  select tp.user_id,
         'training_plan',
         'Planen er klar: ' || coalesce(v_titel, 'træning'),
         'Se hvem du spiller med i hver runde',
         jsonb_build_object('training_id', p_training_id)
    from public.training_participants tp
   where tp.training_id = p_training_id
     and tp.status = 'tilmeldt';

  get diagnostics v_antal = row_count;
  return v_antal;
end;
$$;

revoke all on function public.send_plan(uuid) from public;
grant execute on function public.send_plan(uuid) to authenticated;

comment on function public.send_plan(uuid) is
  'Markerer trænings-planen som sendt og giver de tilmeldte besked. '
  'Returnerer -1 hvis beskedtypen training_plan mangler i notif_kind.';
