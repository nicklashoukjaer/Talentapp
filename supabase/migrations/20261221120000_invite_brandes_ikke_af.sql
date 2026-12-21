-- ── En invitation må ikke brændes af når den bare bliver kigget på ───────
--
-- FEJLEN: indloes_invite blev kaldt af HomeShell for ENHVER der er logget
-- ind, så snart appen blev åbnet med ?invite=<token> i adressen. Åbnede
-- træneren sit eget link for at se om det virkede, blev engangs-linket
-- brugt op af træneren selv. Modtageren fik derefter at vide at
-- "Invitationen er allerede brugt. Bed om et nyt link."
--
-- Værre endnu: appen gemmer tokenet i browserens lager, så det blev også
-- indløst ved NÆSTE opstart af appen i den browser — også selvom fanen
-- blev lukket med det samme.
--
-- Rettelsen holdes i databasen og ikke kun i skærmen. Det er her den ikke
-- kan omgås, og det er her den gælder uanset hvilken udgave af appen der
-- kalder.
--
-- To tilfælde returnerer nu holdets navn UDEN at markere linket som brugt:
--
--   • Den der kalder er allerede på holdet. Så er der intet at gøre, og
--     der er ingen grund til at bruge linket op.
--   • Den der kalder er staff. Trænere og admins OPRETTER invitationer;
--     de har aldrig brug for at indløse en. Det er dem der kommer til at
--     åbne linket for at tjekke det.
--
-- Resten er ordret som før.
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

  -- Lås rækken, så to samtidige forsøg ikke begge kan bruge den.
  select i.group_id into v_group
    from public.invites i
   where i.token = p_token and i.brugt_at is null
   for update;

  if v_group is null then
    raise exception 'Invitationen er brugt eller findes ikke'
      using errcode = 'P0002';
  end if;

  select navn into v_navn from public.groups where id = v_group;

  -- Allerede på holdet: intet at gøre, og linket bliver stående.
  if exists (select 1 from public.group_members gm
              where gm.group_id = v_group and gm.user_id = auth.uid()) then
    return v_navn;
  end if;

  -- Staff opretter invitationer; de indløser dem ikke. Uden dette brænder
  -- et "virker linket nu?" linket af.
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

comment on function public.indloes_invite(uuid) is
  'Sætter den indloggede på invitationens hold og bruger linket op. '
  'Staff og dem der allerede er på holdet får navnet uden at linket '
  'bruges — ellers brændte et tjek af linket det af.';
