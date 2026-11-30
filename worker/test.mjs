import assert from 'node:assert/strict';
import test from 'node:test';
import worker, { routesRequest } from './src/index.js';

const hcm = { lat: 10.7725, lon: 106.698 }, st = { lat: 10.8662, lon: 106.8033 };
const call = (path, body, env = { GOOGLE_MAPS_API_KEY: 'k' }, method = 'POST') =>
  worker.fetch(new Request(`https://x${path}`, { method, body: method === 'POST' ? JSON.stringify(body) : undefined }), env);

test('routes request', () => {
  const r = routesRequest({
    origin: hcm, destination: st, preference: 'LESS_WALKING',
    modes: ['SUBWAY', 'CAR'], lang: 'en', departAt: '2026-12-01T01:00:00.000Z',
  });
  assert.equal(r.travelMode, 'TRANSIT');
  assert.deepEqual(r.origin.location.latLng, { latitude: 10.7725, longitude: 106.698 });
  assert.deepEqual(r.transitPreferences, { routingPreference: 'LESS_WALKING', allowedTravelModes: ['SUBWAY'] });
  assert.equal(r.languageCode, 'en');
  assert.equal(r.departureTime, '2026-12-01T01:00:00.000Z');
  assert.equal(routesRequest({ origin: hcm, destination: st }).transitPreferences, undefined);
  assert.throws(() => routesRequest({ origin: { lat: 48.85, lon: 2.35 }, destination: st }));
});

test('rejects what the app does not send', async () => {
  assert.equal((await call('/v1/routes', {}, {})).status, 503);
  assert.equal((await call('/v1/routes', null, undefined, 'GET')).status, 405);
  assert.equal((await call('/v1/nope', {})).status, 404);
  assert.equal((await call('/v1/routes', { origin: hcm })).status, 400);
  assert.equal((await call('/v1/places/locate', { id: '../x', session: 's' })).status, 400);
  assert.equal((await call('/v1/places/autocomplete', { input: '', session: 's' })).status, 400);
  const limited = { GOOGLE_MAPS_API_KEY: 'k', LIMITER: { limit: async () => ({ success: false }) } };
  assert.equal((await call('/v1/routes', { origin: hcm, destination: st }, limited)).status, 429);
});

test('forwards with the key and hides upstream errors', async (t) => {
  const seen = [];
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    seen.push([String(url), init]);
    return String(url).includes('places/abc')
      ? new Response('{"error":{"message":"project 123"}}', { status: 403 })
      : new Response('{"routes":[]}');
  });
  const ok = await call('/v1/routes', { origin: hcm, destination: st });
  assert.equal(ok.status, 200);
  assert.equal(await ok.text(), '{"routes":[]}');
  assert.equal(seen[0][1].headers['X-Goog-Api-Key'], 'k');
  assert.match(seen[0][1].headers['X-Goog-FieldMask'], /transitDetails/);
  const bad = await call('/v1/places/locate', { id: 'abc', session: 's' });
  assert.equal(bad.status, 502);
  assert.doesNotMatch(await bad.text(), /project/);
  assert.equal(seen[1][1].headers['X-Goog-FieldMask'], 'location');
});
