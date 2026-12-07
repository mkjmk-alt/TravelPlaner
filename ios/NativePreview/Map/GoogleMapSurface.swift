import SwiftUI
import GoogleMaps
import NativeCore
import UIKit

struct GoogleMapSurface: UIViewRepresentable, Equatable {
    let projection:MapProjection
    let command:CameraCommand?
    var routePaths: [String: [Coordinate]] = [:]
    var topInset: CGFloat = 0
    var bottomInset:CGFloat=0
    var searchPlace:MapSearchPlace?=nil
    var pinnedCoordinate:Coordinate?=nil
    var itineraryMarkers = ItineraryMapMarkers()
    let active:Bool
    let onSelect:(MapMarker)->Void
    var onSelectPOI:(MapSearchPlace)->Void={_ in}
    var onLongPress:(Coordinate)->Void={_ in}
    var onTapMap: () -> Void = {}
    let onReady:()->Void
    var initialCamera:MapCameraSnapshot?=nil
    var onCameraIdle:(MapCameraSnapshot)->Void={_ in}
    var onCameraCommandApplied: (UUID) -> Void = { _ in }
    var onCameraGesture: () -> Void = {}
    static func == (lhs:GoogleMapSurface,rhs:GoogleMapSurface)->Bool {
        // Initial camera is only consumed when the UIView is created; callbacks
        // update shared SwiftUI state and do not affect the map's rendered data.
        lhs.projection == rhs.projection && lhs.command == rhs.command &&
        lhs.routePaths == rhs.routePaths && lhs.topInset == rhs.topInset && lhs.bottomInset == rhs.bottomInset && lhs.searchPlace == rhs.searchPlace &&
        lhs.pinnedCoordinate == rhs.pinnedCoordinate && lhs.itineraryMarkers == rhs.itineraryMarkers && lhs.active == rhs.active
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context:Context) -> GMSMapView {
        // Parent only mounts after MapConfiguration.configure has accepted a nonblank key.
        let options=GMSMapViewOptions()
        options.camera=GMSCameraPosition(latitude:35,longitude:135,zoom:3)
        if let v=initialCamera?.values {options.camera=GMSCameraPosition(latitude:v[0],longitude:v[1],zoom:Float(v[2]),bearing:v[3],viewingAngle:v[4])}
        let map=GMSMapView(options:options)
        map.delegate=context.coordinator; map.settings.myLocationButton=false; map.settings.compassButton=true
        // The workspace calculates padding from its own map/sheet geometry. Avoid
        // letting the SDK add the device safe area a second time and lift attribution.
        map.paddingAdjustmentBehavior = .never
        context.coordinator.update(self,map:map); return map
    }
    func updateUIView(_ map:GMSMapView,context:Context) { context.coordinator.update(self,map:map) }
    static func dismantleUIView(_ view:GMSMapView,coordinator:Coordinator) {
        view.delegate=nil
        coordinator.markers.values.forEach { $0.map=nil }; coordinator.lines.forEach { $0.map=nil }
        coordinator.clearRouteDirections()
        coordinator.searchMarker?.map=nil; coordinator.searchMarker=nil
        coordinator.pinnedMarker?.map=nil; coordinator.pinnedMarker=nil
        coordinator.markers=[:]; coordinator.lines=[]
    }
    final class Coordinator:NSObject,GMSMapViewDelegate {
        private struct ItineraryBadge: Equatable {
            let label: ItineraryMapMarkers.Label
            let highlighted: Bool
        }
        var owner:GoogleMapSurface
        var markers=[String:GMSMarker](), snapshots=[String:MapMarker]()
        private var itineraryBadges: [String: ItineraryBadge] = [:]
        var searchMarker:GMSMarker?
        var searchMarkerValue:MapSearchPlace?
        var pinnedMarker:GMSMarker?
        var pinnedCoordinate:Coordinate?
        var lines: [GMSPolyline] = []
        private var routeZoom: Int?
        private var directionPaths: [RouteDirectionPath] = []
        private var directionMarkers: [GMSMarker] = []
        private lazy var directionIcon: UIImage = {
            UIGraphicsImageRenderer(size: CGSize(width: 14, height: 14)).image { _ in
                // Google headings are clockwise from north, so the chevron points up before rotation.
                let chevron = UIBezierPath()
                chevron.move(to: CGPoint(x: 2.5, y: 9.5))
                chevron.addLine(to: CGPoint(x: 7, y: 4.5))
                chevron.addLine(to: CGPoint(x: 11.5, y: 9.5))
                chevron.lineCapStyle = .round
                chevron.lineJoinStyle = .round
                chevron.lineWidth = 4
                UIColor(Color(tripPlotHex: 0x18243B)).setStroke()
                chevron.stroke()
                chevron.lineWidth = 2.5
                UIColor.white.setStroke()
                chevron.stroke()
            }
        }()
        var queue=CameraQueue(), ready=false
        init(_ owner:GoogleMapSurface) { self.owner=owner }
        func update(_ owner:GoogleMapSurface,map:GMSMapView) {
            let wasActive = self.owner.active
            let routesChanged = self.owner.projection.routes != owner.projection.routes
                || self.owner.routePaths != owner.routePaths
                || self.owner.itineraryMarkers.highlighted != owner.itineraryMarkers.highlighted
                || self.owner.itineraryMarkers.labels.isEmpty != owner.itineraryMarkers.labels.isEmpty
            self.owner=owner
            let visibleHeight = max(0, map.bounds.height - owner.bottomInset)
            let topPadding = min(owner.topInset, visibleHeight / 2)
            let desiredPadding=UIEdgeInsets(top:topPadding,left:0,bottom:owner.bottomInset,right:0)
            let paddingChanged = map.padding != desiredPadding
            if paddingChanged { map.padding = desiredPadding }
            if !owner.active { queue.cancelPending() }
            let desired=Dictionary(uniqueKeysWithValues:owner.projection.markers.map { ($0.key,$0) })
            for key in markers.keys.filter({ desired[$0] == nil }) {
                markers.removeValue(forKey: key)?.map = nil
                snapshots[key] = nil
                itineraryBadges[key] = nil
            }
            for value in owner.projection.markers {
                let badge = value.itemKey.flatMap { key in
                    owner.itineraryMarkers.labels[key].map {
                        ItineraryBadge(label: $0, highlighted: owner.itineraryMarkers.highlighted == key)
                    }
                }
                guard snapshots[value.key] != value || itineraryBadges[value.key] != badge else { continue }
                let marker=markers[value.key] ?? GMSMarker()
                marker.position=CLLocationCoordinate2D(latitude:value.coordinate.latitude,longitude:value.coordinate.longitude)
                marker.title=value.label; marker.userData=value.key
                if let badge {
                    marker.icon = itineraryIcon(badge)
                    marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                    marker.zIndex = badge.highlighted ? 900 : 10
                } else {
                    marker.icon = GMSMarker.markerImage(with: value.kind == .saved ? .systemPink : .systemTeal)
                    marker.groundAnchor = CGPoint(x: 0.5, y: 1)
                    marker.zIndex = 0
                }
                marker.map=map; markers[value.key]=marker; snapshots[value.key]=value
                itineraryBadges[value.key] = badge
            }
            if let place=owner.searchPlace {
                if searchMarkerValue != place {
                    let marker=searchMarker ?? GMSMarker()
                    marker.position=CLLocationCoordinate2D(latitude:place.coordinate.latitude,longitude:place.coordinate.longitude)
                    marker.title=place.name; marker.userData=place.placeID
                    marker.icon=GMSMarker.markerImage(with:.systemBlue); marker.zIndex=1000; marker.map=map
                    searchMarker=marker; searchMarkerValue=place
                }
            } else {
                searchMarker?.map=nil; searchMarker=nil; searchMarkerValue=nil
            }
            if let point=owner.pinnedCoordinate {
                if pinnedCoordinate != point {
                    let marker=pinnedMarker ?? GMSMarker()
                    marker.position=CLLocationCoordinate2D(latitude:point.latitude,longitude:point.longitude)
                    marker.title="선택한 위치"; marker.snippet=String(format:"%.6f, %.6f",locale:Locale(identifier:"en_US_POSIX"),point.latitude,point.longitude)
                    marker.icon=GMSMarker.markerImage(with:.systemPurple); marker.zIndex=1100; marker.map=map
                    pinnedMarker=marker; pinnedCoordinate=point
                }
            } else {
                pinnedMarker?.map=nil; pinnedMarker=nil; pinnedCoordinate=nil
            }
            if routesChanged || routeZoom == nil {
                redrawRoutes(on: map)
            }
            if routesChanged || wasActive != owner.active || paddingChanged {
                updateRouteDirections(on: map)
            }
            if let command=owner.command { queue.enqueue(command) }
            consume(map)
        }

