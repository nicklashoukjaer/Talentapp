// ─────────────────────────────────────────────────────────────────────────────
// Edge Function: notify
//
// Sender push-notifikationer via OneSignal når der oprettes en ny række i
// trainings / polls / fines. Kaldes af en database-trigger (pg_net) på INSERT —
// se supabase/migrations/*_notify_push.sql.
//
// Krævede secrets (sæt med `supabase secrets set ...`):
//   ONESIGNAL_APP_ID        = b404a88c-5684-4650-bff4-a72d84892a00
//   ONESIGNAL_REST_API_KEY  = <REST API Key fra OneSignal → Settings → Keys & IDs>
//   NOTIFY_WEBHOOK_SECRET   = <vilkårlig hemmelig streng, samme som i SQL'en>
//
// Deploy:  supabase functions deploy notify --no-verify-jwt
// (--no-verify-jwt fordi databasen kalder os; vi beskytter i stedet med
//  x-webhook-secret-headeren herunder.)
// ─────────────────────────────────────────────────────────────────────────────

const ONESIGNAL_APP_ID = Deno.env.get("ONESIGNAL_APP_ID") ?? "";
const ONESIGNAL_REST_API_KEY = Deno.env.get("ONESIGNAL_REST_API_KEY") ?? "";
const WEBHOOK_SECRET = Deno.env.get("NOTIFY_WEBHOOK_SECRET") ?? "";
// Automatisk til rådighed i Supabase Edge Functions — ingen ekstra secrets.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const ONESIGNAL_URL = "https://api.onesignal.com/notifications";
const APP_URL = "https://de-talentlose.vercel.app";

// ─────────────────────────────────────────────────────────────────────────────
// Hvorfor der sendes på ABONNEMENTS-ID og ikke på external_id
//
// Funktionen targetede før med include_aliases: { external_id: [...] }, altså
// vores Supabase-bruger-id. Det kræver at hver enhed er knyttet til det id
// hos OneSignal med OneSignal.login(). Den kobling blev aldrig fuldført —
// web-flowet kalder login() uden at vente på svar — og OneSignal svarede
// derfor på hvert eneste kald:
//
//   {"id":"…","external_id":null,
//    "errors":{"invalid_aliases":{"external_id":[…]}}}
//
// Uden et `recipients`-felt overhovedet. Nul leveringer, hver gang.
//
// Abonnements-id'et har vi derimod SELV i profiles.onesignal_id — det gemmes
// når brugeren slår notifikationer til. Det blev skrevet, men aldrig læst.
// Nu er det dét der sendes til, så leveringen ikke afhænger af en kobling
// der skal lykkes ude hos tredjepart.
//
// De to kan ikke kombineres: OneSignal tillader én targeting-metode pr.
// besked.
// ─────────────────────────────────────────────────────────────────────────────

// Holdene en begivenhed/afstemning gælder. Samme regel som i appen:
// group_ids (flere hold) med fallback til group_id. Tom = klub-bred.
function groupIdsOf(rec: Record<string, unknown>): string[] {
  const arr = rec.group_ids;
  if (Array.isArray(arr) && arr.length > 0) return arr.map(String);
  const single = rec.group_id;
  return single ? [String(single)] : [];
}

async function restGet(path: string): Promise<Record<string, unknown>[]> {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    headers: {
      "apikey": SERVICE_ROLE_KEY,
      "Authorization": `Bearer ${SERVICE_ROLE_KEY}`,
    },
  });
  if (!res.ok) {
    console.error("Supabase-opslag fejlede", res.status, await res.text());
    return [];
  }
  return await res.json();
}

/// Hvem skal have besked om noget der hører til [groupIds]?
/// Medlemmerne af de hold (trænere inkluderet — de er på holdet) plus alle
/// admins, som følger hele klubben. Tom liste = ingen at sende til.
async function recipientsForGroups(groupIds: string[]): Promise<string[]> {
  const inList = encodeURIComponent(
    `(${groupIds.map((g) => `"${g}"`).join(",")})`,
  );
  const [members, admins] = await Promise.all([
    restGet(`group_members?group_id=in.${inList}&select=user_id`),
    restGet(`profiles?rolle=eq.admin&select=id`),
  ]);
  const ids = new Set<string>();
  for (const m of members) if (m.user_id) ids.add(String(m.user_id));
  for (const a of admins) if (a.id) ids.add(String(a.id));
  return [...ids];
}

