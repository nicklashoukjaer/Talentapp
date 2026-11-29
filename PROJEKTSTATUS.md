# De Talentløse Hjørring — projektstatus

Selvstændigt overblik til en projektleder der skal ind i projektet uden
forhåndskendskab. Alle tal er trukket direkte fra produktionsdatabasen og
kodebasen **25. september 2026**.

Se også `APP_OVERVIEW.md` (arkitektur og datamodel i detaljer) og
`FEATURES.md` (funktionskatalog). Begge er delvist forældede — dette dokument
har forrang ved uenighed.

---

## 1. Hvad det er

En **PWA** til padelklubben De Talentløse Hjørring. Medlemmer ser træninger og
kampe, tilmelder sig eller melder afbud, stemmer om kampdatoer, følger en
bødekasse og styrer egen profil. Der er **ingen separat administrationsportal**
— alt foregår i samme app, afgrænset på rolle.

Appen bruges i den nordjyske **Lunar Liga**. Sæsonerne er forår (februar–juli)
og efterår (august–januar). En dato i januar hører til efteråret før.

### Omfang lige nu

| | |
|---|---|
| Medlemmer | 22 |
| Heraf med push slået til | 12 |
| Hold | 3 |
| Begivenheder | 45 (31 kommende) |
| Til-/afmeldinger registreret | 275 |
| Afstemninger | 5 med 141 svarmuligheder og 418 stemmer |
| Bøder | 33 fordelt på 12 aktive bødetyper |
| Beskeder sendt | 1.093 |

**Holdene:** Talentløse 1 (8 spillere, 1 træner), Talentløse 2 (12 spillere,
1 træner), Talentløse Damer (4 spillere, 1 træner, 1 kaptajn).

Det er en **lille, lukket klub hvor alle kender hinanden**. Det er en
forudsætning for flere designvalg — se afsnit 6.

---

## 2. Teknik

- **Flutter web**, bygget med `--wasm`. Ét Dart-bibliotek: `lib/main.dart` er
  roden, alle øvrige filer er `part of`. Cirka **20.600 linjer**.
- **Supabase**: Postgres med row level security på alle 18 tabeller,
  Auth, 2 edge functions (Deno), pg_cron.
- **Hosting**: GitHub Actions → Vercel. Push til `main` deployer automatisk.
- **Push**: OneSignal. Web-push på iOS kræver at appen ligger på hjemmeskærmen.
- **52 migrationer**, **134 commits**.

### De største filer

| Fil | Linjer | Indhold |
|---|---|---|
| `views/oversigt_view.dart` | 5.324 | Feed, begivenhedsdetalje, deltagere |
| `views/dashboard_view.dart` | 4.839 | Admin: medlemmer, hold, bødeopsætning |
| `views/bodekasse_view.dart` | 2.134 | Rangliste, takstblad, regnskab |
| `views/afstemninger_view.dart` | 2.028 | Afstemninger og stemmeoverblik |

### Baggrundsjob

To pg_cron-job kører hvert 15. minut: `send_due_reminders` (rykkere til dem
der ikke har svaret) og `send_due_event_pushes` (udsender push først når en
begivenhed bliver synlig, så otte serieoprettede træninger ikke spammer på
én gang).

---

## 3. Roller

| Rolle | Hvor | Hvad |
|---|---|---|
| **Admin** | `profiles.rolle` | Alt. Klub-bredt. |
| **Træner** | `group_members.is_trainer` | **Pr. hold.** Tæller ikke som spiller, er ikke med i bødekassen, kan ikke vælges som makker og får ikke rykkere. Kan godt være spiller på et andet hold. |
| **Kaptajn** | `group_members.is_captain` | Pr. hold. Må oprette og styre eget holds begivenheder. |
| **Medlem** | standard | Ser og svarer på eget holds indhold. |

