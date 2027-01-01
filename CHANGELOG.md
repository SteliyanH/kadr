# Changelog

All notable changes to Kadr will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/), and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- **An overlay no longer brightens the whole video.** Exporting with any text, image or
  sticker overlay, or a watermark, lightened every frame: a mid grey of 139 came out as
  156. The video now looks the same with overlays as without. Overlays themselves come
  out slightly less bright than before, matching the same image used as a clip.
- **Effects and overlays work together.** A video with an overlay and a filter, an
  effect, a blend mode or anything else drawn by kadr's compositor could export as a
  solid white frame with only the overlay visible.
- **Stills keep their colours in small videos.** Below a certain size, 480×480 for one,
  colours in an `ImageClip` shifted slightly: a red of (209, 59, 59) came out as
  (192, 50, 60). The movies kadr encodes from stills now say how their colours are to
  be read. The same goes for a `RenderableClip` exported with a set bitrate.
- **Exports with overlays work in the iOS Simulator**, from iOS 27.0. They threw,
  because Core Animation crashed there on the video's frames; it no longer gets them.
  Older Simulators still throw, and `Video.diagnose()` still says so.
- **A trimmed clip played backwards is the right part of the file.** The trim was counted
  from the file's end: `trimmed(to: 0...3).reversed()` on a ten-second clip played seconds
  10 to 7. It plays 3 to 0. Only that part is processed now, so it's quicker too, and
  frames keep their own length when the source's frame rate varies.
- **A slide keeps a wide clip inside the frame.** When a clip was cut off at the sides to
  fill the frame, the cut-off part slid into view over the next clip, and could hide it
  for most of the transition.
- **A `Track`'s effects and opacity always work in the same order**: the effects first, then
  the Track is faded as a whole. Without a transition in the Track its clips were faded
  before the effects drew on them, so adding one changed how the Track looked.
- **A custom transition or Track effect gets the right frame.** In a Track placed in a
  region, an `EffectTransition`'s two images didn't start at the origin, so one that
  measured from there, as the `Wipe` in the documentation does, drew in the wrong place. In
  a cropped video with more than one track, transitions and the effects of a Track with
  transitions got the frame before the crop instead of the one that's exported.

## [1.6.1] - 2026-12-28

### Fixed

- **`.vignette()` darkens the edges of the frame instead of blacking it out.** At its
  default intensity it left the whole frame black except near one corner, because
  its radius was read as 1.5 pixels. It's now centred on the frame and scales with
  it. Clips saved with a vignette will look different, and as intended.
- **`.gaussianBlur()` no longer fades out the edges of the frame.** The blur mixed the
  edge pixels with the empty space beyond them, which showed as a dark border.

## [1.6.0] - 2026-12-26

### Added

- **Speed-ramp presets**: `.speed(.hero(at:))` slows into a held slow-motion
  moment and back; `.bullet(at:)` does the same from fast; `.montage(over:beats:)`
  alternates fast and slow stretches; `.flashIn()` starts fast and settles;
  `.flashOut(from:)` speeds up at the end. Each is an ordinary `Speed.curved`
  curve, timed in seconds into the trimmed clip.
- **`ImageClip.kenBurns(_:timing:)` and `KenBurns`**: a slow push in, pull back or
  drift across a still, timed to the clip's duration. `.zoomIn(by:)`,
  `.zoomOut(by:)`, `.drift(_:by:)`, or a move between two `Transform`s of your own.
- **`VideoClip.freeze(at:for:)`**: holds the frame at a time in the clip still for
  a while, then plays on. The clip gets longer by the hold and its audio is silent
  during it; a time past the end holds the last frame. The time counts the clip as
  it plays, after trim and speed. `freezeFrames` lists a clip's holds and
  `freezeFrames(_:)` replaces them.
- **`Slideshow`**: `Slideshow(images, every: 3)` in a `Video` builder stands for one
  `ImageClip` per image. `.transition(_:)` places a transition between each pair
  (an overlapping one lengthens the images, so they still change every interval),
  `.kenBurns(by:)` alternates a push in and a pull back, and `.background(_:)`
  fills the frame behind images that don't. The "Building a Slideshow" article
  uses it.
- **Shape masks**: `VideoClip.mask(.circle)` and `ImageClip.mask(_:feather:)` cut a
  clip to a `MaskShape`: `.circle`, `.ellipse`, `.rectangle` or
  `.roundedRectangle(cornerRadius:)`, with an optional soft edge. The shape fits
  the part of the clip that's on screen, before its transform. It's a
  `ShapeMaskEffect`, which is `Codable`, so a saved project keeps it.
- **Blend modes**: `.blendMode(_:)` on `VideoClip`, `ImageClip` and `Track` mixes a
  layer with the ones below it: screen, multiply, overlay, soft and hard light,
  darken, lighten, dodge, burn, difference, exclusion, hue, saturation, colour,
  luminosity and add. `Clip.blendMode` reads it. kadr's compositor does the
  blending; a video's own `MultiInputCompositor` replaces it.

- **Regions**: `.placed(in:)` on `VideoClip`, `ImageClip` and `Track` puts a clip
  in a `Region` of the frame, in fractions from the top left (`.leftHalf`,
  `.rightHalf`, `.topHalf`, `.bottomHalf`, or any rectangle, with `inset(by:)`
  for a margin). The clip fills the region, centred, and is cut off at its edges;
  its transform and its effects work inside the region. `Clip.region` reads it.
- **`Split` and `Grid`**: `Split(.horizontal) { a; b }` plays clips side by side
  (`.vertical` stacks them) and `Grid(columns: 2) { … }` in rows, each in its own
  region, with `.spacing(_:)` between them and `.sizes(_:)` for a split's shares.
  Like `Slideshow`, they're spliced into the builder: a `Track` per pane.
- **Fitting**: `.fit(background:)` on `VideoClip`, `ImageClip` and `Track` fits a
  clip into its frame or region instead of filling it, so all of it shows, with a
  `FitBackground` in the bars: `.clear`, `.color(_:)`, or `.blur(radius:)`, the
  clip itself scaled up and blurred. `.fill()` undoes it; `Clip.fitBackground`
  reads it. An effect on a fitted clip sees the picture as its frame.

- **SwiftUI views in the video**: `ViewClip(duration:) { context in … }` is a clip
  drawn by a SwiftUI view once per frame, and `ViewOverlay { context in … }` an
  overlay. The `ViewContext` holds the time, the progress, the frame number and
  the size, so the view animates by time: a chart that grows, a counter that
  ticks. A ViewClip is laid out at the frame's size, or its region's, at a scale
  of 1; it chains, layers, transforms and takes transitions like any clip.
  Colours come out as SwiftUI draws them.
- **Transparent export**: `Video.transparentBackground()` exports HEVC with alpha
  in a `.mov`, so what no clip covers stays see-through: titles, lower thirds and
  stickers to lay over other footage. Gaps, transitions, a region's surroundings
  and a transparent image in an `ImageClip` stay clear. Overlays drawn by Core
  Animation make the frame opaque, so a transparent export refuses them; use a
  `ViewOverlay`.
- **More export formats**: `exportAudio(to:)` writes only the sound, mixed, as an
  `.m4a`. `exportAnimatedImage(to:format:frameRate:loopCount:)` writes a GIF or an
  animated PNG. `exportFrames(to:format:frameRate:)` writes one PNG, JPEG or HEIC
  per frame. GIFs and frames come from a regular export, so overlays, captions and
  effects are in them.

### Changed

- `ImageClip`'s properties are now `public internal(set) var` instead of
  `public let`, like `VideoClip`'s. Reading them is unchanged.
- `Track`'s properties are now `public internal(set) var` too.
- An effect or compositor on a clip placed in a region gets the region's size as
  its context's `renderSize`.
- An `ImageClip` placed in a region or fitted is encoded at its own shape, sized
  for the region, rather than cropped to the video's frame first, so it behaves
  like a video of that shape. Other image clips are encoded as before.

### Fixed

- A dissolve dipped to about three quarters of its brightness halfway through,
  on every route: both clips' opacity ramped, so neither was opaque at the
  midpoint. The incoming clip now stays opaque under the outgoing one as it
  fades, and a Track's dissolve is a linear mix of its two clips. Every dissolve
  looks brighter in the middle than before.
- A clip with a speed curve placed after a transition failed to export with
  "The video could not be composed" (-11841). AVFoundation rounds each scaled
  segment of the curve, so the clip could end a tick later than kadr placed it;
  its length is now read back from the composition.
- A `RenderableClip` whose frames change over time exported its first frame
  throughout. Its placeholder video holds one frame, and AVFoundation reused the
  frame kadr's compositor drew for as long as the source frames stayed the same.
  kadr's instruction now says its frames change (`containsTweening`), so the
  compositor draws every frame.
- Reversing, measuring loudness and loading a waveform could hang when several
  ran at once. Their blocking reads ran on Swift's cooperative pool, one thread
  per core, and once every thread was waiting on a decoder nothing else could
  run. They now run on threads of their own.
- `.reversed()` no longer holds the whole clip in memory: it decodes a second at a
  time from the end. Ten seconds of 1080p used to take about 2.4 GB.
- Export now asks for the whole composition. Left to choose, the export session
  sometimes stopped at the last frame read from a file, so under load a freeze
  at the end of a video came out cut short or missing.

## [1.5.0] - 2026-12-10

### Added

- **`VideoEffect`**: code that changes a clip's frames, run per frame in the
  compositor. Attach one with `.effect(_:)` on `VideoClip`, `ImageClip` or
  `TitleSequence`, or on a `Track` (its clips composited) or the `Video` (every
  clip composited, before overlays, on an opaque frame: black where no clip is
  drawn, and whole through a dissolve). An effect is prepared once, asynchronously, for each clip it's
  on (`prepare(for:in:)` gets the clip's ID, length and source), and returns a
  `VideoEffectRenderer` that draws each frame. A stateless effect is its own
  renderer. A new article, "Video Effects", covers it.
- **`TransitionEffect` and `EffectTransition`**: a transition drawn by your own
  code, from the outgoing and incoming frames and how far through it is. Put an
  `EffectTransition` between two clips; it's placed and timed like a dissolve.
  `Transition` stays as it is.
- **`RenderableClip`**: a clip whose frames come from code, prepared once and
  drawn per frame by a `ClipFrameSource`. It's placed like any clip and takes
  transforms, start times, Tracks and transitions.
- **`diagnose()` reports `unsupportedClip`**: a clip type kadr can't render.
- **`OverlayRenderable`**: an overlay drawn per frame by code, placed like any
  overlay. It's drawn in the compositor, so it shows in previews, works with a
  bitrate, and exports on the iOS Simulator. Until 1.6 it's drawn below the
  built-in overlays.
- **`diagnose()` reports `unsupportedOverlay`**, and no longer reports
  `overlaysOnSimulator` for renderable overlays alone.
- **Loudness, from kadr-audio**: `Loudness.measure(url:)`, `Loudness.integrated`,
  `Loudness.gain`, `LoudnessMeasurement`, `AudioTrack.normalized(from:to:)` and
  `AudioFile.inspect`, with the same API. Two things changed on the way. The
  K-weighting filters are designed for the signal's sample rate: kadr-audio
  reused the 48 kHz coefficients, which read a 1 kHz tone 0.21 dB loud at
  44.1 kHz, outside EBU Tech 3341's ±0.1 dB. And `measure(url:)` streams the
  file, keeping about 5 kB a minute instead of every sample. Checked against
  EBU Tech 3341's conformance signals at 48 and 44.1 kHz. kadr-audio 0.8 keeps
  its names as deprecated aliases for these.
- **Effect identity**: `EffectTypeID` and `IdentifiedEffect`, an effect that can
  be saved because it names its type and is `Codable`.
- **`CropEffect` and `MaskEffect`**: `VideoClip.crop(at:size:anchor:)` and
  `mask(_:)` now add these public, readable effects to the clip's `effects`,
  where they used to add anonymous compositors to `compositors`. So a crop can
  be saved with a project.
- `Position`, `Size` and `Anchor` are `Codable`.

### Changed

- **An overlay kadr can't draw throws** `KadrError.unsupportedFormat`, instead
  of being drawn as nothing.
- **A clip kadr can't render throws** `KadrError.unsupportedFormat` on export,
  preview and thumbnails, instead of being silently left out while still
  counting towards `Video.duration`.

- **Clip filters and compositors run per frame in kadr's compositor**, instead
  of being pre-rendered: a filtered clip no longer costs a re-encode of its
  whole source file, for preview and thumbnails as well as export. Exporting
  a filtered clip takes half the time it did. A chain with transitions and
  filters is drawn by the compositor too, transitions included.
- **A chain or `Track` with transitions, next to parallel clips, is drawn by
  the compositor** instead of being exported to a file of its own first and
  inserted as one clip. That saves an encode per such piece, and per laid-out
  clip in it. Transforms and Ken Burns in a chain with transitions no longer
  cost an encode each. The frames are the same: each clip sits on black, and
  the piece reaches a `Video` compositor as one image, as before. A `Track` that
  holds Tracks is still exported first. A run whose clips are all muted no
  longer ducks the background music, as on the other routes.
- **A `Video` compositor runs on every composition.** `Video.compositor(_:)`
  was ignored unless the composition had parallel tracks.
- **`diagnose()` no longer reports `filterPreRender` or `ignoredCompositor`**,
  because neither can happen any more. The kinds stay, so code that matches
  on them still compiles.
- **A clip `Compositor` gets the composition time and the size of the video's
  frame** in its `CompositorContext`, as its documentation says. The
  pre-render pass gave it the source time and the source's size.

### Fixed

- **A `UIImage` is drawn the way it's shown.** An `ImageClip`, image or
  sticker overlay, or image mask drew the image's stored pixels and ignored
  its `imageOrientation`, so a photo taken in portrait came out sideways.
- **An `ImageClip`'s movie lives as long as the composition.** It was deleted
  as soon as it was inserted, before the composition rendered; that worked
  only because the asset already had the file open.
- **The compositor's layer geometry is cached on its instruction.** The cache
  was keyed by the instruction's address and never emptied, so it grew, and a
  compositor that outlived one composition could read another's geometry at a
  reused address.

## [1.4.0] - 2026-12-03

### Added

- **`Video.diagnose()`** reports, before rendering, what will make the export
  differ from what the composition seems to ask for, each with a fix: a source
  with more frames a second than the preset (after speed), a variable frame
  rate, HDR converted to SDR, overlays on the iOS Simulator, a compositor the
  engine won't run because every clip is on one track, a source it can't read,
  and two notes: a crop from filling a frame of another shape, and the extra
  encode clip filters cost. It reads only metadata and never throws. Each
  `Diagnostic` has a stable `kind` and `severity`, a one-sentence `message`
  and `fix`, and the clip it concerns as a `ClipReference` (its `ClipID` and
  builder path). A new article, "Checking a Composition Before Export",
  covers it. Designed in RFC #232.

## [1.3.2] - 2026-12-02

### Fixed

- **An `ImageClip` keeps its shape.** It was stretched to the frame's shape,
  so a square or landscape photo in a vertical video came out squashed. It now
  fills the frame and its edges are cropped, as a `VideoClip`'s are.
- **`ImageClip.background(_:)` works.** It did nothing. An image with a
  background is now shown whole, centred on that colour, as its documentation
  says.
- **A video of one `ImageClip` keeps everything set on it.** The shortcut that
  encodes a lone image directly ignored its transform, opacity and start time,
  used only the first background track's file (without its volume, fades or
  ducking), and dropped captions. It's now taken only when none of those are
  set, from both `export(to:)` and `exporter(to:)`, so `.opacity(0)` on a
  lone image no longer exports it fully visible.

## [1.3.1] - 2026-12-01

### Fixed

- **A transition next to an untrimmed `VideoClip` no longer fails to export.**
  The Cookbook's crossfade recipe, two untrimmed clips and a dissolve, compiled
  and then threw "Transition placement requires both adjacent clips to have a
  known duration", because an untrimmed clip's length isn't known until its
  file is read. Export, preview and thumbnails now read it before placing the
  transition.
- **`Video.duration` and `Track.duration` are the length of the exported
  file.** They added each transition's duration, so a 2 s clip, a 0.5 s
  dissolve and a 2 s clip reported 4.5 s for a 3.5 s video. A dissolve or a
  slide now subtracts its overlap, a fade adds nothing, and a clip placed with
  `.at(time:)` extends the total only if it ends after the chain. Anything that
  sized a scrubber or a progress bar from `duration` was running past the end.

