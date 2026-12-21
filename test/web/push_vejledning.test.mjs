// Prøver vejledningen i push-overlayet — den der fortæller brugeren hvad hun
// skal gøre, når notifikationer er blokeret.
//
// Hvorfor en prøve på nogle tekststrenge: det var netop dem der var i
// stykker. Teksterne var skrevet til iPhone ("hold på app-ikonet → Fjern
// app", "åbn i Safari"), og en Android-bruger fik derfor en vejledning hun
// umuligt kunne følge. Det fejler ikke støjende — det ser bare ud som om
// notifikationer ikke virker på Android.
//
// Funktionerne læses ud af web/index.html, så prøven følger det der
// faktisk bliver sendt ud, ikke en kopi.
//
// Kør:  node --test test/web/*.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../../web/index.html', import.meta.url), 'utf8');

/// Klipper én funktion ud af index.html ved at tælle krøllede parenteser.
function hentFunktion(navn) {
  const start = html.indexOf(`function ${navn}(`);
  assert.notEqual(start, -1, `${navn} findes ikke i index.html`);
  let i = html.indexOf('{', start), dybde = 0;
  for (let j = i; j < html.length; j++) {
    if (html[j] === '{') dybde++;
    else if (html[j] === '}' && --dybde === 0) return html.slice(start, j + 1);
  }
  throw new Error(`${navn} er ikke lukket`);
}

const kilde = ['osPlatform', 'osStandalone', 'osBlokeretTekst', 'osAfvistTekst',
  'osDiagnose', 'osDiagnoseTekst', 'osForhindring'].map(hentFunktion).join('\n');

/// OS_ORIGIN står som en variabel i index.html; den hentes samme sted fra.
const OS_ORIGIN = html.match(/var OS_ORIGIN = '([^']+)'/)[1];

/// Kører funktionerne som om vi var på en bestemt enhed.
function somEnhed(userAgent, {
  standalone = false, maxTouchPoints = 0,
  origin = OS_ORIGIN, secure = true, push = true, sw = true,
  notification = true, tilladelse = 'default', workerRegistreret = 'ja',
} = {}) {
  const vindue = {
    matchMedia: () => ({ matches: standalone }),
    navigator: { standalone: standalone || undefined },
    OneSignal: undefined,
  };
  if (notification) vindue.Notification = { permission: tilladelse };
  if (push) vindue.PushManager = function () {};

  const nav = { userAgent, maxTouchPoints, standalone: standalone || undefined };
  if (sw) nav.serviceWorker = {};

  // Notification og PushManager er globale i en browser; her skal de
  // bindes udtrykkeligt, både på window (til 'in'-tjekkene) og som navn.
  const fn = new Function(
    'navigator', 'window', 'location', 'isSecureContext', 'OS_ORIGIN',
    'Notification', 'PushManager', `${kilde}
    var d = osDiagnose();
    d.workerRegistreret = ${JSON.stringify(workerRegistreret)};
    return { platform: osPlatform(), blokeret: osBlokeretTekst(),
             afvist: osAfvistTekst('denied'), diagnose: d,
             linje: osDiagnoseTekst(d), forhindring: osForhindring(d) };`);
  return fn(nav, vindue, { origin }, secure, OS_ORIGIN,
    vindue.Notification, vindue.PushManager);
}

const PIXEL = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';
const IPHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) ' +
  'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
const IPAD = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 ' +
  '(KHTML, like Gecko) Version/17.0 Safari/605.1.15';
const DESKTOP = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/120.0 Safari/537.36';

test('Android kendes som Android', () => {
  assert.equal(somEnhed(PIXEL).platform, 'android');
});

test('iPhone og iPad kendes som iOS', () => {
  assert.equal(somEnhed(IPHONE).platform, 'ios');
  // iPadOS 13+ melder sig som Mac; berøringsskærmen afslører den.
  assert.equal(somEnhed(IPAD, { maxTouchPoints: 5 }).platform, 'ios');
  // En rigtig Mac er ikke iOS.
  assert.equal(somEnhed(IPAD, { maxTouchPoints: 0 }).platform, 'other');
});

test('en Android-bruger får IKKE iPhone-vejledning', () => {
  const { blokeret, afvist } = somEnhed(PIXEL);
  for (const tekst of [blokeret, afvist]) {
    assert.ok(!/iPhone/i.test(tekst), 'nævner iPhone: ' + tekst);
    assert.ok(!/Safari/i.test(tekst), 'nævner Safari: ' + tekst);
    assert.ok(!/Fjern app/i.test(tekst), 'beder om at slette appen: ' + tekst);
  }
});