/// uid'er → deres abonnements-id hos OneSignal, uden dubletter.
///
/// Brugere uden et id har aldrig fuldført "Slå til" og har intet abonnement
/// at levere til. De udelades frem for at blive sendt som et alias der ikke
/// findes.
async function subscriptionsFor(userIds: string[]): Promise<string[]> {
  if (userIds.length === 0) return [];
  const inList = encodeURIComponent(
    `(${userIds.map((g) => `"${g}"`).join(",")})`,
  );
  const rows = await restGet(
    `profiles?id=in.${inList}&select=onesignal_id&onesignal_id=not.is.null`,
  );
  const ud = new Set<string>();
  for (const r of rows) {
    const s = r.onesignal_id ? String(r.onesignal_id) : "";
    if (s) ud.add(s);
  }
  return [...ud];
}

/// Målgruppen som OneSignal forstår den. null = ingen at sende til.
async function targetSubscriptions(
  userIds: string[],
): Promise<Record<string, unknown> | null> {
  const subs = await subscriptionsFor(userIds);
  if (subs.length === 0) return null;
  return { include_subscription_ids: subs };
}

// Pænt dansk dato/tid i Europe/Copenhagen, fx "tor. 25. jun. 18:30".
function daDateTime(iso: string): string {
  try {
    return new Date(iso).toLocaleString("da-DK", {
      weekday: "short",
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
      timeZone: "Europe/Copenhagen",
    });
  } catch {
    return "";
  }
}

/// Modtager-feltet til OneSignal for en begivenhed/afstemning.
/// Uden hold: hele klubben (som hidtil). Med hold: kun holdets medlemmer plus
/// admins. null = ingen at sende til, så vi springer kaldet over.
async function audienceFor(
  rec: Record<string, unknown>,
  udelad = "",
): Promise<Record<string, unknown> | null> {
  const groupIds = groupIdsOf(rec);
  if (groupIds.length === 0) {
    // Klub-bredt: alle med et abonnement. Segmentet dur også, men vi vil
    // kunne udelade den der selv udløste beskeden, og vi vil have antallet
    // med i loggen.
    const alle = await restGet(`profiles?select=id`);
    const ids = alle
      .map((p) => String(p.id))
      .filter((id) => id && id !== udelad);
    return await targetSubscriptions(ids);
  }
  const ids = (await recipientsForGroups(groupIds)).filter((id) =>
    id !== udelad
  );
  return await targetSubscriptions(ids);
}

/// Skriver en række i public.push_log. Fejler stille: en manglende log må
/// aldrig forhindre en notifikation i at blive sendt.
async function logPush(rad: Record<string, unknown>) {
  try {
    await fetch(`${SUPABASE_URL}/rest/v1/push_log`, {
      method: "POST",
      headers: {
        "apikey": SERVICE_ROLE_KEY,
        "Authorization": `Bearer ${SERVICE_ROLE_KEY}`,
        "Content-Type": "application/json",
        "Prefer": "return=minimal",
      },
      body: JSON.stringify(rad),
    });
  } catch (e) {
    console.error("kunne ikke skrive push_log", e);
  }
}

/// Glemmer abonnementer OneSignal har afvist, så brugeren bliver bedt om at
/// slå til igen frem for at vente forgæves på beskeder der aldrig kommer.
async function glemAfviste(ids: string[]) {
  if (ids.length === 0) return;
  const inList = encodeURIComponent(`(${ids.map((s) => `"${s}"`).join(",")})`);
  try {
    await fetch(
      `${SUPABASE_URL}/rest/v1/profiles?onesignal_id=in.${inList}`,
      {
        method: "PATCH",
        headers: {
          "apikey": SERVICE_ROLE_KEY,
          "Authorization": `Bearer ${SERVICE_ROLE_KEY}`,
          "Content-Type": "application/json",
          "Prefer": "return=minimal",
        },
        body: JSON.stringify({ onesignal_id: null }),
      },
    );
  } catch (e) {
    console.error("kunne ikke rydde afviste abonnementer", e);
  }
}

