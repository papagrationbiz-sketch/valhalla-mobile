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

        let shapePointCount = try XCTUnwrap(leg["shape"] as? String).polyline6PointCount
        var previousEnd = 0
        for (index, edge) in edges.enumerated() {
            // The seven fields GenNavi decodes, with the types it decodes them as.
            let id = try XCTUnwrap(edge["id"] as? NSNumber, "id of edge \(index)")
            XCTAssertGreaterThan(id.uint64Value, 0)
            XCTAssertNotNil(edge["road_class"] as? String, "road_class of edge \(index)")
            let length = try XCTUnwrap(edge["length"] as? Double, "length of edge \(index)")
            XCTAssertGreaterThanOrEqual(length, 0)
            let begin = try XCTUnwrap(edge["begin_shape_index"] as? Int, "begin of edge \(index)")
            let end = try XCTUnwrap(edge["end_shape_index"] as? Int, "end of edge \(index)")
            let source = try XCTUnwrap(edge["source_percent_along"] as? Double, "source of edge \(index)")
            let target = try XCTUnwrap(edge["target_percent_along"] as? Double, "target of edge \(index)")

            XCTAssertEqual(begin, previousEnd, "edge \(index) must start where the previous one ends")
            XCTAssertLessThanOrEqual(begin, end)
            XCTAssertTrue(0 <= source && source <= target && target <= 1, "percents of edge \(index)")
            previousEnd = end
        }
        XCTAssertEqual(previousEnd, shapePointCount - 1, "the last edge must end at the last shape point")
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