test('Android i en browserfane henvises til adresselinjen', () => {
  const t = somEnhed(PIXEL, { standalone: false }).blokeret;
  assert.match(t, /Chrome/);
  assert.match(t, /adressen/);
});

test('Android som installeret app henvises til systemets indstillinger', () => {
  const t = somEnhed(PIXEL, { standalone: true }).blokeret;
  assert.match(t, /Indstillinger/);
  assert.match(t, /Apps/);
  assert.ok(!/adressen/.test(t), 'en installeret app har ingen adresselinje');
});

test('iPhone får stadig sin egen vejledning', () => {
  const t = somEnhed(IPHONE).blokeret;
  assert.match(t, /iPhone/);
  assert.match(t, /Safari/);
});

test('ukendt platform får en neutral vejledning der kan følges', () => {
  const t = somEnhed(DESKTOP).blokeret;
  assert.ok(!/iPhone|Android/.test(t), t);
  assert.match(t, /Notifikationer/);
});

test('status fra browseren står i afvist-teksten', () => {
  assert.match(somEnhed(PIXEL).afvist, /denied/);
});

// ── Diagnosen: hvorfor kunne det ikke lade sig gøre? ──────────────────────
// Det var her den tomme fejl kom fra. Browseren vidste udmærket hvad der
// var galt; appen spurgte den bare aldrig.

test('alt i orden giver ingen forhindring', () => {
  assert.equal(somEnhed(PIXEL).forhindring, null);
});

test('forkert adresse fanges, og begge adresser nævnes', () => {
  const f = somEnhed(PIXEL, { origin: 'https://detalentlose.dk' }).forhindring;
  assert.equal(f.grund, 'forkert-adresse');
  assert.match(f.tekst, /detalentlose\.dk/);
  assert.match(f.tekst, /de-talentlose\.vercel\.app/);
  // Og den siger hvad man gør ved det, ikke bare hvad der er galt.
  assert.match(f.tekst, /Site URL/);
});

test('en browser uden push-støtte fanges før prompten', () => {
  const f = somEnhed(PIXEL, { push: false }).forhindring;
  assert.equal(f.grund, 'ingen-push-stoette');
  // Android-brugeren skal ikke sendes til Safari eller en hjemmeskærm.
  assert.ok(!/Safari|hjemmeskærm/.test(f.tekst), f.tekst);
  // Den almindelige årsag på Android: et link åbnet i Facebooks indbyggede
  // browser. Rådet skal nævne vejen ud.
  assert.match(f.tekst, /Åbn i Chrome/);
});

test('en gammel computer-browser får sit eget råd', () => {
  const f = somEnhed(DESKTOP, { push: false }).forhindring;
  assert.ok(!/Safari|hjemmeskærm|Chrome<\/b>/.test(f.tekst), f.tekst);
  assert.match(f.tekst, /nyere browser/);
});

test('iPhone i Safari-fanen får at vide at den skal på hjemmeskærmen', () => {
  const f = somEnhed(IPHONE, { push: false, standalone: false }).forhindring;
  assert.equal(f.grund, 'ingen-push-stoette');
  assert.match(f.tekst, /hjemmeskærm/);
});

test('usikker forbindelse og manglende service worker fanges hver for sig', () => {
  assert.equal(somEnhed(PIXEL, { secure: false }).forhindring.grund,
    'usikker-forbindelse');
  const sw = somEnhed(PIXEL, { sw: false }).forhindring;
  assert.equal(sw.grund, 'ingen-serviceworker');
  // Inkognito er den almindelige årsag, så den nævnes.
  assert.match(sw.tekst, /privat|inkognito/i);
});

test('rækkefølgen: push-støtte vejer tungere end adressen', () => {
  // Kan browseren slet ikke push, hjælper det ikke at rette adressen.
  const f = somEnhed(PIXEL, { push: false, origin: 'https://forkert.dk' })
    .forhindring;
  assert.equal(f.grund, 'ingen-push-stoette');
});

test('diagnose-linjen bærer det en fejlsøger skal bruge', () => {
  const l = somEnhed(PIXEL, { tilladelse: 'granted' }).linje;
  for (const felt of ['platform=', 'origin=', 'https=', 'tilladelse=',
                      'PushManager=', 'serviceWorker=', 'workerRegistreret=',
                      'osId=', 'optedIn=']) {
    assert.ok(l.includes(felt), 'mangler ' + felt + ' i: ' + l);
  }
  assert.match(l, /platform=android/);
  assert.match(l, /tilladelse=granted/);
});
