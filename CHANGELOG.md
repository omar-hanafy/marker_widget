# Changelog

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [4.1.0] - 2026-11-29

### Added

- `MarkerIconRenderer(useMaterialUi: true)` renders with a transparent
  standalone Material surface and uses the source `material_ui` theme's
  default text style. Reuse the renderer across marker renders. Existing
  renderers continue to use Flutter SDK Material.

## [4.0.0] - 2026-10-11

### Breaking

- Raise the minimum supported versions to Flutter 3.47.7, Dart 3.13.5, and
  `google_maps_flutter 2.18.2`. Upgrade the SDK and dependency constraints;
  existing marker construction APIs are unchanged.
- Declared image dependencies now resolve with no locale, matching the
  detached widget tree. Custom locale-sensitive providers should carry their
  locale in the provider's own cache key instead of reading the source context
  locale from `ImageConfiguration`.

### Changed

- The Android example uses Flutter 3.47's supported Gradle 9.3.1, Android
  Gradle Plugin 9.1.0, and Kotlin 2.4.0 toolchain with built-in Kotlin and Java 17.

### Fixed

- Preloaded image cache keys now match the image widget's lookup for localized
  source contexts and contextless renders using the root asset bundle, avoiding
  a second decode and blank marker captures.
- Cache invalidation from a `prepare` callback now prevents that in-flight
  render from repopulating the cache.
- The example now targets iOS 15 and uses Flutter's current UIScene lifecycle.

## [3.1.0] - 2026-07-21

Hardening release driven by two independent external reviews of 3.0.0. Three
silent-failure behaviors were corrected; consult the behavior notes below if a
marker widget relied on them.

### Added

- `MarkerRenderException` and `MarkerRenderPhase`: a marker widget that throws
  during build, layout, or paint now fails the render with the phase and the
  original `FlutterErrorDetails`, instead of being captured (and cached) as a
  red-and-grey `ErrorWidget` bitmap. Flutter reports those errors instead of
  rethrowing, so previously they were invisible to the caller.
- `MarkerIconRenderer.imageLoadTimeout` (default 30 seconds): a declared image
  dependency that neither decodes nor fails within the window fails the render
  with `MarkerImageLoadException` (cause: `TimeoutException`) and releases its
  image permit. Previously one stalled provider could block every later
  image-backed render forever. Set to null to restore indefinite waiting.
- A "Migrating from 2.x" README section with the complete 2.x-to-3.x rename
  map; the 3.0.0 notes below were amended with the same information.

### Changed

- The detached render tree no longer mounts a `Localizations` widget. In
  current Flutter, every mounted `Localizations` state reports its locale
  engine-wide through `PlatformDispatcher.setApplicationLocale`, so a
  (possibly queued and stale) marker render could overwrite the application
  locale the running app last reported. The captured context locale still
  configures image-provider resolution, and directionality is still captured.
  Behavior note: `Localizations.of` / `Localizations.maybeLocaleOf` inside a
  marker widget now resolve to nothing; pass resolved localized strings into
  the widget and set `Text.locale` explicitly where glyph selection depends
  on it.
- `MarkerIcon.toBitmapGlyph` and `MarkerIcon.toPinConfig` memoize their
  wrappers exactly like `toMapBitmap`: repeated calls with equal arguments on
  the same icon return the identical `BitmapGlyph` / `PinConfig` instance.
  Upstream `PinConfig` and `BitmapGlyph` have no value equality, so advanced
  pin markers rebuilt from a reused icon previously always compared unequal
  and pushed redundant platform updates.
- The widget extensions validate `MapBitmapOptions` (and `toMarker` its
  classic-marker base) before preparation, image decoding, or rendering
  starts, so guaranteed-to-fail calls no longer pay for a full render, run
  `prepare` side effects, or populate the cache first.
- The off-screen tree is unmounted immediately after capture, before PNG
  encoding: `State.dispose` and render-object teardown run earlier, and a
  teardown failure is reported through `FlutterError.reportError` instead of
  masking the primary render error.
- Image-dependency readiness is documented precisely as the first decoded
  frame: complete for static content, unspecified for animated GIF/WebP
  providers, which are outside the deterministic contract.

