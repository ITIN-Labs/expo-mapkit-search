import Contacts
import ExpoModulesCore
import MapKit

/// Apple Maps search for JavaScript. `suggest` is the autocomplete behind Apple Maps' own search
/// box, which copes with half-typed words; `resolve` turns a picked suggestion into places with
/// addresses and coordinates. A suggestion that is itself a search ("Coffee") resolves to several.
/// Every function runs on the main queue, which MapKit's completer needs and which keeps the
/// state below single-threaded.
public class ExpoMapKitSearchModule: Module {
  /// One completer for every `suggest` call, the way Apple designed the class: each call changes
  /// its query and settings, and every call still waiting resolves with the newest answer. So no
  /// call resolves with suggestions that can't be picked, and an app that shows a late answer
  /// still shows the newest list. Created on first use, on the main queue.
  private lazy var completer: MKLocalSearchCompleter = {
    let completer = MKLocalSearchCompleter()
    completer.delegate = delegate
    return completer
  }()
  /// The completer holds its delegate weakly, so the module keeps it.
  private lazy var delegate = CompleterDelegate(self)
  /// `suggest` calls waiting for the completer's answer.
  private var waiting: [Promise] = []
  /// Rejects the waiting calls if the completer doesn't answer in time.
  private var timeout: DispatchWorkItem?
  /// The newest call's area, stored with its suggestions so a picked search ("Bookstores") stays in it.
  private var area: MKCoordinateRegion?
  /// The newest call's arguments, and those of the last successful answer, whose list the completer
  /// still holds.
  private var latest: SuggestCall?
  private var answered: SuggestCall?
  /// The newest answer's suggestions by id, and the answer before it, so a tap on the list that was
  /// showing when a newer answer arrived still resolves.
  private var completions: [String: (MKLocalSearchCompletion, MKCoordinateRegion?)] = [:]
  private var previousCompletions: [String: (MKLocalSearchCompletion, MKCoordinateRegion?)] = [:]

