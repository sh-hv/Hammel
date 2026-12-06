import Foundation
enum BannerKey {
    private static let a: [UInt8] = []
    private static let b: [UInt8] = []
    static var isValid: Bool { a.count == 32 && b.count == 32 }
    static var data: Data { Data(zip(a, b).map { $0 ^ $1 }) }
}