async function sendPush(kind: string, extra: Record<string, unknown>) {
  const maal = (extra.include_subscription_ids as string[] | undefined) ?? [];
  const res = await fetch(ONESIGNAL_URL, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": `Key ${ONESIGNAL_REST_API_KEY}`,
    },
    body: JSON.stringify({
      app_id: ONESIGNAL_APP_ID,
      target_channel: "push",
      url: APP_URL,
      ...extra,
    }),
  });
  const text = await res.text();
  if (!res.ok) console.error("OneSignal-fejl", res.status, text);

  // Hvad tog OneSignal imod, og hvad afviste de?
  let antalOk: number | null = null;
  let afviste: string[] = [];
  try {
    const svar = JSON.parse(text) as Record<string, unknown>;
    if (typeof svar.recipients === "number") antalOk = svar.recipients;
    const fejl = svar.errors as Record<string, unknown> | undefined;
    const ugyldige = fejl?.invalid_player_ids;
    if (Array.isArray(ugyldige)) afviste = ugyldige.map(String);
  } catch { /* ikke-JSON svar logges råt */ }

  await logPush({
    kind,
    antal_maal: maal.length,
    antal_ok: antalOk,
    afviste,
    status: res.status,
    svar: text.slice(0, 4000),
  });
  await glemAfviste(afviste);

  return { ok: res.ok, status: res.status, recipients: antalOk, body: text };
}