        private func redrawRoutes(on map: GMSMapView) {
            let zoom = Int(map.camera.zoom.rounded(.down))
            routeZoom = zoom
            lines.forEach { $0.map = nil }
            lines.removeAll()
            directionPaths.removeAll()
            let isItinerary = !owner.itineraryMarkers.labels.isEmpty
            let focus = owner.itineraryMarkers.highlighted
            let orange = UIColor(Color(tripPlotHex: 0xE85500))
            let zoomScale = 128 * pow(2, Double(zoom))

            for leg in owner.projection.routes.flatMap(\.legs) {
                let roadPath = owner.routePaths[leg.destination.key]
                let coordinates = roadPath ?? [leg.origin.coordinate, leg.destination.coordinate]
                let highlighted = leg.enters(focus)
                let path = GMSMutablePath()
                for coordinate in coordinates {
                    path.addLatitude(coordinate.latitude, longitude: coordinate.longitude)
                }

                let color = orange.withAlphaComponent(highlighted ? 1 : (focus == nil ? 0.84 : 0.30))
                let line = GMSPolyline(path: path)
                line.strokeColor = color
                line.strokeWidth = highlighted ? 4 : 2.5
                line.zIndex = highlighted ? 2 : 0
                if isItinerary && roadPath == nil {
                    // Keep dashes proportional to screen size while bounding the work on very long legs.
                    let unit = max(1 / zoomScale, path.length(of: .projected) / 5_000)
                    line.spans = GMSStyleSpans(
                        path, [.solidColor(color), .solidColor(.clear)],
                        [NSNumber(value: 7 * unit), NSNumber(value: 5 * unit)], .projected
                    )
                }
                line.map = map
                lines.append(line)

                if highlighted || !isItinerary {
                    directionPaths.append(RouteDirectionPath(coordinates))
                }
            }
        }

