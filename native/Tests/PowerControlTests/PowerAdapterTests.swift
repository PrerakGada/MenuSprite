import Foundation
import Testing
@testable import PowerControl

@Test func thirdPartyChargerPublishesOnlyWhatItNegotiated() {
    // Nebula's AdapterDetails, 1 Nov 2026.
    var info = PowerAdapterInfo.parse(details: ["AdapterID": 0, "AdapterVoltage": 20000, "Current": 4990, "Description": "pd charger", "Watts": 100,
        "UsbHvcMenu": [["Index": 0, "MaxCurrent": 2960, "MaxVoltage": 5000], ["Index": 4, "MaxCurrent": 4990, "MaxVoltage": 20000]]])
    #expect(info.watts == 100)
    #expect(info.title == "USB-C PD charger")
    #expect(info.negotiated == "20 V · 4.99 A")
    #expect(info.offersText == "5 V 3 A · 20 V 5 A")
    #expect(info.hasIdentity == false)
    info.chargerVendor = "Anker"
    #expect(info.title == "Anker USB-C PD charger")
}

@Test func appleAdapterShowsItsOwnIdentity() {
    let info = PowerAdapterInfo.parse(details: ["Manufacturer": "Apple Inc.", "Name": "96W USB-C Power Adapter", "SerialString": "C4H123", "FwVersion": "01100053", "HwVersion": "1.0", "Model": "0x7019", "Watts": 94])
    #expect(info.title == "Apple Inc. 96W USB-C Power Adapter")
    #expect(info.serial == "C4H123"); #expect(info.firmware == "01100053"); #expect(info.hasIdentity)
}

@Test func portAndVendorNames() {
    #expect(PowerAdapterInfo.port(fromDescription: "Port-MagSafe 3@1/Power In/USB-PD")?.name == "MagSafe 3")
    #expect(PowerAdapterInfo.port(fromDescription: "Port-USB-C@2/Power In/USB-PD")?.number == 2)
    #expect(PowerAdapterInfo.port(fromDescription: "Nope") == nil)
    #expect(PowerAdapterInfo.vendorName(1452) == "Apple")
    #expect(PowerAdapterInfo.vendorName(0x1234) == "vendor 0x1234")
}
