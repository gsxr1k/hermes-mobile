import Foundation
import Testing

@testable import HermesKit

@Suite struct SavedServerTests {
  @Test func defaultNameCollapsesFqdnToFirstLabel() {
    #expect(SavedServer.defaultName(forHost: "m5-max-jj.tail9d3f28.ts.net") == "m5-max-jj")
  }

  @Test func defaultNameKeepsIpLiteralsWhole() {
    #expect(SavedServer.defaultName(forHost: "100.115.184.85") == "100.115.184.85")
    #expect(SavedServer.defaultName(forHost: "fd7a:115c:a1e0::1") == "fd7a:115c:a1e0::1")
  }

  @Test func defaultNameKeepsDotlessHosts() {
    #expect(SavedServer.defaultName(forHost: "localhost") == "localhost")
  }

  @Test func defaultNameFallsBackForEmptyHost() {
    #expect(SavedServer.defaultName(forHost: "   ") == "Agent")
  }

  @Test func keychainAccountDerivesFromId() {
    let server = SavedServer(id: "abc", name: "Max", baseURLString: "http://max:9119")
    #expect(server.keychainAccount == "session-token-abc")
  }

  @Test func urlParsesStoredString() {
    #expect(SavedServer(name: "Max", baseURLString: "http://max:9119").url == URL(string: "http://max:9119"))
    #expect(SavedServer(name: "x", baseURLString: "").url == nil)
  }

  @Test func codableRoundTrip() throws {
    let server = SavedServer(id: "id-1", name: "Ultra", baseURLString: "http://ultra:9119", colorIndex: 3)
    let data = try JSONEncoder().encode(server)
    #expect(try JSONDecoder().decode(SavedServer.self, from: data) == server)
  }
}
