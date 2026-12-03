import UIKit

enum FixtureVideo {
    static let images = ["SeedRoad", "SeedWave", "SeedSunset"]
    static let names = ["seed.road", "seed.wave", "seed.sunset"]
    private static let movies = ["FixtureRoad", "FixtureWave", "FixtureSunset"]

    static func copy(_ index: Int, to url: URL) throws {
        guard let movie = NSDataAsset(name: movies[index]) else { throw MediaIssue.output }
        try movie.data.write(to: url, options: .atomic)
    }
}
