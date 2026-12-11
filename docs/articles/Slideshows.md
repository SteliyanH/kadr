# Building a Slideshow

Turning still images into a video, and the two things that make one watchable.

## Overview

A slideshow is the shortest path from nothing to an exported video: no source
footage, no trimming, no format questions. It is also the composition most likely
to look mechanical, because stills do not move and cuts between them are abrupt.

Two modifiers fix that, and they are the reason this article exists rather than a
one-line snippet.

## The minimum

``Slideshow`` takes a list of images and how often to change them. In a ``Video``
builder it stands for one ``ImageClip`` per image:

```swift
let slideshow = Video {
    Slideshow([first, second, third], every: 3.0)
}
.preset(.reelsAndShorts)

let file = try await slideshow.export(to: outputURL)
```

If you have no images to hand, ``SampleMedia`` generates them:

```swift
let images = (0..<4).map { SampleMedia.image(index: $0) }
let video = Video {
    Slideshow(images, every: 2.0)
}
```

A slideshow is not a clip of its own: the builder puts its clips into the timeline
where you wrote it, so a title or a video clip before or after it chains on as usual.
When you need a different length or setting per image, write the ``ImageClip``s
out instead; a slideshow is the same as writing them one per line.

## Making the cuts soft

A hard cut between two stills reads as a glitch rather than an edit. Give the
slideshow a ``Transition`` to place between each pair of images:

```swift
let video = Video {
    Slideshow(images, every: 3.0)
        .transition(.dissolve(duration: 0.5))
}
```

A dissolve overlaps the images it joins, so the slideshow lengthens each image by
the dissolve. The images still change every 3 seconds, and the slideshow lasts
`images.count × 3 + 0.5` seconds. A fade goes to black and back without
overlapping, so it lengthens nothing. Keep the transition no longer than the
interval.

Between clips you write yourself, a transition is a clip in the builder, not a
modifier:

```swift
let video = Video {
    ImageClip(first, duration: 3.0)
    Transition.dissolve(duration: 0.5)
    ImageClip(second, duration: 3.0)
}
```

A transition cannot start or end a composition, and two cannot sit adjacent —
both throw ``KadrError/invalidTransition(_:)`` with an explanation rather than
failing at export time. Since it overlaps the clips it joins, the finished video
is shorter than the sum of the durations.

## Making the stills move

The other half of a watchable slideshow is motion: a slow push or drift, the Ken
Burns effect. ``Slideshow/kenBurns(by:)`` gives every image one, alternating a
push in with a pull back so the sequence does not fall into one repeated motion:

```swift
let video = Video {
    Slideshow(images, every: 3.0)
        .transition(.dissolve(duration: 0.5))
        .kenBurns()
}
```

On a single image, ``ImageClip/kenBurns(_:timing:)`` takes a ``KenBurns`` move:

```swift
ImageClip(photo, duration: 3.0).kenBurns()                    // push in 12%
ImageClip(photo, duration: 3.0).kenBurns(.zoomOut(by: 0.08))  // pull back 8%
ImageClip(photo, duration: 3.0).kenBurns(.drift(.left))       // slide across
```

The move is timed to the clip's duration, so set the duration first. Keep the
range small. A 12% push over three seconds reads as intent; 50% reads as a zoom,
and on a still image that mostly reveals compression artefacts.

A move is a ``Transform`` animated across the clip's lifetime, and you can write
one by hand when the presets don't fit:

```swift
let push = Animation<Transform>.keyframes([
    .at(0.0, value: Transform(scale: 1.0)),
    .at(3.0, value: Transform(center: .normalized(x: 0.55, y: 0.45), scale: 1.12)),
])

let clip = ImageClip(photo, duration: 3.0)
    .transform(Transform(scale: 1.0), animation: push)
```

See <doc:KeyframeAnimation> for what else can be driven this way.

## Titles

``TitleSequence`` renders text on a solid background and behaves like any other
clip, so it takes transitions and transforms on the same terms:

```swift
let video = Video {
    TitleSequence("Summer", duration: 2.0)
    Transition.fade(duration: 0.5)
    ImageClip(beach, duration: 3.0)
}
```

## Audio

Background music attaches to the composition rather than to a clip:

```swift
let scored = slideshow.audio {
    AudioTrack(url: musicURL)
        .volume(0.6)
        .fadeIn(1.0)
        .fadeOut(1.5)
}
```

A fade out matters more than it sounds: music that stops dead at the last frame
is the most common way an otherwise finished slideshow feels unfinished.

## See Also

- ``Slideshow``
- ``KenBurns``
- ``ImageClip``
- ``TitleSequence``
- ``Transition``
- ``SampleMedia``
- <doc:KeyframeAnimation>
