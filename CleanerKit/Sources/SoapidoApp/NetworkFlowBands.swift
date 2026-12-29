import AppKit
import SwiftUI

struct NetworkFlowBands: NSViewRepresentable {
    let frame: NetworkFlowFrame
    let litKeys: Set<String>?
    let width: CGFloat
    let chartWidth: CGFloat
    let showsTraffic: Bool

    func makeNSView(context: Context) -> NetworkFlowBandsView {
        NetworkFlowBandsView()
    }

    func updateNSView(_ view: NetworkFlowBandsView, context: Context) {
        view.showsTraffic = showsTraffic && !context.environment.accessibilityReduceMotion
        view.show(frame, lit: litKeys, width: width, chartWidth: chartWidth)
        view.mirrors = context.environment.layoutDirection == .rightToLeft
    }
}

final class NetworkFlowBandsView: NSView {
    /// Turns the drawing round for a right-to-left language, as SwiftUI turns the nodes.
    private let mirror = CALayer()
    private let stage = CALayer()
    var mirrors = false {
        didSet { if mirrors != oldValue { needsLayout = true } }
    }
    var showsTraffic = false {
        didSet { if showsTraffic != oldValue { recolour() } }
    }
    private var bands: [NetworkFlowFrame.Band] = []
    private var lit: Set<String>?
    private var drawn: [String: BandLayers] = [:]
    private var width: CGFloat = 0
    private var chartWidth: CGFloat = 0
    private var builtWidth: CGFloat = 0
    private var rebuild: DispatchWorkItem?
    private static let rebuildDelay: TimeInterval = 0.2

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        mirror.anchorPoint = .zero
        stage.anchorPoint = .zero
    }

    override func makeBackingLayer() -> CALayer {
        let root = CALayer()
        root.addSublayer(mirror)
        mirror.addSublayer(stage)
        return root
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func show(_ frame: NetworkFlowFrame, lit: Set<String>?, width: CGFloat, chartWidth: CGFloat) {
        let reshaped = frame.bands != bands
        let widened = width != self.width
        let recoloured = lit != self.lit
        let squeezed = chartWidth != self.chartWidth
        let wasEmpty = self.width == 0
        bands = frame.bands
        self.lit = lit
        self.width = width
        self.chartWidth = chartWidth
        if reshaped || wasEmpty {
            builtWidth = width
            redraw()
        } else if widened {
            rebuildWhenSettled()
        }
        if squeezed || widened || wasEmpty {
            squeeze(moving: squeezed && !widened && !wasEmpty ? Brand.slideSeconds : nil)
        }
        if recoloured {
            recolour()
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        rebuild?.cancel()
        rebuildForWidth()
    }

    private func rebuildWhenSettled() {
        rebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuildForWidth() }
        rebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rebuildDelay, execute: work)
    }

    private func rebuildForWidth() {
        guard builtWidth != width else { return }
        builtWidth = width
        redraw()
        squeeze(moving: nil)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mirror.bounds = CGRect(origin: .zero, size: bounds.size)
        mirror.position = .zero
        mirror.transform = mirrors
            ? CATransform3DConcat(CATransform3DMakeScale(-1, 1, 1), CATransform3DMakeTranslation(bounds.width, 0, 0))
            : CATransform3DIdentity
        stage.bounds = CGRect(origin: .zero, size: bounds.size)
        stage.position = .zero
        drawn.values.forEach { $0.fit(stage.bounds, from: start, to: end) }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        mirror.contentsScale = window?.backingScaleFactor ?? 2
        stage.contentsScale = window?.backingScaleFactor ?? 2
        for layers in drawn.values { layers.scale(to: window?.backingScaleFactor ?? 2) }
    }

    private var start: CGFloat { NetworkFlowLayout.bandStart }
    private var end: CGFloat { NetworkFlowLayout.bandEnd(chartWidth: builtWidth) }

    private func squeeze(moving seconds: Double?) {
        let full = end - start
        guard full > 0 else { return }
        let scale = max(NetworkFlowLayout.bandEnd(chartWidth: chartWidth) - start, 0) / full
        let target = CATransform3DConcat(
            CATransform3DMakeScale(scale, 1, 1),
            CATransform3DMakeTranslation(start * (1 - scale), 0, 0)
        )
        let shown = stage.presentation()?.transform ?? stage.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.removeAnimation(forKey: "squeeze")
        stage.transform = target
        if let seconds {
            let move = Brand.flowSpring(keyPath: "transform", seconds: seconds)
            move.fromValue = NSValue(caTransform3D: shown)
            move.toValue = NSValue(caTransform3D: target)
            stage.add(move, forKey: "squeeze")
        }
        CATransaction.commit()
    }

    private func redraw() {
        guard end > start else {
            drawn.values.forEach { $0.remove() }
            drawn = [:]
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, band) in bands.enumerated() {
            let layers = drawn[band.key] ?? BandLayers(in: stage)
            drawn[band.key] = layers
            layers.fit(stage.bounds, from: start, to: end)
            layers.order(index)
            layers.shape(band.path(from: start, to: end))
            layers.colour(fill(of: band), light: light(of: band), fading: nil)
        }
        let kept = Set(bands.map(\.key))
        for (key, layers) in drawn where !kept.contains(key) {
            drawn[key] = nil
            layers.remove()
        }
        CATransaction.commit()
    }

    private func recolour() {
        for band in bands {
            drawn[band.key]?.colour(fill(of: band), light: light(of: band), fading: Brand.slideSeconds)
        }
    }

    private func isLit(_ band: NetworkFlowFrame.Band) -> Bool {
        lit?.contains(band.key) ?? true
    }

    private func light(of band: NetworkFlowFrame.Band) -> Float {
        showsTraffic && isLit(band) ? band.pulse : 0
    }

    private func fill(of band: NetworkFlowFrame.Band) -> CGColor {
        Brand.ribbonLayerFill(NetworkFlowLayout.tint(isAITool: band.isAITool), lit: isLit(band))
    }
}

