import SwiftUI

struct SleepTimerOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
            Button("\(minutes) minutes") { player.setSleepTimer(.at(Date(timeIntervalSinceNow: Double(minutes) * 60))) }
        }
        Button("At the end of the song") { player.setSleepTimer(.endOfSong) }
        if player.sleepTimer != nil {
            Divider()
            Button("Turn off", systemImage: "xmark") { player.setSleepTimer(nil) }
        }
    }
}

struct SleepTimerStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.player.sleepTimer {
        case .at(let date):
            Text(timerInterval: min(Date(), date)...date, countsDown: true)
                .monospacedDigit()
        case .endOfSong:
            Text("End of the song")
        case nil:
            Text("Off")
        }
    }
}