        func clearRouteDirections() {
            directionMarkers.forEach { $0.map = nil }
            directionMarkers.removeAll()
        }

        private func updateRouteDirections(on map: GMSMapView) {
            clearRouteDirections()
            let visibleBounds = map.bounds.inset(by: map.padding)
            guard owner.active, !directionPaths.isEmpty, !visibleBounds.isEmpty else { return }
            // Google Maps uses 256 screen points at zoom zero for the two-unit projected world.
            let scale = 128 * pow(2, Double(map.camera.zoom))
            let center = GMSProject(map.camera.target)
            let radius = 2 * hypot(map.bounds.width, map.bounds.height) / scale
            let projection = map.projection
            let area = visibleBounds.insetBy(dx: -7, dy: -7)
            let arrowLimit = owner.itineraryMarkers.labels.isEmpty ? 100 : 3
            for path in directionPaths {
                guard path.length * scale >= 52 else { continue }
                let count = max(1, Int((path.length * scale / 150).rounded()))
                let spacing = path.length / Double(count)
                for segment in path.segments {
                    let visible = segment.range(near: center, radius: radius)
                    // Sample only the portion near the screen, even for a very long route.
                    let first = max(0, Int(ceil(visible.lowerBound / spacing - 0.5)))
                    let last = min(count - 1, Int(ceil(visible.upperBound / spacing - 0.5)) - 1)
                    guard first <= last else { continue }
                    for index in first...last {
                        let fraction = ((Double(index) + 0.5) * spacing - segment.offset) / segment.length
                        let coordinate = GMSUnproject(GMSMapPointInterpolate(segment.start, segment.end, fraction))
                        guard area.contains(projection.point(for: coordinate)) else { continue }
                        let marker = GMSMarker(position: coordinate)
                        marker.icon = directionIcon
                        marker.groundAnchor = CGPoint(x: 0.5, y: 0.5)
                        marker.isFlat = true
                        marker.rotation = segment.heading
                        marker.isTappable = false
                        marker.zIndex = -1
                        marker.map = map
                        directionMarkers.append(marker)
                        if directionMarkers.count == arrowLimit { return }
                    }
                }
            }
        }

        private func itineraryIcon(_ style: ItineraryBadge) -> UIImage {
            let accent = UIColor(TripPlotRootTab.trips.accent)
            let number = (style.label.day == nil ? String(style.label.number) : "\(style.label.number)번") as NSString
            let day = style.label.day.map { "\($0)일차" as NSString }
            let numberAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: style.highlighted ? UIColor.white : accent
            ]
            var dayAttributes = numberAttributes
            dayAttributes[.font] = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            let numberSize = number.size(withAttributes: numberAttributes)
            let daySize = day?.size(withAttributes: dayAttributes) ?? .zero
            let minimumHeight: CGFloat = style.highlighted ? 34 : 30
            let textHeight = daySize.height + numberSize.height
            let height = max(minimumHeight, ceil(textHeight) + 8)
            let width = max(height, ceil(max(daySize.width, numberSize.width)) + 14)
            let canvas = CGSize(width: width + 4, height: height + 4)
            return UIGraphicsImageRenderer(size: canvas).image { _ in
                let badge = UIBezierPath(roundedRect: CGRect(x: 2, y: 2, width: width, height: height), cornerRadius: height / 2)
                (style.highlighted ? accent : UIColor.white).setFill()
                badge.fill()
                (style.highlighted ? UIColor.white : accent).setStroke()
                badge.lineWidth = 2
                badge.stroke()
                let textTop = (canvas.height - textHeight) / 2
                day?.draw(at: CGPoint(x: (canvas.width - daySize.width) / 2, y: textTop),
                          withAttributes: dayAttributes)
                number.draw(at: CGPoint(x: (canvas.width - numberSize.width) / 2, y: textTop + daySize.height),
                            withAttributes: numberAttributes)
            }
        }

