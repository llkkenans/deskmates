import DeskmatesCore
import Foundation

/// Polar settings. Only public identifiers live here: the customer-portal endpoints need no
/// access token, so no secret is ever embedded in the app.
enum LicenseConfig {
    // TODO: replace with your Polar organization ID (Settings > General in the Polar dashboard).
    static let organizationID = "00000000-0000-0000-0000-000000000000"
    // TODO: set the license-key benefit ID if you sell more than one license-key benefit.
    static let benefitID: String? = nil
    // TODO: your checkout / landing page.
    static let purchaseURL = URL(string: "https://polar.sh")!

    /// Testing against https://sandbox-api.polar.sh:
    /// `defaults write app.deskmates.Deskmates license.sandbox -bool YES`
    /// `defaults write app.deskmates.Deskmates license.organizationID <sandbox org id>`
    static var useSandbox: Bool { UserDefaults.standard.bool(forKey: "license.sandbox") }

    static var effectiveOrganizationID: String {
        UserDefaults.standard.string(forKey: "license.organizationID") ?? organizationID
    }

    static var effectiveBenefitID: String? {
        UserDefaults.standard.string(forKey: "license.benefitID") ?? benefitID
    }

    static func makeService() -> LicenseService {
        PolarLicenseService(baseURL: useSandbox ? PolarLicenseService.sandboxURL : PolarLicenseService.productionURL,
                            organizationID: effectiveOrganizationID,
                            benefitID: effectiveBenefitID)
    }
}
