import SwiftUI
import CoreLocation

/// A settlement from `locations.json`. Names are ordered ru, kk, en; the
/// profile stores the Russian name so the public booking page stays stable
/// whatever language the master uses.
struct KZPlace: Identifiable, Hashable {
    let names: [String]
    let latitude: Double
    let longitude: Double
    /// Nil for cities of republican significance and for typed-in names.
    let regionNames: [String]?
    var id: String { (regionNames?.first ?? "") + "/" + names[0] }
    var storedName: String { names[0] }
    var storedRegion: String { regionNames?.first ?? "" }
}

struct KZRegion: Identifiable, Hashable {
    let names: [String]
    let places: [KZPlace]
    var id: String { names[0] }
}

enum KZLocations {
    static let cities: [KZPlace] = loaded.cities
    static let regions: [KZRegion] = loaded.regions

    private static let loaded: (cities: [KZPlace], regions: [KZRegion]) = {
        struct File: Decodable { let cities: [[Entry]]; let regions: [Region] }
        struct Region: Decodable { let name: [String]; let places: [[Entry]] }
        enum Entry: Decodable {
            case text(String), number(Double)
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let number = try? value.decode(Double.self) { self = .number(number) } else { self = .text(try value.decode(String.self)) }
            }
        }
        func place(_ row: [Entry], region: [String]?) -> KZPlace? {
            let names = row.compactMap { if case .text(let text) = $0 { return text } else { return nil } }
            let numbers = row.compactMap { if case .number(let number) = $0 { return number } else { return nil } }
            guard names.count == 3, numbers.count == 2 else { return nil }
            return KZPlace(names: names, latitude: numbers[0], longitude: numbers[1], regionNames: region)
        }
        guard let url = Bundle.main.url(forResource: "locations", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return ([], []) }
        let regions = file.regions.map { region in KZRegion(names: region.name, places: region.places.compactMap { place($0, region: region.name) }) }
        let cities = file.cities.compactMap { row -> KZPlace? in
            guard let city = place(row, region: nil) else { return nil }
            let home = regions.first { $0.places.contains { $0.storedName == city.storedName } }
            return KZPlace(names: city.names, latitude: city.latitude, longitude: city.longitude, regionNames: home?.names)
        }
        return (cities, regions)
    }()

    static var allPlaces: [KZPlace] {
        var seen = Set<String>()
        return (cities + regions.flatMap(\.places)).filter { seen.insert($0.id).inserted }
    }

    private static var languageIndex: Int {
        var code = LocalizationManager.shared.currentLanguage.rawValue
        if code == AppLanguage.system.rawValue { code = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en" }
        switch code { case "ru": return 0; case "kk": return 1; default: return 2 }
    }

    static func name(_ names: [String]) -> String { names.indices.contains(languageIndex) ? names[languageIndex] : names[0] }

    static func region(named stored: String) -> KZRegion? {
        let key = normalized(stored)
        return key.isEmpty ? nil : regions.first { $0.names.contains { normalized($0) == key } }
    }

    /// Localized "City, Region" for a stored profile value; unknown names are shown as typed.
    static func display(city: String, region: String) -> String {
        let home = self.region(named: region)
        let place = (home?.places ?? []).first { $0.names.contains(city) } ?? cities.first { $0.names.contains(city) }
        let cityName = place.map { name($0.names) } ?? city
        let regionName = home.map { name($0.names) } ?? region
        if cityName.isEmpty || regionName.isEmpty { return cityName.isEmpty ? regionName : cityName }
        return "\(cityName), \(regionName)"
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru"))
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func search(_ query: String, in places: [KZPlace]) -> [KZPlace] {
        let key = normalized(query)
        guard !key.isEmpty else { return places }
        return places.filter { $0.names.contains { normalized($0).contains(key) } }
            .sorted { lhs, rhs in
                let left = lhs.names.contains { normalized($0).hasPrefix(key) }, right = rhs.names.contains { normalized($0).hasPrefix(key) }
                return left != right ? left : name(lhs.names) < name(rhs.names)
            }
    }

    enum Detected: Equatable { case place(KZPlace), region(KZRegion) }

    /// Prefers the geocoder's locality, then the closest known settlement,
    /// then the region of the closest settlement.
    static func detect(localities: [String], latitude: Double, longitude: Double) -> Detected? {
        let places = allPlaces
        let byDistance = places.map { ($0, distanceKm($0.latitude, $0.longitude, latitude, longitude)) }.sorted { $0.1 < $1.1 }
        for locality in localities.map(normalized) where !locality.isEmpty {
            let matches = byDistance.filter { $0.0.names.contains { normalized($0) == locality } }
            if let match = matches.first, match.1 < 60 { return .place(match.0) }
        }
        guard let closest = byDistance.first else { return nil }
        if closest.1 < 15 { return .place(closest.0) }
        if closest.1 < 150, let region = closest.0.regionNames.flatMap({ region(named: $0[0]) }) { return .region(region) }
        return nil
    }

    private static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let radians = Double.pi / 180
        let dLat = (lat2 - lat1) * radians, dLon = (lon2 - lon1) * radians
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * radians) * cos(lat2 * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 6371 * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// One-shot "where am I" lookup. Coarse accuracy is enough to pick a settlement.
@MainActor
final class LocationDetector: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Status: Equatable { case idle, locating, denied, failed }
    @Published private(set) var status: Status = .idle
    private let manager = CLLocationManager()
    private var awaitingPermission = false
    private var completion: ((KZLocations.Detected) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var hasPermission: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }
    var canAsk: Bool { manager.authorizationStatus == .notDetermined }

    func detect(_ completion: @escaping (KZLocations.Detected) -> Void) {
        guard status != .locating else { return }
        self.completion = completion
        switch manager.authorizationStatus {
        case .notDetermined:
            status = .locating
            awaitingPermission = true
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            status = .denied
        default:
            status = .locating
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard self.awaitingPermission else { return }
            switch self.manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                self.awaitingPermission = false
                self.manager.requestLocation()
            case .denied, .restricted:
                self.awaitingPermission = false
                self.status = .denied
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in await self.resolve(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if self.status == .locating { self.status = .failed } }
    }

    private func resolve(_ location: CLLocation) async {
        guard status == .locating else { return }
        status = .idle
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "ru_RU")).first
        let localities = [placemark?.locality, placemark?.subLocality, placemark?.subAdministrativeArea].compactMap { $0 }
        if let detected = KZLocations.detect(localities: localities, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) {
            completion?(detected)
        } else {
            status = .failed
        }
        completion = nil
    }
}