        private func consume(_ map:GMSMapView) {
            queue.consume(ready:ready && owner.active && map.bounds.width > 0 && map.bounds.height > 0) { command in
                switch command.target {
                case .center(let point,let zoom):
                    map.moveCamera(.setTarget(CLLocationCoordinate2D(latitude:point.latitude,longitude:point.longitude),zoom:Float(zoom)))
                    let onApplied = owner.onCameraCommandApplied
                    DispatchQueue.main.async { onApplied(command.id) }
                case .fit(let points):
                    if let bound=MapBounds.fit(points) {
                        let sw=CLLocationCoordinate2D(latitude:bound.south,longitude:bound.west), ne=CLLocationCoordinate2D(latitude:bound.north,longitude:bound.east)
                        let usableHeight = max(0, map.bounds.height - map.padding.top - map.padding.bottom)
                        let padding = min(40, min(map.bounds.width, usableHeight) / 4)
                        let horizontalPadding = owner.itineraryMarkers.labels.isEmpty ? padding : min(56, map.bounds.width / 4)
                        let insets = UIEdgeInsets(top: padding, left: horizontalPadding, bottom: padding, right: horizontalPadding)
                        map.moveCamera(.fit(GMSCoordinateBounds(coordinate: sw, coordinate: ne), with: insets))
                    }
                }
            }
        }
        func mapViewDidFinishTileRendering(_ mapView:GMSMapView) { ready=true; owner.onReady(); consume(mapView) }
        func mapView(_ mapView:GMSMapView,idleAt position:GMSCameraPosition) {
            if routeZoom != Int(position.zoom.rounded(.down)) { redrawRoutes(on: mapView) }
            updateRouteDirections(on: mapView)
            if let snapshot=MapCameraSnapshot(values:[position.target.latitude,position.target.longitude,Double(position.zoom),position.bearing,position.viewingAngle]) {owner.onCameraIdle(snapshot)}
        }
        func mapView(_ mapView:GMSMapView,willMove gesture:Bool) {
            if gesture {
                queue.cancelPending()
                owner.onCameraGesture()
            }
        }
        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            owner.onTapMap()
        }
        func mapView(_ mapView:GMSMapView,didTap marker:GMSMarker) -> Bool {
            if marker === searchMarker,let place=searchMarkerValue { owner.onSelectPOI(place); return true }
            guard let key=marker.userData as? String,let value=snapshots[key] else { return false }; owner.onSelect(value); return true
        }
        func mapView(_ mapView:GMSMapView,didTapPOIWithPlaceID placeID:String,name:String,location:CLLocationCoordinate2D) {
            guard let coordinate=try? Coordinate(latitude:location.latitude,longitude:location.longitude) else { return }
            owner.onSelectPOI(.init(placeID:placeID,name:name,address:"",coordinate:coordinate))
        }
        func mapView(_ mapView:GMSMapView,didLongPressAt coordinate:CLLocationCoordinate2D) {
            guard let point=try? Coordinate(latitude:coordinate.latitude,longitude:coordinate.longitude) else { return }
            owner.onLongPress(point)
        }
    }
}

private struct RouteDirectionPath {
    struct Segment {
        let start, end: GMSMapPoint
        let offset, length: Double

        var heading: CLLocationDegrees {
            let degrees = atan2(Self.wrappedDelta(end.x - start.x), end.y - start.y) * 180 / .pi
            return degrees < 0 ? degrees + 360 : degrees
        }

        func range(near center: GMSMapPoint, radius: Double) -> Range<Double> {
            let x = Self.wrappedDelta(end.x - start.x)
            let y = end.y - start.y
            let dx = Self.wrappedDelta(center.x - start.x)
            let dy = center.y - start.y
            let along = (dx * x + dy * y) / length
            let lower = min(length, max(0, along - radius))
            let upper = min(length, max(0, along + radius))
            return (offset + lower)..<(offset + upper)
        }

        private static func wrappedDelta(_ delta: Double) -> Double {
            // The projected world wraps horizontally every two units.
            if delta > 1 { return delta - 2 }
            if delta < -1 { return delta + 2 }
            return delta
        }
    }

    let segments: [Segment]
    let length: Double

    init(_ coordinates: [Coordinate]) {
        let points = coordinates.map { GMSProject(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        var total = 0.0
        segments = zip(points, points.dropFirst()).compactMap { start, end in
            let length = GMSMapPointDistance(start, end)
            guard length.isFinite, length > 0 else { return nil }
            defer { total += length }
            return Segment(start: start, end: end, offset: total, length: length)
        }
        length = total
    }
}
