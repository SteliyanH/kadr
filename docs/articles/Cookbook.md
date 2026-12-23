# Cookbook

Short answers to the common "how do I…" questions about video on Apple
platforms.

## Overview

Each recipe is a complete composition. Export any of them with
`try await video.export(to: outputURL)`, or preview one with
``Video/makePlayerItem()``. <doc:GettingStarted> covers both.

## Combining and cutting

### How do I merge several videos into one?

List the clips. They play in order, and each is scaled to fill the output frame
and centred, so their sizes need not match:

```swift
let video = Video {
    VideoClip(url: a)
    VideoClip(url: b)
    VideoClip(url: clipURL)
}
.preset(.cinema)       // 1920×1080
```

Set the preset to the shape you want. Without one the output is vertical,
1080×1920, and landscape clips lose their sides to fill it.

### How do I trim a video?

```swift
let video = Video {
    VideoClip(url: clipURL).trimmed(to: 2...8)    // keep seconds 2 to 8
}
```

For frame-exact cuts, pass a `CMTimeRange` instead. See <doc:FrameAccuracy>.

### How do I crossfade between two clips?

Put a ``Transition`` between them:

```swift
let video = Video {
    VideoClip(url: a)
    Transition.dissolve(duration: 0.75)
    VideoClip(url: b)
}
```

A dissolve overlaps the two clips, so the video is shorter than the clips laid
end to end by the dissolve's length. A transition must be shorter than both of
the clips it joins, and cannot come first or last.

### How do I make a slideshow from photos?

```swift
let video = Video {
    ImageClip(first, duration: 3)
    Transition.dissolve(duration: 0.5)
    ImageClip(second, duration: 3)
    Transition.dissolve(duration: 0.5)
    ImageClip(third, duration: 3)
}
.audio(url: musicURL)
```

<doc:Slideshows> adds slow zooms, title cards and fitting the music.

## Sound

### How do I add background music?

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.audio {
    AudioTrack(url: musicURL)
        .volume(0.6)
        .fadeIn(1)
        .fadeOut(2)
        .ducking(0.25)     // quieter while the clip's own sound plays
}
```

### How do I mute a clip, or replace its sound?

```swift
let video = Video {
    VideoClip(url: a).muted()                    // silent
    VideoClip(url: b).withAudio(musicURL)        // this file's sound instead
}
```

`withAudio` is cut to the clip's length and does not loop.

## Speed

### How do I make slow motion or a time-lapse?

```swift
let video = Video {
    VideoClip(url: a).speed(0.5)      // half speed
    VideoClip(url: b).speed(4)        // four times as fast
}
```

The rate must be between 0.25 and 4. For a speed that changes during the clip,
pass a curve: `.speed(.curved(animation))`.

### How do I ramp into slow motion?

Use a preset. Each one is a ready-made curve:

```swift
let video = Video {
    VideoClip(url: jump).trimmed(to: 0...6).speed(.hero(at: 3))      // slow around 3 s
    VideoClip(url: spin).trimmed(to: 0...4).speed(.bullet(at: 2))    // fast, slow, fast
    VideoClip(url: sprint).trimmed(to: 0...8).speed(.montage(over: 8))  // fast and slow in turn
    VideoClip(url: wave).trimmed(to: 0...3).speed(.flashOut(from: 2))
}
```

The times are seconds into the trimmed clip, before the ramp stretches it.
`.flashIn()` is the opposite of `.flashOut`: it starts fast and settles.

### How do I freeze a frame?

```swift
let video = Video {
    VideoClip(url: jump)
        .trimmed(to: 0...6)
        .freeze(at: 3.2, for: 1.5)   // hold the frame 3.2 s in for 1.5 s
}
```

The clip gets 1.5 seconds longer and its sound is silent while the frame is held.
A time past the clip's end holds its last frame, which is how to end on a still.

### How do I play a clip backwards?

```swift
let video = Video {
    VideoClip(url: clipURL).trimmed(to: 0...3).reversed()
}
```

kadr writes the reversed frames to a temporary file first, so keep reversed
clips short.

## Text and images on top

### How do I put text on a video?

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.overlay(
    TextOverlay("Day one", style: TextStyle(fontSize: 96, weight: .bold, shadow: TextShadow()))
        .position(.normalized(x: 0.5, y: 0.85))
        .visible(during: 0.5...4)
        .animation(.fadeIn(duration: 0.4))
)
```

