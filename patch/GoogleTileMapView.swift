//
//  GoogleTileMapView.swift
//  StikDebug
//
//  Map picker that draws Google Maps tiles on top of an MKMapView.
//

import SwiftUI
import MapKit
import UIKit

struct GoogleMapPin: Equatable {
    let id: String
    let title: String
    let coordinate: CLLocationCoordinate2D
    let color: UIColor

    static func == (lhs: GoogleMapPin, rhs: GoogleMapPin) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.color == rhs.color
    }
}

enum GoogleMapCamera {
    case region(center: CLLocationCoordinate2D, meters: CLLocationDistance)
    case rect(MKMapRect)
    case userLocation
}

struct GoogleMapCameraRequest: Equatable {
    let id = UUID()
    let camera: GoogleMapCamera

    static func == (lhs: GoogleMapCameraRequest, rhs: GoogleMapCameraRequest) -> Bool {
        lhs.id == rhs.id
    }
}

final class GoogleTileOverlay: MKTileOverlay {
    init() {
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256)
        minimumZ = 0
        maximumZ = 21
        canReplaceMapContent = true
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let server = abs(path.x + path.y) % 4
        let scale = path.contentScaleFactor >= 2 ? 2 : 1
        let urlString = "https://mt\(server).google.com/vt/lyrs=m&hl=vi&x=\(path.x)&y=\(path.y)&z=\(path.z)&scale=\(scale)"
        return URL(string: urlString)!
    }
}

final class GooglePinAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let color: UIColor

    init(_ pin: GoogleMapPin) {
        coordinate = pin.coordinate
        title = pin.title
        color = pin.color
    }
}

struct GoogleTileMapView: UIViewRepresentable {
    var pins: [GoogleMapPin]
    var polyline: MKPolyline?
    var cameraRequest: GoogleMapCameraRequest?
    var onTap: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = true
        mapView.showsCompass = true
        mapView.pointOfInterestFilter = .excludingAll
        mapView.addOverlay(GoogleTileOverlay(), level: .aboveLabels)

        // A single tap picks a location; it waits for a double tap so zooming still works.
        let doubleTap = UITapGestureRecognizer(target: nil, action: nil)
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = context.coordinator
        mapView.addGestureRecognizer(doubleTap)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.require(toFail: doubleTap)
        mapView.addGestureRecognizer(tap)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if coordinator.lastPins != pins {
            mapView.removeAnnotations(mapView.annotations.filter { $0 is GooglePinAnnotation })
            mapView.addAnnotations(pins.map(GooglePinAnnotation.init))
            coordinator.lastPins = pins
        }

        if coordinator.currentPolyline !== polyline {
            if let old = coordinator.currentPolyline {
                mapView.removeOverlay(old)
            }
            if let polyline {
                mapView.addOverlay(polyline, level: .aboveLabels)
            }
            coordinator.currentPolyline = polyline
        }

        if let request = cameraRequest, request.id != coordinator.lastCameraID {
            coordinator.lastCameraID = request.id
            switch request.camera {
            case .region(let center, let meters):
                mapView.setRegion(
                    MKCoordinateRegion(center: center, latitudinalMeters: meters, longitudinalMeters: meters),
                    animated: true
                )
            case .rect(let rect):
                mapView.setVisibleMapRect(
                    rect,
                    edgePadding: UIEdgeInsets(top: 80, left: 40, bottom: 260, right: 40),
                    animated: true
                )
            case .userLocation:
                coordinator.requestLocationPermissionIfNeeded()
                if let location = mapView.userLocation.location {
                    mapView.setRegion(
                        MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000),
                        animated: true
                    )
                } else {
                    mapView.setUserTrackingMode(.follow, animated: true)
                }
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: GoogleTileMapView
        var lastPins: [GoogleMapPin] = []
        var currentPolyline: MKPolyline?
        var lastCameraID: UUID?
        private var hasCenteredOnUser = false
        private let locationManager = CLLocationManager()

        func requestLocationPermissionIfNeeded() {
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestWhenInUseAuthorization()
            }
        }

        init(parent: GoogleTileMapView) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: mapView)
            var hitView = mapView.hitTest(point, with: nil)
            while let view = hitView {
                if view is MKAnnotationView { return }
                hitView = view.superview
            }
            parent.onTap(mapView.convert(point, toCoordinateFrom: mapView))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tileOverlay = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tileOverlay)
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.8)
                renderer.lineWidth = 5
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? GooglePinAnnotation else { return nil }
            let identifier = "GooglePin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: identifier)
            view.annotation = pin
            view.markerTintColor = pin.color
            view.titleVisibility = .visible
            return view
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard !hasCenteredOnUser, lastCameraID == nil, let location = userLocation.location else { return }
            hasCenteredOnUser = true
            mapView.setRegion(
                MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000),
                animated: false
            )
        }
    }
}