Rettigheder håndhæves i databasen gennem `is_staff()`, `is_admin()`,
`can_manage_event()`, `can_manage_training()` og `can_admin_fine()`. UI'et
skjuler knapper, men **databasen er den der bestemmer**.

En vigtig skelnen: `is_staff()` er rollebaseret og dermed **klub-bred**.
Trænere tildeles derimod **pr. hold**. Hvor det betyder noget — fx
kommentarnotifikationer — slås trænere op i `group_members`, ikke via
`is_staff()`.

---

## 4. Hvad der er bygget

### Tavlen (opstillinger til træning)

Træneren fordeler de tilmeldte på baner og kører runder. Fordelingen
giver hvert muligt par en karakter og vælger de bedste først:
stjernemarkering (+40), spillerens egne makkervalg (+30/+20, +15 hvis
gensidigt), venstre sammen med højre (+25, −20 hvis to ens), spillet
sammen i dag (−60) og tidligere (−5 pr. gang, loft −25). Derefter
byttes makkere to par ad gangen så længe summen stiger.

**Faste par** pr. hold er bindende og kan ikke splittes. Er kun den ene
tilmeldt, springes parret over. **Bænken** er eksplicit: `baner`
bestemmer hvor mange der spiller, og den der har spillet færrest runder
kommer ind først.

**Flere runder kan forberedes på forhånd.** Træneren vælger hvor mange
og trykker generér; de dannes i én omgang, så runde 2 kender runde 1 og
ingen får samme makker to gange i træk. En rundevælger øverst skifter
mellem dem, og hver runde redigeres uafhængigt med sin egen version.
`training_boards.aktiv_runde` peger på den der afvikles — ellers ville
spillerne se runde 3 mens holdet stod i runde 1. Forberedte runder
vises ikke for spillerne før de er nået.

**Spillerne** har deres egen skærm — bane, makker og modstandere, med
træk-ned. Trænerens tavle er et værktøj; spilleren skal kun vide hvor
hun skal hen.

Fordelingen ligger i `services/tavle_fordeling.dart` uden database og
uden skærm, og har 15 tests. Kør dem med
`flutter test --platform chrome` — den almindelige kørsel fejler i
Xcodes SDK på udviklermaskinen.

### Begivenheder
Træninger og kampe, knyttet til ét eller flere hold. Serieoprettelse med
interval (hver 1.–4. uge). Udgivelsesdato, så en hel sæson kan lægges ind
uden at holdet ser den med det samme. Tilmeldingsfrist pr. begivenhed.
Venteliste. Afløsere kan vælges blandt eksisterende medlemmer eller skrives
ind som gæster. Kommentarer. Registrering af hvilken banehalvdel hver spiller
foretrækker (venstre/højre/begge) med optælling pr. begivenhed.

### Afstemninger
Dato- og tekstafstemninger, ét eller flere hold ad gangen. Datoer kan være
heldags eller med klokkeslæt. Stemmefrist der lukker automatisk. Overblik
over hvem der har stemt hvad, og rykkere til dem der mangler. Datoer med
mindst fire stemmer kan bruges direkte når man opretter en kamp, og
markeres så automatisk som booket — og afmarkeres igen hvis kampen slettes.
Hele afstemningen kan redigeres bagefter, inklusive datoer og svarmuligheder.

### Bødekassen
Rangliste med podie. Takstblad synligt for alle. Kreditbøder med negativt
beløb (fx "stikker" på −20 kr) der modregnes, men aldrig udbetales.
"Gør op" afregner alt for en spiller i ét klik. Spillere kan foreslå
bødetyper til godkendelse. MobilePay-betaling med boks pr. hold.
Periodeopgørelse over hvad der er kommet ind — sæson, år eller egen periode.

### Notifikationer
Ti beskedtyper. Alle lander i klokken inde i appen; de fleste sendes også
som push. Beskeder er **holdbevidste**: indhold knyttet til et hold rammer
kun det holds medlemmer plus admins.

