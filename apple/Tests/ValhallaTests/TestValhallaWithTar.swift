import XCTest
import ValhallaModels
import ValhallaConfigModels
@testable import Valhalla

final class TestValhallaWithTar: XCTestCase {
    var defaultConfig: ValhallaConfig!
    
    override func setUp() async throws {
        let tilesTarUrl = Bundle.module.url(forResource: "TestData/valhalla_tiles", withExtension: "tar")!
        defaultConfig = try ValhallaConfig(tileExtractTar: tilesTarUrl)
        
        let encoded = try JSONEncoder().encode(defaultConfig)
        print(String(data: encoded, encoding: .utf8)!)
    }
    
    /// Validate an incorrect configuration (config file not found).
    func testNoConfigFile() throws {
        do {
            let valhalla = try Valhalla(configPath: "missing.json")

            let request = RouteRequest(
                locations: [
                    RoutingWaypoint(lat: 42.5063, lon: 1.5218),
                    RoutingWaypoint(lat: 42.5086, lon: 1.5394)
                ],
                costing: .auto,
                directionsOptions: DirectionsOptions(units: .mi)
            )
        
            let _ = try valhalla.route(request: request)
            XCTFail("route should throw cannot open file missing.json")
        } catch let error as ValhallaError {
            XCTAssertEqual(error, .valhallaError(-1, "Cannot open file missing.json"))
        }
    }

    /// Validate a valhalla error that requires all configuration to be set up properly.
    func testNoSuitableEdges() throws {
        let valhalla = try Valhalla(defaultConfig)

        let request = RouteRequest(
            locations: [
                RoutingWaypoint(lat: 45.843812, lon: -123.768205),
                RoutingWaypoint(lat: 45.869701, lon: -123.766121)
            ],
            costing: .auto,
            directionsOptions: DirectionsOptions(units: .mi)
        )
        
        do {
            let _ = try valhalla.route(request: request)
            XCTFail("route should throw no suitable edges")
        } catch let error as ValhallaError {
            XCTAssertEqual(error, .valhallaError(171, "No suitable edges near location"))
        }
    }

    /// Validate a successful route fetch.
    func testSuccessfulRoute() throws {
        let valhalla = try Valhalla(defaultConfig)

        let request = RouteRequest(
            locations: [
                RoutingWaypoint(lat: 42.5063, lon: 1.5218),
                RoutingWaypoint(lat: 42.5086, lon: 1.5394)
            ],
            costing: .auto,
            directionsOptions: DirectionsOptions(units: .mi)
        )
        
        let response = try valhalla.route(request: request)

        XCTAssertEqual(response.trip.statusMessage, "Found route between points")
        XCTAssertEqual(response.trip.legs.first?.shape.count, 656)
    }

    /// `include_path_edges` lists the leg's directed edges and they cover the whole shape.
    func testRoutePathEdges() throws {
        let valhalla = try Valhalla(defaultConfig)
        let locations = #"[{"lat":42.5063,"lon":1.5218},{"lat":42.5086,"lon":1.5394}]"#

        let plain = valhalla.route(rawRequest: #"{"locations":\#(locations),"costing":"auto"}"#)
        let plainLeg = try firstLeg(plain)
        XCTAssertNil(plainLeg["path_edges"], "path_edges must stay opt-in")

        let raw = valhalla.route(
            rawRequest: #"{"locations":\#(locations),"costing":"auto","include_path_edges":true}"#)
        let leg = try firstLeg(raw)
        let edges = try XCTUnwrap(leg["path_edges"] as? [[String: Any]])
        XCTAssertFalse(edges.isEmpty)

        for key in ["id", "road_class", "length", "begin_shape_index", "end_shape_index",
                    "source_percent_along", "target_percent_along"] {
            XCTAssertTrue(edges.allSatisfy { $0[key] != nil }, "every path edge needs \(key)")
        }
        XCTAssertEqual(edges.first?["begin_shape_index"] as? Int, 0)
        for (previous, next) in zip(edges, edges.dropFirst()) {
            XCTAssertEqual(previous["end_shape_index"] as? Int, next["begin_shape_index"] as? Int)
        }
        let shapePointCount = try XCTUnwrap(leg["shape"] as? String).polyline6PointCount
        XCTAssertEqual(edges.last?["end_shape_index"] as? Int, shapePointCount - 1)
    }

    private func firstLeg(_ json: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let trip = try XCTUnwrap(object?["trip"] as? [String: Any], json)
        let legs = try XCTUnwrap(trip["legs"] as? [[String: Any]])
        return try XCTUnwrap(legs.first)
    }
}

private extension String {
    /// Number of points in an encoded polyline (each point is a latitude and a longitude varint).
    var polyline6PointCount: Int {
        var values = 0
        for scalar in unicodeScalars where (Int(scalar.value) - 63) & 0x20 == 0 {
            values += 1
        }
        return values / 2
    }
}
