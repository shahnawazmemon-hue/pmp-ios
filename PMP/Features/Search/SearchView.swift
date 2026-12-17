import MapKit
import SwiftUI

/// Homes for rent, for anyone: a map with price pins or a list, filters, and each home's page.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var filters = ListingFilters()
    @State private var results: Loadable<ListingResults> = .loading
    @State private var showMap = true
    @State private var showFilters = false
    @State private var position: MapCameraPosition = .automatic
    /// Where the map was moved to, until the person searches there.
    @State private var moved: MKCoordinateRegion?
    @State private var selected: String?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("Show", selection: $showMap) {
                    Text("Map").tag(true)
                    Text("List").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)

                LoadableView(state: results, retry: { await load() }) { results in
                    if showMap {
                        map(results.items)
                    } else if results.items.isEmpty {
                        ContentUnavailableView("No homes found", systemImage: "house",
                                               description: Text("Try fewer filters or another place."))
                    } else {
                        list(results)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Find a home")
            .searchable(text: $filters.text, prompt: "City, street or ZIP")
            .onSubmit(of: .search) { Task { await load() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilters = true
                    } label: {
                        Label(filters.count == 0 ? "Filters" : "Filters (\(filters.count))",
                              systemImage: filters.count == 0 ? "line.3.horizontal.decrease.circle"
                                                              : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                if model.phase == .signedIn {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink("My applications") { MyApplicationsView() }
                    }
                }
            }
            .sheet(isPresented: $showFilters) {
                FiltersSheet(filters: $filters) { Task { await load() } }
                    .presentationDetents([.large])
            }
            .navigationDestination(for: String.self) { ListingView(unitId: $0) }
        }
        .task { await load() }
    }

    private func map(_ items: [Listing]) -> some View {
        ZStack(alignment: .top) {
            Map(position: $position, selection: $selected) {
                ForEach(items) { listing in
                    Annotation(listing.title, coordinate: listing.coordinate, anchor: .bottom) {
                        Text(listing.pinRent)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(selected == listing.id ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(selected == listing.id ? Color.white : Color.primary)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
                            .shadow(radius: 1)
                    }
                    .tag(listing.id)
                    .annotationTitles(.hidden)
                }
            }
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in moved = context.region }

            if let region = moved {
                Button("Search this area") {
                    filters.bbox = ListingFilters.bbox(of: region)
                    moved = nil
                    Task { await load(keepCamera: true) }
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let id = selected, let listing = items.first(where: { $0.id == id }) {
                Button { path.append(listing.id) } label: { ListingRow(listing: listing) }
                    .buttonStyle(.plain)
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding()
            }
        }
    }

    private func list(_ results: ListingResults) -> some View {
        List {
            Section {
                ForEach(results.items) { listing in
                    NavigationLink(value: listing.id) { ListingRow(listing: listing) }
                }
            } header: {
                HStack {
                    Text("\(results.total) home\(results.total == 1 ? "" : "s")\(filters.bbox == nil ? "" : " in the map's area")")
                    Spacer()
                    if filters.bbox != nil {
                        Button("Show everywhere") {
                            filters.bbox = nil
                            Task { await load() }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
    }

    /// `keepCamera`: the person chose the area; otherwise the map fits what was found.
    private func load(keepCamera: Bool = false) async {
        if results.value == nil { results = .loading }
        do {
            let found = try await model.service.listings(filters)
            results = .loaded(found)
            moved = nil
            if !keepCamera { position = .automatic }
        } catch {
            results = .failed(AppModel.describe(error))
        }
    }
}

struct ListingRow: View {
    let listing: Listing

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let url = listing.cover?.thumbUrl {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.secondary.opacity(0.15)
                    }
                } else {
                    Image(systemName: "photo").font(.title3).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.secondary.opacity(0.12))
                }
            }
            .frame(width: 112, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(listing.rent).font(.headline).monospacedDigit()
                    Text("/month").font(.caption).foregroundStyle(.secondary)
                }
                Text(listing.facts).font(.subheadline)
                Text("\(listing.title), \(listing.city)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let amenity = listing.amenities.first {
                    PillTag(text: Format.label(amenity)).padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

private struct FiltersSheet: View {
    @Binding var filters: ListingFilters
    let apply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("Bedrooms", selection: $filters.minBedrooms) {
                    Text("Any").tag(Int?.none)
                    Text("Studio or more").tag(Int?.some(0))
                    ForEach(1...4, id: \.self) { Text("\($0)+").tag(Int?.some($0)) }
                }
                Picker("Most rent", selection: $filters.maxRent) {
                    Text("Any").tag(Int?.none)
                    ForEach([1000, 1500, 2000, 2500, 3000, 4000, 5000], id: \.self) { amount in
                        Text("Up to \(Decimal(amount).formatted(.currency(code: "USD").precision(.fractionLength(0))))")
                            .tag(Int?.some(amount))
                    }
                }
                Picker("Type", selection: $filters.type) {
                    Text("Any").tag(String?.none)
                    ForEach(ListingFilters.types, id: \.self) { Text(Format.label($0)).tag(String?.some($0)) }
                }
                Picker("Pets", selection: $filters.pets) {
                    Text("Any").tag(String?.none)
                    Text("Cats allowed").tag(String?.some("cats"))
                    Text("Dogs allowed").tag(String?.some("dogs"))
                }
                Section("Amenities") {
                    ForEach(ListingFilters.amenityChoices, id: \.self) { amenity in
                        Toggle(Format.label(amenity), isOn: Binding(
                            get: { filters.amenities.contains(amenity) },
                            set: { on in
                                if on { filters.amenities.insert(amenity) } else { filters.amenities.remove(amenity) }
                            }))
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") {
                        let text = filters.text
                        let bbox = filters.bbox
                        filters = ListingFilters(text: text, bbox: bbox)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show homes") {
                        dismiss()
                        apply()
                    }
                }
            }
        }
    }
}