`training_oprettet`, `training_aendret`, `training_afmeldt`,
`training_tilmeldt_af_anden`, `training_rykker`, `training_svar`,
`training_kommentar`, `poll_rykker`, `boedeforslag`, `boede_selvmeldt`.

Et tryk på en besked åbner det rigtige sted i appen.

**Abonnementer:** `tilmeldings_abonnenter` styrer hvem der får besked når
nogen til- eller afmelder sig. Den er bevidst uafhængig af medlemskab, så en
admin kan følge et hold uden at være spiller på det.

### Øvrigt
Kalenderfeed pr. bruger (udelader afbud, medtager afløserroller).
Engangs-invitationslinks pr. hold, der erstattede en fælles klubkode.
Kommandopalet på Ctrl+K. PC-visning fra 1100 px med fast sidebar,
holdfilter og begivenheder i tabelform.

---

## 5. Sådan arbejdes der

Nicklas (admin og ejer) beslutter og afprøver. Al kode skrives og
vedligeholdes af Claude Code.

Arbejdsgangen der har fæstnet sig:

1. Ændringer listes punkt for punkt **inden** de bygges, og alt der rører
   fungerende kode markeres eksplicit.
2. Migrationer vises som SQL inden de køres.
3. Databaseændringer afprøves mod produktionen med en transaktion der
   **ruller sig selv tilbage**, så man ser det faktiske resultat uden at
   ændre noget. Det har fanget flere fejl inden de nåede ud.
4. Efter hver ændring: `flutter analyze`, `flutter build web --wasm`, commit,
   push. Vercel deployer automatisk.

**Der er ingen automatiserede tests.** Afprøvning sker manuelt i appen og med
rollback-forespørgsler mod databasen.

---

## 6. Designvalg en projektleder bør kende

Disse er truffet bevidst. Flere ville være forkerte i en større organisation.

**Betaling er selvangivelse.** MobilePay melder ikke tilbage til appen. Trykker
en spiller "betal", markeres bøderne som betalt i samme øjeblik — også hvis de
lukker MobilePay uden at betale. Til gengæld sættes et `selvmeldt`-flag, det
vises i gult som "ikke bekræftet", og admin får besked med det samme, så
beløbet kan tjekkes. Valgt fordi klubben er lille nok til at snyd opdages
socialt.

**Én besked pr. svar, ikke en opsamling.** Admin får op til 12
notifikationer når et hold svarer på en kamp. Det er ønsket: det er den
eneste måde at følge med i hvem der mangler.

**Trænere er ikke spillere.** De tælles ikke med i deltagerantal, er ikke i
bødekassen, får ikke rykkere og kan ikke vælges som makker — medmindre de er
tildelt et andet hold som spiller.

**Bulkændringer må ikke udløse beskeder.** Da alle kommende træningers frist
blev ændret fra 2 til 1 dag, ville triggeren have sendt omkring 135 beskeder
ud. Triggeren blev slået fra under rettelsen og til igen bagefter. Det bør
være standardfremgangsmåden ved administrative masserettelser.

---

## 7. Kendte begrænsninger

**iOS swipe-tilbage genstarter hele appen.** Swiper man tilbage fra en
begivenhed, river iOS hele webview'et ned — `sessionStorage` ryddes, og appen
henter og starter forfra over et par sekunder. Der er lagt en startskærm ind
så det ikke ligner et nedbrud, men årsagen er ikke løst, og det er uvist om
den kan løses fra appens side. Pilen i toppen virker korrekt og øjeblikkeligt.

**10 af 22 mangler push.** Herunder træneren Stine, som er træner på alle tre
hold. Push kan ikke slås til for folk — browseren kræver at de selv trykker
ja. Der er et banner i Oversigt, som har fordoblet tilslutningen fra 5 til 12.

**Invitationslinks udløber aldrig**, og der er ingen liste over udestående
links. Et link sendt for et år siden virker stadig, hvis ingen har brugt det,
og det kan ikke trækkes tilbage.