`fontSize` is in pixels of the exported video, so a size looks the same at
every preview size.

### How do I put a SwiftUI view or a chart in a video?

Wrap it in a ``ViewClip``. It's drawn once per frame, and the ``ViewContext`` it's
given says how far through the clip it is, so the view can move:

```swift
let video = Video {
    ViewClip(duration: 3) { context in
        Text("\(Int(context.progress * 100))%")
            .font(.system(size: 160, weight: .bold).monospacedDigit())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .foregroundStyle(.white)
    }
    VideoClip(url: clipURL)
}
```

Drive the view from `context.time` or `context.progress`; SwiftUI's own animations
don't run between frames. A Swift Charts `Chart` works the same way. To draw a view
on top of the video instead, use ``ViewOverlay``.

### How do I add a logo or watermark?

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.overlay(
    ImageOverlay(logo)
        .size(.aspectFit(within: .normalized(width: 0.2, height: 0.1),
                         sourceAspect: logo.size.width / logo.size.height))
        .position(.normalized(x: 0.96, y: 0.96))
        .anchor(.bottomRight)
        .opacity(0.8)
)
```

`.anchor(.bottomRight)` puts the logo's corner, not its centre, at the
position, so it sits just inside the frame's corner.

### How do I show one video in a corner of another?

Give the second clip a start time with `.at(time:)`. It then plays on a layer
above the first instead of after it:

```swift
let video = Video {
    VideoClip(url: main)
    VideoClip(url: inset)
        .at(time: 1)
        .transform(Transform(center: .normalized(x: 0.96, y: 0.04), scale: 0.3, anchor: .topRight))
}
```

<doc:MultiTrackComposition> covers layers and tracks.

### How do I show two videos side by side?

Put them in a ``Split``. Each one fills its half of the frame, cut off at the
edge, and both play at once:

```swift
let video = Video {
    Split(.horizontal) {
        VideoClip(url: a).trimmed(to: 0...10)
        VideoClip(url: b).trimmed(to: 0...10)
    }
    .spacing(0.01)
}
```

`.vertical` stacks them, `.sizes(2, 1)` gives the first two thirds of the frame,
and ``Grid`` lays out four or more in rows. To put one clip in any part of the
frame, use ``VideoClip/placed(in:)`` with a ``Region``.

### How do I show a video in a circle?

Cut the clip to a shape with ``VideoClip/mask(_:feather:)``. Outside the shape
the clip is transparent, so the layer below shows through:

```swift
let video = Video {
    VideoClip(url: main)
    VideoClip(url: inset)
        .at(time: 0)
        .mask(.circle)
        .transform(Transform(center: .normalized(x: 0.96, y: 0.96), scale: 0.3, anchor: .bottomRight))
}
```

The other shapes are `.ellipse`, `.rectangle` and
`.roundedRectangle(cornerRadius:)`. A `feather:` softens the edge.

### How do I add a light leak or a film-dust overlay?

Put the overlay clip on a layer above and blend it with ``BlendMode/screen``.
Screen keeps only what's lighter than black, so footage shot on black adds its
light and nothing else:

```swift
let video = Video {
    VideoClip(url: main).trimmed(to: 0...6)
    VideoClip(url: lightLeak).trimmed(to: 0...6)
        .at(time: 0)
        .blendMode(.screen)
}
```

Use ``BlendMode/multiply`` for the opposite, a dark texture on white.

### How do I remove a green screen?

```swift
let video = Video {
    ImageClip(photo, duration: 5)                   // what shows through
    VideoClip(url: clipURL)                         // filmed on green
        .filter(.chromaKey(color: .green, threshold: 0.35))
        .at(time: 0)
}
```

## Look

### How do I apply a filter or a colour grade?

```swift
let grade = try LUT(url: lutURL)                              // a .cube file

