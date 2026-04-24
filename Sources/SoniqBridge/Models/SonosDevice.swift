import Foundation

struct SonosDevice: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let name: String
    let modelName: String
    let ipAddress: String
    let port: Int

    var baseURL: URL {
        URL(string: "http://\(ipAddress):\(port)")!
    }
}

struct SonosGroup: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var coordinator: SonosDevice
    var members: [SonosDevice]

    var allDevices: [SonosDevice] { [coordinator] + members }
}