**Ingen sæsonarkivering i bødekassen.** Ranglisten viser hele historikken.
Periodeopgørelsen dækker delvist behovet, men bøder nulstilles aldrig.

**En widget der går ned bliver til et fejlkort**, ikke Flutters anonyme
grå flade. `ErrorWidget.builder` sættes i `main()` og tegner "Noget gik
galt her" med en genindlæs-knap i appens eget udtryk — og skriver altid
fejlen til konsollen, som release ellers tier om. Et lille felt får kun
et advarselstegn, så et nedbrudt mærke ikke sprænger layoutet.

**Næsten ingen tests.** Kun fordelingen i tavlen og fejlvisningen er dækket (28 stk.). Resten afprøves manuelt og med rollback-forespørgsler. Se afsnit 5.

---

## 7b. Automation-broen

En Node-robot i `automation/` der styrer Bookli og RankedIn med Playwright.
**Fase 2 er afsluttet og merget til `main`.**

### Hvad der virker

Alt herunder er aflæst fra de kørende sider, ikke gættet, og afprøvet mod
de rigtige tjenester.

| | Bookli | RankedIn |
|---|---|---|
| Login | ✅ | ✅ |
| Læsning | ✅ bookinger med dato og bane | ✅ kampe, stilling, pulje, sæson |
| Banevalidering | ✅ fuld tidsdækning | — |
| Ledighed | ✅ pr. bane, egne bookinger trukket fra | — |
| Skrivning | ❌ booking og afbestilling ikke skrevet | ❌ kampflytning ikke skrevet |

Valideringen er bevist **begge veje**: en hjemmekamp med baner gav `BOOKET`
med D4, D11 og D12, og de otte kommende gav `MANGLER_BANE`. En validator
der kun kan sige "mangler" ser ens ud udefra, så den positive prøve er den
vigtige.

Bookli læses gennem klubbens GraphQL-API, ikke ved at skrabe tekst:
kalenderkortene viser kun klokkeslæt, hverken dato eller år.

To fælder er ryddet af vejen, begge fundet ved at holde svaret op mod
den rigtige kalender:

1. **Kalenderen henter kun indeværende måned.** Åbnede man bare siden og
   lyttede med, manglede alt fra næste måned og frem — og hver kommende
   hjemmekamp blev meldt `MANGLER_BANE`. Booklis egen forespørgsel
   opsnappes nu og gentages med det interval kampene dækker.
2. **Overlap er ikke dækning.** Den 13. november ligger to hjemmekampe
   (16.30–19.30 og 19.00–22.00) oven på én booking 18.00–21.00. Med
   overlap-reglen blev begge meldt `BOOKET`. Nu regnes hele kampens
   tidsrum igennem, og de meldes `DELVIS_BOOKET` med præcis den tid der
   mangler.

Antallet af baner efterprøves ikke — Bookli oplyser ikke hvor mange en
kamp kræver, og et gæt ville give falsk alarm hver gang. Kun tiden.
Mangler en booking sin sluttid i Booklis svar, kan dækningen ikke
regnes ud; så meldes `BOOKET` som før frem for at råbe vagt i gevær på
et ufuldstændigt grundlag.

Sidst efterprøvet mod produktion, otte kommende hjemmekampe:

| | |
|---|---|
| `BOOKET` | 18. okt, 25. okt, 8. nov, 22. nov |
| `DELVIS_BOOKET` | 13. nov ×2 — mangler 16.30–18.00 og 21.00–22.00 |
| `MANGLER_BANE` | 16. okt, 1. nov |

### Sådan tages den i brug

```bash
cd automation
npm install            # første gang
npx playwright install chromium
cp .env.example .env   # udfyld logins og SUPABASE_SERVICE_ROLE_KEY
npm run verificer      # databaselæsning + begge logins
npm run bro            # lytter på 127.0.0.1:8787
```

