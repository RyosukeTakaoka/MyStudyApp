import SwiftUI

/// 予定を足す・直す画面(「今日」とカレンダーの両方から使う)。item が nil なら新しく足す
struct PlanItemEditor: View {
    let store: DayStore
    let planStore: PlanBoardStore
    let ankiStore: AnkiStore
    var item: PlanItem?

    var body: some View {
        let date = item?.date ?? store.selectedDate
        ItemEditorSheet(original: item, date: date,
                        weekGoals: planStore.goals(weekStart: DayKey.mondayOfWeek(date)),
                        // 予定に選べる、いちばん上のデッキの名前
                        ankiDecks: ankiStore.snapshot.decks.filter { $0.depth == 0 }.map(\.name).sorted(),
                        sessionEditing: item.map { item in
                            SessionEditing(
                                load: { await store.sessions(for: item.id) },
                                save: { original, edited in store.updateSessions(itemId: item.id, original: original, edited: edited) })
                        }, onSave: save)
    }

    private func save(_ draft: ItemDraft) {
        guard let item else {
            store.addItem(date: draft.date, kind: draft.isBlock ? "block" : "task",
                          startTime: draft.startTimeText, endTime: draft.endTimeText,
                          title: draft.trimmedTitle, subject: draft.subject, note: draft.noteOrNil,
                          weekGoalTitle: draft.goalTitleOrNil, weekGoalBoxes: draft.goalBoxesToSave,
                          ankiTargets: draft.ankiTargetsToSave)
            return
        }
        // 題名・時刻などが変わったときだけ「直した予定」にする(実績だけ直したときは、そのまま)
        let edited = draft.applied(to: item)
        if edited != item { store.updateItem(edited) }
        if draft.actualOverrideValue != item.actualOverride {
            store.setActualOverride(itemId: item.id, minutes: draft.actualOverrideValue)
        }
    }
}