## [1.3.0] - 2026-11-27

### Added

- **`VideoClipMetadata.displaySize`**, the size a clip appears on screen.
  `resolution` is the stored size, and cameras store portrait video as
  landscape pixels plus a rotation, so a portrait iPhone clip reported
  `1920×1080`. `displaySize` applies the rotation and reports `1080×1920`.
  `resolution` is unchanged, and its documentation now says which size it is.

## [1.2.2] - 2026-11-25

### Changed

- **The package checkout is 31 MB smaller.** The SimpleEditor example bundled a
  31 MB sample video, which every app depending on kadr checked out. It now
  generates its demo video with `SampleMedia` on the first export. Git history
  still holds the old file, so the first clone is no smaller, but each
  checkout of 1.2.2 or later is.

### Fixed

- **A custom `MultiInputCompositor` gets its inputs as they appear on screen.**
  It used to get raw source frames: stored pixels at their stored size, with
  nothing from the layout applied. A portrait iPhone clip arrived sideways, a
  landscape clip in a vertical video sat at its own size in the bottom-left
  corner, and clip transforms, keyframes, opacity and the crop were ignored.
  Each input is now drawn as the default compositor draws it: upright, filled
  to the frame, cropped, with its transform and opacity. So a compositor that
  passes an input straight through exports what no compositor would.
  Frames outside a `compositor(_:during:)` window, which the built-in blender
  draws, now match the rest of the video instead of falling back to raw frames.
  If your compositor scaled or rotated its inputs itself to make up for this,
  remove that code: the inputs now arrive at the render size.

### Documentation

- **A landing page** at <https://steliyanh.github.io/kadr/>, in place of the
  blog index: the hero video beside its code, the six README recipes, the
  companion packages, Kadr Studio, and the writing. Its code is copied from the
  README, which CI compiles.
- **Documentation for language models.** `llms.txt` sums up kadr, its common
  mistakes and where the docs are; `llms-full.txt` adds the README and every
  article in one file; and each DocC article is published as Markdown under
  `/articles/`. `Tools/llms-docs.sh` builds them, CI checks they are current,
  and the example in `llms.txt` is compiled with the other snippets.

## [1.2.1] - 2026-11-18

Documentation release. No code changes.

### Documentation

- **Getting Started and Cookbook articles.** Getting Started goes from adding
  the package to a previewed, exported video with progress and errors. The
  Cookbook answers seventeen common "how do I…" questions (merge, trim, music,
  slow motion, text, a logo, green screen, file size, thumbnails, subtitles)
  in a few lines each.
- **Every DocC example compiles.** `Tools/readme-snippets.sh` now copies the
  articles' Swift blocks into `Examples/DocCSnippets.swift` as well, and CI
  fails if they are stale or do not build. Four would not compile as written:
  three used `...` as code, and the custom compositor example stored a `CIFilter` in a
  `Sendable` type, which Swift 6 rejects. It is replaced by a colour grade that
  builds its table once and is safe to run on several frames at once.
- **The cost of a slow compositor was overstated 30 times.** 10 ms per frame
  adds 1.5 seconds to a 5-second export at 30 fps, not 45.
- **The documentation home lists every public type.** Fourteen were missing,
  among them `Transform`, `Animation` and `Speed`. The documentation builds
  with no warnings; it had 32 broken or ambiguous links.

## [1.2.0] - 2026-11-17

### Added

- **`.speed(0.5)`.** `Speed` conforms to `ExpressibleByFloatLiteral` and
  `ExpressibleByIntegerLiteral`, so a number literal is a flat rate:
  `.speed(0.5)` means `.speed(.flat(0.5))`, and `.speed(2)` means
  `.speed(.flat(2.0))`. Literals only: a rate in a variable still needs
  `.flat(rate)`. Validation is unchanged, so `.speed(10)` throws
  `KadrError.invalidSpeed` at export, as `.flat(10)` does.
- **Lists of clips inside `Video {}` and `Track {}`.**
  `Video { urls.map { VideoClip(url: $0) } }` now compiles. A list splices in
  place, between clips written one per line, and builds the same timeline as
  writing those clips out. Any array of clips works, including `[VideoClip]`,
  `[ImageClip]` and `[any Clip]` with transitions in it.

Both are additive: no existing call changes meaning. Measured on this package's
own build, the extra builder overload adds no type-checking time.

- **`TextOverlay.naturalSize(in:)`.** The size a text overlay's box takes
  when it has no explicit `.size`: the text's own size, wrapping at the canvas
  width. Public so a preview (kadr-ui) can lay text out exactly as the export
  does.

### Changed

- **The manifest states the real toolchain floor: Swift 6.2 (Xcode 26).** It
  said `swift-tools-version: 6.0`, but kadr has not built with Xcode 16 for a
  while. Its public types store `UIImage`, `NSImage` and `CIImage` in
  `Sendable` structs, and those are only `Sendable` in the Xcode 26 SDKs. On
  Xcode 16 the build failed with Sendable errors. It now fails with
  SwiftPM's plain "requires Swift 6.2". Nothing changes for anyone on Xcode
  26, and CI now builds with the oldest Xcode 26 on every pull request.

### Fixed

- **Green screen shows what is behind it.** A clip with `.chromaKey` placed over
  another clip exported black where the key colour had been, not the clip
  beneath. Filtered clips are pre-rendered to a temporary file, and that file
  was always H.264, which has no alpha channel. A clip with a chroma key is now
  pre-rendered with alpha (HEVC with alpha, or ProRes 4444 where the system has
  it), so export, preview and thumbnails all show the background. Clips with
  other filters keep the faster H.264 pre-render. If no alpha encoder is
  available, export throws `KadrError.exportFailed` rather than writing black.

- **A Ken Burns slideshow with dissolves no longer hangs.** Any clip with a
  transform or keyframe animation in a chain that also had a transition made
  export (and preview) run forever: the transform sent the chain down the
  multi-track path, which pre-rendered a chain with transitions by building the
  same clips again, which took the multi-track path again. Such clips are now
  rendered to their own file first, which costs one extra encode per
  transformed clip in that chain. A depth limit turns any future runaway
  pre-render into `KadrError.exportFailed` instead of a hang.

- **Text lands where `.position` and `.anchor` put it.** A `TextOverlay`
  without an explicit `.size` was laid out in a box the size of the whole
  canvas, and Core Animation draws text at the top of its box. So
  `.position(.bottom).anchor(.bottom)`, the example in `TextOverlay`'s own
  docs, showed the text at the top, and `.position(.center)` showed it near
  the top. The default box now fits the text. **Visible change:** exported text
  without an explicit size moves to the place its position and anchor name.
  Text with an explicit `.size` is unchanged. Image and sticker overlays with
  an animated position no longer jump to a quarter-canvas size while they move.
- **`TextStyle.weight` renders.** `.bold` and `.medium` were ignored: the font
  lookup matched no family, so every text overlay came out in Helvetica
  Regular. Text now uses the system font at the requested weight, as kadr-ui's
  preview always has.
- **A fade-in inside a visibility window shows.** A text overlay with both
  `.visible(during:)` and `.fadeIn` never appeared: the fade read the opacity
  the window had just set to 0, then overrode the window for the whole video.
  Text animations left at their default start now begin when the text
  appears.

### Documentation

- **The README shows what kadr makes.** A demo video at the top, rendered by
  kadr from the code beside it, a Quick Start that needs no media files, and
  six recipes, each with its output GIF: slideshow with music, vertical video
  for Reels, picture-in-picture, green screen, speed ramp and animated titles.
  Every GIF is rendered by running the snippet printed next to it
  (`swift run KadrReadmeMedia`), from media drawn in code, so the repository
  carries no stock footage. A side-by-side with raw AVFoundation replaces the
  table that mapped a private predecessor's functions, and the renderer checks
  that both produce the same frames. Installation states the real requirements
  and the iOS Simulator overlay limitation.
- **Every README example compiles.** Four did not: `Transform`'s arguments were
  out of order, `.speed(0.5)` did not compile (it does now; see Added), the
  merge example mapped an array inside `Video {}` (also fixed by Added; the
  README used a `for` loop in between), and the compositor example used a
  `MultiplyBlend` it never defined. The Examples section is now one block per
  recipe, and CI compiles every block, so a README change that breaks an
  example fails the build.

## [1.1.2] - 2026-11-13

### Fixed

- **Portrait and rotated videos export upright.** A camera stores a portrait
  recording as landscape pixels plus a rotation tag (the track's
  `preferredTransform`), and the front camera may add a mirror. kadr never read
  that tag, so every portrait iPhone clip exported and previewed sideways,
  stretched to fill the frame. Each clip is now turned upright before it is scaled
  to fill, in every path:
  - plain chains
  - transitions, including slide
  - Tracks and free-floating clips
  - clips with transforms or keyframes
  - filters and compositors
  - reversed clips
  - the preview player and thumbnails

  Clips with different orientations can share one video: each keeps its own.

  A side effect of the same change: on the keyframe path, a plain clip that
  follows a transformed clip on the same track now returns to its own layout
  instead of keeping the previous clip's transform.

## [1.1.1] - 2026-10-28

### Fixed

