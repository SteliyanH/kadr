import CoreImage
import CoreMedia
import Foundation
import Kadr

// The names the DocC articles' snippets use, so Tools/readme-snippets.sh can
// compile them. Nothing here is rendered or run, so the files need not exist.
//
// `fade` and `ramp` are defined by an earlier snippet in KeyframeAnimation.md
// and used by later ones; these stand in for them.

let url = URL(fileURLWithPath: "/tmp/clip.mov")
let clipURL = url
let main = URL(fileURLWithPath: "/tmp/main.mov")
let inset = URL(fileURLWithPath: "/tmp/inset.mov")
let a = URL(fileURLWithPath: "/tmp/a.mov")
let b = URL(fileURLWithPath: "/tmp/b.mov")
let lutURL = URL(fileURLWithPath: "/tmp/grade.cube")
let beachURL = URL(fileURLWithPath: "/tmp/beach.mov")
let sunsetURL = URL(fileURLWithPath: "/tmp/sunset.mov")
let jump = URL(fileURLWithPath: "/tmp/jump.mov")
let spin = URL(fileURLWithPath: "/tmp/spin.mov")
let sprint = URL(fileURLWithPath: "/tmp/sprint.mov")
let wave = URL(fileURLWithPath: "/tmp/wave.mov")
let lightLeak = URL(fileURLWithPath: "/tmp/light-leak.mov")
let gifURL = URL(fileURLWithPath: "/tmp/clip.gif")
let titleURL = URL(fileURLWithPath: "/tmp/title.mov")
let soundURL = URL(fileURLWithPath: "/tmp/sound.m4a")
let framesFolder = URL(fileURLWithPath: "/tmp/frames", isDirectory: true)

/// `Grain` is defined by the first snippet in VideoEffects.md and used by a later one;
/// this stands in for it.
struct Grain: VideoEffect, VideoEffectRenderer {
    var amount = 0.1
    func render(_ image: CIImage, context: EffectContext) -> CIImage { image }
}

/// Stands in for an analysis an article's effect runs in `prepare`.
func findSubject(in url: URL, during range: CMTimeRange?) async throws -> CGRect {
    CGRect(x: 0, y: 0, width: 100, height: 100)
}

var heroImage: PlatformImage { ReadmeArt.scene(0) }
var first: PlatformImage { ReadmeArt.scene(0) }
var second: PlatformImage { ReadmeArt.scene(1) }
var third: PlatformImage { ReadmeArt.scene(2) }
var photo: PlatformImage { ReadmeArt.scene(3) }
var beach: PlatformImage { ReadmeArt.scene(0) }
var logo: PlatformImage { ReadmeArt.scene(1) }
var images: [PlatformImage] { (0..<4).map { ReadmeArt.scene($0) } }

var clip: VideoClip { VideoClip(url: url) }
var video: Video { Video { clip } }
var slideshow: Video { Video { ImageClip(first, duration: 3.0) } }

let fade = Animation<Double>.keyframes([.at(0.0, value: 0.0), .at(1.0, value: 1.0)])
let ramp = Animation<Double>.keyframes([.at(0.0, value: 0.0), .at(2.0, value: 0.6)])
