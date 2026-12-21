//
//  FileListView.swift
//  AppStorm
//
//  Created by 秋星桥 on 2024/7/19.
//

import SwiftUI
import ZIPFoundation

struct FileListView: View {
    let packageURL: URL
    private let directory: String

    @State private var contents: ArchiveContents?
    @State private var message = ""
    @State private var searchText = ""

    init(packageURL: URL, directory: String = "/", contents: ArchiveContents? = nil) {
        self.packageURL = packageURL
        self.directory = directory
        _contents = State(initialValue: contents)
    }

    var body: some View {
        let items = contents?.items(in: directory, matching: searchText) ?? []
        Form {
            Section {
                ForEach(items) { item in
                    switch item.kind {
                    case .directory:
                        NavigationLink(item.name) {
                            FileListView(packageURL: packageURL, directory: item.path, contents: contents)
                        }
                    case .file:
                        NavigationLink(item.name) {
                            FileAnalysisView(packageURL: packageURL, relativePath: item.path)
                        }
                    case .symlink:
                        Label(item.name, systemImage: "link")
                    }
                }
                .font(.system(.footnote, design: .monospaced))
            } header: {
                Text("Content - \(directory)")
            } footer: {
                if !message.isEmpty {
                    Text(message)
                        .foregroundStyle(.red)
                } else if contents == nil {
                    ProgressView()
                } else {
                    Text("\(items.count) items")
                }
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always))
        #else
            .searchable(text: $searchText)
        #endif
            .task {
                guard contents == nil else { return }
                message = ""
                do {
                    contents = try await Self.loadContents(at: packageURL)
                } catch {
                    message = error.localizedDescription
                }
            }
            .navigationTitle("Contents")
    }

    private nonisolated static func loadContents(at url: URL) async throws -> ArchiveContents {
        let archive = try Archive(url: url, accessMode: .read)
        var contents = ArchiveContents()
        for entry in archive {
            try Task.checkCancellation()
            switch entry.type {
            case .directory: contents.insert(path: entry.path, kind: .directory)
            case .file: contents.insert(path: entry.path, kind: .file)
            case .symlink: contents.insert(path: entry.path, kind: .symlink)
            }
        }
        return contents
    }
}