Åbn derefter **http://127.0.0.1:8787/app** — broen serverer appen selv — og
indsæt `BRIDGE_TOKEN` under Admin → Automations-bro. Dashboardet viser nu
Booklis faktiske bane-status på hver kommende hjemmekamp.

### Bane-advarslen styres af Bookli

Der var før et felt `trainings.bane_booket` som en kaptajn krydsede af i
hånden. Det kunne stå og modsige virkeligheden — advarselstrekant på en
kamp hvor D10, D12 og D11 var reserveret — og er nu afskaffet som
betjening:

| Broen siger | Appen viser |
|---|---|
| `BOOKET` | grønt: "Baner booket · kl. 11:00–14:00" + banebrikker `D12` `D10` `D11` |
| `DELVIS_BOOKET` | gult: "Baner booket kl. 18:00–21:00" / "Kampen er kl. 16:30–19:30 i appen · mangler 16:30–18:00" |
| `MANGLER_BANE` | gult: "Ingen baner booket" / "Kampen er kl. 18:00–21:00 i appen" |
| intet svar | `bane_booket` som hidtil |

Begge tidsrum skrives ud med kilden på hver. "Mangler 16.30–18.00"
fortalte kun halvdelen: man kunne ikke se om det var bookingen der lå
forkert, eller kampen der var oprettet på et andet tidspunkt end
aftalt — og de to rettes hvert sit sted.

Bane-linjen har sin egen linje i fuld bredde under kampen. Klemt ind
efter holdnavnet var der kun plads til et advarselstegn på en telefon.

Mærket markerer ikke længere noget som booket; et tryk åbner Bookli.
Afkrydsningen findes kun ét sted endnu: påmindelsen når en hjemmekamp
oprettes eller flyttes, hvor der ikke er andet at gå efter for dem uden
bro. Feltet bliver i databasen — det bruges stadig som reserve og sættes
automatisk når en kamp oprettes fra en afstemningsdato.

