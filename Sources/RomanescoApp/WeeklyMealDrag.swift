#if os(iOS)
import RomanescoKit
import SwiftUI
import UIKit

/// Each marker lives inside a native List cell. The recognizer belongs to the list
/// so replacing the source row or scrolling it offscreen cannot end the drag.
struct PlannerRowMarker: UIViewRepresentable {
    enum Row {
        case header(LocalDate)
        case meal(MealEntry)
        case empty(LocalDate)
        case origin(LocalDate)
        case append(LocalDate)

        var destinationDay: LocalDate? {
            switch self {
            case let .header(day), let .empty(day), let .append(day): day
            case let .meal(meal): meal.date
            case .origin: nil
            }
        }
    }

    let row: Row
    let drag: WeeklyMealDrag
    let drop: (MealEntry, LocalDate) -> Void

    final class Marker: UIView {
        var row: Row?
        var drop: ((MealEntry, LocalDate) -> Void)?
        weak var drag: WeeklyMealDrag?

        var cell: UIView? {
            var ancestor = superview
            while let candidate = ancestor {
                if candidate is UICollectionViewCell || candidate is UITableViewCell { return candidate }
                ancestor = candidate.superview
            }
            return nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { drag?.register(self) }
        }
    }

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.row = row
        marker.drag = drag
        marker.drop = drop
        if marker.window != nil { drag.register(marker) }
    }
}