/// Cities and regions with search; a region opens its towns and villages.
struct LocationPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var detector = LocationDetector()
    @State private var query = ""
    @State private var path: [KZRegion] = []
    var initialRegion: KZRegion?
    let onSelect: (KZPlace) -> Void

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.isEmpty {
                    Section { detectRow }
                    Section(L("location.cities")) {
                        ForEach(KZLocations.cities) { placeRow($0, showRegion: false) }
                    }
                    Section(L("location.regions")) {
                        ForEach(KZLocations.regions) { region in
                            NavigationLink(value: region) {
                                Text(KZLocations.name(region.names)).foregroundColor(AppColor.ink)
                            }
                        }
                    }
                } else {
                    searchResults(KZLocations.search(query, in: KZLocations.allPlaces), regions: matchingRegions)
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("location.searchPlaceholder"))
            .navigationTitle(L("location.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { dismiss() } }
            }
            .navigationDestination(for: KZRegion.self) { region in
                RegionPlacesView(region: region, select: select)
            }
        }
        .tint(AppColor.brand)
        .onAppear { if let initialRegion, path.isEmpty { path = [initialRegion] } }
    }

    private var matchingRegions: [KZRegion] {
        let key = KZLocations.normalized(query)
        return KZLocations.regions.filter { $0.names.contains { KZLocations.normalized($0).contains(key) } }
    }

    @ViewBuilder
    private func searchResults(_ places: [KZPlace], regions: [KZRegion]) -> some View {
        if !regions.isEmpty {
            Section(L("location.regions")) {
                ForEach(regions) { region in
                    NavigationLink(value: region) { Text(KZLocations.name(region.names)).foregroundColor(AppColor.ink) }
                }
            }
        }
        Section(L("location.places")) {
            ForEach(places) { placeRow($0, showRegion: true) }
            let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty && !places.contains(where: { $0.names.contains { KZLocations.normalized($0) == KZLocations.normalized(typed) } }) {
                Button(String(format: L("location.useTyped"), typed)) {
                    select(KZPlace(names: [typed, typed, typed], latitude: 0, longitude: 0, regionNames: nil))
                }
            }
            if places.isEmpty && regions.isEmpty {
                Text(L("location.noResults")).foregroundColor(AppColor.textSecondary)
            }
        }
    }

    private var detectRow: some View {
        Button {
            detector.detect { detected in
                switch detected {
                case .place(let place): select(place)
                case .region(let region): path = [region]
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    if detector.status == .locating { ProgressView() } else { Image(systemName: "location.fill") }
                    Text(detector.status == .locating ? L("location.detecting") : L("location.useCurrent"))
                }
                if detector.status == .denied || detector.status == .failed {
                    Text(L(detector.status == .denied ? "location.denied" : "location.notFound"))
                        .font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }
        }
        .disabled(detector.status == .locating)
    }

    private func placeRow(_ place: KZPlace, showRegion: Bool) -> some View {
        Button { select(place) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(KZLocations.name(place.names)).foregroundColor(AppColor.ink)
                if showRegion, let region = place.regionNames {
                    Text(KZLocations.name(region)).font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }
        }
    }

    private func select(_ place: KZPlace) {
        onSelect(place)
        dismiss()
    }
}

private struct RegionPlacesView: View {
    let region: KZRegion
    let select: (KZPlace) -> Void
    @State private var query = ""

    var body: some View {
        List {
            let places = KZLocations.search(query, in: region.places)
            ForEach(places) { place in
                Button { select(place) } label: { Text(KZLocations.name(place.names)).foregroundColor(AppColor.ink) }
            }
            let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty && !places.contains(where: { $0.names.contains { KZLocations.normalized($0) == KZLocations.normalized(typed) } }) {
                Button(String(format: L("location.useTyped"), typed)) {
                    select(KZPlace(names: [typed, typed, typed], latitude: 0, longitude: 0, regionNames: region.names))
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("location.searchPlaceholder"))
        .navigationTitle(KZLocations.name(region.names))
        .navigationBarTitleDisplayMode(.inline)
    }
}
