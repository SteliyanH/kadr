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

`prepare` runs once per export, preview or thumbnail request, for each clip the effect
is attached to, so one effect value can be shared between clips. If it throws, the
export throws the same error.

``EffectSetup`` has the size and frame rate of the video, a shared `CIContext` for
rendering intermediates, and the Metal device for effects with their own kernels.
``EffectContext`` has, for each frame, the time since the start of the clip, the time
since the start of the video, the clip's length and the size of the video's frame.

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

### Identity

- ``EffectTypeID``
- ``IdentifiedEffect``
- ``CropEffect``
- ``MaskEffect``
