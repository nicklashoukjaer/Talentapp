-- ── Planen skal også nå en telefon ──────────────────────────────────────
--
-- send_plan skrev kun til notifications-tabellen, altså klokken inde i
-- appen. Der blev aldrig kaldt private.post_notify, og edge-funktionen
-- havde ingen case for 'training_plan'. Spillerne fik derfor kun besked,
-- hvis de selv åbnede appen og kiggede — og pointen med at sende planen er
-- netop at de ikke skal det.
--
-- Resten af funktionen er uændret, inklusive -1 når beskedtypen mangler.
create or replace function public.send_plan(p_training_id uuid)
returns int
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_titel     text;
  v_start     timestamptz;
  v_runder    int;
  v_antal     int;
  v_kan_sende boolean;
  v_modtagere uuid[];
begin
  if not public.can_manage_training(p_training_id) then
    raise exception 'Du må ikke sende planen for denne træning'
      using errcode = '42501';
  end if;

  select t.titel, t.start_tid into v_titel, v_start
    from public.trainings t where t.id = p_training_id;
  if not found then
    raise exception 'Træningen findes ikke' using errcode = 'P0002';
  end if;

  select count(*) into v_runder
    from public.training_rounds r where r.training_id = p_training_id;
  if v_runder = 0 then
    raise exception 'Der er ingen runder at sende endnu'
      using errcode = 'P0001';
  end if;

  update public.training_boards
     set plan_sendt_at = now()
   where training_id = p_training_id;

  if not found then
    insert into public.training_boards (training_id, plan_sendt_at, oprettet_af)
    values (p_training_id, now(), auth.uid())
    on conflict (training_id) do update set plan_sendt_at = now();
  end if;

  select array_agg(distinct tp.user_id) into v_modtagere
    from public.training_participants tp
   where tp.training_id = p_training_id
     and tp.status = 'tilmeldt';

  if v_modtagere is null then
    return 0;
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
  select m,
         'training_plan',
         'Planen er klar: ' || coalesce(v_titel, 'træning'),
         'Se hvem du spiller med i hver runde',
         jsonb_build_object('training_id', p_training_id)
    from unnest(v_modtagere) as m;

  get diagnostics v_antal = row_count;

  -- Og ud på telefonerne. Samme mønster som de øvrige beskedtyper.
  perform private.post_notify(
    'training_plan',
    jsonb_build_object(
      'titel',      coalesce(v_titel, 'Træning'),
      'start_tid',  v_start,
      '_runder',    v_runder,
      '_modtagere', to_jsonb(v_modtagere)
    )::json);

  return v_antal;
end;
$$;

comment on function public.send_plan(uuid) is
  'Markerer trænings-planen som sendt, skriver til klokken OG sender push. '
  'Returnerer -1 hvis beskedtypen training_plan mangler i notif_kind.';
