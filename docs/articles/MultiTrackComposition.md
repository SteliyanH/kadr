# Multi-Track Composition

Putting clips beside each other in time rather than after each other.

## Overview

By default, clips in a ``Video`` builder chain: each starts where the previous one
ended. That is the right model for a cut sequence and the wrong one for anything
layered — a picture-in-picture, a watermark clip, a reaction inset.

Two constructs break the chain, and which one to reach for depends on whether you
are placing *one* clip or *several*.

## One clip, placed by time

``VideoClip/at(time:)-(TimeInterval)`` pins a clip to an absolute composition time. It leaves the
chain — the clips around it behave as though it were not there:

```swift
let video = Video {
    VideoClip(url: main).trimmed(to: 0...10)     // the spine
    VideoClip(url: inset).trimmed(to: 0...3)
        .at(time: 2.0)                            // floats above it
        .transform(Transform(center: .topRight, scale: 0.3, anchor: .topRight))
}
```

Later clips draw above earlier ones, so declaration order is layer order. Without
a ``Transform`` the inset covers the spine completely, which is almost never what
was wanted — placement and scale usually travel together.

## Several clips, as a group

``Track`` is a parallel sub-timeline. Clips inside it chain among themselves,
while the track as a whole sits at one point in the parent:

```swift
let video = Video {
    VideoClip(url: main).trimmed(to: 0...20)

    Track(at: 2.0) {
        VideoClip(url: a).trimmed(to: 0...3)
        VideoClip(url: b).trimmed(to: 0...3)     // starts when `a` ends
    }
    .opacity(0.8)
}
```

Reach for `Track` when the layered content has its own internal sequence. Reach
for `at(time:)` when it is a single element. Using `at(time:)` on each clip of a
sequence works, but it makes every duration a hand-computed offset — and the
arithmetic breaks the moment one clip's length changes.

## Splitting the frame

A clip normally fills the whole frame. ``VideoClip/placed(in:)`` gives it a
``Region`` of the frame instead, in fractions from the top left. It fills the
region the same way, centred, and is cut off at the region's edges. Its
``Transform`` then works inside the region, so `.center` is the region's centre:

```swift
let video = Video {
    VideoClip(url: main).trimmed(to: 0...10)
    VideoClip(url: inset).trimmed(to: 0...10)
        .at(time: 0)
        .placed(in: Region(x: 0.6, y: 0.05, width: 0.35, height: 0.35))
}
```

``Split`` and ``Grid`` do the arithmetic for clips that share the frame. Each clip
in the block becomes a ``Track`` placed in its part, so a pane can be a `Track` of
its own with clips one after another and transitions between them:

```swift
let video = Video {
    Grid(columns: 2) {
        VideoClip(url: a).trimmed(to: 0...6)
        VideoClip(url: b).trimmed(to: 0...6)
        Track {
            VideoClip(url: jump).trimmed(to: 0...3)
            Transition.dissolve(duration: 0.5)
            VideoClip(url: spin).trimmed(to: 0...3)
        }
        VideoClip(url: wave).trimmed(to: 0...6)
    }
    .spacing(0.02)
}
```

The gap left by `.spacing(_:)` is a fraction of the frame's shorter side, so it's
as wide across as it is down; what's below shows through it.

A clip fills its frame or region by default, cropping what doesn't fit.
``VideoClip/fit(background:)`` fits it instead, so all of it shows, and draws a
``FitBackground`` in the bars: a colour, or the clip itself blurred. On a `Track`
it applies to each clip inside. A clip's effects,
such as a ``MaskShape``, see the region as their frame. kadr's compositor does the
cutting, so a video with a region is drawn by it.

## Shapes and blending

A layer doesn't have to cover what's below it. ``VideoClip/mask(_:feather:)`` cuts
a clip to a ``MaskShape``, and ``VideoClip/blendMode(_:)`` mixes its colours with
the layers below instead of drawing over them:

```swift
let video = Video {
    VideoClip(url: main).trimmed(to: 0...10)
    VideoClip(url: inset).trimmed(to: 0...10)
        .at(time: 0)
        .mask(.roundedRectangle(cornerRadius: 0.1))
        .transform(Transform(center: .topRight, scale: 0.35, anchor: .topRight))
    VideoClip(url: lightLeak).trimmed(to: 0...10)
        .at(time: 0)
        .blendMode(.screen)
}
```

The shape is fitted to the part of the clip that's on screen before its
``Transform``, so it keeps its shape at any scale. A ``Track`` takes a blend mode
too, for each clip inside that has none of its own.

Blending is done by kadr's compositor, so a video with a blend mode is drawn by it.
A ``MultiInputCompositor`` set with ``Video/compositor(_:)-(MultiInputCompositor)``
replaces kadr's blending and ignores the modes.

## What multi-track costs

A composition with any clip carrying an explicit start time, a `Track`, or a
per-clip transform routes through the multi-track builder, which produces a
video composition with per-clip layer instructions.

That path is measurably more expensive than the simple one — roughly three times
the export time for a four-clip composition in this project's own benchmarks. It
is not a reason to avoid layering, but it is a reason not to reach for
`at(time:)` when a plain chain would do.

## Naming tracks

``Track/init(name:_:)`` takes an optional label. It does not affect rendering; it
exists so a consuming editor can show something meaningful in a timeline UI
instead of *Track 2*.

## See Also

- ``Track``
- ``Transform``
- ``Region``
- ``Split``
- ``Grid``
- ``MaskShape``
- ``BlendMode``
- ``Clip/startTime``
- <doc:CustomCompositors>
