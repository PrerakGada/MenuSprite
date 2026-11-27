import Testing
@testable import SystemMonitoring

@Suite struct WallpaperPlacementTests {
    @Test func readsDesktopImageOptions() {
        #expect(WallpaperPlacement.Fit(scaling: 3, allowClipping: true) == .fill)
        #expect(WallpaperPlacement.Fit(scaling: 3, allowClipping: false) == .fit)
        #expect(WallpaperPlacement.Fit(scaling: 1, allowClipping: true) == .stretch)
        #expect(WallpaperPlacement.Fit(scaling: 2, allowClipping: nil) == .centre)
        #expect(WallpaperPlacement.Fit(scaling: nil, allowClipping: nil) == .fill)
    }

    @Test func fillCropsTheLongSideEvenly() {
        // A 16:9 picture on a 3:2 screen is scaled to the screen's height and cropped left and right.
        let r = WallpaperPlacement.rect(image: (1920, 1080), screen: (1512, 982), fit: .fill)
        #expect(abs(r.height - 982) < 0.001)
        #expect(abs(r.width - 1920 * 982 / 1080) < 0.001)
        #expect(abs(r.x - (1512 - r.width) / 2) < 0.001)
        #expect(r.y == 0)
    }

    @Test func fitLeavesBandsAboveAndBelowAWidePicture() {
        let r = WallpaperPlacement.rect(image: (3000, 1000), screen: (1500, 1000), fit: .fit)
        #expect(r.width == 1500 && r.height == 500)
        #expect(r.x == 0 && r.y == 250)
    }

    @Test func centreKeepsTheOwnSize() {
        let r = WallpaperPlacement.rect(image: (500, 300), screen: (1500, 1000), fit: .centre)
        #expect(r.x == 500 && r.y == 350 && r.width == 500 && r.height == 300)
    }

    @Test func timedPictureIsTheLastOneStarted() {
        let entries = [(time: 0.25, index: 1), (time: 0.75, index: 2), (time: 0.5, index: 0)]
        #expect(WallpaperPlacement.timedIndex(entries, dayFraction: 0.6) == 0)
        #expect(WallpaperPlacement.timedIndex(entries, dayFraction: 0.8) == 2)
        // Before the first entry of the day, the night picture from yesterday is still showing.
        #expect(WallpaperPlacement.timedIndex(entries, dayFraction: 0.1) == 2)
        #expect(WallpaperPlacement.timedIndex([], dayFraction: 0.1) == nil)
    }
}
