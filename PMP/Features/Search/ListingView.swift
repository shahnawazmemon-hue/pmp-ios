import AVKit
import MapKit
import SwiftUI

/// One home for rent: its photos, video and floor plans, what it offers, where it is and what is
/// near, and a tour request or an application.
struct ListingView: View {
    let unitId: String
    @Environment(AppModel.self) private var model
    @State private var listing: Loadable<Listing> = .loading
    @State private var nearby: Nearby?
    @State private var showTour = false
    @State private var showApply = false

    var body: some View {
        LoadableView(state: listing, retry: load) { listing in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Gallery(media: listing.media)
                    VStack(alignment: .leading, spacing: 14) {
                        header(listing)
                        section("Details") { facts(listing) }
                        if let description = listing.description, !description.isEmpty {
                            section("About this home") { Text(description).font(.subheadline) }
                        }
                        section("Amenities") { details(listing) }
                        section("What's nearby") { location(listing) }
                        section("Questions?") { AskListing(unitId: listing.id) { showTour = true } }
                    }
                    .padding(.horizontal)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }
            }
            .background(Theme.background)
            .safeAreaInset(edge: .bottom) { actions }
            .sheet(isPresented: $showTour) { TourSheet(listing: listing) }
            .sheet(isPresented: $showApply) { ApplySheet(listing: listing) }
        }
        .navigationTitle(listing.value?.title ?? "Home")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // Its links work for half an hour: fetch it again well before they stop
        .task(id: listing.value?.id) {
            guard listing.value != nil else { return }
            try? await Task.sleep(for: .seconds(20 * 60))
            await load()
        }
    }

    private func header(_ l: Listing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(l.rent).font(.title.bold()).monospacedDigit()
                Text("/month").foregroundStyle(.secondary)
                Spacer()
                if let from = l.availableFrom { PillTag(text: "Available \(Format.day(from))") }
            }
            Text(l.facts).font(.body.weight(.medium))
            Text("\(l.title), \(l.place)").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button("Request a tour") { showTour = true }
                .buttonStyle(PillButtonStyle(filled: false))
            Button("Apply") { showApply = true }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.regularMaterial)
    }

    private func facts(_ l: Listing) -> some View {
        VStack(spacing: 0) {
            if let type = l.type {
                FactRow(name: "Home type", value: Format.label(type))
                Divider()
            }
            FactRow(name: "Pets", value: l.petsText)
            Divider()
            FactRow(name: "Smoking", value: l.smokingAllowed ? "Allowed" : "Not allowed")
            Divider()
            FactRow(name: "Utilities included",
                    value: l.utilitiesIncluded.isEmpty ? "None" : l.utilitiesIncluded.map(Format.label).joined(separator: ", "))
        }
    }

    private func details(_ l: Listing) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if l.amenities.isEmpty {
                Text("No amenities listed.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(l.amenities, id: \.self) { a in
                        Label {
                            Text(Format.label(a))
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
    }

    private func location(_ l: Listing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Map(initialPosition: .region(MKCoordinateRegion(center: l.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))) {
                Marker(l.title, coordinate: l.coordinate)
                ForEach(nearby?.places ?? []) { place in
                    Marker(place.name, systemImage: symbol(place.category),
                           coordinate: .init(latitude: place.latitude, longitude: place.longitude))
                        .tint(.gray)
                }
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let nearby {
                if nearby.places.isEmpty {
                    Text("Nothing found nearby.").foregroundStyle(.secondary)
                } else {
                    ForEach(NearbyPlace.categories, id: \.key) { category in
                        let places = nearby.places.filter { $0.category == category.key }
                        if !places.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(category.title, systemImage: category.symbol).font(.headline)
                                    .foregroundStyle(Theme.accent)
                                ForEach(places) { p in
                                    HStack {
                                        Text(p.name).foregroundStyle(.primary)
                                        Spacer()
                                        Text(p.distance).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                    .font(.subheadline)
                                }
                            }
                        }
                    }
                    Text("Distances as the crow flies. Places: \(nearby.attribution)")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                ProgressView("Looking around…")
            }
        }
        .task(id: l.id) { nearby = try? await model.service.nearby(l.id) }
    }

    private func symbol(_ category: String) -> String {
        NearbyPlace.categories.first { $0.key == category }?.symbol ?? "mappin"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .card()
    }

    private func load() async {
        do {
            listing = .loaded(try await model.service.listing(unitId))
        } catch let error as APIError where error.status == 404 {
            listing = .failed("This home is no longer listed.")
        } catch {
            if listing.value == nil { listing = .failed(AppModel.describe(error)) }
        }
    }
}

/// Photos page by page; a video plays in place; a floor plan opens.
private struct Gallery: View {
    let media: [ListingMedia]
    @State private var page = 0

    var body: some View {
        if media.isEmpty {
            Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: 220)
                .background(Color.secondary.opacity(0.12))
        } else {
            TabView(selection: $page) {
                ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                    slide(item).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: media.count > 1 ? .always : .never))
            .frame(height: 280)
            .background(Color.black)
        }
    }

    @ViewBuilder
    private func slide(_ item: ListingMedia) -> some View {
        ZStack(alignment: .bottomLeading) {
            switch item.kind {
            case "VIDEO":
                if let url = item.url {
                    VideoSlide(url: url)
                }
            case "FLOOR_PLAN" where item.displayUrl == nil:
                if let url = item.url {
                    Link(destination: url) {
                        Label("Open the floor plan", systemImage: "doc.richtext")
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            default:
                AsyncImage(url: item.displayUrl ?? item.url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    ProgressView().tint(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let caption = item.caption, !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                    .padding(.bottom, 20)
            }
        }
    }
}

private struct VideoSlide: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { if player == nil { player = AVPlayer(url: url) } }
            .onDisappear { player?.pause() }
    }
}
