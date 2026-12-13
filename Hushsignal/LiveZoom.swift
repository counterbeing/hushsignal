import SwiftUI
import UIKit

/// A local crop of the aspect-fit image. Store the offset as a fraction of
/// the scaled image so rotation and window resizing preserve the focal point.
struct LiveZoom: Equatable {
    private(set) var scale: CGFloat = 1
    private var shift: CGSize = .zero
    var magnified: Bool { scale > 1 }

    private func fitted(in viewport: CGSize, image: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return .zero }
        let ratio = min(viewport.width / image.width, viewport.height / image.height) * scale
        return CGSize(width: image.width * ratio, height: image.height * ratio)
    }

    // VoiceOver should outline the visible picture, excluding the bars.
    func visibleSize(in viewport: CGSize, image: CGSize) -> CGSize {
        let size = fitted(in: viewport, image: image)
        guard size.width > 0, size.height > 0 else { return viewport }
        return CGSize(width: min(viewport.width, size.width), height: min(viewport.height, size.height))
    }

    func offset(in viewport: CGSize, image: CGSize) -> CGSize {
        let size = fitted(in: viewport, image: image)
        // Letterboxed axes stay centered until the image fills that axis.
        func limit(_ fraction: CGFloat, length: CGFloat, visible: CGFloat) -> CGFloat {
            let edge = max(0, (length - visible) / 2)
            return min(edge, max(-edge, fraction * length))
        }
        return CGSize(width: limit(shift.width, length: size.width, visible: viewport.width),
                      height: limit(shift.height, length: size.height, visible: viewport.height))
    }

    // Hold the same image point under the moving pinch centroid. A pan is
    // the same transform with a scale factor of one.
    mutating func move(from start: CGPoint, to end: CGPoint, by factor: CGFloat,
                       in viewport: CGSize, image: CGSize) {
        guard factor.isFinite, factor > 0, min(viewport.width, viewport.height, image.width, image.height) > 0 else { return }
        let old = offset(in: viewport, image: image)
        let previousScale = scale
        scale = min(6, max(1, previousScale * factor))
        guard magnified else { shift = .zero; return }
        let ratio = scale / previousScale
        let size = fitted(in: viewport, image: image)
        func fraction(_ before: CGFloat, _ after: CGFloat, _ distance: CGFloat, _ center: CGFloat, _ length: CGFloat) -> CGFloat {
            let delta = after - center + (distance - (before - center)) * ratio
            let edge = max(0, length / 2 - center)
            return min(edge, max(-edge, delta)) / length
        }
        shift.width = fraction(start.x, end.x, old.width, viewport.width / 2, size.width)
        shift.height = fraction(start.y, end.y, old.height, viewport.height / 2, size.height)
    }
}

// A transparent, stationary touch surface. Transform only the picture below
// it, leaving the sample buffers, PiP source and overlay controls untouched.
struct LiveGestures: UIViewRepresentable {
    enum Event {
        case tap, cancel, endPinch
        case pinch(CGPoint, CGPoint, CGFloat)
        case drag(translation: CGSize, delta: CGSize, endVelocity: CGFloat?)
    }

    let handle: (Event) -> Void

    func makeUIView(context: Context) -> TouchView { TouchView(handle: handle) }
    func updateUIView(_ view: TouchView, context: Context) { view.handle = handle }

    final class TouchView: UIView, UIGestureRecognizerDelegate {
        var handle: (Event) -> Void
        private var lastCenter: CGPoint = .zero
        private var lastPan: CGPoint = .zero
        private var multiTouch = false

        init(handle: @escaping (Event) -> Void) {
            self.handle = handle
            super.init(frame: .zero)
            isMultipleTouchEnabled = true
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
            pinch.delegate = self
            pan.delegate = self
            addGestureRecognizer(pinch)
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        }

        required init?(coder: NSCoder) { nil }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view === self && (other is UIPinchGestureRecognizer || other is UIPanGestureRecognizer)
        }

        @objc private func tap() { handle(.tap) }

        @objc private func magnify(_ pinch: UIPinchGestureRecognizer) {
            switch pinch.state {
            case .began, .changed:
                guard pinch.numberOfTouches >= 2 else { return }
                let point = pinch.location(in: self)
                if pinch.state == .began {
                    multiTouch = true
                    lastCenter = point
                    handle(.cancel)
                }
                handle(.pinch(lastCenter, point, pinch.scale))
                lastCenter = point
                pinch.scale = 1
            case .ended, .cancelled: handle(.endPinch)
            default: break
            }
        }

        @objc private func drag(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began {
                multiTouch = false
                lastPan = .zero
            }
            // Two fingers can translate before a pinch is recognized. Never
            // turn that motion, or the last finger lifting, into a page turn.
            if pan.numberOfTouches > 1 {
                if !multiTouch { handle(.cancel) }
                multiTouch = true
            }
            guard !multiTouch else { return }
            switch pan.state {
            case .began, .changed, .ended:
                let point = pan.translation(in: self)
                let delta = CGSize(width: point.x - lastPan.x, height: point.y - lastPan.y)
                lastPan = point
                handle(.drag(translation: CGSize(width: point.x, height: point.y), delta: delta,
                             endVelocity: pan.state == .ended ? pan.velocity(in: self).x : nil))
            case .cancelled: handle(.cancel)
            default: break
            }
        }
    }
}
