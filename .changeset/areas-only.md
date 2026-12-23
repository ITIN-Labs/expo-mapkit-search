---
'@itin-labs/expo-mapkit-search': minor
---

`suggestPlaces` takes `areasOnly`, which suggests what `citiesOnly` does plus neighborhoods, for a search box like "Search city or neighborhood". On iOS before 18 it suggests addresses, as `citiesOnly` does. Setting both rejects with a `TypeError`.
