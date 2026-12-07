import SwiftUI

/// A looping stick-figure diagram of a move, drawn in code from two poses.
/// With Reduce Motion it holds still on the working position.
struct ExerciseDiagram: View {
    let move: Exercise.Move
    var usesWeight = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                figure(progress: 1)
            } else {
                TimelineView(.animation) { timeline in
                    figure(progress: Self.progress(at: timeline.date))
                }
            }
        }
        .aspectRatio(140 / 150, contentMode: .fit)
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(Self.description(move, animated: !reduceMotion))
    }

    /// 0 → 1 → 0 over 2.4 seconds, eased.
    static func progress(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
        return (1 - cos(phase * 2 * .pi)) / 2
    }

    private func figure(progress: Double) -> some View {
        Canvas { context, size in
            let scale = min(size.width / 140, size.height / 150)
            let offset = CGPoint(x: (size.width - 140 * scale) / 2, y: (size.height - 150 * scale) / 2)
            let poses = Pose.poses(for: move)
            let pose = poses.0.interpolated(to: poses.1, by: progress)
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: offset.x + p.x * scale, y: offset.y + p.y * scale) }

            var ground = Path()
            ground.move(to: point(CGPoint(x: 6, y: 140)))
            ground.addLine(to: point(CGPoint(x: 134, y: 140)))
            context.stroke(ground, with: .color(.linestrong), lineWidth: 1.5)

            let style = StrokeStyle(lineWidth: 3.5 * scale, lineCap: .round, lineJoin: .round)
            var far = Path()
            far.addLines([point(pose.hip), point(pose.knee2), point(pose.foot2)])
            context.stroke(far, with: .color(.ink2), style: style)
            var body = Path()
            body.addLines([point(pose.neck), point(pose.hip), point(pose.knee1), point(pose.foot1)])
            body.move(to: point(pose.neck))
            body.addLines([point(pose.neck), point(pose.elbow), point(pose.hand)])
            context.stroke(body, with: .color(.ink), style: style)
            let radius = 10 * scale
            let head = point(pose.head)
            context.stroke(Path(ellipseIn: CGRect(x: head.x - radius, y: head.y - radius, width: radius * 2, height: radius * 2)),
                           with: .color(.ink), lineWidth: 3 * scale)
            if usesWeight {
                let hand = point(pose.hand)
                let rect = CGRect(x: hand.x - 8 * scale, y: hand.y - 5 * scale, width: 16 * scale, height: 10 * scale)
                context.fill(Path(roundedRect: rect, cornerRadius: 3 * scale), with: .color(.accent))
            }
        }
    }

    /// What VoiceOver reads. "Animated" only when it moves: the plank never does, and nothing
    /// does with Reduce Motion on.
    static func description(_ move: Exercise.Move, animated: Bool = true) -> String {
        let kind = animated && move != .plank ? "Animated diagram" : "Diagram"
        let what = switch move {
        case .squat: "squat, lowering hips back and down, then standing"
        case .row: "bent-over row, pulling the weight to the hip"
        case .pushUp: "push-up, lowering the chest and pushing back up"
        case .deadlift: "Romanian deadlift, hinging at the hips and standing tall"
        case .plank: "plank on forearms, body in a straight line"
        case .lunge: "reverse lunge, stepping back and lowering"
        case .glute: "glute bridge, lifting the hips from the floor"
        case .press: "overhead press, pushing the weights up above the head"
        case .walk: "walking at a brisk pace"
        case .cycle: "a walking figure, for an easy walk or cycle"
        case .intervals: "jumping jacks, arms and legs out and in"
        case .stretch: "gentle forward fold"
        case .other: "standing figure"
        }
        return "\(kind): \(what)"
    }
}

/// Joint positions in a 140 × 150 box, facing right. Ground at y = 140.
struct Pose: Equatable {
    var head, neck, hip, knee1, foot1, knee2, foot2, elbow, hand: CGPoint

