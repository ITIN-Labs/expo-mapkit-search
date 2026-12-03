---
'@itin-labs/expo-mapkit-search': minor
---

Changed: `suggestPlaces` calls share one Apple Maps search, as Apple's own search box does. A call still waiting when a newer one starts now resolves with the newer call's suggestions, so a late answer is never an outdated list and every suggestion an app receives can be resolved. Before, each call ran its own search and an overtaken call resolved with suggestions that couldn't be. The suggestions of the two newest answers can be resolved, so a tap on a list that's just being replaced still works.
