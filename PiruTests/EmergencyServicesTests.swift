import Foundation
import Testing
@testable import Piru

/// The Get Help numbers people dial in a crisis.
@Suite("Emergency services")
@MainActor
struct EmergencyServicesTests {
    @Test
    func `The Netherlands lists 113's free line, never the paid 0900 number`() {
        // 113.nl: "Het gratis nummer is 0800-0113." The 0900 number is not
        // on the site.
        let urls = EmergencyServices.services(for: "NL").map(\.url)
        #expect(urls.contains("tel:08000113"))
        #expect(!urls.contains { $0.hasPrefix("tel:0900") })
    }

    @Test
    func `UK drug checking lists WEDINOS first with its official URL`() {
        let services = EmergencyServices.drugCheckingServices(for: "GB")
        #expect(EmergencyServices.hasRegionalDrugCheckingServices(for: "GB"))
        #expect(services.first?.title == "WEDINOS")
        #expect(services.first?.url == "https://www.wedinos.org")
    }

    @Test
    func `supported regions resolve regional drug-checking services and unlisted regions fall back cleanly`() {
        for region in EmergencyServices.supportedDrugCheckingRegions {
            #expect(EmergencyServices.hasRegionalDrugCheckingServices(for: region), "Expected regional services for \(region)")
            let services = EmergencyServices.drugCheckingServices(for: region)
            #expect(!services.isEmpty, "Empty drug-checking services for \(region)")
        }

        #expect(!EmergencyServices.hasRegionalDrugCheckingServices(for: "ZZ"))
        let fallback = EmergencyServices.drugCheckingServices(for: "ZZ")
        #expect(!fallback.isEmpty)
        #expect(fallback.contains { $0.title == "TEDI Network" })
    }

    @Test
    func `every listed drug-checking service has a valid HTTPS URL and unique entries per region`() throws {
        let regions = EmergencyServices.supportedDrugCheckingRegions + ["ZZ"]
        for region in regions {
            let services = EmergencyServices.drugCheckingServices(for: region)
            let urls = services.map(\.url)
            #expect(Set(urls).count == urls.count, "Duplicate URLs in region \(region)")
            for service in services {
                let parsed = try #require(URL(string: service.url), "Invalid URL \(service.url)")
                #expect(parsed.scheme == "https", "Non-HTTPS URL \(service.url)")
                let host = try #require(parsed.host(), "Missing host in \(service.url)")
                #expect(!host.isEmpty, "Empty host in \(service.url)")
            }
        }
    }
}
