import CoreLocation
import Foundation

extension CLLocationCoordinate2D {
    /// A plain "lat, long" fallback label when reverse geocoding yields no name.
    var formattedDegrees: String {
        String(format: "%.4f, %.4f", latitude, longitude)
    }
}
