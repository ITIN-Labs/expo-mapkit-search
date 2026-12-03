---
'@itin-labs/expo-mapkit-search': minor
---

Added: the `OFFLINE`, `THROTTLED` and `TIMEOUT` error codes, so an app can tell being offline, being throttled by Apple or getting no answer in time from other failures, which still reject with `SEARCH_FAILED`. A `suggestPlaces` call that gets no answer within 6 seconds now rejects with `TIMEOUT` instead of `SEARCH_FAILED`. If you check for `SEARCH_FAILED` to show a "couldn't reach Apple Maps" message, check for these codes too.
