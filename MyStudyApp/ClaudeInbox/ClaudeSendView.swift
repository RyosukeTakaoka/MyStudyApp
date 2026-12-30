import PhotosUI
import SwiftUI

/// 「Claude に送る」の画面。上で書いて送り、下に返事が並ぶ
struct ClaudeSendView: View {
    @Bindable var inbox: ClaudeInboxStore
    /// 今日の予定(「早く終わった」で、どの予定かを決めるのに使う)
    let items: [PlanItem]
    /// 集中モードが続く時刻(かかっていなければ nil)
    let focusUntil: Date?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTyping: Bool
    @State private var showsCamera = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var isLoadingPhotos = false

    private var finishable: [PlanItem] {
        ClaudeInboxRules.finishable(items: items, nowMinutes: DayKey.minutesOfDay(Date()))
    }

    private var selectedItem: PlanItem? {
        finishable.first { $0.id == inbox.draft.itemId } ?? finishable.first
    }

    private var problem: String? {
        ClaudeInboxRules.problem(kind: inbox.draft.kind, body: inbox.draft.body, photoCount: inbox.draft.photos.count, item: selectedItem)
    }

    var body: some View {
        NavigationStack {
            Form {
                kindSection
                Section {
                    TextField(inbox.draft.kind == .finished ? "ひとこと(なくてもOK)" : "Claude に伝えること", text: $inbox.draft.body, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isTyping)
                        .disabled(inbox.isSending)
                }
                photoSection
                sendSection
                if !inbox.messages.isEmpty {
                    Section("やりとり") {
                        ForEach(inbox.messages) { message in
                            ClaudeMessageRow(message: message, isBusy: inbox.isSending) {
                                Task { await inbox.nudge(message) }
                            }
                        }
                        if inbox.hasOlder {
                            Button {
                                Task { await inbox.loadOlder() }
                            } label: {
                                if inbox.isLoadingOlder { ProgressView() } else { Text("前のやりとりを見る") }
                            }
                            .disabled(inbox.isLoadingOlder)
                        }
                    }
                }
            }
            .themedList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Claude に送る")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") { isTyping = false }
                }
            }
            .refreshable { await inbox.refresh() }
            .task {
                // 書きかけが無ければ、勉強の予定の時間は「早く終わった」から始める
                if inbox.draft.isEmpty { inbox.draft.kind = finishable.isEmpty ? .question : .finished }
                await inbox.refresh()
            }
            .onDisappear { if !showsCamera { inbox.forgetOlder() } }
            // 返事を見たら、「新しい返事」のしるしを消す
            .task(id: inbox.unseenCount) { await inbox.markSeen() }
            .fullScreenCover(isPresented: $showsCamera) {
                ClaudeDocumentCamera { pages in
                    add(pages)
                    showsCamera = false
                }
                .ignoresSafeArea()
            }
            .onChange(of: picked) { _, chosen in
                guard !chosen.isEmpty else { return }
                picked = []
                Task { await load(chosen) }
            }
        }
    }

    // MARK: - 何を伝えるか

    private var kindSection: some View {
        Section {
            Picker("何を伝えるか", selection: $inbox.draft.kind) {
                ForEach(ClaudeMessage.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if inbox.draft.kind == .finished {
                if finishable.count > 1 {
                    Picker("終わった予定", selection: Binding(get: { selectedItem?.id }, set: { inbox.draft.itemId = $0 })) {
                        ForEach(finishable) { Text(title($0)).tag(Optional($0.id)) }
                    }
                } else {
                    Text(selectedItem.map(title) ?? "今の時間に、勉強の予定がありません")
                        .foregroundStyle(selectedItem == nil ? Theme.secondary : Theme.text)
                }
            }
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        guard inbox.draft.kind == .finished else {
            return "予定は動かしません。文か写真を送ると、返事が下に出ます。"
        }
        var text = "答案の写真を見て、Claude が次の予定を前に詰めます。"
        if let end = selectedItem?.endMinutes {
            // 集中モードが、選んだ予定より長く続くこともある
            let focus = focusUntil.map { max(end, DayKey.minutesOfDay($0)) } ?? end
            text += "ほかのアプリの制限は、今は \(ClockText.text(focus)) までです。Claude が予定を変えたら、制限も新しい予定に合わせて変わります。"
        }
        return text
    }

    private func title(_ item: PlanItem) -> String {
        [item.timeRangeText, item.title].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: - 写真

    private var photoSection: some View {
        Section {
            if !inbox.draft.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(inbox.draft.photos.enumerated()), id: \.offset) { index, data in
                            thumbnail(data, index: index)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            if inbox.draft.photos.count < ClaudeInboxRules.maxPhotos {
                if ClaudeDocumentCamera.isSupported {
                    Button("答案を撮る", systemImage: "doc.viewfinder") { showsCamera = true }
                }
                PhotosPicker(selection: $picked, maxSelectionCount: ClaudeInboxRules.maxPhotos - inbox.draft.photos.count, matching: .images) {
                    Label("写真から選ぶ", systemImage: "photo.on.rectangle")
                }
            }
            if isLoadingPhotos { ProgressView("写真を読みこんでいます…") }
        } header: {
            Text("写真(\(inbox.draft.photos.count)/\(ClaudeInboxRules.maxPhotos)枚)")
        }
        .disabled(inbox.isSending)
    }

    private func thumbnail(_ data: Data, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 84, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("\(index + 1)枚目の写真")
            }
            Button {
                inbox.draft.photos.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(4)
            .accessibilityLabel("\(index + 1)枚目を消す")
        }
    }

    private func add(_ pages: [Data]) {
        guard !pages.isEmpty else { return }
        inbox.draft.photos = Array((inbox.draft.photos + pages).prefix(ClaudeInboxRules.maxPhotos))
    }

    private func load(_ chosen: [PhotosPickerItem]) async {
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        for item in chosen {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let small = await Task.detached { UIImage(data: data).flatMap(ClaudePhoto.jpeg) }.value
            if let small { add([small]) }
        }
    }

    // MARK: - 送る

    private var sendSection: some View {
        Section {
            Button {
                isTyping = false
                inbox.draft.itemId = selectedItem?.id
                Task { _ = await inbox.send() }
            } label: {
                if inbox.isSending { ProgressView() } else { Text("送る") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(problem != nil || inbox.isSending || isLoadingPhotos)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        } footer: {
            if let text = inbox.problem {
                Text(text).foregroundStyle(Color.appNow)
            } else if let problem {
                Text(problem)
            }
        }
    }
}

/// やりとりの1つ(自分が送ったもの → 返事 → 動かした予定)
private struct ClaudeMessageRow: View {
    let message: ClaudeMessage
    let isBusy: Bool
    let onNudge: () -> Void

    var body: some View {
        if message.repliedAt != nil {
            content(.replied)
        } else {
            // 時間がたつと「返事がまだありません」に変わるので、30秒ごとに見直す(返事が届いた分は、もう変わらない)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(message.status(now: context.date))
            }
        }
    }

    private func content(_ status: ClaudeMessage.Status) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(message.createdAt.formatted(.dateTime.month().day().hour().minute()))
                Text(message.kind.title)
                Spacer()
                if !message.photos.isEmpty { Label("\(message.photos.count)枚", systemImage: "photo") }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondary)

            if !message.body.isEmpty { Text(message.body).font(.subheadline) }

            if let reply = message.reply {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Claude より").font(.caption.weight(.semibold)).foregroundStyle(Color.appLink)
                    Text(reply).font(.subheadline).textSelection(.enabled)
                    if let moves = message.moves, !moves.isEmpty {
                        Divider()
                        ForEach(Array(moves.enumerated()), id: \.offset) { _, move in
                            Text("\(move.from) → \(move.to) \(move.title)").font(.footnote.monospacedDigit())
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.currentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    if status == .notified || status == .reading { ProgressView().controlSize(.small) }
                    Text(status.text).font(.footnote).foregroundStyle(status.canNudge ? Color.appNow : Theme.secondary)
                }
                if status.canNudge {
                    Button("もう一度合図を送る", systemImage: "arrow.clockwise", action: onNudge)
                        .font(.footnote)
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 「今日」の画面に出す、入り口の1行
struct ClaudeInboxRow: View {
    let inbox: ClaudeInboxStore
    let onOpen: () -> Void

    var body: some View {
        Section {
            Button(action: onOpen) {
                HStack {
                    Label("Claude に送る", systemImage: "paperplane.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.appLink)
                    Spacer()
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(inbox.unseenCount > 0 ? Color.appNow : Theme.secondary)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.dim)
                }
            }
        }
    }

    private var note: String {
        if inbox.unseenCount > 0 { return "返事が届きました" }
        if inbox.isWaiting() { return "返事を待っています" }
        return "早く終わった・質問"
    }
}
