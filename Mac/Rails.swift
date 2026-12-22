import CoreLocation
import Foundation
import MapKit
import SwiftUI
import RailroamUI

/// The lines long-distance trains run on and where they stop. From OpenStreetMap, made by Tools/rails.py.
struct Rails: Sendable {
    struct Line: Identifiable, Sendable {
        var id: Int
        /// Built for 200 km/h or more.
        var isFast: Bool
        var points: [CLLocationCoordinate2D]
    }

    struct Station: Identifiable, Sendable {
        var name: String
        var position: CLLocationCoordinate2D
        var id: String { name }
    }

    var lines: [Line] = []
    /// The busiest first.
    var stations: [Station] = []

    /// Read once, off the main thread.
    static let all = Task.detached { load() }

    private static func load() -> Rails {
        struct File: Decodable {
            struct Stop: Decodable { var name: String, lat: Double, lon: Double }
            /// lat, lon, lat, lon …
            var fast: [[Double]], other: [[Double]], stations: [Stop]
        }
        guard let url = Bundle.main.url(forResource: "rails", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else { return Rails() }
        var rails = Rails()
        for (all, isFast) in [(file.other, false), (file.fast, true)] {
            for line in all {
                rails.lines.append(Line(id: rails.lines.count, isFast: isFast, points: stride(from: 0, to: line.count - 1, by: 2).map {
                    CLLocationCoordinate2D(latitude: line[$0], longitude: line[$0 + 1])
                }))
            }
        }
        rails.stations = file.stations.map { Station(name: $0.name, position: .init(latitude: $0.lat, longitude: $0.lon)) }
        return rails
    }

    /// As many as fit without covering each other.
    func stations(in region: MKCoordinateRegion) -> [Station] {
        let height = region.span.latitudeDelta / 2, width = region.span.longitudeDelta / 2, center = region.center
        let gap = region.span.latitudeDelta / 16, shrink = cos(center.latitude * .pi / 180)
        var shown: [Station] = []
        // Seen from far away, only the big ones matter.
        for s in stations.prefix(region.span.latitudeDelta > 4 ? 45 : stations.count) where abs(s.position.latitude - center.latitude) < height && abs(s.position.longitude - center.longitude) < width {
            let isFree = shown.allSatisfy {
                abs($0.position.latitude - s.position.latitude) > gap || abs($0.position.longitude - s.position.longitude) * shrink > gap * 2.5
            }
            if isFree { shown.append(s) }
            if shown.count == 40 { break }
        }
        return shown
    }
}

/// Compared as a whole, so the lines aren't drawn again whenever the train moves.
struct RailLines: MapContent {
    let lines: [Rails.Line]

    var body: some MapContent {
        ForEach(lines) { line in
            MapPolyline(coordinates: line.points)
                .stroke(Color.railLine.opacity(line.isFast ? 0.75 : 0.4), lineWidth: line.isFast ? 2 : 1.5)
        }
    }
}

struct Stations: MapContent {
    let stations: [Rails.Station]

    var body: some MapContent {
        ForEach(stations) { station in
            Annotation(station.name, coordinate: station.position) {
                Circle().fill(.white).stroke(Color.railLine, lineWidth: 2).frame(width: 7, height: 7)
            }
        }
    }
}

extension Color {
    /// `rail` is too dark for a dark map.
    static let railLine = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(red: 0.5, green: 0.67, blue: 0.95, alpha: 1) : NSColor(red: 0.12, green: 0.31, blue: 0.62, alpha: 1)
    })
}
