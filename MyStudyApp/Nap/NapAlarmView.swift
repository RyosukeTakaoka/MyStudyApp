import SwiftUI

/// 仮眠アラームの画面(右上の … メニューから開く)
struct NapAlarmView: View {
    let nap: NapAlarm
    var today = AlarmToday()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            NapPage(nap: nap, today: today)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } }
                }
        }
        .presentationBackground(Theme.deepBG)
    }
}

/// 仮眠の画面の中身。始める前は時間を選び、寝ているあいだは、のこり時間を輪で出す
struct NapPage: View {
    let nap: NapAlarm
    let today: AlarmToday
    var footer: String?
    @AppStorage("nap.minutes") private var minutes = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenTopLine(left: "仮眠")
            Spacer(minLength: 0)
            Text("イヤホンだけで鳴らします")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity)
            switch nap.state {
            case .idle: chooser
            case .sleeping(let until): sleeping(until)
            case .ringing: ringing
            }
            if let message = nap.message { Text(message).note() }
            if let footer { Text(footer).note() }
            Spacer(minLength: 0)
            buttons
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.deepBG)
    }

    private var chooser: some View {
        VStack(spacing: 18) {
            Text("\(minutes)分ねます").font(.system(size: 34, weight: .black)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                ForEach([10, 15, 20, 25, 30], id: \.self) { value in
                    Button("\(value)") { minutes = value }
                        .buttonStyle(OutlineButtonStyle(height: 44, color: minutes == value ? .appYellow : Theme.text))
                }
            }
            Stepper("\(minutes) 分", value: $minutes, in: 5...90, step: 5)
                .font(.system(size: 14, weight: .bold))
            if !nap.headphonesConnected {
                Label("イヤホン・ヘッドホンがつながっていません", systemImage: "headphones")
                    .font(.system(size: 12)).foregroundStyle(Color.appYellow)
            }
            Text("画面を消しても鳴ります(待っているあいだ、無音を流してアプリを起こしておきます)。スピーカーからは鳴らさず、バイブもしません。途中でイヤホンが外れたら、鳴らさずに止めます。").note()
        }
        .frame(maxWidth: .infinity)
    }

    private func sleeping(_ until: Date) -> some View {
        VStack(spacing: 20) {
            let total = max(60, until.timeIntervalSince(nap.napStartedAt ?? until.addingTimeInterval(TimeInterval(-minutes * 60))))
            Text("\(Int((total / 60).rounded()))分ねます").font(.system(size: 26, weight: .black)).foregroundStyle(Theme.text)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let rest = max(0, until.timeIntervalSince(context.date))
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: 12)
                    Circle().trim(from: 0, to: rest / total)
                        .stroke(Color.appBlue, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(NowNext.clockText(rest)).font(.system(size: 52, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.text)
                }
                .frame(width: 240, height: 240)
            }
            Text("\(ClockText.text(DayKey.minutesOfDay(until))) に鳴ります").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
            VStack(spacing: 10) {
                if let first = today.firstPlan { ValueRow(title: "起きたあと", value: first) }
                if let end = today.end { ValueRow(title: "今日が終わる時刻", value: end, valueColor: .appGreen) }
            }
            .card()
        }
        .frame(maxWidth: .infinity)
    }

    private var ringing: some View {
        VStack(spacing: 14) {
            Image(systemName: "alarm.fill").font(.system(size: 52)).foregroundStyle(Color.appYellow)
            Text("起きる時間です").font(.system(size: 30, weight: .black)).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var buttons: some View {
        switch nap.state {
        case .idle:
            Button("仮眠を始める") { nap.start(minutes: minutes) }.buttonStyle(PrimaryButtonStyle(height: 54))
        case .sleeping:
            Button("止める") { nap.stop() }.buttonStyle(PrimaryButtonStyle(height: 54))
        case .ringing:
            HStack(spacing: 10) {
                Button("止める") { nap.stop() }.buttonStyle(PrimaryButtonStyle(height: 54))
                Button("あと5分") { nap.snooze(minutes: 5) }.buttonStyle(OutlineButtonStyle(height: 54))
            }
        }
    }
}

/// 仮眠中・鳴っているときの表示と、止めるボタン(「今日」の画面にも出す)
struct NapStatusRows: View {
    let nap: NapAlarm

    var body: some View {
        switch nap.state {
        case .idle:
            EmptyView()
        case .sleeping(let until):
            Section {
                HStack {
                    Label("仮眠中", systemImage: "bed.double.fill")
                        .font(.headline)
                    Spacer()
                    // style: .timer で、鳴るまでの残り時間が自動で減っていく
                    Text(until, style: .timer)
                        .font(.title3.monospacedDigit().bold())
                }
                Text("\(until.formatted(date: .omitted, time: .shortened)) にイヤホンで鳴らします")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("やめる", role: .destructive) { nap.stop() }
            }
        case .ringing:
            Section {
                Label("起きる時間です", systemImage: "alarm.fill")
                    .font(.title3.bold())
                    .foregroundStyle(.appYellow)
                HStack {
                    Button {
                        nap.stop()
                    } label: {
                        Text("止める").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 46))
                    Button {
                        nap.snooze(minutes: 5)
                    } label: {
                        Text("あと5分").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OutlineButtonStyle(height: 46))
                }
            }
        }
    }
}