Deno.serve(async (req) => {
  // Simpel beskyttelse: kun kald med vores hemmelige header accepteres.
  if (req.headers.get("x-webhook-secret") !== WEBHOOK_SECRET) {
    return new Response("forbidden", { status: 401 });
  }

  let payload: { table?: string; record?: Record<string, unknown> };
  try {
    payload = await req.json();
  } catch {
    return new Response("bad json", { status: 400 });
  }

  const table = payload.table ?? "";
  const rec = payload.record ?? {};

  let result;
  switch (table) {
    case "trainings": {
      const titel = (rec.titel as string) ?? "Ny begivenhed";
      const when = rec.start_tid ? ` — ${daDateTime(rec.start_tid as string)}` : "";
      const target = await audienceFor(rec);
      if (!target) return new Response("no recipients", { status: 200 });
      result = await sendPush("trainings", {
        ...target,
        headings: { en: "Ny begivenhed 🎾", da: "Ny begivenhed 🎾" },
        contents: { en: `${titel}${when}`, da: `${titel}${when}` },
      });
      break;
    }
    case "trainings_aendret": {
      // Ændret begivenhed. Teksten er lavet i databasen, så push og klokke
      // siger nøjagtig det samme.
      const titel = (rec.titel as string) ?? "Begivenhed";
      const hvad = (rec._aendringer as string) ?? "Der er sket en ændring";
      const target = await audienceFor(rec, String(rec._af ?? ""));
      if (!target) return new Response("no recipients", { status: 200 });
      result = await sendPush("trainings_aendret", {
        ...target,
        headings: { en: "Ændret 🔁", da: "Ændret 🔁" },
        contents: { en: `${titel} — ${hvad}`, da: `${titel} — ${hvad}` },
      });
      break;
    }
    case "polls": {
      const titel = (rec.titel as string) ?? "Ny afstemning";
      const target = await audienceFor(rec);
      if (!target) return new Response("no recipients", { status: 200 });
      result = await sendPush("polls", {
        ...target,
        headings: { en: "Ny afstemning 🗳️", da: "Ny afstemning 🗳️" },
        contents: { en: titel, da: titel },
      });
      break;
    }
    case "boedeforslag": {
      // Navngiven modtagerliste (staff) frem for et hold — derfor ikke
      // audienceFor() her.
      // Sæt frem for liste: _modtagere kan indeholde den samme person to
      // gange, og det så man i OneSignals svar som et gentaget id.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const titel = (rec.titel as string) ?? "Bødeforslag";
      const af = (rec._af as string) ?? "";
      result = await sendPush("boedeforslag", {
        ...target,
        headings: { en: "Nyt bødeforslag ⚖️", da: "Nyt bødeforslag ⚖️" },
        contents: {
          en: af ? `${titel} — foreslået af ${af}` : titel,
          da: af ? `${titel} — foreslået af ${af}` : titel,
        },
      });
      break;
    }
    case "training_svar": {
      // Navngiven modtagerliste (abonnenterne på holdet) frem for et hold —
      // derfor ikke audienceFor() her, samme mønster som boedeforslag.
      // Sæt frem for liste: _modtagere kan indeholde den samme person to
      // gange, og det så man i OneSignals svar som et gentaget id.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const navn = (rec._navn as string) ?? "En spiller";
      const hvad = (rec._hvad as string) ?? "har svaret";
      const ikon = (rec._ikon as string) ?? "🎾";
      const titel = (rec.titel as string) ?? "Begivenhed";
      const naar = rec.start_tid ? daDateTime(String(rec.start_tid)) : "";
      const tekst = `${navn} ${hvad} · ${titel}${naar ? ` · ${naar}` : ""}`;
      result = await sendPush("training_svar", {
        ...target,
        headings: { en: `Svar på begivenhed ${ikon}`, da: `Svar på begivenhed ${ikon}` },
        contents: { en: tekst, da: tekst },
      });
      break;
    }
    case "boede_selvmeldt": {
      // Navngiven modtagerliste (staff) — samme mønster som boedeforslag.
      // Sæt frem for liste: _modtagere kan indeholde den samme person to
      // gange, og det så man i OneSignals svar som et gentaget id.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const navn = (rec._navn as string) ?? "En spiller";
      const antal = Number(rec._antal ?? 0);
      const kr = (Number(rec._belob ?? 0) / 100).toLocaleString("da-DK", {
        minimumFractionDigits: 2,
        maximumFractionDigits: 2,
      });
      const tekst =
        `${navn} · ${antal} bøde${antal === 1 ? "" : "r"} · ${kr} kr — tjek MobilePay`;
      result = await sendPush("boede_selvmeldt", {
        ...target,
        headings: { en: "Bøde meldt betalt 💸", da: "Bøde meldt betalt 💸" },
        contents: { en: tekst, da: tekst },
      });
      break;
    }
    case "training_kommentar": {
      // Navngiven modtagerliste (admins + holdets trænere og kaptajner).
      // Sæt frem for liste: _modtagere kan indeholde den samme person to
      // gange, og det så man i OneSignals svar som et gentaget id.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const navn = (rec._navn as string) ?? "En spiller";
      const titel = (rec.titel as string) ?? "en begivenhed";
      const uddrag = (rec._uddrag as string) ?? "";
      result = await sendPush("training_kommentar", {
        ...target,
        headings: {
          en: `${navn} skrev på ${titel} 💬`,
          da: `${navn} skrev på ${titel} 💬`,
        },
        contents: { en: uddrag, da: uddrag },
      });
      break;
    }
    case "test": {
      // En udtrykkelig testvej. Uden den måtte man låne en rigtig
      // beskedtype for at prøve leveringen af — og så ville modtageren få
      // en besked om en bøde eller en kommentar der ikke findes. En test
      // skal sige at den er en test.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const tekst = (rec._tekst as string) ??
        "Hvis du kan se denne, virker notifikationer igen.";
      result = await sendPush("test", {
        ...target,
        headings: { en: "Test af notifikationer 🔧", da: "Test af notifikationer 🔧" },
        contents: { en: tekst, da: tekst },
      });
      break;
    }
    case "training_plan": {
      // "Send til holdet" fra Tavlens plan. Manglede helt: send_plan skrev
      // kun til klokken inde i appen, og funktionen her havde ingen case,
      // så beskeden nåede aldrig en telefon.
      const ids = [
        ...new Set(((rec._modtagere as unknown[]) ?? []).map(String).filter(
          Boolean,
        )),
      ];
      const target = await targetSubscriptions(ids);
      if (!target) return new Response("no subscriptions", { status: 200 });
      const titel = (rec.titel as string) ?? "Træning";
      const naar = rec.start_tid ? daDateTime(String(rec.start_tid)) : "";
      const runder = Number(rec._runder ?? 0);
      const tekst = runder > 0
        ? `${runder} ${runder === 1 ? "runde" : "runder"} lagt · ${titel}` +
          (naar ? ` · ${naar}` : "")
        : `${titel}${naar ? ` · ${naar}` : ""}`;
      result = await sendPush("training_plan", {
        ...target,
        headings: { en: "Planen er klar 🎾", da: "Planen er klar 🎾" },
        contents: { en: tekst, da: tekst },
      });
      break;
    }
    case "fines": {
      const userId = rec.user_id ? String(rec.user_id) : "";
      if (!userId) return new Response("no user_id", { status: 200 });
      const titel = (rec.titel as string) ?? "Bøde";
      const kr = typeof rec.belob_oere === "number"
        ? ` (${(rec.belob_oere as number) / 100} kr.)`
        : "";
      const target = await targetSubscriptions([userId]);
      if (!target) return new Response("no subscriptions", { status: 200 });
      result = await sendPush("fines", {
        ...target,
        headings: { en: "Du har fået en bøde ⚖️", da: "Du har fået en bøde ⚖️" },
        contents: { en: `${titel}${kr}`, da: `${titel}${kr}` },
      });
      break;
    }
    default:
      return new Response("ignored", { status: 200 });
  }

  return new Response(JSON.stringify(result), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