Det skal være dén adresse, ikke vercel-adressen: Chrome spærrer for at et
offentligt websted rører 127.0.0.1 ("Permission was denied for this
request to access the loopback address"), og CORS-hoveder er ikke nok.
Serveres appen af broen, er de samme oprindelse, og spærringen findes
ikke.

**Vil man bruge vercel-adressen eller telefonen**, åbnes en tunnel med
`npm run tunnel` (cloudflared). Så får broen en `https://…trycloudflare.com`
-adresse der kan indsættes under Admin → Automations-bro.

Men dermed står broen på det åbne internet med klubbens logins og en
databasenøgle der går uden om al adgangskontrol, beskyttet af én streng.
Den er hærdet med tidskonstant nøgletjek, spærring efter ti forkerte
forsøg og log af hvert kald — men tunnelen bør lukkes når den ikke bruges,
og adressen skifter ved hver start.

**Bane-status virker kun på den maskine der kører broen.** Broen lytter på
127.0.0.1, så telefoner og øvrige medlemmer når den ikke. Det er en
tilføjelse, ikke en afhængighed: svarer broen ikke, tegner Dashboardet
præcis som før — ingen fejlskærm, ingen hængende spinner.

### Bane-valg og ledighed

Hjemmekampe kan få et **bane-ønske** med: `trainings.onskede_baner`, fx
`{D10,D11,D12}`, valgt i dialogen når begivenheden oprettes. Vælgeren
grupperer efter hal — D8-D12 ligger i Home Arena og D1-D4 i RealMæglerne
Arena, og en holdkamp spilles ikke spredt over to haller.

**Ledighedstjekket trækker vores egne bookinger fra.** Det er hele
pointen ved en ombooking: flytter man en kamp fra 18-21 til 16.30-19.30,
melder Bookli banerne optaget i overlappet — fordi vi selv sidder på
dem. Uden fradraget ville enhver flytning se umulig ud. Vores egne
stykker klippes derfor ud af tidsrummet, og kun hullerne spørges Bookli
om.

Afprøvet mod produktion 28. september 2026:

| Tidsrum | Rå Bookli | Med fradrag |
|---|---|---|
| 13. nov 18-21 (vores egen booking) | optaget | **ledig** — den er vores |
| 13. nov 16.30-19.30 | optaget | optaget — hullet 16.30-18.00 har en anden |
| 16. okt 18-21 | optaget | optaget — alle tre har andre |

Aflæst fra Booklis egen klient, ikke gættet:

```
query GetResourcesAvailableTimeSchema($resourceType,$location,$date,$durationMinuts)
query GetResourceBookingIsValid($resource,$startDate,$endDate)
mutation ResourceBookingCancel($id,$refundPayment)
```

Ruter: `POST /bookli/baner`, `POST /bookli/ledig`, `POST /bookli/ombook`.

### Hvorfor booking og afbestilling stadig ikke er skrevet

`/bookli/ombook` kører rækkefølgen — tjek ledighed, afbestil, book, meld
tilbage — men uden `bekraeft: true` skrives der intet, og med den stopper
den på trin 2 med en forklaring. To ting mangler, og ingen af dem er en
forglemmelse:

1. **Bookli har ingen almindelig booking-mutation for en spillerkonto.**
   De eneste der findes i klienten er
   `ResourceBookingCreateCompanyReservation` (klubadministratorens
   reservation, som kontoen ikke har adgang til) og
   `ResourceBookingRecurringCreate`. En spillers booking går gennem
   betalingsfladen — bookingkortet på én bane viste 732,00 kr fordelt på
   fire deltagere.
2. **Afbestilling har en frist.** Bookingkortet skrev "Kan ikke
   annulleres, da tidsfristen er overskredet". `ResourceBookingCancel`
   findes, men reglerne er ikke afprøvet, og en fejlramt afbestilling
   koster klubben en bane og et gebyr.

En robot der gennemfører betalinger på klubbens konto uden at flowet er
set, skrives ikke på formodning. Ledighedstjekket dækker det praktiske
behov: det siger hvilke baner der kan skaffes, og så er det to klik at
booke dem.

### RankedIn-links skiftes i appen

**Admin → Medlemmer & hold → holdet → RankedIn-link.** RankedIn giver nye
hold-id'er hver sæson; sådan slipper man for at rette filer på robottens
maskine. Hold uden link springes over, så nye hold følger med uden
kodeændring.

### Hvad der bevidst IKKE er bygget

**Selve bookingen i Bookli** og **kampflytning på RankedIn**. En booking
optager en rigtig bane og koster point; en kampflytning kan ramme den
forkerte kamp. Ingen af fladerne har været set, og de kan ikke afprøves
uden at udføre handlingen. Begge svarer derfor ærligt at de ikke er
skrevet, frem for at fejle stille når nogen regner med dem.

Køerne `pending_bookings` og `rankedin_sync` er oprettet i databasen og
klar den dag de skal bruges.

## 8. Drøftet, ikke bygget

- Sæsonarkivering af bødekassen
- Påmindelse til spillere der mangler at angive makker eller banehalvdel
- Venstre/højre-mærker i afstemningernes stemmelister
- Udløbsdato på invitationslinks og en oversigt over udestående links
- At forhindre at iOS' swipe genstarter appen

---

## 9. Ordliste

| Ord | Betyder |
|---|---|
| Bødekassen | Klubbens bødesystem med rangliste |
| Takstblad | Oversigt over bødetyper og beløb |
| Stikker | Kreditbøde med negativt beløb der modregnes |
| Gør op | Afregn alt udestående for én spiller |
| Makker | Fast spillepartner |
| Afløser | Indhopper på en begivenhed |
| Heldags | Afstemningsdato uden klokkeslæt |
| Booket | Dato hvor der er oprettet en kamp |