## [3.0.0] - 2026-07-21

Production rebuild of the widget-to-marker pipeline. The public package and its
agent plugin expose the focused v3 model.

### Breaking

- Renamed and replaced 2.x APIs (each compile error maps directly):
  `WidgetBitmapRenderOptions` is now `MarkerRenderOptions`, the top-level
  `defaultMarkerIconRenderer` is now `MarkerIconRenderer.shared`,
  `buildMarkerCacheKey(...)` is now `MarkerCacheKey(...)`, and
  `buildClusterCacheKey(...)` is now `MarkerCacheKey.cluster(count: ...)`.
  The `waitForImages`/delay knobs were removed in favor of
  `MarkerRenderOptions.imageDependencies`.
- `Equatable` was removed from the API surface (and the dependency dropped);
  the options classes implement `==`/`hashCode` directly and no longer expose
  `props`.
- The `MapBitmap` base type is no longer re-exported: v3 imports only the
  supported `google_maps_flutter` facade, which does not export it. Package
  APIs return the concrete `BytesMapBitmap`, which remains re-exported.
- `maxConcurrentRenders` now defaults to 1; the `2.1.0-dev.1` prerelease
  documented a default of 3.
- The repo-distributed agent plugin ships current-API skills only; the
  guided v1-to-v2 migration skill (added in 2.0.1) was removed.
- Raised minimums: Dart `^3.12.0`, Flutter `>=3.44.0`, and
  `google_maps_flutter ^2.17.1`.
- `MarkerRenderOptions` is a non-const immutable value that defensively copies
  `imageDependencies`; `const MarkerRenderOptions.defaults()` represents the
  default configuration.
- `MapBitmapOptions`, `MarkerRenderOptions`, and `MarkerIcon` are final value
  classes, so their equality cannot ignore subclass state.
- `MarkerIcon.toMarker` and the widget `toMarker` extension throw
  `ArgumentError` when the base is an `AdvancedMarker`; advanced marker values
  go through `toAdvancedMarker` or `toAdvancedPinMarker`.
- Context capture installs only Flutter's synchronous framework localization
  delegate. The locale and directionality are preserved, while application
  localization resources must be passed into the self-contained marker widget.
- Dimensions and ratios are validated as positive and finite everywhere:
  NaN and infinity are rejected with descriptive `ArgumentError` /
  `StateError` instead of propagating to the platform.
- Contextless rendering in a multi-view app with no implicit view now throws
  a `StateError` asking for a `BuildContext`.

### Added

- `MarkerImageDependency`, `MarkerRenderOptions.imageDependencies`, and
  `MarkerImageLoadException` for deterministic provider decode readiness.
- `MarkerRenderOptions.prepare` for runtime font loading or asynchronous data
  that must complete before image resolution and capture.
- `MarkerCacheKey` and `MarkerCacheKey.cluster` structured cache keys.
- `MarkerIconRenderer.shared`, `maxConcurrentRenders`,
  `maxConcurrentImageLoads`, and `maxRasterPixels`.
- Re-exports of the Google Maps types used by the package API:
  `Marker`, `MarkerId`, `LatLng`, `LatLngBounds`, `InfoWindow`,
  `BitmapDescriptor`, `BytesMapBitmap`, `MapBitmapScaling`,
  `GroundOverlay`, and `GroundOverlayId`.
- A diagnostic `MarkerIcon.toString` containing size, pixel ratio, and byte
  count.

### Changed

- Cache identity now combines the cache key with the resolved logical size
  and pixel ratio, so one key can never return an icon rendered at another
  size or pixel ratio (sequentially or concurrently). `removeFromCache`
  removes every variant of a key, `isCached` matches any variant,
  `peekCache` returns the most recently used variant, and `cacheSize` counts
  each variant as one entry.
- `MarkerIcon.toMapBitmap` / `toBitmapDescriptor` return the identical
  `BytesMapBitmap` instance for repeated calls with equal options on the same
  icon. Rebuilt markers therefore stay equal to their previous versions and
  avoid redundant platform-side icon updates.
