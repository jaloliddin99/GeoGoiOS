import Foundation

/// Looks up addresses while they are typed.
@MainActor
final class ElasticSearchViewModel: ObservableObject {
    enum Results {
        /// Too little has been typed to search for.
        case none
        case loading
        case found([GeocodingResponseModel])
    }

    @Published private(set) var results = Results.none
    private var task: Task<Void, Never>?

    func search(_ text: String) {
        task?.cancel()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 2 else {
            results = .none
            return
        }
        results = .loading
        task = Task { [weak self] in
            // Not for every letter: the server is asked when the typing pauses.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let places = await Self.ask(text)
            guard !Task.isCancelled else { return }
            self?.results = .found(places)
        }
    }

    private static func ask(_ text: String) async -> [GeocodingResponseModel] {
        await withCheckedContinuation { answer in
            NetworkService.shared.sendRequest(
                url: "https://search.uz.taxi/address",
                params: [
                    "text": text,
                    "boundary.circle.lat": String(DataHolder.location.latitude),
                    "boundary.circle.lon": String(DataHolder.location.longitude),
                    "boundary.circle.radius": "15",
                    "focus.point.lat": String(DataHolder.location.latitude),
                    "focus.point.lon": String(DataHolder.location.longitude),
                    "boundary.country": "UZB",
                    "api_key": Constants.GEOCODE_TOKEN,
                    "size": "15",
                    "lang": DataHolder.lang,
                    "sources": "osm",
                ],
                method: "GET"
            ) { (result: Result<[GeocodingResponseModel], APError>) in
                answer.resume(returning: (try? result.get()) ?? [])
            }
        }
    }
}
