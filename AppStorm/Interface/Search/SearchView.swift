//
//  SearchView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Kingfisher
import SwiftUI

/// Lets menu commands ask the search field to take focus. SearchView consumes
/// the request on its next appearance, or immediately if already visible, and
/// clears it — so the one-shot survives the view being recreated when the user
/// switches sidebar sections.
@MainActor
@Observable
final class SearchFieldFocus {
    static let shared = SearchFieldFocus()
    var pending = false
    func requestFocus() {
        pending = true
    }
}

/// App Store search.
///
/// The field sits at the top of the page. Focusing it shows recent searches
/// as suggestions (filtered by what is typed), also after a search. Below the
/// field a filter row picks the device type and the store region. The list
/// shows, in order of precedence: an error, progress, results, "no results",
/// or — before the first search — recent searches.
struct SearchView: View {
    @AppStorage(SearchPreference.searchKey.rawValue) var searchKey = ""
    @AppStorage(SearchPreference.searchRegion.rawValue) var searchRegion = "US"
    @FocusState var searchKeyFocused
    @State private var searchFocus = SearchFieldFocus.shared
    @State private var searchType = EntityType.iPhone

    @State private var searching = false
    /// The term of the last completed search; nil before searching.
    @State private var lastQuery: String?
    let regionKeys = Array(ApplePackage.Configuration.storeFrontValues.keys.sorted())

    @State private var searchError: String?
    /// Newline-separated, newest first, at most `recentSearchLimit` terms.
    @AppStorage(SearchPreference.recentSearches.rawValue) private var recentSearchesRaw = ""
    private let recentSearchLimit = 20
    #if DEBUG
        @AppStorage(SearchPreference.searchResults.rawValue) // reduce API calls
        var searchResult: [AppStore.AppPackage] = []
    #else
        @State private var searchResult: [AppStore.AppPackage] = []
    #endif

