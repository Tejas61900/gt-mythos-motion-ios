import SwiftUI
import MetalKit

struct MetalViewportV2: UIViewRepresentable {
    let renderer: MythosRendererV2?
    let project: LoadedDirectorProject
    let currentTime: Double
    var isPausedForExport: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(
            renderer: renderer,
            project: project,
            currentTime: currentTime,
            isPausedForExport: isPausedForExport
        )
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = renderer?.device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = false
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.preferredFramesPerSecond = 60
        view.clearColor = MTLClearColor(red: 0.03, green: 0.025, blue: 0.04, alpha: 1.0)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.project = project
        context.coordinator.currentTime = currentTime
        context.coordinator.isPausedForExport = isPausedForExport
        guard !isPausedForExport else { return }
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let renderer: MythosRendererV2?
        var project: LoadedDirectorProject
        var currentTime: Double
        var isPausedForExport: Bool

        init(
            renderer: MythosRendererV2?,
            project: LoadedDirectorProject,
            currentTime: Double,
            isPausedForExport: Bool
        ) {
            self.renderer = renderer
            self.project = project
            self.currentTime = currentTime
            self.isPausedForExport = isPausedForExport
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard !isPausedForExport,
                  let renderer = renderer,
                  let drawable = view.currentDrawable,
                  let cmd = renderer.commandQueue.makeCommandBuffer() else {
                return
            }
            renderer.encodeFrame(
                project: project,
                globalTime: currentTime,
                targetTexture: drawable.texture,
                commandBuffer: cmd
            )
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