let video = Video {
    VideoClip(url: a).filter(.saturation(0))                  // black and white
    VideoClip(url: b).filter(.contrast(1.1), .vignette())
    VideoClip(url: clipURL).filter(.lut(grade))
}
```

### How do I crop to a square?

Pick the shape with the output preset. Each clip is scaled to fill it and
centred:

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.preset(.square)
```

For a vertical video, use `.reelsAndShorts`, which is 1080×1920. To choose
which part of the frame to keep, use ``Video/crop(at:size:anchor:)``.

## Export

### How do I show a portrait video in a landscape one without cropping it?

Fit it with ``VideoClip/fit(background:)``. The whole picture shows, and the bars
at its sides are filled with the clip itself, scaled up and blurred:

```swift
let video = Video {
    VideoClip(url: clipURL).fit(background: .blur())
}
.preset(.cinema)
```

`.color(_:)` fills the bars with a colour instead, and `.clear` leaves them empty
for the layers below. A fitted clip in a ``Region`` fits the region.

### How do I keep the file under a size limit?

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.quality(.fileSize(bytes: 8_000_000))     // aim for 8 MB
```

kadr picks the bitrate from the video's duration. The result lands close to the
target, but not exactly on it.

### How do I make a GIF?

```swift
let gif = try await Video {
    VideoClip(url: clipURL).trimmed(to: 0...4)
}
.preset(.custom(width: 480, height: 270, frameRate: 30, codec: .h264))
.exportAnimatedImage(to: gifURL, frameRate: 15)
```

A GIF is the size of the preset, so keep it small. For full colour, pass
`format: .png` for an animated PNG; `loopCount:` sets how many times it plays.

### How do I export a title with a transparent background?

```swift
let title = try await Video {
    ViewClip(duration: 3) { context in
        Text("Chapter one")
            .font(.system(size: 140, weight: .bold))
            .foregroundStyle(.white)
            .opacity(min(context.time / 0.5, 1))
    }
}
.transparentBackground()
.export(to: titleURL)                      // a .mov
```

The movie is HEVC with alpha: where nothing is drawn stays see-through, so it lays
over other footage in Final Cut Pro, iMovie or another kadr video. Export it to a
`.mov`. Draw overlays with ``ViewOverlay``: text, image and sticker overlays are
drawn by Core Animation, which makes the frame opaque, so a transparent export
refuses them.

### How do I export just the sound?

```swift
let sound = try await Video {
    VideoClip(url: clipURL)
}
.audio(url: soundURL)
.exportAudio(to: soundURL)
```

The `.m4a` has everything you'd hear in the video, mixed, and is as long as the
video.

### How do I save the frames as images?

```swift
let stills = try await Video {
    VideoClip(url: clipURL)
}
.exportFrames(to: framesFolder, format: .jpeg(quality: 0.8), frameRate: 1)
```

One JPEG a second, named `frame_00000.jpg`, `frame_00001.jpg` and so on. Leave out
`frameRate` for every frame.

### How do I get a thumbnail?

```swift
let cover = try await Video {
    VideoClip(url: clipURL)
}
.thumbnail(at: 1.5)                       // the frame at 1.5 seconds
```

### How do I add subtitles?

```swift
let video = Video {
    VideoClip(url: clipURL)
}
.captions([
    Caption(text: "Hello", timeRange: CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))),
])
```

These are a subtitle track that players can turn on and off. To read `.srt`
or `.vtt` files, or to draw captions into the picture, use
[kadr-captions](https://github.com/SteliyanH/kadr-captions).