@MainActor
final class WeeklyMealDrag: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    enum Target: Equatable {
        case empty(LocalDate)
        case origin
        case append(LocalDate)
    }

    /// Shared by the resting meal cards, the drop slots and the lifted snapshot.
    static let cardCornerRadius: CGFloat = 10

    @Published private(set) var meal: MealEntry?
    @Published private(set) var hoveredDay: LocalDate?
    @Published private(set) var hover: Target?
    var enabled = true
    var sourceRowHeight: CGFloat { preview?.bounds.height ?? 0 }

    private let markers = NSHashTable<PlannerRowMarker.Marker>.weakObjects()
    private weak var list: UIScrollView?
    private lazy var press: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(track(_:)))
        gesture.delegate = self
        gesture.minimumPressDuration = 0.4
        return gesture
    }()
    private var preview: UIView?
    private var liftPoint = CGPoint.zero
    private var restCenter = CGPoint.zero
    private var hasMoved = false
    private var lastDayChangePoint = CGPoint.zero
    private var clock: CADisplayLink?

    func register(_ marker: PlannerRowMarker.Marker) {
        markers.add(marker)
        var ancestor = marker.cell?.superview
        while let candidate = ancestor {
            if let scrollView = candidate as? UIScrollView {
                if list !== scrollView {
                    cancel()
                    list = scrollView
                    scrollView.addGestureRecognizer(press)
                }
                return
            }
            ancestor = candidate.superview
        }
    }

    private func marker(at point: CGPoint) -> PlannerRowMarker.Marker? {
        guard let list, let window = list.window,
              list.bounds.contains(list.convert(point, from: window)),
              let hit = window.hitTest(point, with: nil), hit.isDescendant(of: list) else { return nil }
        return markers.allObjects.first { marker in
            guard marker.window === window, let cell = marker.cell,
                  cell.isDescendant(of: list) else { return false }
            return hit.isDescendant(of: cell) && cell.bounds.contains(cell.convert(point, from: window))
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard enabled, let window = list?.window else { return false }
        if case .meal = marker(at: gestureRecognizer.location(in: window))?.row { return true }
        return false
    }

    @objc private func track(_ gesture: UILongPressGestureRecognizer) {
        guard let list, let window = list.window else { cancel(); return }
        let point = gesture.location(in: window)
        switch gesture.state {
        case .began:
            guard let source = marker(at: point), case let .meal(lifted) = source.row,
                  let cell = source.cell else { return }
            // Cut the card out of the cell: full row width, but only the content's height, so the
            // gap above a later meal of the same day is not lifted with it.
            let content = source.convert(source.bounds, to: cell)
            let cardRect = CGRect(x: cell.bounds.minX, y: content.minY, width: cell.bounds.width, height: content.height)
                .intersection(cell.bounds)
            guard !cardRect.isEmpty,
                  let box = cell.resizableSnapshotView(
                    from: cardRect, afterScreenUpdates: false, withCapInsets: .zero
                  ) else { return }
            let card = UIView(frame: cell.convert(cardRect, to: window))
            box.frame = card.bounds
            box.layer.cornerRadius = Self.cardCornerRadius
            box.layer.cornerCurve = .continuous
            box.clipsToBounds = true
            card.addSubview(box)
            card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: Self.cardCornerRadius).cgPath
            card.layer.shadowOpacity = 0.28
            card.layer.shadowRadius = 8
            card.layer.shadowOffset = CGSize(width: 0, height: 5)
            card.isUserInteractionEnabled = false
            card.accessibilityElementsHidden = true
            window.addSubview(card)
            liftPoint = point
            lastDayChangePoint = list.convert(point, from: window)
            restCenter = card.center
            hasMoved = false
            if UIAccessibility.isReduceMotionEnabled {
                card.transform = CGAffineTransform(translationX: 0, y: -10)
            } else {
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    card.transform = CGAffineTransform(translationX: 0, y: -10).scaledBy(x: 1.025, y: 1.025)
                }
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            preview = card
            meal = lifted
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            clock = link
        case .changed:
            update(at: point)
        case .ended:
            // Whenever a day's green drop zone is showing, releasing anywhere drops the meal there:
            // on its header, its meals or its zone. Only releasing over no day (outside the list,
            // or back over the meal's own slot) cancels.
            let day = hasMoved ? hoveredDay : nil
            let drop = markers.allObjects.first { $0.drop != nil }?.drop
            let lifted = meal
            cancel()
            guard let lifted, let day else { return }
            drop?(lifted, day)
        case .cancelled, .failed:
            cancel()
        default: break
        }
    }

    private func visibleDropTarget(of marker: PlannerRowMarker.Marker?, at point: CGPoint) -> Target? {
        guard let marker, let window = marker.window,
              marker.bounds.contains(marker.convert(point, from: window)) else { return nil }
        switch marker.row {
        case .origin where hasMoved && hoveredDay == nil: return .origin
        case let .empty(day) where day == hoveredDay: return .empty(day)
        case let .append(day) where day == hoveredDay: return .append(day)
        default: return nil
        }
    }

    private func update(at point: CGPoint) {
        guard let preview, let list, let window = list.window else { return }
        let dx = point.x - liftPoint.x
        let dy = point.y - liftPoint.y
        if !hasMoved, hypot(dx, dy) >= 3 { hasMoved = true }
        preview.center = CGPoint(x: restCenter.x + dx, y: restCenter.y + dy)
        guard hasMoved else { return }
        let marker = marker(at: point)
        let day = marker?.row?.destinationDay
        if day != hoveredDay {
            // A newly revealed row may move a different day beneath the same finger.
            // Choose again only after finger motion or scrolling changes the content point.
            let contentPoint = list.convert(point, from: window)
            if hypot(contentPoint.x - lastDayChangePoint.x, contentPoint.y - lastDayChangePoint.y) >= 3 {
                lastDayChangePoint = contentPoint
                hoveredDay = day
            }
        }
        let target = visibleDropTarget(of: marker, at: point)
        if target != hover { hover = target }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let list, let window = list.window else { cancel(); return }
        let point = press.location(in: window)
        let viewport = list.convert(list.bounds.inset(by: list.adjustedContentInset), to: window)
        let edge: CGFloat = 52
        if hasMoved, point.x >= viewport.minX, point.x <= viewport.maxX,
           point.y >= viewport.minY - 8, point.y <= viewport.maxY + 8 {
            let up = max(0, 1 - (point.y - viewport.minY) / edge)
            let down = max(0, 1 - (viewport.maxY - point.y) / edge)
            if up != down {
                let top = -list.adjustedContentInset.top
                let bottom = max(top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
                let delta = (down - up) * 410 * (link.targetTimestamp - link.timestamp)
                let next = min(bottom, max(top, list.contentOffset.y + delta))
                if list.contentOffset.y != next { list.contentOffset.y = next }
            }
        }
        update(at: point)
    }

    func cancel() {
        clock?.invalidate()
        clock = nil
        preview?.removeFromSuperview()
        preview = nil
        if hoveredDay != nil { hoveredDay = nil }
        if meal != nil { meal = nil }
        if hover != nil { hover = nil }
    }
}
#endif