    init(_ head: (CGFloat, CGFloat), _ neck: (CGFloat, CGFloat), _ hip: (CGFloat, CGFloat),
         _ knee1: (CGFloat, CGFloat), _ foot1: (CGFloat, CGFloat), _ knee2: (CGFloat, CGFloat), _ foot2: (CGFloat, CGFloat),
         _ elbow: (CGFloat, CGFloat), _ hand: (CGFloat, CGFloat)) {
        func p(_ v: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: v.0, y: v.1) }
        self.head = p(head); self.neck = p(neck); self.hip = p(hip)
        self.knee1 = p(knee1); self.foot1 = p(foot1); self.knee2 = p(knee2); self.foot2 = p(foot2)
        self.elbow = p(elbow); self.hand = p(hand)
    }

    func interpolated(to other: Pose, by t: Double) -> Pose {
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        var result = self
        result.head = mix(head, other.head); result.neck = mix(neck, other.neck); result.hip = mix(hip, other.hip)
        result.knee1 = mix(knee1, other.knee1); result.foot1 = mix(foot1, other.foot1)
        result.knee2 = mix(knee2, other.knee2); result.foot2 = mix(foot2, other.foot2)
        result.elbow = mix(elbow, other.elbow); result.hand = mix(hand, other.hand)
        return result
    }

    static let standing = Pose((70, 20), (70, 32), (70, 78), (72, 108), (72, 138), (68, 108), (66, 138), (80, 48), (76, 58))

    /// Start and working positions.
    static func poses(for move: Exercise.Move) -> (Pose, Pose) {
        switch move {
        case .squat:
            (standing, Pose((64, 50), (66, 62), (46, 100), (80, 102), (72, 138), (76, 104), (66, 138), (82, 74), (78, 82)))
        case .deadlift:
            (Pose((70, 20), (70, 32), (70, 78), (72, 108), (72, 138), (68, 108), (66, 138), (72, 56), (74, 80)),
             Pose((100, 62), (90, 68), (56, 84), (66, 110), (70, 138), (62, 110), (64, 138), (92, 90), (90, 112)))
        case .row:
            (Pose((102, 60), (92, 66), (50, 84), (60, 110), (62, 138), (56, 110), (52, 138), (94, 90), (94, 112)),
             Pose((102, 60), (92, 66), (50, 84), (60, 110), (62, 138), (56, 110), (52, 138), (78, 74), (86, 88)))
        case .pushUp:
            (Pose((118, 86), (108, 93), (62, 112), (40, 122), (18, 132), (40, 123), (18, 133), (108, 112), (108, 134)),
             Pose((120, 114), (110, 119), (64, 125), (40, 129), (18, 133), (40, 130), (18, 134), (92, 120), (108, 134)))
        case .plank:
            (Pose((114, 106), (104, 112), (62, 116), (40, 123), (18, 132), (40, 124), (18, 133), (104, 132), (120, 132)),
             Pose((114, 107), (104, 113), (62, 118), (40, 124), (18, 132), (40, 125), (18, 133), (104, 132), (120, 132)))
        case .lunge:
            (standing, Pose((70, 44), (70, 56), (66, 98), (90, 108), (92, 138), (54, 130), (34, 136), (80, 70), (76, 80)))
        case .glute:
            (Pose((118, 128), (108, 128), (64, 130), (46, 104), (32, 137), (48, 105), (34, 138), (92, 132), (78, 134)),
             Pose((118, 127), (108, 126), (64, 108), (44, 100), (32, 137), (46, 101), (34, 138), (92, 132), (78, 134)))
        case .press:
            (Pose((70, 20), (70, 32), (70, 78), (72, 108), (72, 138), (68, 108), (66, 138), (82, 38), (76, 26)),
             Pose((70, 20), (70, 32), (70, 78), (72, 108), (72, 138), (68, 108), (66, 138), (74, 12), (72, 2)))
        case .walk, .cycle:
            (Pose((72, 20), (71, 32), (68, 78), (80, 106), (88, 136), (60, 108), (50, 136), (62, 52), (60, 70)),
             Pose((72, 21), (71, 33), (68, 79), (62, 108), (52, 136), (78, 106), (86, 136), (80, 52), (88, 64)))
        case .intervals:
            (standing, Pose((70, 18), (70, 30), (70, 76), (60, 106), (52, 138), (80, 106), (88, 138), (86, 20), (94, 6)))
        case .other:
            (standing, standing)
        case .stretch:
            (Pose((70, 20), (70, 32), (70, 78), (72, 108), (72, 138), (68, 108), (66, 138), (74, 14), (76, 2)),
             Pose((84, 98), (80, 86), (66, 80), (70, 110), (72, 138), (66, 110), (66, 138), (82, 112), (82, 132)))
        }
    }
}

#Preview("Diagrams · light") {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))]) {
        ForEach([Exercise.Move.squat, .row, .pushUp, .deadlift, .plank, .lunge, .glute, .walk, .intervals, .stretch], id: \.self) {
            ExerciseDiagram(move: $0, usesWeight: true).frame(height: 120).background(Color.seg)
        }
    }
    .padding()
    .background(Color.bg)
    .preferredColorScheme(.light)
}

#Preview("Diagrams · dark") {
    ExerciseDiagram(move: .squat, usesWeight: true).frame(height: 170).background(Color.seg)
        .padding().background(Color.bg).preferredColorScheme(.dark)
}