  public func definition() -> ModuleDefinition {
    Name("ExpoMapKitSearch")

    // filter is "all", "cities" or "areas", set by src/index.ts.
    AsyncFunction("suggest") { (query: String, latitude: Double?, longitude: Double?, filter: String, promise: Promise) in
      var area: MKCoordinateRegion?
      if let latitude, let longitude {
        guard let center = Self.coordinate(latitude, longitude) else {
          return Self.rejectCoordinate(promise)
        }
        area = Self.region(center, meters: 40_000)
      }
      let completer = self.completer
      if filter != "all" {
        completer.resultTypes = [.address]
        if #available(iOS 18.0, *) {
          // Apple keeps some big cities as a region with no locality (Tokyo, Taipei, Hanoi), and a
          // locality filter alone never offers them. Regions and counties let them through, and put
          // Mexico City, Bogotá or Berlin ahead of the small towns named after them.
          var options: MKAddressFilter.Options = [.locality, .administrativeArea, .subAdministrativeArea]
          if filter == "areas" {
            options.insert(.subLocality)
          }
          completer.addressFilter = MKAddressFilter(including: options)
        }
      } else {
        completer.resultTypes = [.pointOfInterest, .address, .query]
        if #available(iOS 18.0, *) {
          completer.addressFilter = nil
        }
      }
      // A region is only a hint, and Apple fills the list with well-known places anywhere. iOS 18
      // adds regionPriority .required, but on iOS 26.5 and 27 the list still included them, so it's set
      // in case it helps and documented as a preference.
      completer.region = area ?? Self.world
      if #available(iOS 18.0, *) {
        completer.regionPriority = area == nil ? .default : .required
      }
      let call = SuggestCall(query: query, latitude: latitude, longitude: longitude, filter: filter)
      let repeated = call == self.answered
      self.latest = call
      self.area = area
      self.waiting.append(promise)
      // The waiting calls settle together, so they share one timeout, counted from the newest call.
      self.timeout?.cancel()
      // Holding self is fine: the work item is released within 6 seconds.
      let timeout = DispatchWorkItem { self.answer(.failure(SearchTimeout())) }
      self.timeout = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timeout)
      completer.queryFragment = query
      // Asking again exactly what the last answer answered may start no search, and then nothing
      // would arrive; the completer still holds that answer. Only that case is answered here, so if
      // isSearching were ever set late, other calls still wait (or time out) rather than resolve
      // with the previous query's list.
      if repeated && !completer.isSearching {
        self.answer(.success(completer.results))
      }
    }.runOnQueue(.main)

    AsyncFunction("resolve") { (id: String, promise: Promise) in
      guard let entry = self.completions[id] ?? self.previousCompletions[id] else {
        promise.reject("E_UNKNOWN_SUGGESTION", "That suggestion is no longer available. Ask for suggestions again.")
        return
      }
      let (completion, region) = entry
      let request = MKLocalSearch.Request(completion: completion)
      if let region {
        request.region = region
        if #available(iOS 18.0, *) {
          request.regionPriority = .required
        }
      }
      Self.run(request, limit: 10, promise: promise)
    }.runOnQueue(.main)

    AsyncFunction("search") { (query: String, latitude: Double?, longitude: Double?, promise: Promise) in
      let request = MKLocalSearch.Request()
      request.naturalLanguageQuery = query
      request.resultTypes = [.pointOfInterest, .address]
      if let latitude, let longitude {
        guard let center = Self.coordinate(latitude, longitude) else {
          return Self.rejectCoordinate(promise)
        }
        request.region = Self.region(center, meters: 60_000)
      }
      Self.run(request, limit: 8, promise: promise)
    }.runOnQueue(.main)

    // Apple added the lookup in iOS 18, with Place IDs themselves; before that there's no way to ask.
    AsyncFunction("place") { (id: String, promise: Promise) in
      guard #available(iOS 18.0, *) else {
        promise.reject("E_NEEDS_IOS_18", "Looking up a place by its Place ID needs iOS 18 or later.")
        return
      }
      // A string that isn't shaped like an ID can't name a place; Apple isn't asked.
      guard let identifier = MKMapItem.Identifier(rawValue: id) else {
        promise.resolve(nil)
        return
      }
      MKMapItemRequest(mapItemIdentifier: identifier).getMapItem { item, error in
        // An ID Apple doesn't know comes back as a not-found error, as on macOS 27.
        if let error, !Self.isNotFound(error) {
          promise.reject(Self.code(error), error.localizedDescription)
          return
        }
        promise.resolve(item.map(Self.place))
      }
    }.runOnQueue(.main)

    // The line is thinned to at most 201 points, plenty to draw and small to send across the bridge.
    AsyncFunction("route") { (fromLatitude: Double, fromLongitude: Double, toLatitude: Double, toLongitude: Double, walking: Bool, promise: Promise) in
      guard let from = Self.coordinate(fromLatitude, fromLongitude), let to = Self.coordinate(toLatitude, toLongitude) else {
        return Self.rejectCoordinate(promise)
      }
      let request = MKDirections.Request()
      request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
      request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
      request.transportType = walking ? .walking : .automobile
      MKDirections(request: request).calculate { response, error in
        if let error, !Self.isNotFound(error) {
          promise.reject(Self.code(error), error.localizedDescription)
          return
        }
        guard let route = response?.routes.first else {
          promise.resolve(nil)
          return
        }
        let count = route.polyline.pointCount
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
        let step = max(1, (count + 199) / 200)
        var points = stride(from: 0, to: count, by: step).map { Self.point(coords[$0]) }
        // The last point, unless the stride already landed on it.
        if let last = coords.last, (count - 1) % step != 0 { points.append(Self.point(last)) }
        let result: [String: Any] = ["seconds": route.expectedTravelTime, "meters": route.distance, "points": points]
        promise.resolve(result)
      }
    }.runOnQueue(.main)
  }

  /// Settles every waiting `suggest` call with the completer's answer. An answer nobody is waiting
  /// for, such as Apple refining a list, is dropped so the ids already handed out stay valid.
  fileprivate func answer(_ outcome: Result<[MKLocalSearchCompletion], Error>) {
    guard !waiting.isEmpty else { return }
    let promises = waiting
    waiting = []
    timeout?.cancel()
    timeout = nil
    switch outcome {
    case .success(let results):
      answered = latest
      previousCompletions = completions
      completions = [:]
      // shortcut: a fixed 8 suggestions. Add a limit option when an app needs more.
      let list: [[String: Any]] = results.prefix(8).map { completion in
        let id = UUID().uuidString
        completions[id] = (completion, area)
        return ["id": id, "title": completion.title, "subtitle": completion.subtitle]
      }
      promises.forEach { $0.resolve(list) }
    case .failure(let error):
      // A retry after a failure must search again, not return a list from before it.
      answered = nil
      promises.forEach { $0.reject(Self.code(error), error.localizedDescription) }
    }
  }

  /// A new completer's region, which covers the whole world; used when a call has no `near`.
  private static let world = MKCoordinateRegion(
    center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
    span: MKCoordinateSpan(latitudeDelta: 180, longitudeDelta: 360)
  )

  // shortcut: fixed search radii (40 km for suggestions, 60 km for search). Add a radius option
  // when an app needs a neighborhood or a whole country.
  private static func region(_ center: CLLocationCoordinate2D, meters: Double) -> MKCoordinateRegion {
    MKCoordinateRegion(center: center, latitudinalMeters: meters, longitudinalMeters: meters)
  }

  /// The JavaScript side checks coordinates before calling; this stops a caller that skips it from
  /// sending Apple a meaningless one (NaN, or out of range), which MapKit would quietly accept.
  private static func coordinate(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D? {
    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
  }

  private static func rejectCoordinate(_ promise: Promise) {
    promise.reject("E_INVALID_COORDINATE", "A latitude must be from -90 to 90 and a longitude from -180 to 180.")
  }

  /// Runs a search. Apple reports "nothing found" as an error; that's an empty list here.
  private static func run(_ request: MKLocalSearch.Request, limit: Int, promise: Promise) {
    MKLocalSearch(request: request).start { response, error in
      if let error, !isNotFound(error) {
        promise.reject(Self.code(error), error.localizedDescription)
        return
      }
      promise.resolve((response?.mapItems ?? []).prefix(limit).map(place))
    }
  }

  /// The rejection code for a failure, so an app can tell being offline, throttled or timed out
  /// from anything else.
  private static func code(_ error: Error) -> String {
    if error is SearchTimeout { return "E_TIMEOUT" }
    if (error as? MKError)?.code == .loadingThrottled { return "E_THROTTLED" }
    // shortcut: MapKit doesn't document how it reports a lost connection, so this looks for a URL
    // error under its error. Not yet seen offline; if MapKit reports it differently, offline calls
    // reject with E_SEARCH_FAILED.
    var next = error as NSError?
    while let error = next {
      if error.domain == NSURLErrorDomain {
        switch error.code {
        case NSURLErrorTimedOut:
          return "E_TIMEOUT"
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed,
          NSURLErrorInternationalRoamingOff:
          return "E_OFFLINE"
        default:
          break
        }
      }
      next = error.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return "E_SEARCH_FAILED"
  }

  private static func isNotFound(_ error: Error) -> Bool {
    guard let error = error as? MKError else { return false }
    if error.code == .placemarkNotFound || error.code == .directionsNotFound { return true }
    // No route between two points comes back as serverFailure carrying a directions problem
    // (NOT_REACHABLE, FAR_FROM_ROADS), not as directionsNotFound.
    // shortcut: that userInfo key is undocumented (seen on macOS, iOS 26.5 and iOS 27). If a later iOS
    // drops it, unreachable routes reject with E_SEARCH_FAILED instead of resolving null.
    return error.code == .serverFailure && error.userInfo["MKErrorDirectionsErrorInfoKey"] != nil
  }

  private static func point(_ coordinate: CLLocationCoordinate2D) -> [String: Double] {
    ["latitude": coordinate.latitude, "longitude": coordinate.longitude]
  }

  // shortcut: MKPlacemark, MKMapItem(placemark:) and MKMapItem.placemark are deprecated in iOS 26
  // in favour of location, address and addressRepresentations. They still work and don't warn at
  // the pod's 16.4 deployment target. Move to the new API, behind #available, before Apple removes them.
  private static func place(_ item: MKMapItem) -> [String: Any] {
    let placemark = item.placemark
    let address = placemark.postalAddress
      .map { CNPostalAddressFormatter().string(from: $0).replacingOccurrences(of: "\n", with: ", ") } ?? ""
    return [
      "name": item.name ?? "",
      "address": address,
      "latitude": placemark.coordinate.latitude,
      "longitude": placemark.coordinate.longitude,
      "category": item.pointOfInterestCategory?.rawValue ?? "",
      "locality": placemark.locality ?? "",
      "subLocality": placemark.subLocality ?? "",
      "region": placemark.administrativeArea ?? "",
      "country": placemark.country ?? "",
      "countryCode": placemark.isoCountryCode ?? "",
      "url": item.url?.absoluteString ?? "",
      "placeId": placeId(item),
    ]
  }

  /// Apple's Place ID (iOS 18 and later), '' before that or when Apple has none.
  private static func placeId(_ item: MKMapItem) -> String {
    if #available(iOS 18.0, *) {
      return item.identifier?.rawValue ?? ""
    }
    return ""
  }
}

/// A `suggest` call's arguments, to recognise a call that asks exactly what the last answer answered.
struct SuggestCall: Equatable {
  let query: String
  let latitude: Double?
  let longitude: Double?
  let filter: String
}

struct SearchTimeout: LocalizedError {
  var errorDescription: String? { "Apple Maps didn't answer in time." }
}

/// Passes the completer's answers on. Apple reports "nothing found" as a failure; that's an empty
/// list here.
final class CompleterDelegate: NSObject, MKLocalSearchCompleterDelegate {
  private weak var module: ExpoMapKitSearchModule?

  init(_ module: ExpoMapKitSearchModule) {
    self.module = module
  }

  func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
    // While a newer query is still running, Apple can pass on the list for an earlier one (seen on
    // macOS 27 and iOS 27); the answer for the current query comes once it has stopped searching.
    guard !completer.isSearching else { return }
    module?.answer(.success(completer.results))
  }

  func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
    if let error = error as? MKError, error.code == .placemarkNotFound {
      module?.answer(.success([]))
    } else {
      module?.answer(.failure(error))
    }
  }
}
