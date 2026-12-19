# @itin-labs/expo-mapkit-search

## 0.2.0

### Minor Changes

- c2016ef: Added: the `OFFLINE`, `THROTTLED` and `TIMEOUT` error codes, so an app can tell being offline, being throttled by Apple or getting no answer in time from other failures, which still reject with `SEARCH_FAILED`. A `suggestPlaces` call that gets no answer within 6 seconds now rejects with `TIMEOUT` instead of `SEARCH_FAILED`. If you check for `SEARCH_FAILED` to show a "couldn't reach Apple Maps" message, check for these codes too.
- 8529b5d: Places now include `placeId`, Apple's Place ID (iOS 18 and later; `''` before that). It stays the same for a place over time, so you can save it and open the exact place later with `https://maps.apple.com/place?place-id=…`.
- c2016ef: Changed: `suggestPlaces` calls share one Apple Maps search, as Apple's own search box does. A call still waiting when a newer one starts now resolves with the newer call's suggestions, so a late answer is never an outdated list and every suggestion can be resolved when it arrives. Before, each call ran its own search and an overtaken call resolved with suggestions that couldn't be. The suggestions of the two newest answers can be resolved, so a tap on a list that's just being replaced still works.

### Patch Changes

- c2016ef: Changed: `react-native` is no longer a peer dependency, since nothing in the package imports it. `expo` still is.

## 0.1.0

### Minor Changes

- 898ae6d: Added: first release, with `suggestPlaces`, `resolveSuggestion`, `searchPlaces`, `findRoute` and `isAvailable`.
