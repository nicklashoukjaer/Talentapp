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

const kilde = ['osPlatform', 'osStandalone', 'osBlokeretTekst', 'osAfvistTekst']
  .map(hentFunktion).join('\n');

/// Kører funktionerne som om vi var på en bestemt enhed.
function somEnhed(userAgent, { standalone = false, maxTouchPoints = 0 } = {}) {
  const sandkasse = {
    navigator: { userAgent, maxTouchPoints, standalone: standalone || undefined },
    window: {
      matchMedia: () => ({ matches: standalone }),
      navigator: { standalone: standalone || undefined },
    },
  };
  const fn = new Function('navigator', 'window', `${kilde}
    return { platform: osPlatform(), blokeret: osBlokeretTekst(),
             afvist: osAfvistTekst('denied') };`);
  return fn(sandkasse.navigator, sandkasse.window);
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
