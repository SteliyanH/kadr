# ``Kadr``

A modern, declarative Swift library for video composition on Apple platforms.

## Overview

Kadr lets you compose videos using a SwiftUI-style result-builder DSL with async/await throughout. Build slideshows from images, merge video clips, trim, reverse, replace audio, and export to social media formats — all in a few lines of Swift.

```swift
import Kadr

let url = try await Video {
    ImageClip(heroImage, duration: 5.0)
}
.audio(url: musicURL)
.preset(.reelsAndShorts)
.export(to: outputURL)
```

## Topics

### Start Here

- <doc:GettingStarted>
- <doc:Cookbook>

### Guides

- <doc:Slideshows>
- <doc:MultiTrackComposition>
- <doc:KeyframeAnimation>
- <doc:VideoEffects>
- <doc:CustomCompositors>

### Essentials

- <doc:Diagnostics>
- <doc:FrameAccuracy>
- <doc:MigrationGuide>
- <doc:KnownPlatformIssues>

### Composing Videos

- ``Video``
- ``VideoBuilder``
- ``AudioBuilder``

### Diagnostics

- ``Video/diagnose()``
- ``Diagnostic``
- ``ClipReference``

### Clip Types

- ``Clip``
- ``VideoClip``
- ``ImageClip``
- ``RenderableClip``
- ``ClipFrameSource``
- ``VideoClipMetadata``
- ``ClipID``
- ``Speed``
- ``FreezeFrame``

### Multi-track Timeline

- ``Track``
- ``VideoClip/at(time:)-(CMTime)``
- ``VideoClip/at(time:)-(TimeInterval)``
- ``BlendMode``
- ``Split``
- ``Grid``
- ``MultiInputCompositor``
- ``Video/compositor(_:)-(MultiInputCompositor)``
- ``Video/compositor(_:)-(([CIImage],CompositorContext)->CIImage)``

### Audio

- ``AudioTrack``
- ``AudioTimePitchAlgorithm``
- ``Loudness``
- ``LoudnessMeasurement``
- ``AudioFile``
- ``AudioFileInfo``
- ``AudioFileError``

### Captions

- ``Caption``

### Transitions

- ``Transition``
- ``SlideDirection``
- ``EffectTransition``
- ``TransitionEffect``

### Layout

- ``Position``
- ``Size``
- ``Anchor``
- ``Transform``
- ``Region``
- ``VideoClip/placed(in:)``
- ``FitBackground``
- ``VideoClip/fit(background:)``
- ``LayerID``

### SwiftUI Views

- ``ViewClip``
- ``ViewOverlay``
- ``ViewContext``

### Overlays

- ``Overlay``
- ``ImageOverlay``
- ``TextOverlay``
- ``TextStyle``
- ``TextStroke``
- ``TextShadow``
- ``StickerOverlay``
- ``OverlayRenderable``
- ``OverlayFrameSource``

### Text Animation

- ``TextAnimation``
- ``FadeIn``
- ``SlideIn``
- ``ScaleUp``

### Keyframe Animation

- ``Animation``
- ``Animatable``
- ``TimingFunction``
- ``KenBurns``

### Filters

- ``Filter``
- ``FilterID``
- ``FilterKind``
- ``LUT``
- ``ChromaKey``
- ``ColorComponents``

### Cropping

- ``Video/crop(at:size:anchor:)``
- ``VideoClip/crop(at:size:anchor:)``
- ``VideoClip/mask(_:)-(CIImage)``
- ``VideoClip/mask(_:)-(PlatformImage)``
- ``VideoClip/mask(_:feather:)``
- ``MaskShape``
- ``ShapeMaskEffect``
- ``CropRegion``

### Custom Processing

- ``Compositor``
- ``CompositorContext``
- ``VideoClip/compositor(_:)-(Compositor)``
- ``VideoClip/compositor(_:)-((CIImage,CompositorContext)->CIImage)``

### Preview & Introspection

- ``Video/makePlayerItem()``
- ``Video/thumbnail(at:)-(CMTime)``
- ``Video/thumbnail(at:)-(TimeInterval)``
- ``Video/thumbnailGenerator()``
- ``ThumbnailGenerator``
- ``SampleMedia``
- ``AudioWaveform``
- ``AudioWaveform/resampled(to:)``
- ``AudioWaveformLoader``
- ``Layout``
- ``Layout/resolveFrame(position:size:anchor:in:)``

### Sugar

- ``Slideshow``
- ``BackgroundMusic``
- ``TitleSequence``
- ``Timecode``

### Export

- ``Exporter``
- ``ExportProgress``
- ``Preset``
- ``ExportQuality``
- ``Codec``
- ``Video/exportAudio(to:)``
- ``Video/exportAnimatedImage(to:format:frameRate:loopCount:)``
- ``Video/exportFrames(to:format:frameRate:)``
- ``Video/transparentBackground()``
- ``AnimatedImageFormat``
- ``ImageFormat``

### Platform Support

- ``PlatformImage``
- ``PlatformColor``

### Errors

- ``KadrError``
