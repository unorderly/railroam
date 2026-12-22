import Foundation
import SQLite3

/// Everything stays in one local SQLite file.
public final class Store {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public struct Failure: Error, CustomStringConvertible { public let description: String }

    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Failure(description: "Can't open \(path)") }
        sqlite3_busy_timeout(db, 2000)
        try run("PRAGMA journal_mode=WAL")
        try run("""
        CREATE TABLE IF NOT EXISTS sample(
          trip INTEGER NOT NULL, time REAL NOT NULL, kind TEXT NOT NULL, rtt REAL, kbps REAL,
          lat REAL, lon REAL, source TEXT, kmh REAL, active INTEGER NOT NULL)
        """)
        var columns: Set<String> = []
        try run("PRAGMA table_info(sample)") { columns.insert(String(cString: sqlite3_column_text($0, 1))) }
        if !columns.contains("rssi") { try run("ALTER TABLE sample ADD COLUMN rssi REAL") }
        if !columns.contains("rating") { try run("ALTER TABLE sample ADD COLUMN rating TEXT") }
        if !columns.contains("provider") { try run("ALTER TABLE sample ADD COLUMN provider TEXT") }
        try run("CREATE INDEX IF NOT EXISTS sample_trip ON sample(trip, time)")
        try run("""
        CREATE TABLE IF NOT EXISTS event(trip INTEGER, time REAL NOT NULL, name TEXT NOT NULL, detail TEXT)
        """)
    }

    deinit { sqlite3_close(db) }

    @discardableResult
    private func run(_ sql: String, _ values: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) throws -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(description: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case let v as Double: sqlite3_bind_double(statement, index, v)
            case let v as Int64: sqlite3_bind_int64(statement, index, v)
            case let v as String: sqlite3_bind_text(statement, index, v, -1, Self.transient)
            default: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(statement)
            case SQLITE_DONE: return true
            default: throw Failure(description: String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func insert(_ s: Sample, source: String?) throws {
        try run("INSERT INTO sample(trip,time,kind,rtt,kbps,lat,lon,source,kmh,active,rssi,rating,provider) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", [
            s.trip, s.time, s.kind.rawValue, s.rttMs, s.kbps, s.position?.lat, s.position?.lon,
            source, s.kmh, Int64(s.active ? 1 : 0), s.rssi, s.rating, s.provider,
        ])
    }

    public func log(trip: Int64?, time: Double, _ name: String, _ detail: String) throws {
        try run("INSERT INTO event VALUES(?,?,?,?)", [trip, time, name, detail])
    }

    /// Continues the last journey after a short break, so a restart does not split it.
    public func currentTrip(now: Double) throws -> Int64 {
        var last: (trip: Int64, time: Double)?
        try run("SELECT trip, time FROM sample ORDER BY time DESC LIMIT 1") {
            last = (sqlite3_column_int64($0, 0), sqlite3_column_double($0, 1))
        }
        guard let last else { return 1 }
        return now - last.time < 1800 ? last.trip : last.trip + 1
    }

    /// Journeys other than `current`, newest last.
    public func tracks(excluding current: Int64?, limit: Int = 60) throws -> [Track] {
        try journeys(limit: limit).filter { $0.trip != current }.map(\.track)
    }

    public func samples(trip: Int64) throws -> [Sample] {
        var samples: [Sample] = []
        try run("SELECT time, kind, rtt, lat, lon, kbps, rssi, rating, kmh, active, provider FROM sample WHERE trip=? ORDER BY time", [trip]) { row in
            guard let kind = LinkKind(rawValue: String(cString: sqlite3_column_text(row, 1))) else { return }
            func real(_ i: Int32) -> Double? {
                sqlite3_column_type(row, i) == SQLITE_NULL ? nil : sqlite3_column_double(row, i)
            }
            func text(_ i: Int32) -> String? { sqlite3_column_text(row, i).map { String(cString: $0) } }
            let position = real(3).flatMap { lat in real(4).map { Coordinate(lat: lat, lon: $0) } }
            samples.append(Sample(trip: trip, time: sqlite3_column_double(row, 0), kind: kind, rttMs: real(2),
                                  kbps: real(5), rssi: real(6), rating: text(7), provider: text(10),
                                  position: position, kmh: real(8), active: sqlite3_column_int(row, 9) == 1))
        }
        return samples
    }

    /// Newest last.
    public func journeys(limit: Int = 60) throws -> [(trip: Int64, track: Track, stats: JourneyStats)] {
        var trips: [Int64] = []
        try run("SELECT DISTINCT trip FROM sample WHERE lat IS NOT NULL ORDER BY trip DESC LIMIT ?", [Int64(limit)]) {
            trips.append(sqlite3_column_int64($0, 0))
        }
        return try trips.reversed().compactMap { trip in
            let samples = try samples(trip: trip)
            guard let track = Track(samples: samples), let stats = JourneyStats(samples: samples, track: track) else { return nil }
            return (trip, track, stats)
        }
    }

    public func sampleCount() throws -> Int {
        var count = 0
        try run("SELECT COUNT(*) FROM sample") { count = Int(sqlite3_column_int64($0, 0)) }
        return count
    }
}