    @State private var navigationPath = NavigationPath()
    @State private var vm = AppStore.this
    var possibleRegion: Set<String> {
        vm.possibleRegions
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            page
        }
    }

    // MARK: - Page

    private var page: some View {
        list
            .modifier(PullDownToSearch(focused: $searchKeyFocused))
            .searchable(text: $searchKey, placement: searchFieldPlacement, prompt: "App name or Bundle ID")
            .searchSuggestions { suggestions }
            .modifier(SearchFieldFocusBinding(focused: $searchKeyFocused))
            .onSubmit(of: .search) { search() }
            .onChange(of: searchKey) { _, text in
                // Clearing the field goes back to recent searches.
                if text.isEmpty, !searching {
                    searchResult = []
                    lastQuery = nil
                    searchError = nil
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: ProductDestination.self) { dest in
                ProductView(archive: dest.archive, region: dest.region, navigationPath: $navigationPath)
            }
            .navigationDestination(for: PackageManifest.self) { manifest in
                PackageView(pkg: manifest)
            }
            .onAppear { consumePendingFocus() }
            .onChange(of: searchFocus.pending) { _, isPending in
                if isPending {
                    consumePendingFocus()
                }
            }
    }

    private var searchFieldPlacement: SearchFieldPlacement {
        #if os(iOS)
            .navigationBarDrawer(displayMode: .always)
        #else
            .automatic
        #endif
    }

    private var list: some View {
        List {
            Section {
                filterRow
            }

            if let searchError {
                Section {
                    Text(searchError)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    Button("Try Again", systemImage: "arrow.clockwise") { search() }
                        .disabled(searchKey.isEmpty)
                }
            } else if searching {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if !searchResult.isEmpty {
                Section {
                    ForEach(searchResult) { item in
                        NavigationLink(value: ProductDestination(archive: item, region: searchRegion)) {
                            ArchivePreviewView(archive: item)
                        }
                    }
                } header: {
                    Text("\(searchResult.count) Results")
                }
            } else if let lastQuery {
                Section {
                    ContentUnavailableView.search(text: lastQuery)
                        .listRowBackground(Color.clear)
                }
            } else if !recentSearches.isEmpty {
                Section {
                    ForEach(recentSearches, id: \.self) { term in
                        recentRow(term)
                    }
                    .onDelete { offsets in
                        forget(recentSearches.enumerated().filter { offsets.contains($0.offset) }.map(\.element))
                    }
                } header: {
                    HStack {
                        Text("Recent Searches")
                        Spacer()
                        Button("Clear") { recentSearchesRaw = "" }
                            .font(.footnote)
                            .textCase(nil)
                    }
                }
            } else {
                Section {
                    ContentUnavailableView(
                        "Search the App Store",
                        systemImage: "magnifyingglass",
                        description: Text("Enter an app name or a bundle ID to search the \(Self.regionName(searchRegion)) store.")
                    )
                    .listRowBackground(Color.clear)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .animation(.default, value: searching)
        .animation(.default, value: searchResult)
        .animation(.default, value: searchError)
        .animation(.default, value: recentSearchesRaw)
    }

    private func recentRow(_ term: String) -> some View {
        Button {
            searchKey = term
            search()
        } label: {
            Label {
                Text(term)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Shown while the field is focused: recent searches matching the text.
    @ViewBuilder
    private var suggestions: some View {
        let text = searchKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = text.isEmpty
            ? recentSearches
            : recentSearches.filter { $0.localizedCaseInsensitiveContains(text) && $0 != text }
        if !matches.isEmpty {
            Section(text.isEmpty ? LocalizedStringKey("Recent Searches") : LocalizedStringKey("Matching Recent Searches")) {
                ForEach(matches.prefix(8), id: \.self) { term in
                    recentRow(term)
                }
            }
        }
    }

    // MARK: - Filters

    private var filterRow: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Type", selection: $searchType) {
                    ForEach(EntityType.allCases) { type in
                        Label(type.displayName, systemImage: type.iconName).tag(type)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(searchType.displayName, systemImage: searchType.iconName)
            }

            Menu {
                if !possibleRegionKeys.isEmpty {
                    regionPicker(for: possibleRegionKeys) {
                        Label("Your Accounts' Regions", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .pickerStyle(.inline)
                    regionPicker(for: regionKeys) {
                        Label("All Regions", systemImage: "globe")
                    }
                    .pickerStyle(.menu)
                } else {
                    regionPicker(for: regionKeys) {
                        Label("All Regions", systemImage: "globe")
                    }
                    .pickerStyle(.inline)
                }
            } label: {
                Text(verbatim: "\(Self.flag(searchRegion)) \(Self.regionName(searchRegion))")
            }

            Spacer(minLength: 0)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .onChange(of: searchType) { _, _ in refreshAfterFilterChange() }
        .onChange(of: searchRegion) { _, _ in refreshAfterFilterChange() }
    }

    var possibleRegionKeys: [String] {
        regionKeys.filter { possibleRegion.contains($0) }
    }

    private func regionPicker(for keys: [String], @ViewBuilder label: () -> some View) -> some View {
        Picker(selection: $searchRegion) {
            ForEach(keys, id: \.self) { key in
                Text(verbatim: "\(Self.flag(key)) \(Self.regionName(key)) (\(key))")
                    .tag(key)
            }
        } label: {
            label()
        }
    }

    /// Re-runs the last search in the new store or for the new device type.
    private func refreshAfterFilterChange() {
        if lastQuery != nil, !searchKey.isEmpty {
            search()
        } else {
            searchResult = []
        }
    }

    static func flag(_ regionCode: String) -> String {
        regionCode.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127_397 + $0.value) }
            .map(String.init)
            .joined()
    }

    static func regionName(_ regionCode: String) -> String {
        Locale.current.localizedString(forRegionCode: regionCode) ?? regionCode
    }

    // MARK: - Focus

    /// Focuses the search field if a focus request is pending (e.g. after the
    /// ⌘F menu command on macOS), then clears the request.
    private func consumePendingFocus() {
        guard searchFocus.pending else { return }
        searchFocus.pending = false
        // Defer so the search field exists when focus is assigned, whether the
        // view was already visible or is appearing for the first time.
        DispatchQueue.main.async { searchKeyFocused = true }
    }

    // MARK: - Recent searches

    private var recentSearches: [String] {
        recentSearchesRaw.split(separator: "\n").map(String.init)
    }

    /// Moves `term` to the front of the recent searches, dropping duplicates.
    private func rememberSearch(_ term: String) {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        var terms = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        terms.insert(term, at: 0)
        recentSearchesRaw = terms.prefix(recentSearchLimit).joined(separator: "\n")
    }

    private func forget(_ terms: [String]) {
        recentSearchesRaw = recentSearches.filter { !terms.contains($0) }.joined(separator: "\n")
    }

    // MARK: - Searching

    func search() {
        let term = searchKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searchKeyFocused = false
        searching = true
        searchError = nil
        logger.info("search: term=\(term) region=\(searchRegion) type=\(searchType.rawValue)")
        let entityType = searchType
        let region = searchRegion
        Task {
            do {
                var result = try await ApplePackage.Searcher.search(
                    term: term,
                    countryCode: region,
                    limit: 32,
                    entityType: entityType,
                )
                if let app = try? await ApplePackage.Lookup.lookup(
                    bundleID: term,
                    countryCode: region,
                    entityType: entityType,
                ) {
                    result.insert(app, at: 0)
                }
                logger.info("search completed: \(result.count) results for term=\(term)")
                await MainActor.run {
                    searching = false
                    searchResult = result.map { AppStore.AppPackage(software: $0, entityType: entityType) }
                    searchError = nil
                    lastQuery = term
                    rememberSearch(term)
                }
            } catch {
                logger.error("search failed: term=\(term) error=\(error.localizedDescription)")
                await MainActor.run {
                    searching = false
                    searchResult = []
                    lastQuery = term
                    searchError = String(localized: "Search failed. Check the network and try again.")
                        + "\n" + String(localized: "Details: \(error.localizedDescription)")
                }
            }
        }
    }
}

struct ProductDestination: Hashable {
    let archive: AppStore.AppPackage
    let region: String
}

/// Pull the list down past its top and let go to start typing, like the search
/// on the iOS Home Screen. A light tap marks the point where releasing will
/// focus the field; pushing back above it before letting go cancels. Focus is
/// set on release, not mid-drag, so the keyboard does not jump in under the
/// finger. iOS 18 and later (scroll geometry and phase callbacks).
private struct PullDownToSearch: ViewModifier {
    var focused: FocusState<Bool>.Binding
    @State private var armed = false
    private let threshold: CGFloat = 64

    func body(content: Content) -> some View {
        #if os(iOS)
            if #available(iOS 18.0, *) {
                content
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top < -threshold
                    } action: { _, pulledFarEnough in
                        armed = pulledFarEnough
                    }
                    .onScrollPhaseChange { oldPhase, newPhase in
                        guard oldPhase == .interacting, newPhase != .interacting else { return }
                        if armed {
                            focused.wrappedValue = true
                        }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: armed) { wasArmed, isArmed in
                        !wasArmed && isArmed
                    }
            } else {
                content
            }
        #else
            content
        #endif
    }
}

/// Binds the search field's focus where SwiftUI supports it (iOS 18+, macOS 15).
private struct SearchFieldFocusBinding: ViewModifier {
    var focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        #if os(iOS)
            if #available(iOS 18.0, *) {
                content.searchFocused(focused)
            } else {
                content
            }
        #else
            content.searchFocused(focused)
        #endif
    }
}

#if DEBUG
    private typealias AppPackages = [AppStore.AppPackage]
    extension AppPackages: @retroactive RawRepresentable {
        public init?(rawValue: String) {
            guard
                let data = rawValue.data(using: .utf8),
                let decoded = try? JSONDecoder().decode([AppStore.AppPackage].self, from: data)
            else { return nil }

            self = decoded
        }

        public var rawValue: String {
            guard let data = try? JSONEncoder().encode(self),
                  let rawValue = String(data: data, encoding: .utf8)
            else { return "" }

            return rawValue
        }
    }
#endif

extension ApplePackage.EntityType {
    var iconName: String {
        switch self {
        case .iPhone:
            "iphone"
        case .iPad:
            "ipad"
        case .appleTV:
            "appletv"
        }
    }

    var displayName: String {
        switch self {
        case .iPhone:
            "iPhone"
        case .iPad:
            "iPad"
        case .appleTV:
            "Apple TV"
        }
    }
}
