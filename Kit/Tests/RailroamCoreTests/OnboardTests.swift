import Foundation
import Testing
@testable import RailroamCore

@Suite struct OnboardTests {
    @Test func picksOnlyTheMatchingPortal() {
        #expect(TrainWiFi.networks["Home"] == nil)
        #expect(TrainWiFi.networks["SBB-FREE"] == .sbb)
        #expect(TrainWiFi.networks["FlixTrain Wi-Fi"] == .flix)
        #expect(TrainWiFi.networks["WIFI@DB"]?.positions == [])
        #expect(TrainWiFi.networks["OUIFI"]?.positions == ["https://ouifi.ouigo.com:8084/api/gps"])
        #expect(TrainWiFi.networks["MAVSTART-WIFI"]?.positions == ["http://portal.mav.hu/portal/api/vehicle/realtime"])
        #expect(TrainPortal.cd.journey?.hasSuffix("connexion/current?locale=en_GB") == true)
        #expect(TrainPortal.sbb.loginPage == nil)
        #expect(TrainPortal.mav.loginPage == nil)
    }

    @Test func readsSpeedInTheRightUnits() {
        let gps = Data(#"{"success":true,"fix":9,"latitude":48,"longitude":7,"speed":30}"#.utf8)
        for source in [TrainPortal.inoui, .intercites, .normandie, .lyria, .ouigo, .flix, .sbb] {
            #expect(source.status(gps)?.kmh == 108)
        }
        let cd = Data(#"{"gpsLat":49,"gpsLng":16,"speed":42}"#.utf8)
        for source in [TrainPortal.cd, .mav] {
            #expect(source.status(cd)?.kmh == 42)
            #expect(source.status(cd)?.position == Coordinate(lat: 49, lon: 16))
        }
        let jsonp = Data(#"({"mode":"3","latitude":"51","longitude":"7","speed":"45"});"#.utf8)
        #expect(TrainPortal.eurostar.status(jsonp)?.kmh == 162)
        #expect(TrainPortal.icomera.status(jsonp)?.position == Coordinate(lat: 51, lon: 7))
    }

    @Test func ignoresInvalidFixesAndOtherWebsites() {
        #expect(TrainPortal.inoui.status(Data(#"{"latitude":48,"longitude":7,"fix":-1}"#.utf8)) == nil)
        #expect(TrainPortal.icomera.status(Data(#"({"latitude":48,"longitude":7,"mode":"1"})"#.utf8)) == nil)
        #expect(TrainPortal.cd.status(Data(#"{"gpsLat":100,"gpsLng":1}"#.utf8)) == nil)
        #expect(TrainPortal.sbb.status(Data(#"{"latitude":0,"longitude":0}"#.utf8)) == nil)
        #expect(TrainPortal.ice.status(Data(#"{"speed":1}"#.utf8)) == nil)
        for source in TrainWiFi.networks.values {
            #expect(source.status(Data("<html>Login</html>".utf8)) == nil)
            #expect(source.nextStop(Data("{}".utf8)) == nil)
        }
    }

    @Test func readsRailnetIncludingMidnight() throws {
        let combined = Data(#"""
        {"latestStatus":{"gpsPosition":{"latitude":"47.5","longitude":"19"},"speed":80},
         "nextStation":{"id":"1","name":{"de":"Wien"},"arrival":{"scheduled":"23:58","forecast":"00:03"}}}
        """#.utf8)
        let now = try Date("2026-01-10T22:55:00Z", strategy: .iso8601)
        #expect(TrainPortal.railnet.status(combined)?.kmh == 80)
        #expect(TrainPortal.railnet.nextStop(combined, now: now) == NextStop(name: "Wien", arrival: now + 480))
        let local = Data(#"{"Latitude":"48","Longitude":"16","JSON":{"error":"none","speed":37}}"#.utf8)
        #expect(TrainPortal.railnet.status(local)?.kmh == 37)
    }

    @Test func skipsPassedAndCancelledStops() throws {
        let now = try Date("2026-01-01T10:00:00Z", strategy: .iso8601)
        let db = Data(#"""
        {"stops":[{"status":"Normal","station":{"name":"A"},"arrivalTime":{"target":"2026-01-01T09:00:00Z"}},
        {"status":"Cancelled","station":{"name":"B"},"arrivalTime":{"target":"2026-01-01T10:01:00Z"}},
        {"status":"Normal","station":{"name":"C"},"arrivalTime":{"target":"2026-01-01T10:02:00Z","predicted":"2026-01-01T10:03:00.000Z"}}]}
        """#.utf8)
        #expect(TrainPortal.regional.nextStop(db, now: now) == NextStop(name: "C", arrival: now + 180))
        let sncf = Data(#"""
        {"stops":[{"label":"A","isRemoved":true,"realDate":"2026-01-01T10:01:00Z"},
        {"label":"B","progress":{"progressPercentage":100},"realDate":"2026-01-01T10:02:00Z"},
        {"label":"C","progress":{"progressPercentage":20},"realDate":"2026-01-01T10:03:00.000Z"}]}
        """#.utf8)
        #expect(TrainPortal.inoui.nextStop(sncf, now: now) == NextStop(name: "C", arrival: now + 180))
        let cd = Data(#"""
        {"connexionTimes":[{"state":4,"station":{"name":"A"},"timeArrival":"2026-01-01T11:01:00+01:00"},
        {"state":0,"station":{"name":"C"},"timeArrival":"2026-01-01T11:03:00+01:00"}]}
        """#.utf8)
        #expect(TrainPortal.cd.nextStop(cd, now: now) == NextStop(name: "C", arrival: now + 180))
        let sbb = Data(#"""
        {"journey":{"calling_points":[{"journey_phase":"PASSED","display_name":{"values":{"de":"A"}}},
        {"journey_phase":"UPCOMING","display_name":{"values":{"de":"C"}},"calling_point":{"arrival_times":{"scheduled_time":"2026-01-01T10:03:00Z"}}}]}}
        """#.utf8)
        #expect(TrainPortal.sbb.nextStop(sbb, now: now) == NextStop(name: "C", arrival: now + 180))
    }

    @Test func onlyLogsInWhenMetronomIsOffline() throws {
        let cookies = ["csrf": "a+b"]
        #expect(TrainPortal.metronom.loginRequest(page: Data("user-online".utf8), cookies: cookies) == nil)
        let request = try #require(TrainPortal.metronom.loginRequest(page: Data("user-offline".utf8), cookies: cookies))
        #expect(request.url?.absoluteString == "http://wifi.metronom.de/de/")
        #expect(request.httpBody == Data("login=true&CSRFToken=a%2Bb".utf8))
    }

    @Test func requiresPortalSpecificLoginDetails() throws {
        for source in [TrainPortal.cd, .icomera, .railnet, .eurostar] {
            #expect(source.loginRequest(page: Data(), cookies: [:]) == nil)
        }
        let form = Data(#"<input value='a+b' name='_token'><input name="_ceid" value="b&c">"#.utf8)
        let post = try #require(TrainPortal.railnet.loginRequest(page: form, cookies: [:]))
        #expect(post.httpBody == Data("_token=a%2Bb&_ceid=b%26c&checkit=on&form_type=registration".utf8))
        let eurostar = try #require(TrainPortal.eurostar.loginRequest(page: Data(), cookies: ["XSRF-TOKEN": "x%2By%3D"]))
        #expect(eurostar.value(forHTTPHeaderField: "X-XSRF-TOKEN") == "x+y=")
        #expect(eurostar.url?.absoluteString == "https://register.onboard.eurostar.com/api/v1/auth/process")
        #expect(TrainPortal.eurostar.loginRequest(page: Data(), cookies: ["XSRF-TOKEN": "x%0D%0Ay"]) == nil)
        #expect(TrainPortal.cd.loginRequest(page: Data(#"{"authenticated":1}"#.utf8), cookies: [:]) == nil)
        let cd = try #require(TrainPortal.cd.loginRequest(page: Data(#"{"authenticated":0}"#.utf8), cookies: [:]))
        #expect(cd.url?.path() == "/portal/api/vehicle/gateway/user/authenticate")
        let icomera = try #require(TrainPortal.icomera.loginRequest(page: Data(#"({"authenticated":"0"})"#.utf8), cookies: [:]))
        #expect(icomera.url?.path() == "/hotspot/hotspot.cgi")
        for source in [TrainPortal.inoui, .normandie] {
            let activate = try #require(source.loginRequest(page: Data(), cookies: [:]))
            #expect(activate.httpMethod == "POST")
            #expect(activate.url?.path() == "/router/api/connection/activate/auto")
            #expect(activate.httpBody == Data("{}".utf8))
        }
    }
}
