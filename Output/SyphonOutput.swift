import AppKit
import Metal
import Syphon

final class SyphonOutput {
    private let device: MTLDevice
    private let lock = NSLock()
    private var server: SyphonMetalServer?

    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return server != nil
    }

    var hasClients: Bool {
        lock.lock()
        let activeServer = server
        lock.unlock()
        return activeServer?.hasClients ?? false
    }

    init(device: MTLDevice) {
        self.device = device
    }

    func setEnabled(_ enabled: Bool) throws {
        lock.lock()
        let previous = server
        if !enabled {
            server = nil
            lock.unlock()
            previous?.stop()
            return
        }
        guard previous == nil else {
            lock.unlock()
            return
        }
        lock.unlock()

        guard let newServer = SyphonMetalServer(
            name: "Screen Motion Lab",
            device: device,
            options: nil
        ) else {
            throw SyphonOutputError.serverUnavailable
        }

        lock.lock()
        if server == nil {
            server = newServer
            lock.unlock()
        } else {
            lock.unlock()
            newServer.stop()
        }
    }

    func publish(
        texture: MTLTexture,
        on commandBuffer: MTLCommandBuffer,
        width: Int,
        height: Int
    ) {
        lock.lock()
        guard let activeServer = server, activeServer.hasClients else {
            lock.unlock()
            return
        }

        activeServer.publishFrameTexture(
            texture,
            on: commandBuffer,
            imageRegion: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)),
            flipped: true
        )
        lock.unlock()
    }
}

enum SyphonOutputError: LocalizedError {
    case serverUnavailable

    var errorDescription: String? {
        switch self {
        case .serverUnavailable:
            "The Syphon server could not be started."
        }
    }
}
