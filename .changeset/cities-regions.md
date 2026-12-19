---
'@itin-labs/expo-mapkit-search': minor
---

Changed: `citiesOnly` also suggests states, regions and counties, because Apple keeps some big cities as one: Tokyo, Taipei and Hanoi were never suggested, and Mexico City, Bogotá, Delhi, Ho Chi Minh City, Berlin, Vienna, Hamburg and London came after small towns of the same name, or not at all. Typing "Georgia" now also offers the state. Countries are still left out, so city-states that Apple keeps only as a country, such as Singapore and Vatican City, aren't suggested.