- Screen geometry no longer leaks into rendered markers: safe-area padding,
  keyboard insets, system gesture insets, and display features are zeroed in
  the render tree's `MediaQuery`, so a `SafeArea` inside a marker renders
  edge to edge. Accessibility values (text scaling, brightness, bold text)
  are still inherited.
- Image-backed jobs use a separate FIFO permit from dependency resolution
  through capture. This bounds retained decoded images without blocking
  image-free renders behind a stalled provider. Declared dependencies within
  one job still fail eagerly.
- Physical-pixel budgets use the exact independently rounded output width and
  height that Flutter rasterizes.
- The render environment is captured synchronously on a cache miss, so a
  queued render keeps the call-time theme, locale, directionality, media
  settings, and asset bundle even if the source context later unmounts.
- Google Maps types are imported and re-exported through the supported
  `google_maps_flutter` facade. The package has no direct platform-interface
  dependency.
- The only runtime dependencies are Flutter and `google_maps_flutter`; value
  equality is implemented directly.

### Fixed

- The off-screen render tree is now fully unmounted after capture, so
  `State.dispose` runs for stateful marker widgets and resources they hold
  (timers, controllers, subscriptions) are released per render. All manually
  created render objects and the captured `ui.Image` are disposed even when a
  setup step or PNG encoding throws.
- `removeFromCache` no longer grows internal bookkeeping for every key it is
  ever called with; invalidation state now lives only while a render is in
  flight.
- `MapBitmapOptions.useRenderedPixelRatio` exclusivity is enforced at runtime,
  with identical behavior in debug and release builds.
- FIFO permits transfer directly to queued waiters without a late-arrival
  oversubscription window.
- Render options validate image configuration metadata before cache lookup or
  in-flight deduplication.

## [2.1.0-dev.1] - 2026-07-21

Hardening prerelease. All changes are backward compatible for correct usage;
several misuses that previously produced silently wrong output now throw.

### Fixed

- The off-screen render tree is now fully unmounted after capture, so
  `State.dispose` runs for stateful marker widgets and resources they hold
  (timers, controllers, subscriptions) are released per render. All manually
  created render objects and the captured `ui.Image` are disposed even when a
  setup step or PNG encoding throws.
- Cache identity now combines the cache key with the resolved logical size and
  pixel ratio. Reusing one `cacheKey` at a different size or pixel ratio
  (sequentially or concurrently) renders a fresh icon instead of returning the
  previously cached, wrongly sized one.
- Screen geometry no longer leaks into rendered markers: safe-area padding,
  keyboard insets, system gesture insets, and display features are zeroed in
  the render tree's `MediaQuery`, so a `SafeArea` inside a marker renders edge
  to edge. Accessibility values (text scaling, brightness, bold text) are
  still inherited.
- `removeFromCache` no longer grows internal bookkeeping for every key it is
  ever called with; invalidation state now lives only while a render is in
  flight.

### Added

- `MarkerIconRenderer.maxConcurrentRenders` (default 3): a FIFO gate on how
  many off-screen render trees exist at once, bounding transient memory during
  batch rendering. Set to null to disable.
- `MarkerIconRenderer.maxRasterPixels` (default 4194304, one 2048 x 2048
  physical bitmap): renders whose physical pixel count exceeds the budget
  throw `ArgumentError` instead of allocating enormous bitmaps. Set to null to
  disable.
- Re-exports of the remaining Google Maps types used by the package API:
  `Marker`, `MarkerId`, `LatLng`, `LatLngBounds`, `InfoWindow`,
  `BitmapDescriptor`, `MapBitmap`, `BytesMapBitmap`, `MapBitmapScaling`,
  `GroundOverlay`, and `GroundOverlayId`. The whole marker flow now works from
  the `marker_widget` import alone.

### Changed

- `MarkerIcon.toMapBitmap` / `toBitmapDescriptor` return the identical
  `BytesMapBitmap` instance for repeated calls with equal options on the same
  icon. Rebuilt markers therefore stay equal to their previous versions and
  google_maps_flutter no longer pushes redundant platform-side icon updates
  for unchanged markers.
