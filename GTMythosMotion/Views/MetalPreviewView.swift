import SwiftUI
import MetalKit

struct MetalPreviewView: UIViewRepresentable {
    let renderer: MetalSceneRenderer?
    let project: MotionProject
    let currentTime: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(renderer: renderer, project: project, currentTime: currentTime)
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
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let renderer: MetalSceneRenderer?
        var project: MotionProject
        var currentTime: Double

        init(renderer: MetalSceneRenderer?, project: MotionProject, currentTime: Double) {
            self.renderer = renderer
            self.project = project
            self.currentTime = currentTime
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer = renderer,
                  let drawable = view.currentDrawable,
                  let commandBuffer = renderer.commandQueue.makeCommandBuffer() else {
                return
            }

            renderer.encodeFrame(
                project: project,
                elapsedTime: currentTime,
                targetTexture: drawable.texture,
                commandBuffer: commandBuffer
            )
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
