import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Character cut-outs for the watchlist, ported from TV Studio's Cutout.swift so both make the same pictures: Vision's
/// subject lifting (the same as "Copy Subject" in Photos) and Core Image, all on this Mac. The TV does no image work: it
/// gets finished PNGs and JPEGs. CutOutChannel.swift is the Dart side's way in.
@available(macOS 14.0, *)
enum CutOut {
    static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    /// One person found in a picture, and how good a character cut-out they would make (0...1).
    struct Pick {
        var score: Double
        var reason: String
        /// The person's box in the picture, in pixels with the origin top left.
        var box: CGRect
        var faces: Int
        /// The chosen face's box in the picture, pixels, origin top left.
        var face: CGRect = .zero
        /// Feature-print distance from the lead actor's face (-1 when not compared).
        var distance: Double = -1
        /// The score before the lead's likeness is weighed in.
        var base: Double = 0
        /// This face's print, to spot the same picture saved twice under different names.
        var print: VNFeaturePrintObservation?
        /// How many people the picture shows (person segmentation), the chosen one included.
        var people: Int = 1
    }

    /// Where the face sits in a cut-out, as shares of the cut-out's height (top of the face box, its height) and
    /// width (its centre), so the lineup can give every character the same head size and head line.
    struct FaceSpot: Equatable {
        var top: Double
        var height: Double
        var centerX: Double
        /// For a cut-out without a face found: a standing figure about six and a half heads tall.
        static let guess = FaceSpot(top: 0.04, height: 1 / 6.5, centerX: 0.5)
    }

    /// The cut-out with where its face is.
    static func liftWithFace(_ a: Analysis, fade: Double = 0.28) throws -> (CGImage, FaceSpot) {
        let img = try lift(a, fade: fade)
        let crop = cropBox(a, extent: CGRect(x: 0, y: 0, width: a.image.width, height: a.image.height))
        // crop is in CI space (origin bottom left); the face box is top-left based.
        let cropTop = Double(a.image.height) - crop.maxY
        let f = a.pick.face
        // No face picked (a masked or turned head): look again in the cut-out, face first, then the body's pose.
        guard f.height > 0, crop.height > 0 else { return (img, faceSpot(img)) }
        return (img, FaceSpot(top: (f.minY - cropTop) / crop.height, height: f.height / crop.height,
                              centerX: (f.midX - crop.minX) / crop.width))
    }