- **Exports of clips without audio keep their edits.** When no clip contributed
  audio, the composition kept an empty audio track. The HEVC preset rejects that
  shape, and the export fell back to a passthrough copy: it reported success but
  contained only the first clip, with transitions, speed, crop and overlays
  gone. Empty audio tracks are now removed before export. Thanks to
  [@timehzy](https://github.com/timehzy) (#204).
  ([#201](https://github.com/SteliyanH/kadr/issues/201))

- **An export that can't be encoded fails instead of silently losing work.** If
  the preset still can't encode a composition, the passthrough fallback is now
  taken only when the copy would be the same movie. When it would drop a video
  composition (transitions, track layout, clip transforms), crop or overlays,
  the export throws `KadrError.exportFailed` naming the preset and what would be
  lost. The same rule applies to the internal pre-render of transitions and
  nested tracks. ([#201](https://github.com/SteliyanH/kadr/issues/201))

- **`TextOverlay` renders in macOS exports.** On macOS the text layer was never
  asked to draw before the export rendered it, so text overlays came out blank
  while image overlays worked. The text is now drawn when the overlay is built.
  ([#202](https://github.com/SteliyanH/kadr/issues/202))

- **Overlay exports no longer turn white at some sizes.** At certain render
  sizes (e.g. 320×320, 560×560, 640×320) where the clip matches the output
  size, exporting with any overlay produced a solid white video. This is an
  AVFoundation bug, triggered when a layer's transform is exactly identity
  while the Core Animation overlay tool is attached. When overlays are
  present, identity transforms are now replaced by a 1/1024 px shift, which is
  invisible.

- **Overlay exports on the iOS Simulator throw instead of crashing the app.**
  On the iOS 26.5 and 27.0 Simulators, any export with overlays was killed by an
  Apple bug: Core Animation wraps `malloc`-backed video frames in an IOSurface,
  and libxpc traps. The trap can't be caught, so on the iOS Simulator an export
  with overlays now throws `KadrError.exportFailed` with a message pointing to
  the Known Platform Issues article. Devices and macOS are unaffected. Tests
  that export with overlays are skipped on the iOS Simulator.

- **Parallel tracks now draw over the main chain.** A `Track { }` or a
  free-floating `.at(time:)` clip rendered *under* the implicit main chain, so a
  full-frame overlay was never visible. AVFoundation reads the first layer
  instruction as the topmost layer, and the builder emitted them in declaration
  order. They are now reversed: later tracks stack above earlier ones, as the
  docs and `MultiInputCompositor` always described.
  ([#205](https://github.com/SteliyanH/kadr/issues/205))

  **Visible change:** compositions that relied on the old order (main chain on
  top) will now show their overlays.

- **A track that ends early stops rendering.** AVFoundation kept painting such a
  track's last frame for the rest of the movie. Each track is now hidden from
  its content end, on both the default compositor and a custom
  `MultiInputCompositor`, which no longer receives a stale frame from an ended
  track. ([#206](https://github.com/SteliyanH/kadr/issues/206))

### Documentation

- **Known Platform Issues** article. It covers two iOS Simulator bugs: overlay
  exports fail on the iOS 26.5 / 27.0 Simulators (Core Animation wraps
  `malloc`-backed frames in an IOSurface and libxpc traps; Kadr now throws
  instead), and transition previews stall on the iOS 26 Simulator when the clip
  size equals the render size
  ([#203](https://github.com/SteliyanH/kadr/issues/203)). Each entry has the
  symptom, cause and a workaround.

## [1.1.0] - 2026-08-31

### Added

- **`VideoClip.moveFilters(fromOffsets:toOffset:)`.** Filter order is render
  order — a blur before a vignette is not the same image as a vignette before a
  blur — and there was no way to change it.

  kadr-ui 0.19 shipped an `onFilterMove` callback, which made this a hole rather
  than an absence: the UI package asked consumers to perform a move the engine
  could not express. Doing it by hand meant moving three parallel arrays by the
  same offsets and rebuilding the clip through a strip-and-re-add cycle —
  seventeen lines that fail *silently* when they drift, because the arrays stay
  the same length and an animation simply starts driving the wrong filter.

  Offsets follow `onMove`'s convention, so a callback's values pass straight
  through:

  ```swift
  clip.moveFilters(fromOffsets: from, toOffset: to)
  ```

### Notes

- `Array.move(fromOffsets:toOffset:)` is a **SwiftUI** extension, not a standard
  library one, so the reordering is implemented here rather than imported —
  kadr core has no SwiftUI dependency, and a headless consumer should not
  acquire one to reorder a filter. The tests use SwiftUI's version as an oracle
  and compare against it exhaustively, which is a better check than trusting a
  reimplementation.

## [1.0.1] - 2026-08-31

### Documentation

- **`Examples/` covers v0.15 through 1.0.** The directory had a showcase per
  release up to `V140Showcase.swift` and then stopped, so five releases' worth
  of API had no worked example: per-clip volume, waveform resampling, export
  quality targets, `FilterKind`, `ChromaKey(color:threshold:)`, builder control
  flow, `filter(_:id:)`, and `Preset` equality.

  Worth noting what this caught immediately: the first draft called
  `AudioWaveform.extract(from:samples:)`, which does not exist. `Examples/`
  compiles as a target, so it failed the build rather than shipping as a
  plausible-looking snippet — which is the entire argument for keeping examples
  in a target instead of in a README.

## [1.0.0] - 2026-08-28

Production ready. **No code changes** — this release is a commitment, not a
feature. Every public symbol is exactly as it was in v0.22.0.

### The promise

From here, kadr follows semantic versioning without asterisks:

- Nothing public is removed, renamed, or given a different meaning inside `1.x`.
- Minors add. New filters, modifiers and overlay kinds stay source-compatible.
- Anything on its way out is `@available(*, deprecated:)` for at least one minor,
  with a named replacement, and can only disappear in a major.

`from: "1.0.0"` is now the correct SwiftPM form. Before 1.0 the README told you
to pin `.upToNextMinor`, because `from:` does not special-case `0.x` and minors
here really did break — v0.15.0 raised the platform floor to iOS 17. If you are
still pinned to a 0.x minor, you can move to `from: "1.0.0"` in one step.

### Changed

- **The stated freeze point is v0.22.0, not v0.14.** The roadmap had said v0.14
  since the day it was written, and stayed there while v0.15–v0.22 added the
  iOS 17 floor, per-clip volume, waveform resampling, export quality control,
  `FilterKind` and the persistence hooks. Corrected rather than quietly left
  wrong: a stability promise naming the wrong version is not a promise.

### Documentation

- An **API stability** section in the README, saying what is and is not covered.
  Not covered: `internal` symbols, the exact bytes an export produces (encoders
  change underneath us), and performance — which is tracked as a regression
  baseline in `Benchmarks/README.md` rather than as a contract.
- The v1.0 roadmap items are marked shipped: the task-based DocC articles
  (slideshows, multi-track, custom compositors, keyframe animation), the
  migration guide, and the benchmark baseline.

## [0.22.0] - 2026-08-28

The last release before the lock. Two things that would have been awkward to
enshrine at 1.0, and the benchmark numbers 1.0 promises.

### Added

- **`ChromaKey(color:threshold:)` taking `ColorComponents`.** `ChromaKey`
  exposed `color` as `ColorComponents` but only initialised from a
  `PlatformColor`, so it could not be rebuilt from its own public properties.
  A caller restoring a saved key had to round-trip through `PlatformColor`,
  which is lossy on macOS for anything outside sRGB.

  ```swift
  let restored = ChromaKey(color: saved.color, threshold: saved.threshold)
  ```

- **`FilterKind` — the filter catalogue, as a value you can enumerate.**
  `Filter` has associated values, so it cannot be `CaseIterable`: there is no
  `.brightness` to list, only `.brightness(0.2)`. Every UI offering "add a
  filter" therefore hard-codes its menu, and every hard-coded menu goes stale
  the moment a filter is added here — silently, because nothing fails.

  ```swift
  ForEach(FilterKind.insertable, id: \.self) { kind in
      Button(kind.displayName) { add(kind.defaultFilter!) }
  }
  ```

  `Filter.kind` switches exhaustively over `Filter`, so a new filter case fails
  the build until it is classified — which is what keeps `allCases` honest.
  `defaultFilter` is `nil` for `.lut` and `.chromaKey`, the two that need a
  payload; `insertable` is the rest. `hasIntensity` says whether to draw a
  slider.

### Fixed

- **Two Swift 6.3 concurrency warnings in the export path.** `FilterProcessor`
  captured a `var` in the per-frame Core Image handler, and
  `AssetWriterExporter.pump` captured two non-`Sendable` AVFoundation objects in
  a `@Sendable` block. The first is now frozen to a `let` before it crosses the
  boundary; the second is `nonisolated(unsafe)` with the queue confinement
  spelled out. Neither was a live race, but a 1.0 that ships with concurrency
  warnings in its own engine is not a stability commitment.

### Documentation

- **The v1.0 performance baseline is recorded** in `Benchmarks/README.md`. The
  harness shipped in v0.16 and had never had its numbers written down. Measured
  on an M2 Max, release build, 5 iterations:

  | Scenario | Median |
  |---|---:|
  | single-track export (5s) | 0.539 s |
  | multi-track + compositor (4×3s) | 1.585 s |
  | keyframe-heavy (120 keys, 5s) | 0.538 s |
  | writer export (5s, 4 Mbps) | 1.142 s |

  Keyframes turn out to be free — 120 of them cost the same as none, within
  noise — and the writer path costs about 2× the session path while being flat
  in bitrate, which is the price of expressing a bitrate at all.

## [0.21.0] - 2026-08-28

The doors that were only open from the inside. Building `kadr-persistence`
against the *published* API — rather than from within the package, where the
internal initialisers are in reach — walked into two walls. Both are cases where
kadr can produce a value it gives you no way to reconstruct, which is precisely
what a save/reopen cycle has to do.

### Added

- **Control flow in `Video.audio { }`.** `AudioBuilder` had only `buildBlock`,
  so the closure took a literal list of tracks and nothing else. A caller holding
  `[AudioTrack]` had no way in: `audioTracks` is `internal(set)`, and the builder
  was the only public door. `VideoBuilder` has supported `for` and `if` since the
  start; audio now matches, via `buildArray`, `buildOptional`, `buildEither`, and
  `buildExpression`.

  ```swift
  let beds: [AudioTrack] = document.audioTracks    // from anywhere
  video.audio {
      for bed in beds { bed }
      if includeVoiceover { AudioTrack(url: voiceoverURL) }
  }
  ```

  The literal form is unchanged and still compiles exactly as before.

- **`VideoClip.filter(_:id:animation:)`.** Every other `filter` modifier calls
  `FilterID.generate()`, and the only initialiser accepting explicit `filterIDs`
  is internal. So a filter identity could be read but never written back: a
  caller restoring a clip it saved earlier got fresh ids, orphaning any animation
  bound with `filterAnimation(for:)` and dropping any UI selection keyed to them.

  ```swift
  clip.filter(.sepia(intensity: 0.4), id: savedID)
  ```

- **`Video { }` compiles.** An empty block was ambiguous between `VideoBuilder`'s
  two variadic `buildBlock` overloads, so the empty composition — a new project,
  or one whose last clip was just deleted — could not be written as a literal at
  all. `AudioBuilder` gets the same overload, for `.audio { }`.

- **`Preset` is `Equatable`.** It is an enum with associated values and had no
  conformance, so `preset == .tiktok` did not compile. `ExportQuality` has been
  `Equatable` since it shipped; this closes the asymmetry.

### Notes

- Neither gap was reachable from the existing tests. The audio tests build their
  tracks as literals, so none exercised the array path; the filter-id tests use
  the internal memberwise initialiser, which is exactly the door a downstream
  module does not have. Both new test files therefore use a plain `import Kadr`
  rather than `@testable`, so they see what a client sees. This is the same shape
  of blind spot as the `-only-testing:` filters and the macOS-only CI.

## [0.20.0] - 2026-08-27

Export control. `AVAssetExportSession` cannot express a bitrate at all — its
presets are the whole vocabulary, and the most specific thing they say is
"highest quality". "Export this under 25 MB for upload" is not a preset, so this
release adds a pipeline that writes the samples itself.

### Added

- **`Video.quality(_:)` with `ExportQuality`.** `.automatic` (the default, and
  what every export did before now), `.bitrate(_:)`, and `.fileSize(bytes:)`.

  ```swift
  video.quality(.bitrate(4_000_000))            // ~4 Mbps
  video.quality(.fileSize(bytes: 25_000_000))   // aim for under 25 MB
  ```

  `Preset` decides the output's *shape* — dimensions, frame rate, codec.
  `ExportQuality` decides how many *bits* are spent on it. A 1080×1920 reel can
  be a 12 MB upload or a 60 MB master at identical dimensions.

  The size-to-bitrate arithmetic is deliberately followable rather than hidden,
  because it is a division people will check by hand against the file they get:
  `bytes × 8`, minus the audio allowance, over the duration.
  ``ExportQuality/assumedAudioBitrate`` is public and documented at 128 kbps —
  over-reserving costs less than under-reserving, since thin video looks bad but
  thin audio is unlistenable. Degenerate inputs resolve to `nil` and hand the
  choice back to the encoder rather than returning a bad number.

- **An `AVAssetReader` / `AVAssetWriter` export backend**, used when a bitrate is
  requested. Video and audio pump on separate queues, progress comes from
  presentation timestamps, and cancellation runs through a new teardown hook on
  the cancellation token.

  **Overlays disqualify this path.** They render through
  `AVVideoCompositionCoreAnimationTool`, which is an export-session facility a
  reader/writer pipeline cannot use. An overlay-bearing composition sent down it
  would export *successfully with the overlays missing* — a far worse outcome
  than not honouring a bitrate — so such compositions stay on the session path
  and the bitrate is what gets dropped. Per-frame overlay compositing is its own
  piece of work.

  Measured cost of bitrate control, same fixture, this machine: session export
  0.758s against writer export 1.142s, so roughly 1.5× wall-clock. Both writer
  bitrates take about the same time, because encode time is dominated by
  per-frame work rather than by how many bits come out.

- **`SampleMedia`** — generated colour-bar media, so a newcomer has something to
  point `VideoPreview` or `export(to:)` at. Nothing is bundled: the package
  carries no binary media and works offline and deterministically.
  ``SampleMedia/movieFileURL(seconds:preset:)`` exists because `VideoClip` needs
  a file URL and a `Video` is not one.

### Fixed

- **A bitrate on a single-`ImageClip` composition was silently ignored.**
  `Video.export(to:)` has a fast path for that shape which goes straight to
  `ImageEncoder` and never reaches either export engine, and `ImageEncoder` has
  no bitrate control. An explicit quality now disqualifies the fast path.

  Found by a benchmark rather than a test: the first writer-path measurements
  came back indistinguishable from the session path because the composition never
  left that branch. They were timing `ImageEncoder` three times over.

- **Audio settings on the reader output were incomplete** — sample rate and
  channel count were missing. A real bug, though not the one that made the
  backend fail.

### Changed

- **`Video` copies through one `with(_:)` helper**, as `VideoClip` did in
  v0.18.0. Nine stored properties, nine hand-written re-invocations of the
  memberwise initialiser; adding `quality` otherwise cost nine edits with a
  silent-drop failure mode rather than a compile error. `let` becomes
  `internal(set) var` for that reason alone.

### Tests

586 → 618 swift-testing tests.

## [0.19.0] - 2026-08-25

### Added

- **`AudioWaveform.resampled(to:)`.** A waveform is extracted once at some sample
  count and then drawn into whatever width a view happens to have, which is rarely
  the same number. Decimates when there are more peaks than buckets, stretches when
  there are fewer, and always returns exactly `bucketCount` entries.

  **This closes a gap 0.18.0 opened.** That release moved `AudioWaveform` into core
  and left `bucketPeaks` — the only helper that reshapes it — internal. The move
  was correct and the omission was not: kadr-ui's waveform `Shape` calls it on every
  draw, so the package the type was moved *out of* could no longer render what core
  had just handed it. It failed at compile time rather than silently, which is the
  one merciful part.

  Minor rather than patch because it is new public surface, even though its purpose
  is to complete something already shipped.

## [0.18.0] - 2026-08-25

Audio reaches the clip. `VideoClip` gains a volume control, waveform extraction
moves out of the view package into core, and a long-standing identity bug in the
filter surface is fixed.

First of the pre-1.0 cycles closing the gaps a consuming editor had been working
around. Everything here is additive — an existing caller upgrades without edits.

### Added

- **`VideoClip.volume(_:)`.** A clip could be muted wholesale or have its audio
  replaced, and that was the entire audio surface on a clip. Every volume control
  lived on `AudioTrack` — background audio, not the clips themselves — so "play
  this one at 30%" had no expression at all.

  ```swift
  Video {
      VideoClip(url: interview)          // keep the dialogue
      VideoClip(url: broll).volume(0.3)  // duck the b-roll under it
  }
  ```

  The contract mirrors ``AudioTrack/volume(_:)``: `1.0` is the source's own
  level, values outside `0.0...` are clamped by AVFoundation, nothing throws.

  Two behaviours worth knowing. **Volume is a step, not a ramp** — clips sharing
  a composition audio track each get one at their own start, including
  full-volume clips following a quieter one, because otherwise the quiet clip's
  level bleeds into its neighbour. And **crossfades ramp to and from the clip's
  level rather than full scale**, so a clip at `0.3` under a dissolve does not
  jump to full volume mid-transition.

  `volume(0)` and `muted()` remain different: muting drops the track from the
  composition, volume 0 keeps a silent track in the mix. Muted clips contribute
  no volume parameters, so a composition that needs no mix still builds none.

- **`AudioWaveform` and `AudioWaveformLoader` are part of core.** They lived in
  kadr-ui, so reading the peaks of an audio file meant importing a SwiftUI view
  package — a headless consumer had to depend on views it would never
  instantiate.

  The argument is stronger than "it only needs AVFoundation": core already ships
  `ThumbnailGenerator`, whose entire job is a visual peek at the media. Waveform
  is its exact audio twin. Offering one and withholding the other was arbitrary,
  and it is how this ended up stranded in a view package.

  `AudioWaveformShape`, the SwiftUI `Shape` that draws the peaks, stays in
  kadr-ui. Drawing is the view package's job; producing the values is not.

  **This is the one item in the pre-1.0 plan that could not have waited.** Every
  other addition ships fine as a 1.x minor; a *move* after the freeze means
  duplicating the type or a major bump on both packages.

### Fixed

- **Appending a filter no longer re-identifies the existing ones.** `.filter(_:)`
  regenerated the whole `filterIDs` array on every append, because the call site
  omitted `filterIDs` and the initialiser regenerates on a count mismatch. Every
  filter already on the clip was handed a new identity each time another was
  added.

  That defeats what `FilterID` was introduced for in v0.11. An editor binds an
  animation with `filterAnimation(for:)`, the user adds a second filter, and the
  binding is silently orphaned — `filterAnimation(for:)` looks the id up in
  `filterIDs`, and after the append that id is gone. Nothing throws and nothing
  logs.

  The 14 existing `FilterID` tests could not see it: they assert counts and
  lookups, and both stay correct while the identities underneath change, because
  each test reads an id back out of the same clip it then queries. Four tests
  added that read an id from one clip and assert against a later one, which is
  the only shape that catches it.

### Changed

- **`VideoClip` copies through one `with(_:)` helper.** Every modifier is a
  copy-with-one-change, and each re-invoked the 17-argument initialiser
  positionally — 18 such call sites across `VideoClip.swift` and `Modifiers/`.
  Adding a property meant editing all 18, and missing one silently dropped that
  property's value rather than failing to compile.

  The stored properties change from `let` to `internal(set) var` for this reason
  and no other; they remain read-only outside the module. 197 lines deleted, 85
  added, no public API or behaviour change — and `volume(_:)` then landed with
  zero edits outside its own file.

### Tests

562 → 582 swift-testing tests, 45 → 49 XCTest tests.

## [0.17.0] - 2026-08-22

Three engine subsystems go from unverified to verified on every pull request,
and the examples compile for the first time. **No public API change** — the
Kadr library surface is identical to 0.16.0.

### Fixed

- **The 15 tests skipped since v0.13 now run everywhere.** Filters, audio mixing
  and reverse were gated behind `KADR_SKIP_REENCODE_TESTS`, on the diagnosis
  that CI runners were Apple-Silicon VMs without the media engine exposed to the
  guest. That diagnosis was wrong.

  `swift-testing` parallelises by default, and this suite fires many concurrent
  `AVAssetExportSession` jobs. VideoToolbox has a finite number of concurrent
  sessions, and exhausting them fails as an opaque `-11821 "Cannot Decode"`
  wrapping `-16977` — nothing resembling "too many sessions". CI now runs
  `swift test --no-parallel` and all 562 pass on the same runners that used to
  fail 15 of them.

  The giveaway was nondeterminism: the same tests passed in one run and failed
  in the next on one machine. A missing capability does not come and go. Four
  hypotheses were tested and killed on the way — a smaller fixture, an AAC
  fixture, a third-party runner, and an export-preset compatibility check — and
  `Tests/KadrTests/TestEnvironment.swift` keeps the record so nobody repeats
  them.

  This matters beyond CI: it means filters, audio mixing and reverse are now
  covered per-PR rather than only locally, which is the state a v1.0 stability
  guarantee should be able to claim.

### Added

- **`Examples/` is a build target, so the examples cannot rot.** They were
  reference files nothing compiled, and they had rotted: `V080Showcase` passed
  `Transform`'s arguments in an order the initialiser no longer accepted, and
  two showcases each declared a `MultiplyBlend` that only collided once anything
  built them together. Both fixed.

- **Six cycles of undemonstrated API now have showcases** — v0.9 speed curves,
  pitch-preserving audio speed and the caption bridge; v0.10 track opacity and
  animation clearing; v0.11 keyed filters; v0.12 text stroke and shadow; v0.14
  `ThumbnailGenerator`. The newest and least obvious APIs were the ones with no
  examples, and they are what a v1.0 freeze locks.

  No v0.13 showcase: that cycle was pure performance work with no public surface
  to demonstrate. Its evidence lives in `Benchmarks/`.

### Removed

- `nightly-hardware.yml` — it existed to run the skipped tests on hardware this
  project could not obtain. CI now runs them everywhere.

## [0.16.0] - 2026-08-21

Error messages a person can read, and a way to check the performance claims
this project has been making. Minor rather than patch: `KadrError` gains a
protocol conformance it did not have, and `localizedDescription` changes
observably.

### Added

- **`KadrError` conforms to `LocalizedError`.** Previously an export failure
  surfaced to users as `"The operation couldn't be completed. (Kadr.KadrError
  error 6.)"`, because `localizedDescription` is what error-handling paths
  reach for. `invalidTransition` is documented as carrying "a human-readable
  explanation suitable for surfacing to users" — that explanation was being
  discarded, and is now passed through unwrapped.

  Messages name files without their paths: a path is not something a person can
  act on, and it leaks a sandbox layout into the interface. Consumers were
  sanitising these strings themselves for exactly that reason. Suggestions
  appear only where an action exists — a cancelled export gets none, because
  filler in an error message costs trust. Not localised; this package ships no
  string catalogue, so translation remains separate work.

- **A benchmark target** covering the three scenarios the v1.0 roadmap names —
  single-track export, multi-track with `KadrVideoCompositor`, keyframe-heavy
  compositions. v0.13 claimed a 10-30% export improvement that nothing here
  could verify or defend against regression. `--json` records a baseline,
  `--compare` checks a later run and exits non-zero past a tolerance.

  Not in CI: export needs hardware encode, which hosted runners lack. First
  finding, in `Benchmarks/README.md`: at 120 keyframes over 5s the
  keyframe-heavy path runs within a few percent of single-track, while the
  multi-track compositor path costs roughly 3x. Keyframe evaluation is not
  where export time goes.

## [0.15.1] - 2026-08-21

CI and documentation. **No API or behaviour change** — this is the last
housekeeping before the v1.0 lock.

### Fixed

- **CI runs again on `main`.** The workflow there carried only `on: workflow_dispatch`, disabled during the v0.13 cycle for a stated reason — "CI minutes limit" — that does not apply to this repository: `macos-15` is a *standard* GitHub-hosted runner, and standard runners are free and unlimited on public repositories. Meanwhile branch protection required a `test` check the workflow could never produce, so pull requests were landing only by admin override, and **v0.15.0 was cut under that regime**.
- The restored workflow adds `concurrency` cancellation, a `timeout-minutes` cap and a pinned Xcode, so a runaway job cannot burn hours unnoticed.

### Added

- **`KADR_SKIP_REENCODE_TESTS` and `TestEnvironment.swift`** — the mechanism issue #139 describes. It previously existed only on `develop`, so the issue documented a `main` that did not exist.
- **`FilterPixelTests`** — covers filter maths without an export round-trip, recovering coverage the virtualised-runner skips had lost.
- **A nightly hardware workflow**, inert until `HARDWARE_RUNNER_ENABLED` is set.

### Documentation

- **The README describes what kadr does, rather than what changed when.** The Features section was 120 lines of version-by-version history duplicating this file — which is *why* it went stale, still headlining "v0.14 (current)" after v0.15.0 shipped. It now groups capabilities and links here for history. 378 → 293 lines.
- **The install snippet no longer recommends an unsafe pin.** It suggested `from: "0.10.0"` and described the range as a feature: "picks up every minor and patch up to v1.0". That is the hazard, not the benefit — `from:` is `.upToNextMajor` and SwiftPM does not special-case `0.x`. Now recommends `.upToNextMinor`, and notes plain `from:` becomes correct at 1.0.
- Live Swift Package Index badges replace hand-written ones that understated the supported Swift versions, and the hosted API documentation is linked for the first time.

## [0.15.0] - 2026-06-30

Platform floor raised to **iOS 17 / macOS 14 / tvOS 17 / visionOS 1**. Mechanical, no API or behavior change — this lifts the ecosystem baseline so `kadr-reels-studio` can migrate to the iOS 17 `@Observable` macro. The kadr public surface is unchanged; only the minimum deployment target moves.

### Changed

- **`Package.swift` platforms** → `.iOS(.v17)` / `.macOS(.v14)` / `.tvOS(.v17)` / `.visionOS(.v1)` (was iOS 16 / macOS 13 / tvOS 16).

### Removed

- Two now-redundant `@available(iOS 16, macOS 13, tvOS 16, visionOS 1, *)` annotations on `VideoClip.speed(_:)` / `VideoClip.speed` — the package floor already exceeds them.

### Notes

- **Breaking only at the deployment-target level.** No source changes are required of consumers already on iOS 17+; consumers needing the iOS 16 floor stay on the `0.14.x` line.
- This is the last floor/manifest change before **v1.0.0**, which remains a pure API-stability lock with no code delta.

## [0.14.0] - 2026-06-17

Core closeout — the final cycle before the v1.0 semver lock. Ships the one additive surface deferred from v0.13 (reusable thumbnail generation) and removes every overdue deprecation, so **v1.0 will be a pure lock with no code changes**. Contains breaking removals; pre-1.0, those ride a minor bump.

### Added

- **`ThumbnailGenerator`** — a reusable thumbnail / scrub-frame generator built via the new **`Video.thumbnailGenerator()`**. It composes the video **once** and holds a single `AVAssetImageGenerator`, so a scrubber or filmstrip pays the composition + generator-allocation cost a single time instead of per call. Surface: `thumbnail(at:)` (`CMTime` + `TimeInterval`), a batch `thumbnails(at:)` returning an `AsyncThrowingStream<Frame, Error>` (backed by `AVAssetImageGenerator.images(for:)`, for filmstrips), and `cancel()`. `Frame` carries `requestedTime` / `actualTime` / `image`. Overlays are not baked in, matching `Video.thumbnail(at:)`.
- **`Video.thumbnail(at:)` now delegates** to a `ThumbnailGenerator` internally — one code path, identical output. For many frames, build a generator once and reuse it instead of calling `thumbnail(at:)` in a loop.

### Removed

Three APIs deprecated since v0.11 (each tagged "Removal target: v0.12", overdue). All removals are mechanical one-line migrations:

- **`VideoClip.speed(_ rate: Double)`** → `speed(.flat(rate))`.
- **`VideoClip.speed(curve: Animation<Double>)`** → `speed(.curved(animation))`.
- **`VideoClip.filterAnimation(at index: Int, _:)`** → `filterAnimation(for: FilterID, _:)` (keyed access is stable under filter reordering; index access was not).

> `AudioTrack.speed(_:algorithm:)` is a separate, non-deprecated API and is unaffected.

### Tests

Suite 540 → 539 net: +4 `ThumbnailGenerator` tests (reuse across calls, batch stream yields one frame per requested time, crop-renderSize parity with `Video.thumbnail(at:)`, idle `cancel()` safe), −7 tests tied to the removed APIs (two deprecated-dispatch assertions in `SpeedEnumTests`; the index-based `filterAnimation` block in `AnimationClearingModifiersTests`, redundant with `FilterIDTests`' keyed coverage). Zero deprecation warnings remain.

### Notes

- This is the **last cycle with code changes before v1.0**. v1.0.0 is the stability commitment plus DocC tutorials, benchmarks, and the migration guide — no further API changes.
- **Concurrency:** `ThumbnailGenerator` is a `final class` marked `@unchecked Sendable` (not an `actor`): its batch stream drives `images(for:)` from a producer task, which fights actor isolation under Swift 6 strict concurrency. `AVAssetImageGenerator` is thread-safe for image generation; this matches the engine's other AVFoundation wrappers.

## [0.13.0] - 2026-06-16

Engine perf — the final OSS-core cycle before the v1.0 semver lock. **No API changes: no public symbols added, changed, or removed.** Every v0.12 composition compiles unchanged and renders byte-identical output; the work is purely internal allocation / hot-path reduction driven by reels-studio v0.7's profiled traces. Two tiers grouped by subsystem.

### Performance

- **`KadrVideoCompositor` color-space hoist (render hot-path).** The per-frame compositor called `CGColorSpaceCreateDeviceRGB()` on *every composited frame* before `ciContext.render(...)` — ~900 identical throwaway allocations on a 30 s / 30 fps export. The device-RGB space is constant, so it's now allocated once per compositor instance (`let outputColorSpace`) alongside the already-shared `CIContext`. The #1 export-time hotspot in profiled traces.
- **`OverlayRenderer` CGImage coalescing (render hot-path).** A single image / sticker overlay resolved its backing `CGImage` three times per build (once for natural-size frame resolution, twice inside `makeImageLayer`); overlays sharing an image instance multiplied that. A per-build identity cache (`CGImageCache`, `ObjectIdentifier`-keyed) now extracts each `PlatformImage` once per `buildLayerTree` pass. Conversion is deterministic per image, so output is byte-identical; on AppKit this also stops `cgImage(forProposedRect:)` returning a fresh object each call.
- **`Video.duration` compute-once.** `duration` was a computed property re-walking the entire `clips` array via `reduce` on *every* access — and timeline UIs, the exporter, and progress estimation read it repeatedly. `Video` is an immutable value type, so the value is fully determined at construction: it's now computed once in both initializers (via a shared `totalDuration(of:)` helper) and stored as a `public let`. Repeated reads are O(1) instead of O(clips). No `lazy var` (that would break value semantics / `Sendable`); the read surface stays an identical readable `CMTime` property, and the `CMTime.zero` contribution of an untrimmed `VideoClip` is preserved exactly.

### Deferred

- **Thumbnail / `AVAssetImageGenerator` scrub-path reuse** (originally pencilled in as the fourth perf target). Real reuse needs a *stateful handle*, which can't be added without new public surface — incompatible with this cycle's no-surface guarantee. Pushed to a v0.13.x patch / v1.0, where a small additive `ThumbnailGenerator` can be designed deliberately. `thumbnail(at:)` is unchanged; downstream consumers keep holding their own generator.

### Tests

Suite 536 → 540 (+4). New coverage proves the optimizations *deterministically* rather than via flaky timing: two overlays on the same image instance carry the identical `CGImage` object (coalescing), `makeImageLayer` still resolves contents + `contentsScale`, the stored `duration` equals a manual `reduce`, and `duration` is invariant across non-clip modifiers (`preset` / `overlay` / `audio` / `crop` / `captions`).

### Notes

- The `Speed` flat/curved overloads deprecated in v0.11 (removal target v0.13) are **retained** — removing them would be a public API change, which this perf cycle explicitly excludes. Their removal moves to the v1.0 API freeze.

## [0.12.0] - 2026-05-19

Text effects — additive `TextStroke` + `TextShadow` for legible copy on busy frames. Three tiers; no breaking changes. Pairs with the downstream **reels-studio v0.7 Tier 3** which surfaces both in `OverlayInspectorArea`.

### Added

- **`TextStroke`** Sendable struct — `width: Double` + `color: PlatformColor`. Width 0 = renderer skips the stroke pass; negative values clamp at render time (we don't expose outline-only mode through this surface — defer to a v0.13+ ergonomic). Color defaults to `.black`, the canonical pairing for white text on a busy frame.
- **`TextShadow`** Sendable struct — `offset: CGSize` + `blur: Double` + `color: PlatformColor`. Defaults to `(0, 2)` / `4` / 50%-alpha black, the standard drop-shadow tone. New `PlatformColor.platformShadowDefault` static hoists the alpha-black so the default builds on UIKit + AppKit without a `#if` per call site.
- **`TextStyle.stroke: TextStroke?`** + **`TextStyle.shadow: TextShadow?`** — both default `nil`. Pre-v0.12 callers compile and render identically.

### Renderer wiring

- **Stroke** routes through `NSAttributedString` because `CATextLayer.string` doesn't honor stroke attributes natively. Counter-intuitive Apple convention: positive `.strokeWidth` paints stroke ONLY (outline), negative paints stroke AND fill — the CapCut / iMovie default. Internal sign-flip keeps the public `TextStroke.width` API positive. Width converts from points to font-size-percentage at render time (NSAttributedString's documented units).
- **Shadow** routes through `CALayer.shadowColor` / `.shadowOffset` / `.shadowRadius` / `.shadowOpacity` (`CATextLayer` inherits from `CALayer`). Opacity is pulled from the color's own alpha so translucent shadow colors work without an extra knob; blur clamps to non-negative.
- Stroke + shadow compose freely; the no-effects path stays on the plain-string render for parity / perf with v0.11.

### Equatable convention

`TextStroke` and `TextShadow` follow `TextStyle`'s existing pattern — compare scalars, skip color components (NSColor isn't `Equatable` on AppKit). Tests pin a subtle invariant: `stroke: nil` is NOT equal to `stroke: TextStroke(width: 0)` even though both render identically. Preserving "user cleared this field" intent matters for undo / persistence consumers.

### Tests

12 surface-level tests (struct shape, defaults, equality conventions) + 5 renderer-level tests (plain-string path unchanged, attributed-string path on stroke, zero-width short-circuit, shadow layer properties, absent shadow leaves opacity at 0). New `OverlayRenderer.testHook_makeTextLayer(for:)` internal seam.

### Dependencies

No floor bumps. Platform requirements unchanged.

## [0.11.0] - 2026-05-12

API hardening + correctness cycle. Closes three load-bearing issues surfaced by a cross-package audit before the v1.0 stability commitment: a data race in the export cancellation path, the documented-but-not-type-level mutual exclusion between flat and curved speed, and the parallel-index drift between filters and their animations. All three would have been breaking changes to fix post-v1.0; bundle now so consumers (kadr-ui v0.10.0, kadr-reels-studio v0.6.0) migrate once.

### Added

- **`Speed` enum** — canonical representation of clip playback speed. `.flat(Double)` and `.curved(Animation<Double>)` are mutually exclusive at the type level. New `VideoClip.speed(_ value: Speed)` setter + `var speed: Speed` getter (`.curved` wins over `.flat` when both storage fields are non-default, matching the engine's existing precedence).
- **`FilterID`** struct mirroring `ClipID` / `LayerID` shape — `Hashable`, `Sendable`, `ExpressibleByStringLiteral`. Static `.generate()` returns a UUID-backed id.
- **`VideoClip.filterIDs: [FilterID]`** — new public stored property parallel to `filters`. Auto-generated on every `.filter(_:)` call; threaded through every modifier rebuild so identities survive trim / id / opacity / speed / clearing modifiers.
- **Keyed filter API** on `VideoClip`:
  - `filter(for: FilterID) -> Filter?`
  - `filterAnimation(for: FilterID) -> Animation<Double>?`
  - `filterAnimation(for: FilterID, _ animation: Animation<Double>?) -> VideoClip`
  - `setFilter(for: FilterID, _ filter: Filter) -> VideoClip` — mutate filter payload while preserving id + bound animation. The intended migration target for consumers rebuilding via `withScalar`.
  - `removeFilter(for: FilterID) -> VideoClip` — drops the slot and its animation; leaves neighbors intact.

### Fixed

- **`CancellationToken` race.** Pre-v0.11 the type used `@unchecked Sendable` with **no synchronization** around `_isCancelled` and `exportSession`. `register()` (export background) and `cancel()` (UI) racing produced undefined behavior under Swift 6 strict concurrency. v0.11 backs the `@unchecked Sendable` claim with a real `NSLock` guarding every field access. AVFoundation calls (`cancelExport()`) happen outside the lock to avoid reentrancy with delegate callbacks. `@unchecked` stays because `AVAssetExportSession` lacks a `Sendable` conformance on macOS — but it's now load-bearing on the lock invariant, not "trust me".

### Deprecated (removal target v0.12)

- `VideoClip.speed(_ rate: Double)` → use `speed(.flat(rate))`.
- `VideoClip.speed(curve: Animation<Double>)` → use `speed(.curved(curve))`.
- `VideoClip.filterAnimation(at index: Int, _ animation: Animation<Double>?)` → use `filterAnimation(for: filterID, _: animation)`. The index-based surface is fragile under filter reordering; the keyed surface survives.

### Internal

- Stale v0.6-pre status comments removed from `Clip.swift`, `VideoClip.swift`, `ImageClip.swift`, `Video.swift` (placeholders for engine wiring that shipped in v0.6.0).

### Tests

30 new tests across three suites: `CancellationTokenTests` (8) covering single-thread sanity / both ordering paths / concurrent stress via GCD; `SpeedEnumTests` (8) covering both round-trip directions / structural exclusivity / deprecated-overload dispatch / field-preservation regression; `FilterIDTests` (14) covering id generation / `.filter(_:)` auto-population / `filter(for:)` lookup / animation setter round-trip + clear / `setFilter` preserves id+animation / `removeFilter` drops slot+animation.

### Compatibility

- **Breaking** for `VideoClip.speed` getter (now returns `Speed` enum, not `Double`). Deprecated setters cover the migration window.
- **Pure additive** for `FilterID` + keyed API. Existing `filters` / `filterAnimations` stored properties stay public for back-compat with downstream Codable mirrors.
- **No-op** for `CancellationToken` consumers — internal field protection only.
- Downstream `ProjectDocument`-style mirrors that serialize filter animations need a schema bump that adds `filterID` per filter; v0.10.x docs assign deterministic ids on load. Handled in kadr-reels-studio v0.6 Tier 2.

### Notes

- The `FilterID` design is **surgical** — `FilterID` lives on `VideoClip` parallel to `filters`, not on the `Filter` enum itself. Consumers passing `Filter` values around independently don't carry the id across copies; the keyed mutation path (`setFilter(for:_:)`) is the supported way to preserve identity across rebuilds. If a future consumer needs id-on-the-`Filter`-value semantics, escalate to a v0.12.x patch.

## [0.10.1] - 2026-05-05

Animation-clearing modifiers. Closes the install-but-can't-uninstall asymmetry that forced editor consumers (kadr-reels-studio's `ProjectStore`, every other keyframe-authoring UI) to reconstruct clips from `init(...)` and re-apply every property just to clear an animation. Pure additive — no existing modifier signature is touched.

### Added

- **`VideoClip.transformAnimation(_:)`** / **`VideoClip.opacityAnimation(_:)`** / **`VideoClip.filterAnimation(at:_:)`** — replace the named animation field, preserving the static base value and every other field. `filterAnimation(at:)` is a no-op for out-of-range indices (matches the editor-consumer mental model where stale indices can race with reorders).
- **`ImageClip.transformAnimation(_:)`** / **`ImageClip.opacityAnimation(_:)`**.
- **`TitleSequence.transformAnimation(_:)`** / **`TitleSequence.opacityAnimation(_:)`**.
- **`ImageOverlay.positionAnimation(_:)`** / **`ImageOverlay.sizeAnimation(_:)`**.
- **`StickerOverlay.positionAnimation(_:)`** / **`StickerOverlay.sizeAnimation(_:)`**.

Pass `nil` to clear; pass a non-nil `Animation<T>` to replace.

### Tests

18 new tests in `AnimationClearingModifiersTests` covering: set non-nil installs the field; set nil clears it; every other field preserves; `filterAnimation(at:)` addresses the indexed slot without disturbing siblings; out-of-range / negative indices no-op; field isolation per overlay kind. Suite: 521 → 536.

### Compatibility

- Pure additive. Every v0.10.0 composition compiles unchanged.
- One small visibility adjustment: `TitleSequence._duration` private → internal so the modifiers (in `Modifiers/Clip+AnimationClearing.swift`) can read it. No public-API change.

### Notes

- **Consumer follow-up**: kadr-reels-studio's `ProjectStore+Keyframes.swift` can drop the `rebuildVideoClip` / `rebuildImageClip` / `rebuildTitleSequence` helpers (~120 LOC) and use the new modifiers directly.
- **`AudioTrack.volumeAnimation`?** Not added — kadr's `AudioTrack.volumeRamps` is array-based, not `Animation<Double>`. A future tier could unify the surface.

## [0.10.0] - 2026-05-03

Pre-v1.0 polish. Three small additions before semver lock — closes gaps real consumers (kadr-reels-studio's `ProjectStore`, kadr-ui's `InspectorPanel`) hit while building against the v0.9.x surface. Pure additive — every v0.9.x composition compiles unchanged.

### Added

- **`Filter.withScalar(_:)` made public.** Was internal in v0.8.2 (engine-only). kadr-ui's `InspectorPanel` emits new scalar values through its `onFilterIntensity` callback, expecting consumers to rebuild filter cases — without a public helper they duplicate the 11-case switch (kadr-reels-studio v0.1.0 did exactly that). Pure visibility flip; no behavior change.
- **`ImageClip.color(_:duration:)`** — new static factory producing an `ImageClip` backed by a 1×1 `PlatformImage` of the given color. Memory-efficient (single pixel), artifact-free on stretch (every pixel identical). `CMTime` and `TimeInterval = 3.0` overloads. Replaces the ~30 LOC of swatch-rendering boilerplate in sample-project setups.
- **`Track.opacity(_:)`** — per-track opacity multiplier. Engine multiplies every inner clip's effective opacity by the track's factor at layer-instruction-build time. Common edit: "fade B-roll over A-roll" without per-clip wiring. Composes with per-clip `.opacity(_:)` (a clip at `.opacity(0.8)` inside a track at `.opacity(0.5)` renders at effective opacity `0.4`).

### Engine

- `ClipAnimationInfo` gains `opacityFactor: Double` (default `1.0`); explicit init keeps all existing call-sites compiling.
- `makeLayerInstruction` multiplies sampled (animated) or static opacity by `opacityFactor` before emitting `setOpacity`. When the clip has no per-clip opacity but the factor isn't `1.0`, the engine emits `setOpacity(Float(factor), at: clipStart)` so the fade applies uniformly.
- Multi-track pure-media fast path propagates `track.opacityFactor` to inner-clip records.
- Multi-track recursive pre-render path emits a single `ClipAnimationInfo` for the pre-rendered piece carrying the track factor.

### Tests

- 12 new tests covering `Filter.withScalar` public surface, `ImageClip.color` (CMTime / TimeInterval / default-duration / 1×1 source), `Track.opacityFactor` defaults + chainability, and an export smoke test that builds a `Video` with `Track.opacity(0.5)` over `ImageClip.color` sources and confirms export. Suite: 506 → 518.

### Notes

- Pure additive surface. Existing `kadr-ui` and `kadr-reels-studio` versions keep working; both can drop their duplicated `withScalar` shim once they bump their kadr dep floor to 0.10.0.
- This is the last public-API expansion before v1.0 (semver lock, DocC tutorials, perf benchmarks). See [ROADMAP.md](ROADMAP.md).

## [0.9.2] - 2026-04-29

Caption ingest — the AVFoundation bridge for caption metadata. Tier 3 of the v0.9 cycle and the final tier; **completes v0.9**.

Per the v0.9 RFC's locked split, this release ships only the AVFoundation bridge in core. SRT / VTT / iTT file-format parsers and writers live in the [`kadr-captions`](https://github.com/SteliyanH/kadr-captions) adapter (planned post-v0.9), which produces `Caption` values that flow into ``Video/captions(_:)`` here.

### Added

- **`Caption`** value type — `text: String` + `timeRange: CMTimeRange`. `Sendable`, `Equatable`.
- **`Video.captions(_:)`** modifier — attaches caption cues to the composition. Multiple calls accumulate.
- **Engine writer** — when captions are non-empty, `ExportEngine` assigns `exportSession.metadata` to `captions.map { $0.makeMetadataItem() }`. Each `AVMetadataItem` carries `.commonIdentifierDescription` plus the cue's `time` / `duration`. Players that surface video metadata (Apple Photos, system quick-look, AVPlayer's metadata APIs) read these directly.

### Behavior

- `captions` field is threaded through `Video.init`, every `Video` modifier, `Exporter.init`, and `Video.exporter(to:)` — no latent field-loss.
- Empty / `nil` captions array produces no metadata writes (no behavior change for v0.9.1 compositions).

### Tests

- 10 new tests covering surface (storage, equality), `AVMetadataItem` mapping (text value, time / duration, identifier), modifier behavior (default empty, single call, accumulation, field preservation), and the latent-bug guard. Suite: 496 → 506.

### Notes

- v0.9 cycle is now complete. Speed curves (`v0.9.0`), pitch-preserving audio speed (`v0.9.1`), and caption ingest (`v0.9.2`) collectively close the timing-related deferrals that were called out in the v0.9 RFC.
- Caption styling / animation belongs in the `kadr-captions` adapter — it can map onto v0.8 `TextOverlay` + `textAnimation`. Not a kadr-core surface.

## [0.9.1] - 2026-04-29

Pitch-preserving speed on `AudioTrack`. Closes the v0.7-deferred audio-side speed and is Tier 2 of the v0.9 cycle.

### Added

- **`AudioTrack.speed(_:algorithm:)`** — pitch-preserving speed multiplier in `0.25...4.0`. `1.5` plays the audio 1.5× faster; the configured algorithm keeps the pitch unchanged. Composes with all v0.7 / v0.8.3 audio surface — fades, ramps, ducking, and crossfades operate on the **scaled** (timeline) duration.
- **`AudioTimePitchAlgorithm`** public enum — `.spectral` (voice, default), `.timeDomain` (music at small ratios), `.varispeed` (no pitch correction; use for sound-design pitch shifts).
- **`speedRate: Double`** + **`pitchAlgorithm: AudioTimePitchAlgorithm`** fields on `AudioTrack` (additive — `1.0` / `.spectral` for v0.8 compositions).

### Engine

- Per-track `scaleTimeRange` on each `AVMutableCompositionTrack` + matching `audioTimePitchAlgorithm` on the mix input parameters.
- `insertEnd` accounts for the scaled duration so v0.8 cross-fade detection between adjacent tracks still works correctly under speed scaling.

### Behavior

- Out-of-range `speedRate` throws `KadrError.invalidSpeed` at export.
- All existing modifiers (volume, fadeIn/Out, ducking, crossfade, volumeRamp, at, duration) preserve `speedRate` / `pitchAlgorithm` — no latent field-loss.

### Tests

- 12 new tests covering surface (default speed, modifier storage, explicit algorithm, varispeed exposure), field preservation across all 8 existing modifiers, and the AVFoundation algorithm bridge. Suite: 484 → 496.

## [0.9.0] - 2026-04-29

Speed curves on `VideoClip` — non-linear playback rate over clip-relative time. The headline CapCut feature, and the first tier of the v0.9 cycle (advanced timing).

### Added

- **`VideoClip.speed(curve: Animation<Double>)`** — apply a non-linear speed curve. Values in the animation are speed multipliers (1.0 = normal, 0.5 = half-speed, 2.0 = 2×). Engine discretizes the curve at 30 Hz into piecewise-linear segments and emits one `scaleTimeRange` per segment, applying the same time map to audio when present. Composes with `trimmed(to:)`, `filter(_:animation:)`, `transform(_:animation:)`, and `opacity(_:animation:)`.
- **`speedCurve: Animation<Double>?`** field on `VideoClip` (additive — `nil` for v0.8 compositions, takes precedence over `speedRate` when set).
- **`SpeedCurveSampler`** internal helper module — pure discretization + integration helpers, fully unit-tested.

### Behavior

- Setting `speed(curve:)` overrides flat `speed(_:)`. Setting flat `speed(_:)` clears any previously-set curve. The two surfaces are mutually exclusive.
- Per-sample multipliers outside `0.25...4.0` clamp at the boundaries rather than throwing — animated curves may pass through extremes briefly, and clamping preserves the export rather than aborting it.
- `VideoClip.duration` integrates the curve when set, so synchronous timeline math agrees with the engine's per-segment scaling.

### Fixed

- **Latent v0.8 bug in `.speed(_:)`** — the existing flat-speed modifier silently dropped `transform` / `opacity` / animation / `clipID` / `startTime` fields when called (rebuilt the clip with an incomplete arg list, falling back to defaults). Now preserves them. Same bug-class would have hit the new curve modifier; both go through the full-fidelity rebuild path.

### Tests

- 17 new tests covering `SpeedCurveSampler` discretization (zero / negative / flat / extreme / out-of-range / contiguity), `VideoClip.speed(curve:)` modifier surface (storage, field preservation, mutual exclusion with flat speed), and `VideoClip.duration` math under a curve. Suite: 467 → 484.

## [0.8.4] - 2026-04-29

Five new `Filter` presets — `gaussianBlur`, `vignette`, `sharpen`, `zoomBlur`, `glow`. Closes the parity gap with IMG.LY and VideoLab. Final v0.8.x patch — v0.8 cycle is complete. Pure additive.

### Added

- **`Filter.gaussianBlur(radius:)`** — Maps to `CIGaussianBlur.inputRadius`. Default `10`. Animatable scalar: `radius`.
- **`Filter.vignette(intensity:)`** — Maps to `CIVignetteEffect.inputIntensity` (with fixed `inputRadius` of 1.5). Default `1.0`. Animatable scalar: `intensity`.
- **`Filter.sharpen(amount:)`** — Maps to `CISharpenLuminance.inputSharpness`. Default `0.4`. Animatable scalar: `amount`.
- **`Filter.zoomBlur(amount:)`** — Maps to `CIZoomBlur.inputAmount` (center fixed at the image's natural center). Default `20`. Animatable scalar: `amount`.
- **`Filter.glow(intensity:)`** — Maps to `CIBloom.inputIntensity` (with fixed `inputRadius` of 10). Default `1.0`. Animatable scalar: `intensity`.

Each new preset participates fully in the v0.8.2 filter intensity animation surface — the `withScalar(_:)` helper rebuilds with a substituted scalar so `.filter(_:animation:)` works on every new preset.

### Tests

- 14 new tests covering: default constructors, `withScalar` rebuild for each preset, CIFilter name mapping, application smoke (CIImage → CIImage no-throw), modifier chain participation in static + animated forms. Suite: 453 → 467.

### Why these five

The choices match what IMG.LY's 60-filter library covers as "essentials" and what VideoLab's `LookupFilter` / `ZoomBlur` / `Bloom` ship. Multi-parameter filters (with center positions, secondary radii, blend modes) are deferred — a future minor release can expose secondary parameters if there's demand.

### v0.8 cycle complete

This is the last v0.8.x patch. Counting v0.8.0 + v0.8.1 + v0.8.2 + v0.8.3 + v0.8.4: 110 new tests across the cycle (357 → 467).

Next cycle: **v0.9.0** — Advanced timing (speed curves on `VideoClip`, pitch-preserving `AudioTrack.speed(_:)`, caption authoring/ingest).

## [0.8.3] - 2026-04-29

`AudioTrack.volumeRamp(start:end:during:)` — granular volume automation curves between two points in track-relative time. Pure additive — every v0.8.2 composition compiles and behaves identically.

### Added

- **`AudioTrack.volumeRamp(start:end:during:)`** — accumulating modifier (CMTime + ClosedRange<TimeInterval> overloads). Each ramp linearly interpolates from `startVolume` to `endVolume` across `range`. Multiple calls accumulate.
- **`AudioTrack.VolumeRamp`** value type — public, `Equatable`. Track-relative time range.
- **`AudioTrack.volumeRamps: [VolumeRamp]`** — public storage, default empty.

### Engine

- `buildBackgroundAudioMixParameters` collects engine-emitted ramp ranges (effective fadeIn / fadeOut / crossfade / ducking) into an `occupiedRanges` array. User volumeRamps that overlap any occupied range are silently dropped — AVFoundation rejects overlapping ramps with an exception, so the engine takes the safe-by-default path. Non-overlapping user ramps are appended to the input parameters.
- New internal helper `rangesOverlap(_:_:)` — adjacency (a.end == b.start) treated as non-overlapping.

### Tests

- 8 new (modifier composition: defaults / CMTimeRange / ClosedRange / accumulate / preserved-through-chain; engine integration: emit-mix-params / overlapping-fadeIn-dropped / adjacent-ramps-both-apply). Suite: 445 → 453.

### Known limitation

Volume ramps are linear (matching AVFoundation's `setVolumeRamp` shape). Equal-power / S-curve ramps are still on the v0.8 RFC wishlist — pro-audio apps that need them can compose multiple linear ramps to approximate.

## [0.8.2] - 2026-04-29

Filter intensity animation + lifts the v0.8 Tier 1 inner-Track Transform / animation deferral. Pure additive — every v0.8.1 composition compiles and behaves identically.

### Added

- **`VideoClip.filter(_:animation:)`** modifier — apply a single ``Filter`` with a clip-relative keyframe animation driving the filter's primary scalar parameter. The engine samples the animation per frame inside ``FilterProcessor`` and rebuilds the filter with the new scalar via ``Filter/withScalar(_:)``.
- **`VideoClip.filterAnimations: [Animation<Double>?]`** — public storage parallel to `filters`. Calling `.filter(_:)` (static) appends a `nil`; calling `.filter(_:animation:)` appends the animation. Defensive engine path pads / truncates if the lengths drift.
- **`Filter.withScalar(_:)`** — internal helper that rebuilds a `Filter` case with a new scalar. Used by `FilterProcessor`. Filters without a primary scalar (`.mono`, `.lut`, `.chromaKey`) ignore the substitution and return self.
- Animation timing for filters is **clip-relative** (matches the v0.8 Transform / opacity contract): `.at(0.0, ...)` maps to the clip's first frame after trim. The engine offsets `request.compositionTime` by the clip's `trimRange.start` before sampling.

### Fixed — inner-Track clip Transform / animation deferral lifted

- v0.8 Tier 1 deferred per-clip `Transform` and animations on clips inside `Track {}` blocks. v0.8.2 lifts that deferral for the **pure-media Track fast path** (Track with only media clips, no transitions or nested Tracks). Inner-clip `transform`, `opacity`, and animations are now collected into the parallel-track's animations array and emitted as per-clip `setTransform` / `setOpacity` calls on the parallel track's layer instruction.
- Tracks-with-transitions / nested-Tracks already supported inner-clip transforms / animations via the recursive pre-render path (the inner clips go through `build()` → `buildMultiTrack` recursively, where Tier 1 / Tier 2 surface already applies). v0.8.2 just confirms the contract.

### Tests

- 11 new tests covering `Filter.withScalar` rebuilding, modifier composition (defaults / static-gets-nil-slots / animated-stores-pair / mix / chain preservation), engine integration (filter-animation export round-trip), and inner-Track clip Transform / animation in the fast path. Suite: 434 → 445.

### Known limitation

Filter intensity animation is per-filter scalar only. Filters with multi-parameter shapes (`.chromaKey`'s color + threshold, `.lut`'s data) aren't animatable in v0.8.2. Those would need a different surface (animate threshold separately) — defer until requested.

## [0.8.1] - 2026-04-28

First v0.8.x patch. Adds public `Animatable` conformance on `Position` and `Size`, plus animated `.position(_:animation:)` / `.size(_:animation:)` modifiers on `ImageOverlay` and `StickerOverlay`. Pure additive — every v0.8.0 composition compiles and behaves identically.

### Added

- `Position: Animatable` — public conformance promoting the v0.8.0 internal helper. Mixed-type pairs (e.g. `.normalized` ↔ `.pixels`) resolve at a unit canvas and lerp into a `.normalized` result; matching-type pairs lerp components directly.
- `Size: Animatable` — same shape. `.aspectFit` / `.aspectFill` cases use the unit-canvas resolution path; authors that care about preserving the aspect constraint mid-animation should switch to `.normalized` / `.pixels` / `.percent` keyframe values.
- `Overlay` protocol gains optional `positionAnimation: Animation<Position>?` and `sizeAnimation: Animation<Size>?` requirements (default nil). `TextOverlay` and `Watermark` keep defaults; `ImageOverlay` and `StickerOverlay` override with storage.
- `ImageOverlay.position(_:animation:)` and `.size(_:animation:)` modifiers
- `StickerOverlay.position(_:animation:)` and `.size(_:animation:)` modifiers
- Animation timing on overlays is **composition-relative** (not clip-relative) — overlays don't have a "clip lifetime" frame of reference. A keyframe `.at(0.0, ...)` maps to composition t=0.

### Engine

- `OverlayRenderer.applyOverlayLayoutAnimation` samples animations at 30 fps over the composition's duration and emits `CAKeyframeAnimation` for `position` (always when any layout animation is active — size animation also shifts the resolved frame's center) and `bounds.size` (only when size animation is active).

### Tests

- 14 new tests across `OverlayLayoutAnimationTests` covering `Animatable` math on `Position` / `Size`, mixed-type fallback, modifier composition on `ImageOverlay` / `StickerOverlay`, `TextOverlay` carrying nil defaults, and `OverlayRenderer` engine smoke. Suite: 420 → 434.

### Known limitation

When size animates with a non-`.center` overlay anchor, the layer's `anchorPoint` stays at `(0.5, 0.5)`, so size growth visually centers on the layer rather than preserving the anchor's render-space target. Workaround: pin overlays with size animations to `.center` anchor. Will be polished in a future patch if anyone hits it in practice.

## [0.8.0] - 2026-04-28

The "Animation & Transform" release. Last feature cycle before v1.0. Locks in foundational surface that would be breaking to add after semver — per-clip Transform, keyframe animations, animated TextOverlay, audio cross-fades. Built across an RFC + 4 implementation tiers ([#72](https://github.com/SteliyanH/kadr/pull/72) → [#73](https://github.com/SteliyanH/kadr/pull/73) → [#74](https://github.com/SteliyanH/kadr/pull/74) → [#75](https://github.com/SteliyanH/kadr/pull/75) → [#76](https://github.com/SteliyanH/kadr/pull/76)). Pure additive — every v0.7 composition compiles and behaves identically.

### Added — Per-clip Transform ([#73](https://github.com/SteliyanH/kadr/pull/73))

- New `Transform(center:rotation:scale:anchor:)` value type. Reuses existing `Position` / `Anchor` from v0.3 overlays so the coordinate space is one consumers already know. `Transform.identity` constant for "no transform".
- `Clip` protocol gains optional `transform: Transform?` requirement (default nil); `Transition` and `Track` keep the default.
- `.transform(_:)` modifier on `VideoClip`, `ImageClip`, `TitleSequence`. Calling twice replaces (transforms don't accumulate).
- Engine: `build()` routing now promotes transform-bearing single-track compositions through `buildMultiTrack` so `setTransform(_:at:)` calls have a videoComposition + layer instructions to live in. `makeLayerInstruction` accepts per-clip transforms and composes `base × userTransform.resolved(in: renderSize) × cropTransform` at each clip's start time.
- Inner-Track clip transforms are deferred to v0.8.2 (engine ignores; round-trips at value level).

### Added — Keyframe animation system ([#74](https://github.com/SteliyanH/kadr/pull/74))

- New `Animation<Value: Animatable>` generic + `Keyframe` nested type. `.keyframes(_:timing:)` factory sorts on construction.
- New `Animatable` protocol — single `interpolate(_:_:t:)` requirement. Built-in conformances on `Double` (linear lerp) and `Transform` (per-component lerp; anchor enum snaps at midpoint). `Position` interpolation is internal in v0.8.0; public conformance lands in v0.8.1 alongside overlay position/size animation.
- New `TimingFunction` — `linear` / `easeIn` / `easeOut` / `easeInOut` / `cubicBezier(p1, p2)` / `custom` closure. Newton-Raphson cubic-bezier solver matches CSS / `CAMediaTimingFunction`.
- `Clip` protocol gains optional `transformAnimation`, `opacity`, `opacityAnimation` requirements (default nil).
- New modifiers on each media clip type:
  - `.transform(_:animation:)` — base transform + clip-relative keyframes
  - `.opacity(_:)` — static opacity in `0...1`
  - `.opacity(_:animation:)` — base opacity + animation
- **Animation timing is clip-relative.** A keyframe `.at(0.0, value:)` maps to the clip's first frame, not composition t=0. Foundational contract — flipping later would be breaking.
- Engine: samples animations at the preset's frame rate within each clip's window; emits one `setTransform` / `setOpacity` call per sample. AVFoundation interpolates linearly between samples — sampling at frame rate gives the user's eased timing without further engine work.

### Added — Animated TextOverlay ([#75](https://github.com/SteliyanH/kadr/pull/75))

- New `TextAnimation` protocol — `func makeAnimations(for layer: CALayer) -> [CAAnimation]`. Custom conformers can drive any Core-Animation effect on the overlay's `CATextLayer`.
- Three built-in recipes:
  - `FadeIn(duration:from:beginTime:)` — opacity ramps from `from` (default 0) to the layer's base opacity
  - `SlideIn(from:duration:beginTime:)` — animates `position.x` or `position.y` from off-screen with default easeOut timing
  - `ScaleUp(from:duration:beginTime:)` — animates `transform.scale` from `from` (default 0) to 1.0
- Convenience factories: `.fadeIn(duration:)`, `.slideIn(from:duration:)`, `.scaleUp(duration:)`
- New `TextOverlay.animation(_:)` modifier
- Engine: `OverlayRenderer` attaches recipe animations to the text layer with stable keys (`kadr.textAnimation.<index>`) so they don't collide with the existing visibility-timing animation
- `FadeByLetter` (per-letter staggered reveal) staged for v0.8.x — char-level CATextLayer layout is its own focused work; `TextAnimation` accommodates it without breaking changes

### Added — Audio cross-fades ([#76](https://github.com/SteliyanH/kadr/pull/76))

- New `AudioTrack.crossfade(_:)` modifier (CMTime + TimeInterval overloads) and `crossfadeDuration: CMTime?` stored field
- Engine: when set and the next `AudioTrack` in declaration order overlaps this one's end, emits matching volume ramps — fade out on this track, fade in on the next — over `min(crossfadeDuration, overlap)`. Overrides user `fadeIn` / `fadeOut` at the boundary so AVFoundation never sees overlapping ramps. Ducking exclusions use the effective fades (not raw user values).
- `buildBackgroundAudioMixParameters` refactored into two phases (insertion ranges first, then ramps with crossfade-aware overrides) for O(1) neighbor lookups
- Equal-power / S-curve crossfades remain wishlist (linear ramps are perceptually fine for music swaps; pro-audio apps can build their own via the v0.8.3 `volumeRamp` API)

### Tests

- 63 new tests across the cycle:
  - 15 `Transform` value-type math + modifier composition + engine routing
  - 24 `Animation<T>` / `Animatable` / `TimingFunction` math + modifier composition + engine routing
  - 15 `TextAnimation` modifier composition + recipe correctness + engine smoke
  - 9 `AudioTrack.crossfade` modifier + engine integration on overlap / non-overlap / last-track edge cases
- Suite: 357 → 420.

### v0.8.x patches (planned, in order)

Per the [RFC](DESIGN.md#v08-design--animation--transform) and [ROADMAP](ROADMAP.md#v08x--patches-before-v09):

- **v0.8.1** — `Position` / `Size` as `Animatable`; animated `.position(_:animation:)` / `.size(_:animation:)` on `ImageOverlay` / `StickerOverlay` / `Watermark`
- **v0.8.2** — Filter intensity animation: `VideoClip.filter(_:animation:)` taking a single Filter + `Animation<Double>`. Also lifts the inner-Track clip-Transform deferral.
- **v0.8.3** — `AudioTrack.volumeRamp(start:end:during:)` for granular volume automation
- **v0.8.4** — More `Filter` presets: `gaussianBlur`, `vignette`, `sharpen`, `zoomBlur`, `glow`

## [0.7.0] - 2026-04-28

Multi-track polish + audio timing. Closes the two v0.6 deferrals (transitions-in-chain alongside multi-track, time-ranged compositor selection), adds named `Track` blocks for downstream tooling, and introduces real audio timing controls. Built across an RFC + 3 implementation tiers ([#65](https://github.com/SteliyanH/kadr/pull/65) → [#66](https://github.com/SteliyanH/kadr/pull/66) → [#67](https://github.com/SteliyanH/kadr/pull/67) → [#68](https://github.com/SteliyanH/kadr/pull/68)). Pure additive — every v0.6 composition compiles and behaves identically.

### Added — Track names ([#66](https://github.com/SteliyanH/kadr/pull/66))

- `Track.name: String?` — optional human-readable label on `Track`. `nil` by default. Three init overloads gain a `name:` parameter:
  - `Track(name:_:)`
  - `Track(at: CMTime, name:_:)`
  - `Track(at: TimeInterval, name:_:)`
- Surfaces via `Video.clips` for downstream tooling. kadr-ui v0.5.x will use this for `TimelineView` lane labels in place of auto-generated "Track 1" / "Track 2" captions.

### Fixed — Transitions in implicit chain alongside multi-track ([#66](https://github.com/SteliyanH/kadr/pull/66))

- Closes the v0.6.0 deferral. Previously the engine threw `KadrError.notYetImplemented` when the chain had a transition in multi-track mode (workaround: wrap the chain in a `Track {}`). Now it just works.
- Engine fix: `preRenderTrackToTempFile` generalized to `preRenderClipsToTempFile(clips:preset:)`. In `buildMultiTrack`'s chain handler, when the chain contains a transition, the full chain is pre-rendered to a temp `.mp4` and inserted as a single piece on the main video track. Same recursive pre-render pattern as v0.6 tier 4c.
- `clipAudioRanges` spans the full pre-rendered piece so background-music ducking continues to apply during the chain's duration.

### Added — Time-windowed compositors ([#67](https://github.com/SteliyanH/kadr/pull/67))

- `Video.compositor(_:during:)` — single global multi-input compositor active only during a window. Outside the window, the engine runs its built-in `AlphaCompositeBlender`. Frame-accurate; the active compositor is selected per frame at the composition-time level.
- Four overloads:
  - `compositor(any MultiInputCompositor, during: CMTimeRange) -> Video`
  - `compositor(any MultiInputCompositor, during: ClosedRange<TimeInterval>) -> Video`
  - `compositor(during: CMTimeRange) { images, ctx in ... } -> Video`
  - `compositor(during: ClosedRange<TimeInterval>) { images, ctx in ... } -> Video`
- New stored field `Video.compositorWindow: CMTimeRange?` (nil default, public read). Threaded through `Video → Exporter → CompositionBuilder.build → KadrVideoCompositionInstruction → KadrVideoCompositor.process`. Preview path (`PlaybackComposer`) also threaded so `makePlayerItem()` matches export.

### Added — AudioTrack timing ([#68](https://github.com/SteliyanH/kadr/pull/68))

- `AudioTrack.at(time:)` — pin an audio track to start at an explicit composition time. CMTime + TimeInterval overloads. Sound effects and time-anchored music are first-class.
- `AudioTrack.duration(_:)` — explicit cap on playback length from `startTime`. CMTime + TimeInterval overloads. When `nil` (default), the track plays the asset from `startTime` to its natural end, clamped to the composition's end.
- New stored fields: `AudioTrack.startTime: CMTime?`, `AudioTrack.explicitDuration: CMTime?`. Both nil-default — every v0.6 audio call site behaves identically.
- Engine (`CompositionBuilder.buildBackgroundAudioMixParameters`):
  - Inserts at `startTime ?? .zero` (was always `.zero`).
  - `insertDuration = min(audioDuration, totalDuration - insertionStart, explicitDuration ?? .infinity)`.
  - Volume / fade-in / fade-out / ducking automation re-anchored to absolute composition time so timing-aware tracks layer correctly with chain audio and other background tracks.
  - Tracks starting at or past `totalDuration` are skipped (no audible output, no allocated background track).

### Tests

- 19 new tests across the cycle:
  - 4 `Track(name:)` cases + 1 chain-pre-render integration test
  - 4 time-windowed compositor cases
  - 8 audio-timing modifier-storage cases + 3 engine-integration cases
- Suite: 338 → 357.

## [0.6.0] - 2026-04-27

The "Multi-Track Timeline" release. Per the design locked in #55, v0.6 adds parallel tracks to the DSL via a hybrid shape (`.at(time:)` + `Track {}`) plus a `MultiInputCompositor` protocol for blending the new parallel tracks. Shipped in tiers (#56 → #61) — see [ROADMAP.md](ROADMAP.md#v060--multi-track-timeline).

### Added — Recursive Track composition (Tier 4c)

Lifts the v0.6 Tier 4a restrictions on transitions inside `Track {}` and nested `Track {}`. Both now compose correctly via a recursive pre-render pattern.

- A `Track` containing a `Transition` or another `Track` triggers the **pre-render path**: its inner content is recursively built (via `CompositionBuilder.build` — picks up `buildSimple` / `buildWithTransitions` / `buildMultiTrack` as appropriate), exported to a temp `.mp4` via `AVAssetExportSession`, then loaded as a single `VideoClip` and inserted on the parent's parallel video track at the Track's `startTime`.
- A `Track` with only media clips (no transitions, no nested Tracks) continues to use the existing Tier 4a sequential-insert fast path — no extra encode/decode pass.
- Same pattern as `FilterProcessor`'s pre-render. Temp files are left in `FileManager.temporaryDirectory` for the system to reap; matches the rest of the engine's convention.
- Pre-render preset fallback: `AVAssetExportPresetHighestQuality` is preferred but falls back to `AVAssetExportPresetPassthrough` when incompatible with the composition shape (mirroring `ExportEngine`'s existing fallback). When passthrough is used, the inner videoComposition isn't applied — that's a known limitation for unusual composition shapes; transitions in real-video Tracks consistently take the re-encoded path.

This closes the v0.6 Tier 4 engine work. All four Tier 4a `notYetImplemented` paths (transitions in chain, transitions in Track, nested Track, custom `MultiInputCompositor`) now have engine support.

### Added — Custom `AVVideoCompositing` for `MultiInputCompositor` (Tier 4b)

Lifts the v0.6 Tier 4a "MultiInputCompositor ignored" restriction. When a user attaches a `MultiInputCompositor` via `Video.compositor(_:)`, the engine now actually invokes it per frame.

- **`KadrVideoCompositor`** (internal `NSObject`, `AVVideoCompositing`) — runs on a dedicated render queue; for each `AVAsynchronousVideoCompositionRequest`, pulls source frames from each parallel track, converts to `CIImage`, calls the user's compositor (or `AlphaCompositeBlender` as fallback), and renders the result to a fresh `CVPixelBuffer` from the request's render context.
- **`KadrVideoCompositionInstruction`** (internal `AVMutableVideoCompositionInstruction` subclass) — carries the active `MultiInputCompositor` reference and overrides `requiredSourceTrackIDs` / `passthroughTrackID` so AVFoundation knows to schedule per-track source frame decode and never to passthrough.
- **`CompositionBuilder.build`** gains a `multiInputCompositor` parameter, threaded from `Video.export` / `Exporter` / `PlaybackComposer`. When non-`nil` and the composition is multi-track, the build path attaches `KadrVideoCompositor` as the `customVideoCompositorClass` and uses the custom-instruction subclass; when `nil`, the multi-track path continues using AVFoundation's default compositor with layer-instruction blending (Tier 4a behavior).
- **`Exporter.multiInputCompositor`** internal property — Exporter retains the compositor for its build call; threaded by `Video.exporter(to:)`.

Single-track compositions continue using the v0.5 fast path (`applyingCIFiltersWithHandler`) with no change.

### Added — Multi-track engine (Tier 4a)

The first piece of v0.6's actual multi-track functionality. `CompositionBuilder` now detects multi-track compositions and wires them through a new `buildMultiTrack` path; default alpha-composite later-over-earlier blending via `AVMutableVideoComposition` layer instructions.

- **Detection** in `CompositionBuilder.build`: any clip with non-`nil` `startTime` *or* any `Track` instance routes to the multi-track path.
- **Per-piece video tracks**: implicit-chain clips on a main video track at t=0; each free-floating clip and `Track {}` on its own parallel video track at its declared start time. Each track's content goes through the existing `insertVideoClip` / `insertImageClip` / `TitleSequence` rendering helpers.
- **VideoComposition** with one instruction spanning `0...totalDuration` and one layer instruction per video track, in declaration order — AVFoundation's default compositor handles "later layer = on top".
- **Audio**: clip audio from chain and parallel pieces continues to flow through the shared composition audio track; background music mix unchanged.

**Tier 4a restrictions** (surfaced as `KadrError.notYetImplemented` so users get a clear error instead of silently-wrong output):

- Transitions in the implicit chain alongside multi-track parallel clips
- Transitions inside a `Track {}` block
- Nested `Track {}` blocks
- Custom `MultiInputCompositor`s — set on `Video.compositor(_:)` but not yet engaged. Default alpha-composite blending only.

All four lift in **Tier 4b**, which adds a custom `AVVideoCompositing` implementation for arbitrary blending and recursive Track composition.

### Added — `MultiInputCompositor` protocol (Tier 3)

The multi-track / multi-input counterpart to v0.5's single-input ``Compositor``. Surface only — engine wiring lands with Tier 4.

- **`MultiInputCompositor` protocol** (`Sendable`) — `func process(images: [CIImage], context: CompositorContext) -> CIImage`. Synchronous return; same per-frame contract as v0.5's `Compositor`. `images` is the per-track contributions in declaration order (earlier = lower / background, later = higher / foreground).
- **`Video.compositor(any MultiInputCompositor)`** — attach a multi-track blender. Replaces any prior compositor (single-compositor model — multi-track output has one merge step).
- **`Video.compositor(@Sendable closure)`** — closure form, wraps in an internal `ClosureMultiInputCompositor`.
- **`Video.multiInputCompositor: (any MultiInputCompositor)?`** — public read-only storage. `nil` (default) means the engine uses its built-in alpha-composite later-over-earlier blender (`AlphaCompositeBlender`, internal) when more than one parallel track is active.
- Single-track compositions don't engage this surface — the v0.5 fast-path pipeline bypasses it entirely.

### Added — `Track {}` block (Tier 2)

Hybrid DSL's grouping form. A ``Track`` is a parallel sub-timeline anchored at an explicit composition time; clips inside chain in track-relative time and the whole track lives alongside the main timeline.

- **`Track`** — value type conforming to ``Clip``. Holds an ordered `[any Clip]` plus a `startTime`. Always parallel — never participates in the implicit linear chain. Inner clips chain among themselves following the same single-track rules (transitions allowed).
- **`Track { ... }`** — parameter-less init starts the track at composition `.zero`.
- **`Track(at: CMTime, ...)`** / **`Track(at: TimeInterval, ...)`** — anchored start.
- `Track.duration` sums inner clip durations. `Track.clipID` is `nil` (the inner clips carry their own IDs); inner clips remain individually addressable via `track.clips`.

Surface only — engine wiring lands with Tier 4. Tracks compile, read back through ``Video/clips``, and expose their inner clips via `Track.clips` for inspection; the engine still treats them like clips in the implicit chain in v0.6.0-pre builds.

### Added — `.at(time:)` surface (Tier 1)

The smallest piece of the v0.6 hybrid DSL. Pin a clip to an explicit composition start time; the clip opts out of the implicit linear chain and becomes a free-floating parallel track.

- **`Clip.startTime: CMTime?`** — protocol requirement with default `nil` implementation. Existing custom conformers don't change. ``Transition`` keeps the default since transitions don't make sense as free-floating tracks.
- **`.at(time:)` modifier** on ``VideoClip``, ``ImageClip``, ``TitleSequence``. Both `CMTime` (frame-accurate) and `TimeInterval` (ergonomic) overloads. Preserved across the existing modifier chain.

> **Surface only.** Engine wiring lands in the multi-track engine PR. Setting `.at(time:)` in v0.6.0-pre builds has no runtime effect yet — the clip still participates in the implicit chain. Final behavior arrives with Tier 4.

### Tests

- New `ClipAtTimeTests` suite (12 tests) covering the public-API contract via a non-`@testable` import — defaults across all clip types, both range forms, modifier-chain survival end-to-end, generic `[any Clip]` access, and surface-level visibility on `Video.clips` after building.
- New `TrackTests` suite (10 tests) covering `Track` construction (parameter-less + `at: CMTime` + `at: TimeInterval` overloads), duration summing (with and without transitions), Track-as-`Clip` participation in `Video.clips`, internal `clipID` addressability, generic protocol access, nested-track structural legality.
- New `MultiInputCompositorTests` suite (6 tests) covering the public `Video.compositor(_:)` modifier surface — defaults, protocol form, closure form, replacement semantics, survival across other Video modifiers, and inline closure-context assertion. Plus an `AlphaCompositeBlenderTests` suite (3 tests, `@testable`) exercising the engine-side default blender's empty / single / multi-input paths.
- New `MultiTrackEngineTests` suite (8 tests, `@testable`) covering the multi-track dispatch path: single-track unchanged → no `videoComposition`; free-floating clip → 2 video tracks + 2 layer instructions; `Track {}` block → 2 video tracks (chain + Track-as-one); free-floating-only (no chain) → exactly N tracks; transitions-in-chain / transitions-in-Track / nested-Track all throw `KadrError.notYetImplemented`; total duration covers free-floating tails past the chain.
- New `KadrVideoCompositorTests` suite (5 tests, `@testable`) covering Tier 4b wiring: multi-track without compositor skips the custom class; multi-track with compositor attaches `KadrVideoCompositor` and upgrades the instruction to `KadrVideoCompositionInstruction` carrying the compositor reference; instruction's `requiredSourceTrackIDs` matches video-track count; `passthroughTrackID` is invalid; `Video.exporter(to:)` threads the compositor into `Exporter.multiInputCompositor`.
- New `MultiTrackRecursiveTests` suite (3 tests, integration — real `AVAssetExportSession` round-trip): Track with transition pre-renders and composes; nested Track pre-renders and composes; pure-media Track uses the fast path. The two `notYetImplemented` rejection tests for transitions-in-Track and nested-Track were removed from `MultiTrackEngineTests` since those restrictions lifted.

## [0.5.0] - 2026-04-27

The "Advanced Composition (per-clip processing)" release. Tier-based rollout: standalone additive features (Tier 1), the custom-compositor foundation (Tier 2), and built-in compositor consumers (Tier 3). Multi-track timeline work was scoped out to v0.6 — see [ROADMAP.md](ROADMAP.md#v060--multi-track-timeline).

### Added — Time-ranged overlay visibility

- **`Overlay.visibilityRange: CMTimeRange?`** — protocol requirement with a default `nil` implementation. Existing custom conformers don't need to change. `nil` = visible for the whole composition (current behavior).
- **`.visible(during:)`** modifier on ``ImageOverlay``, ``TextOverlay``, ``StickerOverlay``. Accepts both `CMTimeRange` (frame-accurate) and `ClosedRange<TimeInterval>` (ergonomic) per the project's CMTime/TimeInterval pattern. Preserved across the existing modifier chain.
- Engine: `OverlayRenderer.buildLayerTree` now accepts a `compositionDuration: CMTime` and attaches a `CAKeyframeAnimation` (calculation mode `.discrete`) to each visibility-bound overlay's `CALayer`, switching `opacity` between `0` and the overlay's `opacity` at the boundary times. Transition is instant (no fade); range is clamped to `[0, composition.duration]`.

### Added — Alpha-mask cropping (Tier 3)

Built on the v0.5 ``Compositor`` foundation. A second built-in `Compositor` shipped via top-level modifiers — completes the v0.5 Tier 3 alongside per-clip crop.

- **`VideoClip.mask(_ mask: CIImage)`** — masks the clip using the supplied image's alpha channel. Pixels under fully-opaque alpha pass through; under fully-transparent alpha become transparent. Anti-aliased mask edges produce proportional alpha (soft-edge masks, vignettes).
- **`VideoClip.mask(_ mask: PlatformImage)`** — convenience overload extracting `CIImage` from `UIImage` / `NSImage` cross-platform; pass-through if the conversion fails.
- Internal `MaskCompositor` uses `CIBlendWithAlphaMask` with a transparent background so masked-out regions become transparent (rather than blending with another image). Multiple `.mask` calls accumulate (logical AND of mask alphas across calls).

**Sizing.** The mask is stretched to fit each frame's extent. Authoring masks at the composition's preset resolution avoids distortion when aspect ratios differ.

### Added — Per-clip cropping (Tier 3)

Built on the v0.5 ``Compositor`` foundation — a thin built-in `Compositor` shipped via a top-level modifier.

- **`VideoClip.crop(at: Position, size: Size, anchor: Anchor = .center)`** — crops the clip's frames to a rectangular region, then scales the cropped pixels back to fill the original frame ("reframe / zoom-in" semantics). Mirrors the composition-wide ``Video/crop(at:size:anchor:)`` shape but operates per-clip. Multiple `.crop` calls accumulate (each subsequent crop further crops the previous result).
- Internal `CropCompositor` implements the geometry; users don't construct it directly.

**Aspect ratio.** If the crop's aspect ratio doesn't match the source frame's, pixels are stretched to fill (no letterbox). For aspect-preserved letterbox or composition-wide cropping, prefer ``Video/crop(at:size:anchor:)``. Documented in the modifier's DocC.

### Added — Custom compositors (Tier 2 foundation)

The architectural foundation for v0.5's per-clip processing. Public protocol consumers can write per-frame transformations as either a named conformer or an inline closure; both forms run inside the existing pre-render pass after `Filter`s.

- **`Compositor` protocol** — `Sendable`, single requirement: `func process(image: CIImage, context: CompositorContext) -> CIImage`. Synchronous return; the engine wraps in `applyingCIFiltersWithHandler` for the async finish.
- **`CompositorContext`** struct — `time: CMTime`, `renderSize: CGSize`. Wrapping in a struct (rather than loose params) leaves room for additional fields (`clipDuration`, `clipIndex`) in future releases without breaking custom conformers.
- **`VideoClip.compositor(_ compositor: any Compositor)`** — appends a named `Compositor` to the clip's compositor list.
- **`VideoClip.compositor(_ body: @Sendable @escaping (CIImage, CompositorContext) -> CIImage)`** — closure-based convenience for ad-hoc compositors.
- **`VideoClip.compositors: [any Compositor]`** — public read-only storage. Preserved across the existing modifier chain (`.trimmed`, `.reversed`, `.muted`, `.filter`, `.speed`, `.id`, `.withAudio`); every internal init now threads it through.
- **Engine**: `FilterProcessor.apply` extends to accept `compositors: [any Compositor]` alongside filters. Both run in the same `applyingCIFiltersWithHandler` per-frame closure — one extra encode/decode pass total even when both are set on a clip. Order: filters in declaration order, then compositors in declaration order.

Tier 3 features (per-clip crop, alpha-mask crop) ship as built-in `Compositor` implementations on top of this foundation.

### Out of scope for v0.5 (deferred to v0.6 alongside multi-track timeline)

- Multi-input compositors (e.g. a compositor that blends two source images for a custom transition). Requires the lower-level `AVVideoCompositing` path.

### Added — Chroma-key filter

- **`ChromaKey`** value type — `Sendable`, `Equatable`. Constructed with `ChromaKey(color: PlatformColor, threshold: Double)`. Synchronously precomputes a 64³ color cube using ITU-R BT.601 chroma distance (`(Cb, Cr)` Euclidean); pixels within `threshold` of the target's chroma are zeroed (premultiplied alpha = 0). Cube is reused across every clip the value is applied to.
- **`Filter.chromaKey(ChromaKey)`** — new case mapping to `CIColorCube`.
- **`Filter.chromaKey(color:threshold:)`** — convenience factory wrapping `ChromaKey(color:threshold:)`.
- **`ColorComponents`** value type — packed RGB-in-`[0,1]` extraction from `PlatformColor`. Public so callers can build a `ChromaKey` without going through the `PlatformColor` round-trip on macOS (where `NSColor` requires a color-space normalization step before component access).

### Added — LUT filter

- **`LUT`** value type — loads and parses a `.cube` 3D LUT file once. `Sendable`, `Equatable`. Constructed with `try LUT(url:)`; throws ``KadrError/invalidLUT(_:reason:)`` on missing file, missing `LUT_3D_SIZE`, mismatched entry count, or unsupported `LUT_1D_SIZE`. `TITLE` / `DOMAIN_MIN` / `DOMAIN_MAX` headers are accepted and ignored.
- **`Filter.lut(LUT)`** — new case mapping to `CIColorCube`. Accepts a pre-loaded `LUT` so the file is parsed once and reused across clips.
- **`Filter.lut(url:)`** throwing convenience factory — loads + wraps in one call. Equivalent to `.lut(try LUT(url: url))`.
- New `KadrError.invalidLUT(URL, reason: String)` case.

### Tests

- New `OverlayVisibilityTests` suite (7 tests) covering the public-API contract via a non-`@testable` import — defaults, both range forms, all three concrete overlays, modifier-chain survival.
- 2 new engine-side tests in `OverlayTests` verifying the keyframe animation attaches at `kadr.visibilityRange` with the right shape, and that overlays without a range still get full opacity and no animation.
- New `LUTTests` suite (12 tests) covering the `.cube` parser (valid identity LUT, comments + headers, missing dimension, mismatched count, 1D LUT rejection, malformed entries), the public init's I/O path, filter-case equality and CIFilter mapping, and the throwing convenience factory.
- New `ChromaKeyTests` suite (10 tests) covering construction, `Equatable` semantics, cube edge cases (threshold = 0 → fully opaque, threshold ≫ → fully transparent, mid threshold → partial removal), premultiplied-alpha invariant, filter-case mapping, and `ColorComponents` extraction.
- New `CompositorTests` suite (7 tests) covering the public-API contract via a non-`@testable` import — default empty list, protocol form append, closure-form wrap, multi-compositor accumulation in declaration order, modifier-chain survival, closure receives the right `CompositorContext`, and the public `CompositorContext` initializer.
- New `ClipCropTests` suite (6 tests) covering `VideoClip.crop(...)` — appends a compositor, preserves prior compositors, multiple crops accumulate, modifier-chain survival, default anchor smoke test, and a Compositor-protocol shape sanity check.
- New `ClipMaskTests` suite (6 tests) covering `VideoClip.mask(_:)` — both `CIImage` and `PlatformImage` overloads, prior-compositor preservation, multi-mask accumulation, modifier-chain survival, coexistence with `.crop`.

## [0.4.1] - 2026-04-27

Additive patch release driven by [`kadr-ui`](https://github.com/SteliyanH/kadr-ui)'s timeline component, which needs stable per-clip identity that survives reorders and trims. No breaking changes; adds one new public type and one new modifier method per media-clip type.

### Added ([#41](https://github.com/SteliyanH/kadr/pull/41))

- **`ClipID`** — stable, user-supplied identifier for clips, mirroring ``LayerID``'s role for overlays. `Hashable`, `Sendable`, `ExpressibleByStringLiteral`. Returns `nil` from ``Clip/clipID`` for unidentified clips and for ``Transition`` (which isn't an addressable unit).
- **`Clip.clipID: ClipID?`** — new protocol requirement with a default `nil` implementation. Existing custom conformers don't need to change.
- **`.id(_:)`** modifier on ``VideoClip``, ``ImageClip``, and ``TitleSequence`` — opt-in identifier assignment, preserved across the existing modifier chain (`.trimmed(to:)`, `.reversed()`, `.speed(_:)`, `.filter(_:)`, `.background(_:)`, etc.).

### Tests

- New `ClipIDTests` suite (12 tests) verifying the public surface, ID survival across modifier chains, generic protocol access via `[any Clip]`, and that ``Transition`` keeps the default `nil` ID. Full suite: 243.

### Documentation ([#42](https://github.com/SteliyanH/kadr/pull/42))

- README gains a v0.4.1 Features section.
- New `Examples/V041Showcase.swift` covering ID survival through modifier chains, generic `[any Clip]` iteration, and the selection-model pattern that timeline UIs use.

## [0.4.0] - 2026-04-27

The v0.4.0 release exposes the public introspection and preview primitives needed to build a UI layer on top of `Video`. Tracked separately from the [`kadr-ui`](https://github.com/SteliyanH/kadr-ui) SwiftUI package, which consumes these APIs.

### Added — Public introspection ([#34](https://github.com/SteliyanH/kadr/pull/34))

- `Video.clips`, `Video.overlays`, `Video.audioTracks`, `Video.preset`, `Video.crop` are now publicly readable. Iterate the composition's structure for custom timeline / preview / hit-testing UI without re-deriving state from the DSL.
- `CropRegion` is now public; its `position`, `size`, and `anchor` are publicly readable.
- `Preset.resolution: CGSize` and `Preset.frameRate: Int` are now public so callers can read pixel dimensions and fps from any preset (including `.custom`).
- `VideoClip` exposes `trimRange`, `isReversed`, `isMuted`, `replacementAudioURL`, `speedRate`, `filters` as public read-only properties.
- `ImageClip` exposes `backgroundColor` and `audioURL` as public read-only properties.
- `AudioTrack` exposes `volumeLevel`, `fadeInDuration`, `fadeOutDuration`, `duckingLevel` as public read-only properties.

### Added — Layout helpers ([#36](https://github.com/SteliyanH/kadr/pull/36))

- `Layout` — public namespace for layout helpers that mirror the engine's coordinate math.
- `Layout.resolveFrame(position:size:anchor:in:)` — resolve a `Position` + `Size` + `Anchor` triplet into the same render-space `CGRect` the export engine produces. Use from custom UI to draw hit-test regions that line up exactly with what the engine renders.

### Added — Preview API ([#37](https://github.com/SteliyanH/kadr/pull/37))

- `Video.makePlayerItem() async throws -> AVPlayerItem` (`@MainActor`) — produces an `AVPlayerItem` with the composition's videoComposition (preset resolution + frame rate, crop, transitions) and audioMix (background music, fades, ducking) pre-attached, ready for `AVKit.VideoPlayer`.
- `Video.thumbnail(at: CMTime) async throws -> PlatformImage` and `thumbnail(at: TimeInterval)` — render a single composition frame at `time` via `AVAssetImageGenerator`, honoring crop and preset resolution.
- **Overlays are intentionally not baked into the preview surface.** AVFoundation's `AVVideoCompositionCoreAnimationTool` is export-only and crashes if attached to a playback `videoComposition`. Preview consumers (e.g. kadr-ui) render overlays as views layered over the player using `Layout.resolveFrame(...)`. The exported file still bakes them in.

### Changed

- Extracted `buildSimpleVideoComposition` from `ExportEngine` to a shared internal `PlaybackComposer` ([#37](https://github.com/SteliyanH/kadr/pull/37)). Both export and preview pipelines now use the same videoComposition builder, so what plays back in `makePlayerItem()` matches what `export(to:)` writes (apart from the overlay limitation noted above). No behavior change for export.

### Tests

- New `IntrospectionTests` suite (14 tests) verifies the public read-only contract via a non-`@testable` import — a regression that demotes any introspection property back to `internal` will fail the build.
- New `LayoutHelpersTests` suite (7 tests) covers the public `Layout` API across normalized / pixel / percent / aspectFit cases and across multiple render sizes.
- New `PreviewAPITests` suite (8 tests) covers `makePlayerItem()` (image clip duration, video clip videoComposition shape, crop renderSize, overlay non-baking, identity-per-call) and `thumbnail(at:)` (returns a real frame, honors crop, accepts both `CMTime` and `TimeInterval`). Full suite: 202 → 231 across the v0.4.0 prep PRs.

### Documentation ([#38](https://github.com/SteliyanH/kadr/pull/38))

- New `Preview & Introspection (v0.4+)` Topics section in `Kadr.md` listing `Video.makePlayerItem()`, both `thumbnail(at:)` overloads, and the `Layout` namespace.
- `CropRegion` added to the Cropping section now that it's a public type.
- `README` Features gains a v0.4 row above v0.3.
- `Examples/V040Showcase.swift` — five recipes covering introspection-driven timeline, AVPlayer construction, async thumbnail strip, hit-testing via `Layout.resolveFrame`, and an end-to-end preview-then-export flow.

## [0.3.0] - 2026-04-26

Overlay DSL & filters release. Adds a coherent layer-on-top-of-video story (text, image, sticker, watermark) on a foundation that's ready for KadrUI's gesture handling in v0.4.

### Added — Foundation

- **`Position` / `Size` / `Anchor`** layout primitives ([#21](https://github.com/SteliyanH/kadr/pull/21)). `Position`: `.normalized` (default — resolution-independent), `.pixels`, `.percent`, plus 9 named anchors (`.topLeft`...`.bottomRight`). `Size` mirrors with `.aspectFit` / `.aspectFill` for media-aware layouts. `Anchor` is a 9-point alignment enum.
- **`LayerID`** stable identifier ([#22](https://github.com/SteliyanH/kadr/pull/22)). String-backed, `ExpressibleByStringLiteral`. Reserved for KadrUI hit-testing in v0.4.

### Added — Overlays

- **`ImageOverlay`** ([#23](https://github.com/SteliyanH/kadr/pull/23)) — image laid on top of the composition with `.position` / `.size` / `.anchor` / `.opacity` / `.id`. Wires `AVVideoCompositionCoreAnimationTool` into the export pipeline.
- **`Overlay`** protocol + **`TextOverlay`** + **`TextStyle`** ([#24](https://github.com/SteliyanH/kadr/pull/24)). Text overlays via `CATextLayer` with font weight, color, alignment, multi-line wrapping. `Video.overlay(_:)` is generic over any `Overlay`.
- **`StickerOverlay`** ([#25](https://github.com/SteliyanH/kadr/pull/25)) — distinct sticker primitive with `.shadow(...)` and `.rotation(_:)` modifiers (radians + degrees overloads) on top of the standard layout chain.
- **`Video.watermark(_:position:size:opacity:)`** sugar ([#26](https://github.com/SteliyanH/kadr/pull/26)) — corner-anchored, defaults to `.bottomRight` at 60% opacity. Layer ID `"watermark"`.

### Added — Filters & cropping

- **`Filter`** + **`VideoClip.filter(_ filters: Filter...)`** ([#27](https://github.com/SteliyanH/kadr/pull/27)). Six built-in `CIFilter` presets: `.brightness`, `.contrast`, `.saturation`, `.exposure`, `.sepia`, `.mono`. Variadic, accumulates with chained calls, applied per-clip via a pre-render pass through `AVMutableVideoComposition.videoComposition(applyingCIFiltersWithHandler:)`.
- **`Video.crop(at:size:anchor:)`** ([#28](https://github.com/SteliyanH/kadr/pull/28)). Composition-wide rectangular crop sharing the `Position` / `Size` / `Anchor` foundation. `videoComposition.renderSize` becomes the crop size; layer instructions are translated by `-cropOrigin` via `.concatenating(...)`.

### Added — Sugar

- **`BackgroundMusic`** + **`Video.backgroundMusic(...)`** ([#29](https://github.com/SteliyanH/kadr/pull/29)). Wraps `AudioTrack` with sensible defaults (volume 0.6, fadeIn 0.5s, fadeOut 1.0s, ducking to 0.3). `duckingLevel: nil` opts out.
- **`TitleSequence`** clip ([#29](https://github.com/SteliyanH/kadr/pull/29)). Title text + style + background, rendered to a `PlatformImage` at the export's render size when consumed by the engine. Cross-platform `NSAttributedString` rendering, multi-line via `\n`.
- **`Timecode`** SMPTE formatter ([#29](https://github.com/SteliyanH/kadr/pull/29)). `HH:MM:SS:FF` format/parse at `.fps24`/`.fps25`/`.fps30`/`.fps50`/`.fps60`/`.custom(Int)`. Drop-frame timecode (29.97/59.94 with `;`) intentionally not supported in v0.3.0.

### Changed

- `applyDucking` engine helper now skips ducking ramps that overlap fade-in/fade-out ranges via `CMTimeRangeGetIntersection` ([#29](https://github.com/SteliyanH/kadr/pull/29)). AVFoundation rejects overlapping volume ramps; this prevents the crash that surfaced when `BackgroundMusic`'s default fadeIn coincided with the start-of-clip ducking ramp.
- Single-`ImageClip` fast path in `Video.export` is now bypassed when **overlays** ([#23](https://github.com/SteliyanH/kadr/pull/23)) **or** **crop** ([#28](https://github.com/SteliyanH/kadr/pull/28)) are set — both require the videoComposition path.

### Tests

- Test count grew from 103 → **202** across new suites: `LayoutTests`, `OverlayTests`, `FilterTests`, `CropTests`, `SugarTests`.

### Documentation

- DocC `///` comments on every new public symbol.
- New "Layout / Overlays / Filters / Cropping / Sugar (v0.3+)" Topics sections in `Kadr.md`.
- Existing `FrameAccuracy` article remains the canonical reference for the `CMTime` / `TimeInterval` overload pattern, which `Position` and `Size` extend with their `.normalized` / `.pixels` / `.percent` distinction.

### Out of scope (deferred to v0.5)

- **Per-clip cropping** (`VideoClip.crop(...)`) — comes free with the planned custom-compositor work
- **Alpha-mask cropping** (any shape, not just rectangles) — same reason
- **Time-ranged overlay visibility** — overlays in v0.3.0 are visible for the entire composition. Time-ranging requires `CABasicAnimation` with `AVCoreAnimationBeginTimeAtZero`, deferred for engineering scope reasons.

## [0.2.1] - 2026-04-26

Polish release in response to community feedback. Same feature surface as v0.2.0 with frame-accurate timing throughout the API.

### Changed

- **API**: time-related parameters now accept `CMTime` for frame-accurate precision, with `TimeInterval` retained as ergonomic overloads. Internal storage of all durations migrated to `CMTime` / `CMTimeRange`. Engine arithmetic operates in `CMTime` end-to-end; fade halving uses `CMTimeMultiplyByRatio` (exact) instead of `seconds / 2`. ([#11](https://github.com/SteliyanH/kadr/pull/11))
  - `Transition.fade`, `.dissolve`, `.slide` cases now bind `CMTime`. Direct call sites (`Transition.fade(duration: 0.5)`) continue to work via static factory overloads. **Breaking** for code that pattern-matches the cases (`case .fade(let d)` now binds `CMTime`).
  - `VideoClip.trimmed(to: CMTimeRange)` added. Existing `.trimmed(to: ClosedRange<TimeInterval>)` retained.
  - `VideoClip.thumbnail(at: CMTime)` added.
  - `ImageClip(_:duration:)` and `ImageClip.duration(_:)` gain `CMTime` overloads.
  - `AudioTrack.fadeIn(_:)` / `.fadeOut(_:)` gain `CMTime` overloads.
- `VideoClip.trimmed` argument labels unified across overloads — both forms now use `to:`. ([#12](https://github.com/SteliyanH/kadr/pull/12))
- Transition validation now emits a specific error when an adjacent clip is an untrimmed `VideoClip` (synchronous duration is `.zero`), pointing the user at `.trimmed(to:)`. ([#14](https://github.com/SteliyanH/kadr/pull/14))

### Documentation

- DocC `///` comments added across every public symbol that didn't have one — `Video`, `VideoClip`, `ImageClip`, `AudioTrack`, `Clip`, `VideoBuilder`, `AudioBuilder`, `Preset`, `Codec`, `Exporter`, `ExportProgress`, `KadrError`. ([#13](https://github.com/SteliyanH/kadr/pull/13))
- New `FrameAccuracy.md` DocC catalog article explaining the `CMTime` vs `TimeInterval` overload pattern, the wall-clock vs media-time distinction, and the engine's precision guarantees.
- `ExportProgress.estimatedTimeRemaining` is documented as wall-clock (not media) time, hence `TimeInterval`.

### Tests

- Test count grew from 80 → 103. New suites: `CMTimeAPITests` (precision round-trip), `EdgeCasesTests` (mixed-timescale CMTime, speed × reverse, speed × dissolve, boundary clip durations, multiple background tracks with ducking).

## [0.2.0] - 2026-04-26

### Added

- **Transition engine** wired through `CompositionBuilder`:
  - `Transition.fade(duration:)` — fade-through-black; clips do not overlap
  - `Transition.dissolve(duration:)` — cross-blend; clips overlap by `duration`
  - `Transition.slide(direction:duration:)` — slide via `CGAffineTransform` ramp; supports `.fromLeft`, `.fromRight`, `.fromTop`, `.fromBottom`
  - All transitions overlay correctly with audio crossfades on overlapping clip audio
- **Speed control**: `VideoClip.speed(_ rate: Double)` — `0.25...4.0`. Audio pitch is preserved (`AVAssetExportSession.audioTimePitchAlgorithm = .spectral`).
- **Audio ducking**: `AudioTrack.ducking(_ targetVolume: Double)` — auto-lowers the music track's volume while clip audio is playing (100 ms ramp window).
- **Typed errors**: `KadrError.invalidTransition`, `.invalidSpeed`, `.invalidDuckingLevel` for export-time validation.

### Changed

- `Transition.fade` semantics: previously implemented as a cross-fade (overlapping clips with opposing opacity ramps). Now means **fade-through-black**, matching standard editing terminology. The previous behavior is available as `Transition.dissolve`. Since v0.1.0-alpha never wired transitions through the engine, no exported behavior is broken.
- Test suite grew from 48 → 80 tests (transitions, speed, ducking).

### Fixed

- CI: bundled `Tests/KadrTests/Resources/sample.mov` re-encoded to 540p/10s. The previous 4K source caused decode failures on the GitHub `macos-15` runner.

## [0.1.0-alpha] - 2026-04-23

### Added

- Result-builder DSL with `Video { ... }` syntax
- `ImageClip` for static image to video conversion
- `VideoClip` for existing video file manipulation
- `AudioTrack` with `.volume(_:)`, `.fadeIn(_:)`, `.fadeOut(_:)` modifiers
- Clip modifiers: `.trimmed(to:)`, `.reversed()`, `.muted()`, `.withAudio(_:)`
- Export presets: `.reelsAndShorts`, `.tiktok`, `.square`, `.cinema`, `.custom(...)`
- H.264 and HEVC codec support
- `Exporter` class with `AsyncThrowingStream<ExportProgress, Error>` for progress tracking
- `ExportProgress.estimatedTimeRemaining` time estimation
- `Exporter.cancel()` for cancelling in-progress exports
- `VideoClip.thumbnail(at:)` for frame extraction
- `VideoClip.metadata` for reading duration, resolution, frame rate
- `Transition` type (API defined, engine implementation deferred to v0.2)
- Typed errors via `KadrError`
- Platform type aliases (`PlatformImage`, `PlatformColor`) for cross-platform support
- SimpleEditor sample app
- 48 tests covering DSL, export, and API validation