- Dimensions and ratios are validated as positive and finite everywhere:
  NaN and infinity are rejected with descriptive `ArgumentError` /
  `StateError` instead of propagating to the platform.
- `MarkerIconRenderer` constructor configuration is validated at runtime with
  `ArgumentError` (previously a debug-only assert covered `maxCacheEntries`
  only).
- `MarkerIcon.toMarker` and the widget `toMarker` extension throw
  `ArgumentError` when the base is an `AdvancedMarker`, which would otherwise
  silently flow through the classic marker pipeline; use `toAdvancedMarker` or
  `toAdvancedPinMarker`.
- Contextless rendering in a multi-view app with no implicit view now throws a
  `StateError` asking for a `BuildContext` instead of picking an arbitrary
  `FlutterView`.
- `removeFromCache` removes every size/pixel-ratio variant of the key,
  `isCached` matches any variant, `peekCache` returns the most recently used
  variant, and `cacheSize` counts each variant as one entry.

## [2.0.1] - 2026-07-18

### Added

- AI coding-assistant support, installable from the GitHub repository for both
  Claude Code and OpenAI Codex (`plugins/marker-widget` plus repo marketplace
  catalogs). Includes four package-specific skills (integration and sizing,
  caching and performance tuning, symptom-based troubleshooting, and a guided
  v1-to-v2 migration), a read-only marker_widget reviewer agent for Claude
  Code, shared API references, and an evaluation suite. See "AI coding-assistant
  support" in the README. The plugin tree is excluded from the pub.dev archive;
  the Dart package itself is unchanged.
- Repository maintainer guidance (`AGENTS.md`, imported by `CLAUDE.md`) and a
  structural validator (`tool/validate_agent_plugin.dart`) wired into CI.

### Changed

- `dart pub publish` archive no longer contains leftover empty `lib/src/`
  directories.
- The pub.dev publish workflow now runs exclusively on release tags
  (`workflow_dispatch` trigger removed).

No runtime, API, or dependency changes.

## [2.0.0] - 2026-03-08

### Breaking

- Removed `MarkerIconScalingMode`.
- Replaced the old flat scaling parameters with:
  - `WidgetBitmapRenderOptions` for off-screen rendering
  - `MapBitmapOptions` for map bitmap output
- Updated `MarkerIconRenderer.render()` to accept `WidgetBitmapRenderOptions`.
- Renamed `Widget.toMarkerBitmap()` to `Widget.toBitmapDescriptor()`.
- Removed the top-level `widgetTo*` helpers in favor of widget extensions with
  optional named `context`.
- Removed `MarkerBuildOptions` and `AdvancedMarkerBuildOptions`. Marker builder
  APIs now accept real upstream `Marker` and `AdvancedMarker` objects.
- Updated widget extensions to use optional named `context`, `renderOptions`,
  and `bitmapOptions`.
- Replaced `MapBitmapOptions.renderedDpr()` with
  `MapBitmapOptions.pixelPerfect()`.
- Raised the minimum supported SDK versions to Flutter 3.41.4 and Dart 3.10.

### Added

- `MapBitmapOptions` and `WidgetBitmapRenderOptions` value objects.
- `MapBitmapOptions.pixelPerfect()` for pixel-perfect display using the
  rendered widget DPR.
- `MarkerIcon.toGroundOverlayBitmap()`.
- `MarkerIcon.toBitmapGlyph()`.
- `MarkerIcon.toPinConfig()`.
- `MarkerIcon.toMarker()` and `MarkerIcon.toAdvancedMarker()`.
- `MarkerIcon.toAdvancedPinMarker()` for one-call widget-to-pin-marker flow.
- Widget extension helpers:
  - `toGroundOverlayBitmap()`
  - `toBitmapGlyph()`
  - `toPinConfig()`
  - `toMarker()`
  - `toAdvancedMarker()`
  - `toAdvancedPinMarker()`
- `buildClusterCacheKey()`.
- `buildMarkerCacheKey(extra: ...)` for additional visual-state cache inputs.
- `defaultMarkerIconRenderer` exposed for cache inspection, clearing, and
  prewarming.
