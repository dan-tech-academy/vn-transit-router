# Ghee API worker

The app's only way to Google Maps Platform. The API key stays here, not in
the app.

| Path | Google API | Used for |
|---|---|---|
| `POST /v1/routes` | Routes API `computeRoutes`, `travelMode: TRANSIT` | itineraries |
| `POST /v1/places/autocomplete` | Places API (New) Autocomplete | place suggestions |
| `POST /v1/places/locate` | Places API (New) Place Details, `location` only | coordinates of a suggestion |
| `POST /v1/geocode/reverse` | Geocoding API | address of a point picked on the map |

Points outside Vietnam are rejected, and each client address is limited to
30 requests a minute (`ratelimits` in `wrangler.jsonc`).

## Deploy

1. In Google Cloud, enable Routes API, Places API (New) and Geocoding API,
   and create a key restricted to those three APIs.
2. `npx wrangler secret put GOOGLE_MAPS_API_KEY`
3. `npx wrangler deploy`

The app calls `https://ghee-api.dantech.app`; build with
`--dart-define=GHEE_API_URL=...` to use another address.

The map itself uses a second key, restricted to Maps SDK for Android/iOS and
to the app's package: `MAPS_API_KEY` in `android/local.properties` (or the
environment) and in `ios/Flutter/Secrets.xcconfig`.

## Test

`node --test worker/test.mjs`
