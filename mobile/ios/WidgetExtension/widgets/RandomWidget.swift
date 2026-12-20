import AppIntents
import SwiftUI
import WidgetKit

extension Album: @unchecked Sendable, AppEntity, Identifiable {

  struct AlbumQuery: EntityQuery {
    func entities(for identifiers: [Album.ID]) async throws -> [Album] {
      return await suggestedEntities().filter {
        identifiers.contains($0.id)
      }
    }

    func suggestedEntities() async -> [Album] {
      let albums = (try? await AlbumCache.shared.getAlbums()) ?? []

      let options =
        [
          NONE,
          FAVORITES,
        ] + albums

      return options
    }
  }

  static var defaultQuery = AlbumQuery()
  static var typeDisplayRepresentation = TypeDisplayRepresentation(
    name: "Album"
  )

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(albumName)")
  }
}

struct RandomConfigurationAppIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource { "Select Album" }
  static var description: IntentDescription {
    "Choose an album to show images from"
  }

  @Parameter(title: "Album")
  var album: Album?

  @Parameter(title: "Show Album Name", default: false)
  var showAlbumName: Bool

  @Parameter(title: "Always Display in Full Color", default: false)
  var forceFullColor: Bool
}

struct ImmichRandomProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> ImageEntry {
    ImageEntry(date: Date())
  }

  func snapshot(
    for configuration: RandomConfigurationAppIntent,
    in context: Context
  ) async
    -> ImageEntry
  {
    let cacheKey = "random_none_\(context.family.rawValue)"

    guard let api = try? await ImmichAPI() else {
      return ImageEntry.handleError(for: cacheKey, error: .noLogin).entries
        .first!
    }

    guard
      let randomImage = try? await api.fetchSearchResults(
        with: Album.NONE.filter
      ).first,
      let entry = try? await ImageEntry.build(
        api: api,
        asset: randomImage,
        dateOffset: 0,
        forceFullColor: configuration.forceFullColor
      )
    else {
      return ImageEntry.handleError(for: cacheKey).entries.first!
    }

    return entry
  }

  func timeline(
    for configuration: RandomConfigurationAppIntent,
    in context: Context
  ) async
    -> Timeline<ImageEntry>
  {
    var entries: [ImageEntry] = []
    let now = Date()

    let album = configuration.album ?? Album.NONE
    let albumName = album.isVirtual ? nil : album.albumName

    let cacheKey = "random_\(album.id)_\(context.family.rawValue)"

    guard let api = try? await ImmichAPI() else {
      return ImageEntry.handleError(for: cacheKey, error: .noLogin)
    }

    do {
      let targetSize = CGSize(width: context.displaySize.width * UIScreen.main.scale, height: context.displaySize.height * UIScreen.main.scale)
      let search = try await generateRandomEntries(
        api: api,
        now: now,
        count: 12,
        filter: album.filter,
        subtitle: configuration.showAlbumName ? albumName : nil,
        forceFullColor: configuration.forceFullColor,
        targetSize: targetSize
      )

      if search.count == 0 {
        return ImageEntry.handleError(for: cacheKey, error: .noAssetsAvailable)
      }

      entries.append(contentsOf: search)
    } catch {
      return ImageEntry.handleError(for: cacheKey)
    }

    try? entries.last!.cache(for: cacheKey)

    return Timeline(entries: entries, policy: .atEnd)
  }
}

struct ImmichRandomWidget: Widget {
  let kind: String = "com.immich.widget.random"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind,
      intent: RandomConfigurationAppIntent.self,
      provider: ImmichRandomProvider()
    ) { entry in
      ImmichWidgetView(entry: entry)
        .containerBackground(.regularMaterial, for: .widget)
    }
    .contentMarginsDisabled()

    .configurationDisplayName("Random")
    .description("View a random image from your library or a specific album.")
  }
}