- `Equatable` on all value objects for structural equality.
- Curated re-exports for advanced marker types that are missing from
  `google_maps_flutter`.

### Changed

- `MapBitmapScaling.none` is now supported through raw bitmap conversion.
- `toGroundOverlayBitmap()` is a discoverability alias for the raw
  `MapBitmapScaling.none` path.
- Renderer context capture now includes `Localizations` and
  `DefaultAssetBundle`, not just themes and `MediaQuery`.
- Cache invalidation now blocks stale in-flight renders from repopulating cache
  after `clearCache()` or `removeFromCache()`.
- README and example app now demonstrate base `Marker` / `AdvancedMarker`
  inputs, advanced marker pins, and ground overlays.

## [1.1.0] - 2025-12-04

### Added

- **`MarkerIcon.toMapBitmap()`**: Returns `BytesMapBitmap` directly for users who need the concrete type for storage or interoperability.
- **`MarkerIcon.sizeInBytes`**: Getter for memory tracking.
- **Memory-based cache eviction**: New `maxCacheBytes` parameter (default 50 MB) on `MarkerIconRenderer` to prevent unbounded memory growth.
- **Concurrent render deduplication**: Multiple simultaneous calls with the same `cacheKey` now share a single render operation instead of duplicating work.
- **Cache introspection**:
  - `MarkerIconRenderer.cacheSize` - current entry count.
  - `MarkerIconRenderer.cacheSizeInBytes` - current memory usage.
  - `MarkerIconRenderer.isCached(key)` - check if a key exists.
  - `MarkerIconRenderer.peekCache(key)` - get without LRU bump.
- **New extension methods on `Widget`**:
  - `toMapBitmap()` - returns `BytesMapBitmap` directly.
  - `toMarkerIcon()` - returns `MarkerIcon` for storage and later conversion.
- **New standalone functions**:
  - `widgetToMapBitmap()` - convenience without `BuildContext`, returns `BytesMapBitmap`.
  - `widgetToMarkerIcon()` - convenience without `BuildContext`, returns `MarkerIcon`.
- **`@immutable` annotation** on `MarkerIcon` for correctness.
- **Enhanced documentation**: Added "Render Once, Reuse Everywhere" pattern examples in README and class docs.

### Changed

- **`MapBitmapScaling.none` validation**: Now throws `StateError` for both scaling modes (not just `imagePixelRatio`). This was already invalid at the platform level; the error message is now clearer and fails earlier.
- Improved code style: explicit type annotations throughout for better readability.
- Updated README with performance tips, memory management guidance, and static vs dynamic marker strategies.

## [1.0.0] - 2025-11-24

### Added

- Initial release of **marker_widget**.
- Off-screen renderer that converts any `Widget` into PNG bytes using:
  - `RenderView` + `ViewConfiguration` with logical & physical constraints.
  - `RepaintBoundary` and explicit `PipelineOwner` / `BuildOwner` lifecycle.
- `MarkerIcon` value object that encapsulates:
  - PNG bytes.
  - Logical size.
  - Device pixel ratio.
  - Conversion to `BitmapDescriptor.bytes` with `MapBitmapScaling`.
- `MarkerIconRenderer`:
  - Configurable default logical size.
  - Optional LRU-based in-memory cache with size limit.
  - Optional image-aware second pass via `waitForImages`.
- `MarkerIconScalingMode`:
  - `logicalSize` mode (stable logical size, default).
  - `imagePixelRatio` mode (pixel-perfect using `imagePixelRatio`).
- `WidgetMarkerExtension.toMarkerBitmap`:
  - Convert any widget into a `BitmapDescriptor` using the default (or injected) renderer.
  - Supports `waitForImages`, custom pixel ratio, bitmap scaling, and scaling mode.
- Top-level `widgetToMarkerBitmap` helper for use without a `BuildContext`.
- `buildMarkerCacheKey` helper for theme/locale/size-aware marker caching.
- Example app demonstrating:
  - Basic usage with a custom card-like marker.
  - Toggling between logical-size and image-pixel-ratio scaling modes.
