import Testing
import Foundation
@testable import Kadr
import CoreGraphics

/// On an iOS Simulator before 27.0, exporting with overlays is refused with an error:
/// Core Animation can kill the app there, and that can't be caught. See the Known
/// Platform Issues article.
struct SimulatorOverlayExportTests {

    // MARK: - Decision (runs everywhere)

    @Test func overlayExportIsRefusedOnAnOldIOSSimulator() throws {
        let error = try #require(ExportEngine.simulatorOverlayError(hasOverlays: true, onOldIOSSimulator: true))
        guard case .exportFailed(let underlying) = error else {
            Issue.record("expected .exportFailed, got \(error)")
            return
        }
        let message = (underlying as NSError).localizedDescription
        #expect(message.contains("iOS Simulator"))
        #expect(message.contains("Known Platform Issues"))
    }

    @Test func exportWithoutOverlaysIsAllowedOnAnOldIOSSimulator() {
        #expect(ExportEngine.simulatorOverlayError(hasOverlays: false, onOldIOSSimulator: true) == nil)
    }

    @Test func overlayExportIsAllowedElsewhere() {
        #expect(ExportEngine.simulatorOverlayError(hasOverlays: true, onOldIOSSimulator: false) == nil)
    }

    // MARK: - Export (old iOS Simulators only)

    @Test(.enabled(if: ExportEngine.isOldIOSSimulator, "Only iOS Simulators before 27.0 refuse overlay exports"))
    func overlayExportThrowsInsteadOfCrashing() async throws {
        let size = CGSize(width: 64, height: 64)
        let context = try #require(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let cg = try #require(context.makeImage())
        #if canImport(UIKit)
        let image = PlatformImage(cgImage: cg)
        #else
        let image = PlatformImage(cgImage: cg, size: size)
        #endif
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("simulator_overlay_\(UUID().uuidString)")
            .appendingPathExtension("mp4")

        await #expect(throws: KadrError.self) {
            _ = try await Video { ImageClip(image, duration: 1.0) }
                .overlay(TextOverlay("hello"))
                .export(to: outputURL)
        }
        #expect(!FileManager.default.fileExists(atPath: outputURL.path))
    }
}
