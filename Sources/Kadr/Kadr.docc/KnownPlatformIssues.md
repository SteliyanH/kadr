# Known Platform Issues

Apple platform bugs that affect Kadr compositions, what they look like, and how to work
around them.

## Overview

These are bugs in AVFoundation or Core Animation, not in Kadr. Each one reproduces with
plain AVFoundation code. Kadr works around the ones it can; the ones listed here it
currently can't, so they're documented with a workaround instead.

Both issues below affect the **iOS Simulator only**. Real devices and macOS are not
affected.

## Overlay exports fail on older iOS Simulators

**Affects:** exports with any overlay (``TextOverlay``, ``ImageOverlay``,
``StickerOverlay``, ``Video/watermark(_:position:size:opacity:)``) on iOS Simulators
before 27.0. Previews are not affected: they don't use the export overlay path. In kadr
1.6.1 and earlier, every iOS Simulator is affected.

**What Kadr does:** ``Video/export(to:)`` with overlays throws
``KadrError/exportFailed(underlying:)`` there, with a message pointing here. It refuses
before rendering anything, because the underlying failure kills the app and can't be
caught.

**Cause:** overlays are drawn by `AVVideoCompositionCoreAnimationTool`. On the Simulator,
AVFoundation's video frames are ordinary `malloc` memory rather than IOSurfaces. When
Core Animation is given one to draw, it tries to wrap that memory in an IOSurface, and
libxpc kills the app with *"Attempt to pass a malloc(3)ed region to
xpc_shmem_create()"*. Kadr now gives Core Animation only the overlays, never the video's
frames, and exports with overlays work on the Simulators this has been checked on: iOS
27.0 and 27.2. Older ones are still refused.

**Workaround:** export on a newer Simulator, a device or macOS. If your app must export
on an older Simulator during development, leave the overlays out there:

```swift
var video = Video { VideoClip(url: clipURL) }
#if !targetEnvironment(simulator)
video = video.overlay(TextOverlay("Title"))
#endif
```

## Transition previews stall on the iOS Simulator

**Affects:** preview playback (``Video/makePlayerItem()``) of a composition with a
transition, on the iOS 26 Simulator, when the source clips' resolution exactly equals the
preset's render size. Export is not affected.
([#203](https://github.com/SteliyanH/kadr/issues/203))

**Symptom:** playback stops at the first transition. The player item posts
`AVPlayerItemFailedToPlayToEndTime` with error `-11800`, underlying `-19230`
("CoreAnimation image queue does not support this pixel format").

**Cause:** when the decoded frame already matches the render size, the Simulator's
display pipeline passes it straight to Core Animation's image queue, which supports
fewer pixel formats on the Simulator than on a device.

**Workaround:** for Simulator builds only, nudge the render size by half a point after
building the player item. `AVPlayerItem.videoComposition` is copied on set, so mutate a
copy and assign it back:

```swift
let item = try await video.makePlayerItem()
#if targetEnvironment(simulator)
if let composition = item.videoComposition?.mutableCopy() as? AVMutableVideoComposition {
    composition.renderSize.width += 0.5
    item.videoComposition = composition
}
#endif
```