    /// The face in a finished cut-out, found again.
    static func faceSpot(_ img: CGImage) -> FaceSpot {
        let req = VNDetectFaceRectanglesRequest(), pose = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req, pose])
        if let b = (req.results ?? []).max(by: { $0.boundingBox.height < $1.boundingBox.height })?.boundingBox {
            return FaceSpot(top: 1 - b.maxY, height: b.height, centerX: b.midX)
        }
        // A masked face: the head from the pose.
        if let h = (pose.results ?? []).compactMap({ headBox($0, aspect: Double(img.width) / Double(img.height)) })
            .max(by: { $0.height < $1.height }) {
            return FaceSpot(top: h.minY, height: h.height, centerX: h.midX)
        }
        return .guess
    }

    private static func cropBox(_ a: Analysis, extent: CGRect) -> CGRect {
        let b = a.pick.box
        let pad = b.height * 0.03
        let crop = CGRect(x: b.minX - pad, y: extent.height - b.maxY - pad, width: b.width + 2 * pad, height: b.height + 2 * pad)
        return crop.intersection(extent).integral
    }

    /// What `analyze` keeps so `lift` can cut the same person out without running Vision again.
    final class Analysis: @unchecked Sendable {
        /// Which of the pictures given it is.
        let index: Int
        let image: CGImage
        let handler: VNImageRequestHandler
        let foreground: VNInstanceMaskObservation
        let instances: IndexSet
        /// Set when the foreground blob held several people: this person's own mask from person segmentation.
        var person: (VNInstanceMaskObservation, IndexSet)?
        /// Lettering in the picture (0...1, top left), kept out of the cut-out.
        let text: [CGRect]
        /// The other people in the picture (person segmentation), taken out of the cut-out.
        var others = IndexSet()
        /// The chosen person's body box (0...1, top left) from body detection: nothing outside it stays.
        var body: CGRect?
        var pick: Pick

        init(index: Int, image: CGImage, handler: VNImageRequestHandler, foreground: VNInstanceMaskObservation,
             instances: IndexSet, person: (VNInstanceMaskObservation, IndexSet)?, text: [CGRect], pick: Pick) {
            self.index = index; self.image = image; self.handler = handler; self.foreground = foreground
            self.instances = instances; self.person = person; self.text = text; self.pick = pick
        }
    }

    static func load(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Labels of a low-resolution instance mask (0 = background), with the size of the mask.
    struct Labels {
        let width: Int, height: Int
        let data: [UInt8]
        init(_ buffer: CVPixelBuffer) {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            width = CVPixelBufferGetWidth(buffer)
            height = CVPixelBufferGetHeight(buffer)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            var out = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height { for x in 0..<width { out[y * width + x] = base[y * row + x] } }
            data = out
        }
        /// The label under a point given in 0...1 with the origin top left.
        func label(atX x: Double, y: Double) -> Int {
            let px = min(width - 1, max(0, Int(x * Double(width))))
            let py = min(height - 1, max(0, Int(y * Double(height))))
            return Int(data[py * width + px])
        }
        /// The label with the most pixels inside a box (0...1, top left), background left out.
        func majority(in r: CGRect) -> Int {
            var c: [Int: Int] = [:]
            let x0 = max(0, Int(r.minX * Double(width))), x1 = min(width, Int(r.maxX * Double(width)) + 1)
            let y0 = max(0, Int(r.minY * Double(height))), y1 = min(height, Int(r.maxY * Double(height)) + 1)
            guard x0 < x1, y0 < y1 else { return 0 }
            for y in y0..<y1 { for x in x0..<x1 { let v = Int(data[y * width + x]); if v > 0 { c[v, default: 0] += 1 } } }
            return c.max { $0.value < $1.value }?.key ?? 0
        }

        /// Every label found inside a box (0...1, top left), background left out.
        func labels(in r: CGRect) -> Set<Int> {
            var out = Set<Int>()
            let x0 = max(0, Int(r.minX * Double(width))), x1 = min(width, Int(r.maxX * Double(width)) + 1)
            let y0 = max(0, Int(r.minY * Double(height))), y1 = min(height, Int(r.maxY * Double(height)) + 1)
            guard x0 < x1, y0 < y1 else { return out }
            for y in y0..<y1 { for x in x0..<x1 where data[y * width + x] > 0 { out.insert(Int(data[y * width + x])) } }
            return out
        }

        /// Pixels per label, background left out.
        func counts() -> [Int: Int] {
            var c: [Int: Int] = [:]
            for v in data where v > 0 { c[Int(v), default: 0] += 1 }
            return c
        }

        /// How many different people (person segmentation) make up a real share of this foreground instance.
        func peopleShare(instance: Int, people: Labels) -> Int {
            var counts: [Int: Int] = [:], total = 0
            for y in 0..<height {
                for x in 0..<width where Int(data[y * width + x]) == instance {
                    total += 1
                    let p = people.label(atX: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                    if p > 0 { counts[p, default: 0] += 1 }
                }
            }
            return counts.values.filter { Double($0) > Double(total) * 0.08 }.count
        }

        /// Box (0...1, top left) and area share of the given labels, leaving out pixels inside `excluding`.
        func extent(of labels: Set<Int>, excluding: [CGRect] = []) -> (CGRect, Double) {
            var minX = width, minY = height, maxX = -1, maxY = -1, count = 0
            let w = Double(width), h = Double(height)
            for y in 0..<height {
                for x in 0..<width where labels.contains(Int(data[y * width + x])) {
                    if !excluding.isEmpty {
                        let pt = CGPoint(x: (Double(x) + 0.5) / w, y: (Double(y) + 0.5) / h)
                        if excluding.contains(where: { $0.contains(pt) }) { continue }
                    }
                    count += 1
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard count > 0 else { return (.zero, 0) }
            return (CGRect(x: Double(minX) / w, y: Double(minY) / h, width: Double(maxX - minX + 1) / w,
                           height: Double(maxY - minY + 1) / h), Double(count) / (w * h))
        }
    }

    /// A face's feature print, to compare faces between pictures (Vision's general image print of the face).
    static func facePrint(_ image: CGImage, face: CGRect) -> VNFeaturePrintObservation? {
        // face: 0...1, top-left origin. A little room around it, square.
        let w = Double(image.width), h = Double(image.height)
        let side = max(face.width * w, face.height * h) * 1.5
        let r = CGRect(x: face.midX * w - side / 2, y: face.midY * h - side / 2, width: side, height: side)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        guard r.width >= 16, let crop = image.cropping(to: r) else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: crop, options: [:]).perform([req])
        return req.results?.first
    }

    /// The lead actor's face print from their TMDB photo.
    static func leadPrint(_ data: Data) -> VNFeaturePrintObservation? {
        guard let image = load(data) else { return nil }
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        guard let f = (req.results ?? []).max(by: { $0.boundingBox.height < $1.boundingBox.height }) else { return nil }
        let b = f.boundingBox
        return facePrint(image, face: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
    }

    /// Finds the best single person in a picture and scores them as a lineup character: a whole or half figure
    /// (not just a face), solid (not a see-through effect), head inside the picture, enough pixels, one person
    /// rather than a group, and when the lead's photo is given, a face like theirs.
    /// With `anything`, a picture without a person gives its biggest subject instead (a cartoon, an animal, a robot).
    static func analyze(_ image: CGImage, index: Int, lead: VNFeaturePrintObservation? = nil, anything: Bool = false) throws -> Analysis? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let fgRequest = VNGenerateForegroundInstanceMaskRequest()
        let faceRequest = VNDetectFaceRectanglesRequest()
        let personRequest = VNGeneratePersonInstanceMaskRequest()
        let textRequest = VNDetectTextRectanglesRequest()
        let bodyRequest = VNDetectHumanRectanglesRequest()
        bodyRequest.upperBodyOnly = false
        let poseRequest = VNDetectHumanBodyPoseRequest()
        try handler.perform([fgRequest, faceRequest, personRequest, textRequest, bodyRequest, poseRequest])
        guard let fg = fgRequest.results?.first else { return nil }
        let labels = Labels(fg.instanceMask)
        let people = personRequest.results?.first
        let personLabels = people.map { Labels($0.instanceMask) }
        let imgW = Double(image.width), imgH = Double(image.height)
        let flip = { (b: CGRect) in CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
        // Lettering (titles, credits) is never part of the character.
        let text = (textRequest.results ?? []).map { flip($0.boundingBox).insetBy(dx: -$0.boundingBox.width * 0.06, dy: -$0.boundingBox.height * 0.25) }
        // Faces, top-left origin, biggest first; tiny background faces are ignored.
        var faces = (faceRequest.results ?? []).map { flip($0.boundingBox) }
            .filter { $0.height * imgH >= 28 }.sorted { $0.height > $1.height }
        if faces.isEmpty {
            // No face to see (a mask, a helmet, turned away): the head from the body's pose instead.
            faces = (poseRequest.results ?? []).compactMap { headBox($0, aspect: imgW / imgH) }
                .filter { $0.height * imgH >= 28 }.sorted { $0.height > $1.height }
        }

        // Bodies, faces or not (a masked hero, someone turned away), big enough to matter.
        let bodies = (bodyRequest.results ?? []).filter { $0.confidence > 0.6 }.map { flip($0.boundingBox) }
            .filter { $0.height > 0.3 }
        // Everyone person segmentation sees with a real share of the picture.
        let everyone = personLabels.map { pl in Set(pl.counts().filter { $0.value > pl.data.count / 70 }.map(\.key)) } ?? []
        // How many people: the most any of the three ways sees. A picture of the lead alone beats a group.
        let bigFaces = faces.filter { $0.height >= (faces.first?.height ?? 0) * 0.35 }.count
        let crowd = max(1, everyone.count, bodies.count, bigFaces)
        let crowdFactor = crowd <= 1 ? 1.0 : max(0.2, 0.5 - 0.12 * Double(crowd - 2))

        var masks: [Int: CVPixelBuffer] = [:], personMasks: [Int: CVPixelBuffer] = [:]
        var options: [(Pick, IndexSet, (VNInstanceMaskObservation, IndexSet)?)] = []
        var fences: [Int: CGRect] = [:]
        for face in faces {
            let instance = labels.label(atX: face.midX, y: face.midY)
            guard instance > 0 else { continue }
            let facesHere = faces.filter { labels.label(atX: $0.midX, y: $0.midY) == instance }
            // Always narrowed to this face's own person when person segmentation finds one: that drops smoke, glows,
            // a second figure without a visible face and anything else the foreground blob swept in.
            var person: (VNInstanceMaskObservation, IndexSet)?
            // This face's person: the label covering most of the face and chest, trusted only when it is a body's
            // worth of pixels (segmentation sometimes gives a face its own little blob and merges the rest).
            var p = personLabels?.majority(in: CGRect(x: face.minX, y: face.minY, width: face.width, height: face.height * 2.2)) ?? 0
            if p > 0, let pl = personLabels, Double(pl.counts()[p] ?? 0) < 5 * face.width * face.height * Double(pl.data.count) { p = 0 }
            if let people, p > 0 { person = (people, IndexSet(integer: p)) }
            // Its body box (the smallest one holding the face), to fence off anyone segmentation merged with them.
            let bodyBox = bodies.filter { $0.contains(CGPoint(x: face.midX, y: face.midY)) }.min { $0.width * $0.height < $1.width * $1.height }
            let single = facesHere.count > 1 ? 0.8 : 1.0
            var (box, _) = labels.extent(of: [instance], excluding: text)
            if person != nil, let pl = personLabels {
                let (pbox, _) = pl.extent(of: [p], excluding: text)
                box = pbox.insetBy(dx: -0.01, dy: -0.01).intersection(box)
            }
            if let bodyBox, crowd > 1 { box = box.intersection(fence(bodyBox)) }
            guard box.height > 0 else { continue }
            // How many face heights the figure is tall: about 7 standing, 3-4 to the waist, under 2 a close-up.
            let body = box.height / face.height
            let sBody = min(1, max(0, (body - 1.6) / 4.4))
            let pixels = box.height * imgH
            let sRes = min(1, pixels / 900)
            let headroom = face.minY - box.minY > face.height * 0.15 || box.minY > 0.01 ? 1.0 : 0.3
            let sides = (box.minX < 0.005 || box.maxX > 0.995) ? 0.8 : 1.0
            let aspect = (box.height * imgH) / max(1, box.width * imgW)
            let sAspect = aspect >= 1.1 ? 1.0 : max(0.35, aspect / 1.1)
            if masks[instance] == nil { masks[instance] = try? fg.generateScaledMaskForImage(forInstances: [instance], from: handler) }
            if p > 0, personMasks[p] == nil, let people { personMasks[p] = try? people.generateScaledMaskForImage(forInstances: [p], from: handler) }
            let solid = masks[instance].map { solidity($0, person: p > 0 ? personMasks[p] : nil, box: box) } ?? 1
            let sSolid = min(1, max(0.2, (solid - 0.55) / 0.35))
            // Lettering over the figure (a title across the legs, a newspaper) makes a poorer character.
            let lettering = text.contains { $0.intersection(box).width * $0.intersection(box).height > $0.width * $0.height * 0.3 } ? 0.75 : 1.0
            var distance: Float = -1
            let print = facePrint(image, face: face)
            if let lead, let print { try? print.computeDistance(&distance, to: lead) }
            // A face lost in shadow reads as a dark smudge in black and white (dark clothes are fine).
            let light = brightness(image, labels: labels, instance: instance, box: face)
            let sLight = light < 0.16 ? max(0.4, light / 0.16) : 1.0
            let base = pow(sBody, 0.8) * pow(sRes, 0.6) * headroom * sides * sAspect * single * sSolid * lettering * crowdFactor * sLight
            var why: [String] = []
            why.append(body >= 5 ? "whole figure" : body >= 2.8 ? "half figure" : "close-up")
            if headroom < 1 { why.append("head at the edge") }
            if single < 1 { why.append("taken out of a group") }
            if sRes < 0.6 { why.append("small") }
            if sSolid < 0.9 { why.append("see-through") }
            if crowd > 1 { why.append("\(crowd) people in the picture") }
            if sLight < 1 { why.append("dark") }
            let pick = Pick(score: base, reason: why.joined(separator: ", "),
                            box: CGRect(x: box.minX * imgW, y: box.minY * imgH, width: box.width * imgW, height: box.height * imgH),
                            faces: facesHere.count,
                            face: CGRect(x: face.minX * imgW, y: face.minY * imgH, width: face.width * imgW, height: face.height * imgH),
                            distance: Double(distance), base: base, print: print, people: crowd)
            options.append((pick, IndexSet(integer: instance), person))
            fences[options.count - 1] = crowd > 1 ? bodyBox : nil
        }
        func analysis(_ o: (Pick, IndexSet, (VNInstanceMaskObservation, IndexSet)?), at i: Int) -> Analysis {
            let a = Analysis(index: index, image: image, handler: handler, foreground: fg, instances: o.1, person: o.2,
                             text: text, pick: o.0)
            if let p = o.2?.1.first, let pl = personLabels {
                // Anything under the chosen face is theirs, whatever segmentation called it.
                let f = o.0.face
                let mine = pl.labels(in: CGRect(x: f.minX / imgW, y: f.minY / imgH, width: f.width / imgW, height: f.height / imgH))
                a.others = IndexSet(everyone.filter { $0 != p && !mine.contains($0) })
            }
            a.body = fences[i]
            return a
        }
        if options.isEmpty {
            // No person: the biggest subject, whole, when the picture holds one of a sensible size.
            guard anything, let instance = labels.counts().max(by: { $0.value < $1.value })?.key else { return nil }
            let (box, area) = labels.extent(of: [instance], excluding: text)
            guard area > 0.03, box.height > 0.25, box.width < 0.98 || box.height < 0.98 else { return nil }
            let mask = try? fg.generateScaledMaskForImage(forInstances: [instance], from: handler)
            let solid = mask.map { solidity($0, person: nil, box: box) } ?? 1
            let score = 0.2 * min(1, box.height * imgH / 900) * min(1, max(0.2, (solid - 0.55) / 0.35))
            let pick = Pick(score: score, reason: "no person, the main subject",
                            box: CGRect(x: box.minX * imgW, y: box.minY * imgH, width: box.width * imgW, height: box.height * imgH),
                            faces: 0, base: score)
            return analysis((pick, IndexSet(integer: instance), nil), at: 0)
        }
        // In a group, the face most like the lead's photo wins unless another person makes a much better cut-out.
        let nearest = options.map(\.0.distance).filter { $0 >= 0 }.min()
        func weighed(_ p: Pick) -> Double { p.base * likeness(p.distance, nearest: nearest) }
        guard let best = options.indices.max(by: { weighed(options[$0].0) < weighed(options[$1].0) }) else { return nil }
        return analysis(options[best], at: best)
    }

    /// Where the head is (0...1, top left) from a body pose: around the nose or eyes, sized by the ears, the eyes or
    /// the neck. Nil when the pose shows no head.
    static func headBox(_ pose: VNHumanBodyPoseObservation, aspect: Double) -> CGRect? {
        func point(_ j: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = try? pose.recognizedPoint(j), p.confidence > 0.3 else { return nil }
            return CGPoint(x: p.location.x, y: 1 - p.location.y)
        }
        let eyes = [point(.leftEye), point(.rightEye)].compactMap { $0 }
        guard let center = point(.nose) ?? (eyes.isEmpty ? nil
                : CGPoint(x: eyes.map(\.x).reduce(0, +) / Double(eyes.count), y: eyes.map(\.y).reduce(0, +) / Double(eyes.count)))
        else { return nil }
        // Sizes in screen-like units (x scaled by the picture's aspect), then back.
        func d(_ a: CGPoint, _ b: CGPoint) -> Double { hypot((a.x - b.x) * aspect, a.y - b.y) }
        var side = 0.0
        if let l = point(.leftEar), let r = point(.rightEar) { side = d(l, r) * 1.1 }
        else if eyes.count == 2 { side = d(eyes[0], eyes[1]) * 2.6 }
        else if let neck = point(.neck) { side = d(center, neck) * 1.3 }
        guard side > 0.01 else { return nil }
        return CGRect(x: center.x - side / 2 / aspect, y: center.y - side * 0.55, width: side / aspect, height: side)
    }

    /// A body box widened a little, so arms and hair at its edge stay.
    static func fence(_ body: CGRect) -> CGRect {
        body.insetBy(dx: -body.width * 0.08, dy: -body.height * 0.04)
    }

    /// Average brightness (0...1) of the figure's pixels.
    static func brightness(_ image: CGImage, labels: Labels, instance: Int, box: CGRect) -> Double {
        guard let px = rgba(image, maxSide: 160) else { return 1 }
        var sum = 0.0, n = 0.0
        let x0 = Int(box.minX * Double(px.w)), x1 = Int(box.maxX * Double(px.w))
        let y0 = Int(box.minY * Double(px.h)), y1 = Int(box.maxY * Double(px.h))
        for y in max(0, y0)..<min(px.h, max(y0 + 1, y1)) {
            for x in max(0, x0)..<min(px.w, max(x0 + 1, x1))
            where labels.label(atX: (Double(x) + 0.5) / Double(px.w), y: (Double(y) + 0.5) / Double(px.h)) == instance {
                let i = (y * px.w + x) * 4
                sum += (0.2126 * Double(px.data[i]) + 0.7152 * Double(px.data[i + 1]) + 0.0722 * Double(px.data[i + 2])) / 255
                n += 1
            }
        }
        return n == 0 ? 1 : sum / n
    }

    /// Face-print distances only mean something next to each other: the nearest face to the lead's photo counts
    /// fully, one 0.1 further about two thirds, 0.3 further about a third.
    static func likeness(_ distance: Double, nearest: Double?) -> Double {
        guard distance >= 0, let nearest else { return 1 }
        return max(0.25, exp(-4 * (distance - nearest)))
    }

    /// A title's pictures best first, with the lead's likeness weighed across all of them.
    static func rank(_ analyses: [Analysis]) -> [Analysis] {
        let nearest = analyses.map(\.pick.distance).filter { $0 >= 0 }.min()
        for a in analyses {
            a.pick.score = a.pick.base * likeness(a.pick.distance, nearest: nearest)
            if a.pick.distance >= 0, let nearest {
                let extra = a.pick.distance - nearest < 0.06 ? "most like the lead" : a.pick.distance - nearest > 0.2 ? "maybe not the lead" : nil
                if let extra, !a.pick.reason.contains("lead") { a.pick.reason += ", " + extra }
            }
        }
        var out: [Analysis] = []
        for a in analyses.sorted(by: { $0.pick.score > $1.pick.score }) {
            let twin = out.contains { b in
                var d: Float = 9
                if let p = a.pick.print, let q = b.pick.print { try? p.computeDistance(&d, to: q) }
                return d < 0.12
            }
            if !twin { out.append(a) }
        }
        return out
    }

    /// Share of the figure that is solid (alpha over 0.85) among everything it covers (over 0.15), inside its own
    /// person mask when there is one. Smoke, glows and double exposures score low.
    static func solidity(_ buffer: CVPixelBuffer, person: CVPixelBuffer?, box: CGRect) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        if let person { CVPixelBufferLockBaseAddress(person, .readOnly) }
        defer { if let person { CVPixelBufferUnlockBaseAddress(person, .readOnly) } }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 1 }
        let pRow = person.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        let pBase = person.flatMap { CVPixelBufferGetBaseAddress($0) }
        let pw = person.map { CVPixelBufferGetWidth($0) } ?? w, ph = person.map { CVPixelBufferGetHeight($0) } ?? h
        let x0 = Int(box.minX * Double(w)), x1 = Int(box.maxX * Double(w)), y0 = Int(box.minY * Double(h)), y1 = Int(box.maxY * Double(h))
        var solid = 0, any = 0
        let step = max(1, (y1 - y0) / 160)
        for y in stride(from: max(0, y0), to: min(h, y1), by: step) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            let pLine = pBase.map { $0.advanced(by: min(ph - 1, y * ph / h) * pRow).assumingMemoryBound(to: Float32.self) }
            for x in stride(from: max(0, x0), to: min(w, x1), by: step) {
                if let pLine, pLine[min(pw - 1, x * pw / w)] < 0.5 { continue }
                let a = line[x]
                if a > 0.15 { any += 1; if a > 0.85 { solid += 1 } }
            }
        }
        return any == 0 ? 0 : Double(solid) / Double(any)
    }

    /// The person cut out: edges eased and darkened so no light fringe shows against black, legs fading out at the
    /// bottom, cropped to the figure. Full resolution of the source picture.
    static func lift(_ a: Analysis, fade: Double = 0.28) throws -> CGImage {
        let source = CIImage(cgImage: a.image)
        let extent = source.extent
        var mask = CIImage(cvPixelBuffer: try a.foreground.generateScaledMaskForImage(forInstances: a.instances, from: a.handler))
        if let (obs, set) = a.person {
            // Person masks are rougher: made firm, widened a little, and kept only where the foreground mask agrees,
            // so the edges stay the foreground mask's.
            let p = CIImage(cvPixelBuffer: try obs.generateScaledMaskForImage(forInstances: set, from: a.handler))
            let firm = p.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 4, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 4, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -1.6, y: -1.6, z: -1.6, w: 0)])
                .applyingFilter("CIColorClamp")
            let widened = firm.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": max(2, extent.height * 0.004)])
                .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(1, extent.height * 0.002)])
                .cropped(to: extent)
            mask = widened.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            if !a.others.isEmpty {
                // Everyone else's own mask, widened, comes out: no arm or shoulder of the person beside them stays.
                let o = CIImage(cvPixelBuffer: try obs.generateScaledMaskForImage(forInstances: a.others, from: a.handler))
                let away = o.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 3, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 3, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 3, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -0.6, y: -0.6, z: -0.6, w: 0)])
                    .applyingFilter("CIColorClamp")
                    .applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": max(2, extent.height * 0.006)])
                    .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(1, extent.height * 0.003)])
                    .applyingFilter("CIColorInvert")
                    .cropped(to: extent)
                mask = away.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            }
        }
        // Lettering out, when there is no person mask to keep it out already (a newspaper in their hands stays).
        for r in a.person == nil ? a.text : [] {
            let rect = CGRect(x: r.minX * extent.width, y: (1 - r.maxY) * extent.height, width: r.width * extent.width,
                              height: r.height * extent.height)
            mask = CIImage(color: .black).cropped(to: rect).composited(over: mask)
        }
        if let b = a.body {
            // Outside the chosen person's body box nothing stays (soft edge), for people segmentation merged.
            let r = fence(b)
            let rect = CGRect(x: r.minX * extent.width, y: (1 - r.maxY) * extent.height, width: r.width * extent.width,
                              height: r.height * extent.height).intersection(extent)
            let gate = CIImage(color: .white).cropped(to: rect)
                .composited(over: CIImage(color: .black).cropped(to: extent))
                .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": extent.height * 0.006])
                .cropped(to: extent)
            mask = gate.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        }
        // Only the piece joined to the face stays: stray bits of other people or the background drop off.
        let f = a.pick.face
        if f.height > 0 {
            mask = keepJoined(mask, extent: extent, seed: CGPoint(x: f.midX, y: extent.height - f.midY))
        }
        let scale = Double(extent.height) / 1000
        mask = mask
            .applyingFilter("CIMorphologyMinimum", parameters: ["inputRadius": max(1, 1.2 * scale)])
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(0.6, 0.9 * scale)])
            .cropped(to: extent)

        // Crop box: the figure plus a little room (CI's origin is bottom left).
        let crop = cropBox(a, extent: extent)

        // Legs fade into black over the bottom part of the figure.
        let fadeTop = crop.minY + crop.height * fade
        let gradient = CIFilter.linearGradient()
        gradient.point0 = CGPoint(x: 0, y: fadeTop)
        gradient.point1 = CGPoint(x: 0, y: crop.minY + crop.height * 0.02)
        gradient.color0 = CIColor(red: 1, green: 1, blue: 1)
        gradient.color1 = CIColor(red: 0, green: 0, blue: 0)
        let faded = mask.applyingFilter("CIMultiplyCompositing",
                                        parameters: [kCIInputBackgroundImageKey: gradient.outputImage!.cropped(to: extent)])

        // Edge colours pulled towards black (they still carry the old background), then the alpha applied.
        let edgeMask = mask.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.8])
        let black = CIImage(color: .black).cropped(to: extent)
        let darkEdges = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: black,
                                                                               kCIInputMaskImageKey: edgeMask])
        let clear = CIImage(color: .clear).cropped(to: extent)
        let out = darkEdges.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear,
                                                                            kCIInputMaskImageKey: faded])
            .cropped(to: crop)
        guard let cg = context.createCGImage(out, from: crop, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw Failure.render
        }
        return cg
    }

    /// The part of a mask joined to `seed` (CI pixels), everything else cleared. Worked out at about 700 pixels tall
    /// and laid back over the full-size mask as a soft gate, so the mask's own edges stay.
    static func keepJoined(_ mask: CIImage, extent: CGRect, seed: CGPoint) -> CIImage {
        let s = min(1, 700 / extent.height)
        let w = Int(extent.width * s), h = Int(extent.height * s)
        guard w > 8, h > 8 else { return mask }
        var bytes = [UInt8](repeating: 0, count: w * h)
        let small = mask.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1])
        bytes.withUnsafeMutableBytes { buf in
            context.render(small, toBitmap: buf.baseAddress!, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .L8, colorSpace: nil)
        }
        // Thin lines (web strands, wires, hair-fine edges of the background) are opened away first, so the fill
        // doesn't run along them to whatever they touch.
        var eroded = bytes
        for y in 0..<h { for x in 0..<w where bytes[y * w + x] >= 96 {
            var keep = true
            check: for dy in -2...2 { for dx in -2...2 {
                let nx = x + dx, ny = y + dy
                if nx < 0 || ny < 0 || nx >= w || ny >= h || bytes[ny * w + nx] < 96 { keep = false; break check }
            } }
            if !keep { eroded[y * w + x] = 0 }
        } }
        bytes = eroded
        // Rendered rows run top to bottom; CI's y runs up.
        var sx = Int(seed.x * s), sy = h - 1 - Int(seed.y * s)
        sx = min(w - 1, max(0, sx)); sy = min(h - 1, max(0, sy))
        if bytes[sy * w + sx] < 128 {
            // The face's middle can miss the mask (glasses, a mask); the nearest set pixel close by will do.
            var found = false
            search: for r in 1...max(1, h / 20) {
                for dy in -r...r { for dx in -r...r where abs(dx) == r || abs(dy) == r {
                    let x = sx + dx, y = sy + dy
                    if x >= 0, y >= 0, x < w, y < h, bytes[y * w + x] >= 128 { sx = x; sy = y; found = true; break search }
                } }
            }
            if !found { return mask }
        }
        var gate = [UInt8](repeating: 0, count: w * h)
        var stack = [sy * w + sx]
        gate[sy * w + sx] = 255
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let j = ny * w + nx
                if gate[j] == 0 && bytes[j] >= 96 { gate[j] = 255; stack.append(j) }
            }
        }
        guard let provider = CGDataProvider(data: Data(gate) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return mask }
        let up = CIImage(cgImage: cg)
            .applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": 4])
            .transformed(by: CGAffineTransform(scaleX: extent.width / Double(w), y: extent.height / Double(h)))
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 2 / s])
            .cropped(to: extent)
        return up.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
    }

    /// Scaled to an exact height in TV pixels (Lanczos), so the TV draws it 1:1.
    static func scaled(_ img: CGImage, height: Int) -> CGImage {
        let s = Double(height) / Double(img.height)
        let ci = CIImage(cgImage: img).applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1])
        let r = CGRect(x: 0, y: 0, width: (Double(img.width) * s).rounded(), height: Double(height))
        return context.createCGImage(ci.cropped(to: ci.extent), from: CGRect(origin: ci.extent.origin, size: r.size),
                                     format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) ?? img
    }

    /// A soft white halo of the figure's outline at a quarter size; the TV scales it up and tints it.
    static func glow(_ img: CGImage) -> CGImage? {
        let factor = 0.25
        let blur = 9.0
        let alpha = CIImage(cgImage: img)
            .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": factor, "inputAspectRatio": 1])
        let small = alpha.extent
        let padded = small.insetBy(dx: -blur * 3, dy: -blur * 3)
        let white = alpha.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)])
        let premultiplied = white.applyingFilter("CIPremultiply")
        let soft = premultiplied.clampedToExtent().cropped(to: small).applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur])
            .cropped(to: padded)
        return context.createCGImage(soft, from: padded, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// The figure's main colour, for the glow: the most common strong hue in it, made bright enough to glow.
    static func mainColor(_ img: CGImage) -> String {
        guard let px = rgba(img, maxSide: 96) else { return "#FFFFFF" }
        var bins = [Double](repeating: 0, count: 24)
        var sums = [(Double, Double, Double)](repeating: (0, 0, 0), count: 24)
        for i in stride(from: 0, to: px.data.count, by: 4) {
            let a = Double(px.data[i + 3]) / 255
            guard a > 0.6 else { continue }
            // Pixels are premultiplied; undo it.
            let r = Double(px.data[i]) / 255 / a, g = Double(px.data[i + 1]) / 255 / a, b = Double(px.data[i + 2]) / 255 / a
            let c = NSColor(srgbRed: min(1, r), green: min(1, g), blue: min(1, b), alpha: 1)
            let s = Double(c.saturationComponent), v = Double(c.brightnessComponent)
            guard s > 0.18, v > 0.15 else { continue }
            let bin = min(23, Int(Double(c.hueComponent) * 24))
            let w = s * s * v
            bins[bin] += w
            sums[bin].0 += r * w; sums[bin].1 += g * w; sums[bin].2 += b * w
        }
        guard let top = bins.indices.max(by: { bins[$0] < bins[$1] }), bins[top] > 0.5 else { return "#D8D8D8" }
        let w = bins[top]
        let c = NSColor(srgbRed: sums[top].0 / w, green: sums[top].1 / w, blue: sums[top].2 / w, alpha: 1)
        let bright = NSColor(hue: c.hueComponent, saturation: max(0.45, min(0.85, c.saturationComponent)),
                             brightness: max(0.85, c.brightnessComponent), alpha: 1)
        return hex(bright)
    }

    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02X%02X%02X", Int(round(s.redComponent * 255)), Int(round(s.greenComponent * 255)),
                      Int(round(s.blueComponent * 255)))
    }

    /// The scene behind the lineup: black and white, darkened, edges darker still, 1280×720 (the TV scales it up).
    static func scene(_ img: CGImage) -> CGImage? {
        let target = CGSize(width: 1280, height: 720)
        let ci = CIImage(cgImage: img)
        let s = max(target.width / ci.extent.width, target.height / ci.extent.height)
        let scaledImg = ci.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1])
        let e = scaledImg.extent
        let crop = CGRect(x: (e.midX - target.width / 2).rounded(.down), y: (e.midY - target.height / 2).rounded(.down),
                          width: target.width, height: target.height)
        let mono = scaledImg
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.08, "inputBrightness": 0])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -2.2 * 0.55])
            .applyingFilter("CIVignetteEffect", parameters: ["inputCenter": CIVector(x: crop.midX, y: crop.midY),
                                                              "inputRadius": target.width * 0.62,
                                                              "inputIntensity": 0.9,
                                                              "inputFalloff": 0.6])
            .cropped(to: crop)
        return context.createCGImage(mono, from: crop, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    // MARK: files

    static func png(_ img: CGImage) throws -> Data { try encode(img, "public.png", [:]) }

    static func jpeg(_ img: CGImage, quality: Double = 0.82) throws -> Data {
        try encode(img, "public.jpeg", [kCGImageDestinationLossyCompressionQuality: quality])
    }

    private static func encode(_ img: CGImage, _ type: String, _ options: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { throw Failure.encode }
        CGImageDestinationAddImage(dest, img, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure.encode }
        return data as Data
    }

    enum Failure: Error { case render, encode, vision, picture }

    /// Premultiplied RGBA bytes, scaled down so the longest side is at most `maxSide`.
    static func rgba(_ img: CGImage, maxSide: Int) -> (w: Int, h: Int, data: [UInt8])? {
        let s = min(1, Double(maxSide) / Double(max(img.width, img.height)))
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (w, h, data) : nil
    }

    // MARK: what the app asks for

    /// A cut-out to choose from: the whole figure at the source's size, where its face is, and its glow's colour.
    struct Found {
        var index: Int
        var png: Data
        var face: FaceSpot
        var color: String
        var reason: String
    }

    /// The best `keep` cut-outs in `pictures`, best first (TV Studio's ranking). People first; only when no picture has
    /// one, each picture's main subject. Throws when Vision could read none of them.
    static func find(_ pictures: [Data], lead: Data?, keep: Int = 8, progress: (Int) -> Void = { _ in }) throws -> [Found] {
        let print = lead.flatMap { leadPrint($0) }
        var found: [Analysis] = [], subjects: [Analysis] = []
        var read = 0
        for (i, data) in pictures.enumerated() {
            autoreleasepool {
                guard let image = load(data) else { return }
                // No subject at all is an answer too; an error isn't.
                guard let a = try? .some(analyze(image, index: i, lead: print, anything: found.isEmpty)) else { return }
                read += 1
                guard let a else { return }
                if a.pick.faces > 0 { found.append(a) } else { subjects.append(a) }
            }
            progress(i + 1)
        }
        if read == 0, !pictures.isEmpty { throw Failure.vision }
        let ranked = found.isEmpty ? subjects.sorted { $0.pick.score > $1.pick.score } : rank(found)
        var out: [Found] = []
        for a in ranked where out.count < keep {
            autoreleasepool {
                guard let (img, face) = try? liftWithFace(a), let data = try? png(img) else { return }
                out.append(Found(index: a.index, png: data, face: face, color: mainColor(img), reason: a.pick.reason))
            }
        }
        return out
    }

    /// The figure as the TV gets it: `height` pixels tall, only the top `rows` of it (the rest is below the screen),
    /// and its glow.
    static func render(_ figure: Data, height: Int, rows: Int) throws -> (png: Data, glow: Data) {
        guard let src = load(figure) else { throw Failure.picture }
        var img = scaled(src, height: height)
        if rows < img.height, let top = img.cropping(to: CGRect(x: 0, y: 0, width: img.width, height: rows)) { img = top }
        guard let g = glow(img) else { throw Failure.render }
        return (try png(img), try png(g))
    }
}
