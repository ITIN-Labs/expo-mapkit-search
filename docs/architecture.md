# How it works

There are two halves. `ios/ExpoMapKitSearchModule.swift` is an Expo native module that wraps three MapKit classes, and `src/index.ts` is the JavaScript API on top of it. Expo's autolinking finds the module through `expo-module.config.json` at the package root and builds `ios/ExpoMapKitSearch.podspec` into the app, so there's nothing to configure.

Autocomplete uses `MKLocalSearchCompleter`, the service behind Apple Maps' own search box. It's designed to be fed keystrokes and answer through a delegate, so the module keeps one completer for all `suggest` calls. Each call sets the completer's query, area and result types and waits; when the completer answers, every waiting call resolves with that answer, so a call overtaken by a newer one gets the newer list rather than an outdated one. While a new query is still running, the completer can pass on the list for an earlier query, so only an answer that arrives once it has stopped searching counts. The waiting calls share a 6-second timeout, restarted by each call. A call that asks exactly what the last successful answer answered may start no search, so only that call is answered straight away from the completer's current list.

The results are `MKLocalSearchCompletion` objects, which can't cross the bridge, so the module keeps them in a dictionary under random ids and sends the ids instead. `resolve` looks the id up and runs an `MKLocalSearch` with it. Each id is stored with the area its call searched, so a picked search stays there. The newest two answers are kept, so a tap on a list that is being replaced still resolves, and memory stays bounded without expiry logic. An update nobody is waiting for, such as Apple refining a list, is dropped, so ids already handed out stay valid.

Free-text search is a plain `MKLocalSearch` with a natural-language query, and routes use `MKDirections`, with the route's polyline thinned to about 200 points before it's sent.

Apple reports "nothing found" as an error: `placemarkNotFound` for searches, and for routes either `directionsNotFound` or, between unreachable points, `serverFailure` carrying a directions problem in its `userInfo`. That last key is undocumented; it was observed on macOS, iOS 26.5 and iOS 27, and it's marked as a shortcut in case a later iOS changes it. The module turns those into an empty list or `null`, since an empty result is a normal answer, and rejects with a code for everything else: its own timeout, MapKit's `loadingThrottled`, and a URL error for a missing connection found under MapKit's error each get their own, and the rest share one. How MapKit reports a missing connection isn't documented, so that last check is marked as a shortcut until it's seen offline. The JavaScript side maps those codes to `MapKitSearchError`.

All native functions run on the main queue. The completer needs it, and it keeps the module's small amount of state single-threaded without locks.

## Choices

Input is validated in JavaScript: it's where the caller's mistakes can produce useful `TypeError` and `RangeError` messages, and it keeps hostile input from reaching the bridge at all. Swift checks coordinates again with `CLLocationCoordinate2DIsValid`, since MapKit quietly accepts a NaN or out-of-range one from code that calls the native module directly.

The native module is looked up once, when the package is imported, with `requireOptionalNativeModule`. That's a lookup, not a side effect, and it lets `isAvailable` be a plain boolean instead of a function.

The package is plain ESM compiled by `tsc`, without Expo's module build scripts. Metro reads ESM, and a package this small doesn't need the extra tooling. `main` is set alongside `exports` for Metro setups that have package exports turned off.

Fixed result counts and search radii keep the API small. They're marked as shortcuts in the Swift code, and become options when an app needs different values.
