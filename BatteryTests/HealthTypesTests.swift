import Foundation
import Testing
@testable import battery

/// Asking iOS 27.2 for a type that arrives in 27.3 stops the app at launch, so newer types must be left out.
struct HealthTypesTests {
    private let hip = "HKQuantityTypeIdentifierHipCircumference", rmssd = "HKQuantityTypeIdentifierHeartRateVariabilityRMSSD"
    private let mass = "HKQuantityTypeIdentifierBodyMass"

    private func known(_ major: Int, _ minor: Int) -> [String] {
        AllHealthTypes.known([hip, rmssd, mass], on: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }

    @Test func typesNewerThanTheSystemAreLeftOut() {
        #expect(known(26, 5) == [mass])
        #expect(known(27, 0) == [rmssd, mass])
        #expect(known(27, 2) == [rmssd, mass])
        #expect(known(27, 3) == [hip, rmssd, mass])
        #expect(known(28, 0) == [hip, rmssd, mass])
    }

    @Test func theListsHoldNothingTheRunningSystemLacks() {
        let all = AllHealthTypes.quantity + AllHealthTypes.category + AllHealthTypes.characteristic + AllHealthTypes.scoredAssessment
        #expect(all.count > 150 && AllHealthTypes.known(all) == all)
    }
}
