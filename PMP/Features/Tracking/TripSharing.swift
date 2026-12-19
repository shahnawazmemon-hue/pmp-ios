import CoreLocation
import Foundation
import Observation

/// A vendor on the way to a job shares where they are until they check in, also with the app in the
/// background or the phone locked (the blue location pill shows while it does), so the tenant can
/// follow them and see a drive time. Only "While Using the App" permission is needed: iOS treats a
/// trip started on screen as use of the app until it ends.
///
/// One trip at a time. It ends when the vendor checks in, stops it, the job moves on (the API answers
/// 409 or 404), or after `longest`; it survives the app being closed, and resumes at the next launch.
@MainActor
@Observable
final class TripSharing {
    struct Trip: Codable, Equatable {
        var orgId: String?
        var workOrderId: String
        var startedAt: Date
    }

    /// The longest a trip shares positions, in case it is never ended.
    static let longest: TimeInterval = 4 * 60 * 60
    /// At most one position this often…
    static let every: TimeInterval = 20
    /// …or sooner once the vendor has moved this far (metres).
    static let movedEnough: CLLocationDistance = 250

    private static let key = "pmp.trip"

    private(set) var trip: Trip?
    private(set) var lastSent: Date?
    /// The latest tracking the server returned, with its drive time.
    private(set) var tracking: Tracking?
    private(set) var problem: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var background: CLBackgroundActivitySession?
    @ObservationIgnored private var service: CLServiceSession?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode(Trip.self, from: data) {
            trip = saved
        }
    }

    func isSharing(_ workOrderId: String) -> Bool { trip?.workOrderId == workOrderId && task != nil }

    /**
     Starts sharing for a job (after On my way). `send` reports one position and returns the tracking; it
     throws an APIError 409 or 404 once the job is no longer on the way.
     */
    func start(orgId: String?, workOrderId: String,
               send: @escaping (CLLocation) async throws -> Tracking) {
        stop()
        trip = Trip(orgId: orgId, workOrderId: workOrderId, startedAt: .now)
        save()
        run(send)
    }

    /// At launch, once signed in: carry on with a trip the app was closed during.
    func resume(send: @escaping (Trip, CLLocation) async throws -> Tracking) {
        guard let trip, task == nil else { return }
        if Date.now.timeIntervalSince(trip.startedAt) > Self.longest {
            stop()
            return
        }
        run { location in try await send(trip, location) }
    }

    func stop() {
        task?.cancel()
        task = nil
        background?.invalidate()
        background = nil
        service?.invalidate()
        service = nil
        trip = nil
        tracking = nil
        problem = nil
        defaults.removeObject(forKey: Self.key)
    }

    private func run(_ send: @escaping (CLLocation) async throws -> Tracking) {
        // Both sessions must be made while the app is in front (or at a relaunch for location); they keep
        // location coming in the background until invalidated
        background = CLBackgroundActivitySession()
        service = CLServiceSession(authorization: .whenInUse)
        task = Task { [weak self] in
            var lastPlace: CLLocation?
            do {
                for try await update in CLLocationUpdate.liveUpdates(.automotiveNavigation) {
                    guard let self, !Task.isCancelled, let trip = self.trip else { break }
                    if Date.now.timeIntervalSince(trip.startedAt) > Self.longest { self.stop(); break }
                    if update.authorizationDenied || update.authorizationDeniedGlobally {
                        self.problem = "Location is off for this app, so the tenant can't follow you. Turn it on in Settings."
                        continue
                    }
                    guard let location = update.location, location.horizontalAccuracy >= 0,
                          location.horizontalAccuracy < 200 else { continue }
                    let waited = self.lastSent.map { Date.now.timeIntervalSince($0) } ?? .infinity
                    let moved = lastPlace.map { location.distance(from: $0) } ?? .infinity
                    guard waited >= Self.every || (moved >= Self.movedEnough && waited >= 5) else { continue }
                    do {
                        self.tracking = try await send(location)
                        self.lastSent = .now
                        lastPlace = location
                        self.problem = nil
                    } catch let answer as APIError where answer.status == 409 || answer.status == 404 {
                        self.stop()   // checked in, or the job moved on
                        break
                    } catch {
                        // Offline for a moment: the next position tries again
                    }
                }
            } catch {
                self?.problem = "Location stopped. Open the job to share it again."
            }
        }
    }

    private func save() {
        if let trip, let data = try? JSONEncoder().encode(trip) { defaults.set(data, forKey: Self.key) }
    }
}
