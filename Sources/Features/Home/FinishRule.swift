import Foundation

/// When a video counts as watched, for Continue Watching.
///
/// Nobody sits through the credits, so "finished" is where the story ends
/// rather than where the file does: the credits chapter when the stream names
/// one, else a tail scaled to the video's length. The same rule is in
/// panura-android (`FinishRule.kt`); change both together.
enum FinishRule {
    /// This close to the end is the end, however playback got there.
    static let endSlack: Double = 3
    /// How much must actually play inside the tail, so peeking at the ending
    /// does not count.
    static let minPlayed: Double = 30

    static func tail(_ duration: Double) -> Double {
        switch duration {
        case ..<300: return duration / 20
        case ..<1200: return 45
        case ..<4200: return 120
        default: return 300
        }
    }

    static func creditsStart(_ chapters: [(start: Double, title: String)], duration: Double) -> Double? {
        chapters.first { chapter in
            chapter.start > duration / 2
                && chapter.title.range(
                    of: #"\b(credits|outro)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
                && chapter.title.range(
                    of: #"\b(open(ing)?|intro)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        }?.start
    }

    static func zoneStart(_ duration: Double, creditsStart: Double?) -> Double {
        if let start = creditsStart, start > 0, start < duration { return start }
        return duration - tail(duration)
    }
}

/// Watches one video play and says whether it has been finished.
struct FinishTracker {
    private var key: String?
    private var last: Double = -1
    private var lastAt = Date.distantPast
    private var playedInZone: Double = 0

    private var chapterKey: String?
    private var chapters: [(start: Double, title: String)] = []

    mutating func setChapters(_ chapters: [(start: Double, title: String)], for key: String) {
        chapterKey = key
        self.chapters = chapters
    }

    /// true: finished. false: back before the ending, so not finished.
    /// nil: in the ending but not proven either way; keep what was stored.
    mutating func sample(key: String, position: Double, duration: Double, now: Date = Date()) -> Bool? {
        if key != self.key {
            self.key = key
            last = -1
            playedInZone = 0
        }
        guard duration > 0 else { return nil }
        let credits = chapterKey == key ? FinishRule.creditsStart(chapters, duration: duration) : nil
        let zone = FinishRule.zoneStart(duration, creditsStart: credits)

        // Positions arrive every few seconds. A step no bigger than the clock
        // allows (at up to 2x speed) is playback; anything more is a seek.
        let step = position - last
        let wall = now.timeIntervalSince(lastAt)
        if last >= 0, position >= zone, step > 0, step <= min(wall * 2.2 + 1, 30) {
            playedInZone += position - max(last, zone)
        }
        last = position
        lastAt = now

        if position >= duration - FinishRule.endSlack { return true }
        if position < zone { return false }
        return playedInZone >= min(FinishRule.minPlayed, (duration - zone) / 3) ? true : nil
    }
}
