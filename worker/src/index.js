// Ghee API: the app's only way to Google Maps Platform. It keeps the API key
// off the device, accepts just the requests the app makes, limits how often
// one address may call, and asks Google only for the fields the app reads.

const ROUTE_FIELDS = [
  'routes.duration',
  'routes.distanceMeters',
  'routes.travelAdvisory.transitFare',
  'routes.legs.steps.travelMode',
  'routes.legs.steps.distanceMeters',
  'routes.legs.steps.staticDuration',
  'routes.legs.steps.polyline.encodedPolyline',
  'routes.legs.steps.startLocation',
  'routes.legs.steps.endLocation',
  'routes.legs.steps.transitDetails',
].join(',');

const TRANSIT_MODES = new Set(['BUS', 'SUBWAY', 'TRAIN', 'LIGHT_RAIL', 'RAIL']);
const PREFERENCES = new Set(['LESS_WALKING', 'FEWER_TRANSFERS']);
const LANGS = new Set(['vi', 'en']);

class Bad extends Error {}

function point(p) {
  const lat = p?.lat, lon = p?.lon;
  // Vietnam and its coastal waters.
  if (typeof lat !== 'number' || typeof lon !== 'number' ||
      !(lat >= 8 && lat <= 24 && lon >= 102 && lon <= 110)) {
    throw new Bad('point outside Vietnam');
  }
  return { latitude: lat, longitude: lon };
}

function text(v, max, name) {
  if (typeof v !== 'string' || !v.trim() || v.length > max) throw new Bad(`bad ${name}`);
  return v;
}

const lang = (v) => (LANGS.has(v) ? v : 'vi');

function reply(status, body) {
  return new Response(typeof body === 'string' ? body : JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

async function google(url, init) {
  const res = await fetch(url, init);
  // Google's error bodies can name the project; the app only needs the status.
  if (!res.ok) return reply(res.status === 429 ? 429 : 502, { error: `upstream ${res.status}` });
  return reply(200, await res.text());
}

export function routesRequest(b) {
  const prefs = {};
  if (PREFERENCES.has(b.preference)) prefs.routingPreference = b.preference;
  if (Array.isArray(b.modes)) {
    const modes = b.modes.filter((m) => TRANSIT_MODES.has(m));
    if (modes.length) prefs.allowedTravelModes = modes;
  }
  const req = {
    origin: { location: { latLng: point(b.origin) } },
    destination: { location: { latLng: point(b.destination) } },
    travelMode: 'TRANSIT',
    computeAlternativeRoutes: true,
    languageCode: lang(b.lang),
    regionCode: 'VN',
    units: 'METRIC',
  };
  if (Object.keys(prefs).length) req.transitPreferences = prefs;
  if (b.departAt !== undefined) {
    const t = new Date(b.departAt);
    if (Number.isNaN(t.getTime())) throw new Bad('bad departAt');
    req.departureTime = t.toISOString();
  }
  return req;
}

async function handle(path, b, key) {
  switch (path) {
    case '/v1/routes':
      return google('https://routes.googleapis.com/directions/v2:computeRoutes', {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'X-Goog-Api-Key': key,
          'X-Goog-FieldMask': ROUTE_FIELDS,
        },
        body: JSON.stringify(routesRequest(b)),
      });
    case '/v1/places/autocomplete': {
      const req = {
        input: text(b.input, 120, 'input'),
        sessionToken: text(b.session, 64, 'session'),
        languageCode: lang(b.lang),
        regionCode: 'VN',
        includedRegionCodes: ['vn'],
      };
      // A bias only: one from outside Vietnam (a traveller's last fix) is dropped.
      let near = null;
      try {
        if (b.near) near = point(b.near);
      } catch {}
      if (near) req.locationBias = { circle: { center: near, radius: 50000 } };
      return google('https://places.googleapis.com/v1/places:autocomplete', {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'X-Goog-Api-Key': key },
        body: JSON.stringify(req),
      });
    }
    case '/v1/places/locate': {
      const id = text(b.id, 300, 'id');
      if (!/^[A-Za-z0-9_-]+$/.test(id)) throw new Bad('bad id');
      const session = encodeURIComponent(text(b.session, 64, 'session'));
      // Only the location: the name comes from the suggestion, and asking
      // for it here would move the call to a dearer price tier.
      return google(`https://places.googleapis.com/v1/places/${id}?sessionToken=${session}`, {
        headers: { 'X-Goog-Api-Key': key, 'X-Goog-FieldMask': 'location' },
      });
    }
    case '/v1/geocode/reverse': {
      const p = point(b);
      const q = new URLSearchParams({
        latlng: `${p.latitude},${p.longitude}`,
        language: lang(b.lang),
        region: 'vn',
        key,
      });
      return google(`https://maps.googleapis.com/maps/api/geocode/json?${q}`);
    }
  }
  return reply(404, { error: 'not found' });
}

const MAX_BODY = 4096;

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method !== 'POST') return reply(405, { error: 'POST only' });
    if (!env.GOOGLE_MAPS_API_KEY) return reply(503, { error: 'not configured' });
    const who = request.headers.get('cf-connecting-ip') ?? 'unknown';
    if (env.LIMITER && !(await env.LIMITER.limit({ key: who })).success) {
      return reply(429, { error: 'too many requests' });
    }
    // Refused before it is read; a body without a length is not read at all.
    const length = request.headers.get('content-length');
    if (length === null || !(Number(length) <= MAX_BODY)) {
      return reply(413, { error: 'too large' });
    }
    let body;
    try {
      body = JSON.parse(await request.text());
    } catch {
      return reply(400, { error: 'bad JSON' });
    }
    try {
      return await handle(pathname, body ?? {}, env.GOOGLE_MAPS_API_KEY);
    } catch (e) {
      if (e instanceof Bad) return reply(400, { error: e.message });
      return reply(502, { error: 'upstream failed' });
    }
  },
};
