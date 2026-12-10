# Video Effects

Change a clip's frames with your own code, per frame, with no extra encode.

## Overview

A ``VideoEffect`` is code that draws on a clip's frames. It runs in kadr's compositor
as the video plays or exports, after the clip's ``Filter``s and ``Compositor``s, on the
frame upright at the source's size, before the clip is scaled into the video's frame.

The simplest effect has no state. It conforms to both ``VideoEffect`` and
``VideoEffectRenderer`` and writes one method:

```swift
struct Grain: VideoEffect, VideoEffectRenderer {
    var amount = 0.1

    func render(_ image: CIImage, context: EffectContext) -> CIImage {
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .cropped(to: image.extent)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount),
            ])
        return noise.composited(over: image)
    }
}

let video = Video {
    VideoClip(url: clipURL).effect(Grain())
    ImageClip(photo, duration: 3).effect(Grain(amount: 0.2))
}
```

``VideoClip``, ``ImageClip`` and ``TitleSequence`` all take effects, and a clip's
effects run in the order they were added.

## Tracks and the whole video

A ``Track`` and the ``Video`` itself take effects too. These draw on the video's frame
rather than one clip's: a Track's effect on its clips placed and composited together,
the video's on every clip composited, before overlays. The video's frame is
opaque, black where no clip is drawn, as it's written to the file.

```swift
let video = Video {
    VideoClip(url: clipURL)
    Track(at: 2) {
        VideoClip(url: inset).transform(Transform(scale: 0.4))
    }
    .effect(Grain(amount: 0.3))     // only the inset is grainy
}
.effect(Grain())                    // a little grain over everything
```

The ``EffectContext`` of a Track's effect counts time from the Track's start, and a
video effect's from the start of the video.

## Preparing first

`render` is called for every frame, synchronously, so it has to be quick. Work that
takes time, such as loading a model or analysing the source, goes in
``VideoEffect/prepare(for:in:)``, which is `async` and returns the renderer:

```swift
struct FollowTheSubject: VideoEffect {
    func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer {
        guard case .clip(let clip) = target, let source = clip.sourceURL else { return Crop(box: nil) }
        let box = try await findSubject(in: source, during: clip.sourceTimeRange)
        return Crop(box: box)
    }

    struct Crop: VideoEffectRenderer {
        let box: CGRect?
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            guard let box else { return image }
            return image.cropped(to: box)
        }
    }
}
```

`prepare` runs once per export, preview or thumbnail request, for each clip, Track or
video the effect is attached to, so one effect value can be shared. Its
``EffectTarget`` says which. If it throws, the
export throws the same error.

``EffectSetup`` has the size and frame rate of the video, a shared `CIContext` for
rendering intermediates, and the Metal device for effects with their own kernels.
``EffectContext`` has, for each frame, the time since the start of the clip, the time
since the start of the video, the clip's length and the size of the video's frame.

## Transitions

A ``TransitionEffect`` draws a transition of your own: it gets the outgoing and incoming
clips' frames, placed on the video's frame, and how far through the transition it is.
Put it between two clips with ``EffectTransition``:

```swift
struct Wipe: TransitionEffect {
    func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage {
        let edge = context.renderSize.width * progress
        return incoming
            .cropped(to: CGRect(x: 0, y: 0, width: edge, height: context.renderSize.height))
            .composited(over: outgoing)
    }
}

let video = Video {
    VideoClip(url: a).trimmed(to: 0...3)
    EffectTransition(Wipe(), duration: 0.5)
    VideoClip(url: b).trimmed(to: 0...3)
}
```

It follows the same rules as a ``Transition``: between two clips, never first or last,
never two in a row, and shorter than the clips beside it. It overlaps them by its
duration, as a dissolve does, so this video is 5.5 seconds long.

## Clips drawn by code

A ``RenderableClip`` is a clip whose frames come from code rather than a file: a
generated background, a chart, a rendered scene. It prepares once, like an effect, and
returns a ``ClipFrameSource`` that draws each frame:

```swift
struct Gradient: RenderableClip, ClipFrameSource {
    var duration = CMTime(value: 3, timescale: 1)

    func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }

    func frame(at time: CMTime, context: EffectContext) -> CIImage {
        let shade = time.seconds / duration.seconds
        return CIImage(color: CIColor(red: shade, green: 0.2, blue: 1 - shade))
            .cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }
}

let video = Video {
    Gradient()
    Transition.dissolve(duration: 0.5)
    VideoClip(url: clipURL).trimmed(to: 0...4)
}
```

The first frame's size is the clip's size, and the clip is placed like any other:
scaled to fill the video's frame, then its `transform` and `opacity`. It takes
`startTime`, Tracks and transitions too. To give it effects, put it in a ``Track``.

A clip type kadr can't render, one that isn't kadr's own and isn't a
``RenderableClip``, makes the export throw. Before 1.5 it was silently left out.
``Video/diagnose()`` reports it as ``Diagnostic/Kind/unsupportedClip``.

## Overlays drawn by code

An ``OverlayRenderable`` is an overlay whose image comes from code, frame by frame:
animated captions, a live chart, a ticker. It's placed like any overlay, by its
position, size (its image's own size if it has none), anchor, opacity and visibility
range:

```swift
struct Elapsed: OverlayRenderable, OverlayFrameSource {
    var position: Position = .normalized(x: 0.5, y: 0.9)
    var size: Size?
    var anchor: Kadr.Anchor = .center      // SwiftUI has an `Anchor` too
    var opacity: Double = 1
    var layerID: LayerID?

    func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource { self }

    func image(at time: CMTime, context: EffectContext) -> CIImage? {
        CIFilter(name: "CITextImageGenerator", parameters: [
            "inputText": String(format: "%.1f s", time.seconds),
            "inputFontSize": 48,
        ])?.outputImage
    }
}

let video = Video { VideoClip(url: clipURL) }.overlay(Elapsed())
```

In a file that also imports SwiftUI, write `Kadr.Anchor`: SwiftUI has a type of the
same name.

It's drawn in kadr's compositor, so it shows in previews, works with a bitrate set by
``Video/quality(_:)``, and exports on the iOS Simulator. Until kadr 1.6 it's drawn
below the built-in overlays (text, image and sticker), whatever the order they were
added in. An overlay of a type kadr can't draw makes the export throw, and
``Video/diagnose()`` reports it as ``Diagnostic/Kind/unsupportedOverlay``.

## Saving effects

An effect that can be saved with a project conforms to ``IdentifiedEffect``: it gives
its type a stable ``EffectTypeID`` and is `Codable`. kadr's crop is one:
``VideoClip/crop(at:size:anchor:)`` adds a ``CropEffect``, and
``VideoClip/mask(_:)-(CIImage)`` adds a ``MaskEffect``, and both can be read back from
the clip's `effects`.

## Topics

### Writing an effect

- ``VideoEffect``
- ``VideoEffectRenderer``
- ``EffectSetup``
- ``EffectTarget``
- ``EffectClipInfo``
- ``EffectContext``

### Transitions

- ``TransitionEffect``
- ``EffectTransition``

### Clips drawn by code

- ``RenderableClip``
- ``ClipFrameSource``

### Overlays drawn by code

- ``OverlayRenderable``
- ``OverlayFrameSource``

### Identity

- ``EffectTypeID``
- ``IdentifiedEffect``
- ``CropEffect``
- ``MaskEffect``