private final class BandLayers {
    private let container = CALayer()
    private let fill = CAShapeLayer()
    private let light = CAGradientLayer()
    private let lightMask = CAShapeLayer()

    init(in root: CALayer) {
        light.colors = Brand.flowPulseColours
        light.mask = lightMask
        light.opacity = 0
        container.addSublayer(fill)
        container.addSublayer(light)
        root.addSublayer(container)
        scale(to: root.contentsScale)
    }

    func scale(to factor: CGFloat) {
        [container, fill, light, lightMask].forEach { $0.contentsScale = factor }
    }

    func order(_ index: Int) {
        container.zPosition = CGFloat(index)
    }

    func fit(_ bounds: CGRect, from start: CGFloat, to end: CGFloat) {
        container.frame = bounds
        fill.frame = bounds
        light.frame = bounds
        lightMask.frame = bounds
        guard bounds.width > 0 else { return }
        light.startPoint = CGPoint(x: start / bounds.width, y: 0.5)
        light.endPoint = CGPoint(x: end / bounds.width, y: 0.5)
    }

    func shape(_ path: CGPath) {
        fill.path = path
        lightMask.path = path
    }

    func colour(_ colour: CGColor, light strength: Float, fading seconds: Double?) {
        if let seconds {
            fade(fill, keyPath: "fillColor", from: fill.presentation()?.fillColor ?? fill.fillColor, to: colour, seconds: seconds)
            fade(light, keyPath: "opacity", from: light.presentation()?.opacity ?? light.opacity, to: strength, seconds: seconds)
        }
        fill.fillColor = colour
        light.opacity = strength
        if strength > 0 { runLight() } else { light.removeAnimation(forKey: Self.sweep) }
    }

    func remove() {
        container.removeFromSuperlayer()
    }

    private func fade(_ layer: CALayer, keyPath: String, from: Any?, to: Any?, seconds: Double) {
        let fade = Brand.flowSpring(keyPath: keyPath, seconds: seconds)
        fade.fromValue = from
        fade.toValue = to
        layer.add(fade, forKey: keyPath)
    }

    private static let sweep = "sweep"

    private func runLight() {
        guard light.animation(forKey: Self.sweep) == nil else { return }
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.3, -0.15, 0].map(NSNumber.init(value:))
        sweep.toValue = [1, 1.15, 1.3].map(NSNumber.init(value:))
        sweep.duration = Brand.flowPulseSeconds
        sweep.repeatCount = .infinity
        sweep.preferredFrameRateRange = Brand.flowFrameRate
        let now = CACurrentMediaTime()
        sweep.beginTime = light.convertTime(now, from: nil)
        sweep.timeOffset = now.truncatingRemainder(dividingBy: Brand.flowPulseSeconds)
        light.add(sweep, forKey: Self.sweep)
    }
}
