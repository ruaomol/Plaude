import Foundation
@testable import PiriAssistant

/// Pure checks: never contacts the Mac's live media session.
@MainActor
func checkSystemNowPlayingTransport() {
    typealias NowPlaying = PiriSystemNowPlaying
    typealias Action = NowPlaying.Transport
    precondition(Action(["action": "play"]) == .resume)
    precondition(Action(["action": "next"])?.button == "forward.fill")
    precondition(Action(["action": "previous"])?.button == "backward.fill")
    precondition(Action(["action": "seek", "seconds": 135]) == .seek(135))
    precondition(Action(["action": "skip", "seconds": -15]) == .skip(-15))
    precondition(Action(["action": "seek", "seconds": -1]) == nil)
    precondition(Action(["action": "skip", "seconds": true]) == nil)
    precondition(Action(["action": "status"]) == nil)
    precondition(NowPlaying.seconds("‎−02:16") == -136)
    precondition(NowPlaying.seconds("1:02:03") == 3723)
    precondition(NowPlaying.seconds("4:98") == nil)
    precondition(NowPlaying.parse("I Think of You, Tata Young – I Believe", playing: true)
        == .init(title: "I Think of You", artist: "Tata Young", playing: true))
    precondition(NowPlaying.parse("‎−02:16", playing: true) == nil)

    let seconds = NowPlaying.Timeline(elapsed: 80, remaining: 120, min: 0, max: 200, value: 80.7)
    precondition(seconds.value(for: 150) == 150)
    precondition(seconds.value(for: -10) == 0)
    precondition(seconds.value(for: 500) == 200)
    let normalized = NowPlaying.Timeline(elapsed: 50, remaining: 150, min: 0, max: 1, value: 0.25)
    precondition(normalized.value(for: 100) == 0.5)
    let mismatched = NowPlaying.Timeline(elapsed: 50, remaining: 150, min: 0, max: 1, value: 0.75)
    precondition(mismatched.value(for: 100) == nil)

    let first = NowPlaying.Track(title: "First", artist: "A", playing: true)
    let second = NowPlaying.Track(title: "Second", artist: "A", playing: true)
    func verified(_ action: Action, _ next: NowPlaying.Track? = nil,
                  playing: Bool = true, at: Double = 24, destination: Double? = nil) -> Bool {
        action.verified(before: first, after: next, afterPlaying: playing,
                        beforePosition: 24, afterPosition: at, destination: destination)
    }
    precondition(verified(.pause, playing: false))
    precondition(!verified(.pause))
    precondition(verified(.resume))
    precondition(!verified(.resume, playing: false))
    precondition(verified(.next, second))
    precondition(!verified(.next, first))
    precondition(verified(.previous, first, at: 0))
    precondition(!verified(.previous, first, at: 24))
    precondition(verified(.seek(90), first, at: 91, destination: 90))
    precondition(!verified(.seek(90), second, at: 91, destination: 90))
    precondition(!verified(.seek(25.1), first, at: 24, destination: 25.1))
    precondition(verified(.skip(-15), first, at: 9, destination: 9))
}
