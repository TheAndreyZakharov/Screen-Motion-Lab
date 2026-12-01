import Darwin
import CoreMediaIO
import Foundation
import os

let providerSource: ScreenMotionCameraProviderSource
do {
    providerSource = try ScreenMotionCameraProviderSource(clientQueue: nil)
} catch {
    os_log(.fault, "Screen Motion Lab Camera failed to initialize: %{public}@", error.localizedDescription)
    exit(EXIT_FAILURE)
}
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
