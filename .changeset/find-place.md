---
'@itin-labs/expo-mapkit-search': minor
---

Added: `findPlace(placeId)` looks a place up by the Place ID saved from an earlier search, with Apple's current name, address, category and website, or `null` when Apple has no such place. It needs iOS 18 or later and rejects with `UNAVAILABLE` before that.
