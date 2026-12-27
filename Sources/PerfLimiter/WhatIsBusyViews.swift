// WhatIsBusyViews.swift: the answer in the panel, the one-time explanation, and the way to try a
// budget: it is filled in on the app's page, previewed there, applied only by hand, and has Undo.
import SwiftUI
import PerfLimiterCore
import PerfLimiterShared

struct WhatIsBusyCard: View {
    var answer: WhatIsBusy.Answer
    /// The explanation with its example, until "Got it".
    var explain: Bool
    var understood: () -> Void
    var tryIt: () -> Void

    static let explanation = "A budget gives one app less CPU time by pausing it for part of every tenth of a second. For example, an export limited to half its use takes about twice as long while the rest of the Mac stays quicker. Nothing changes until you press Apply, and Undo or Release now takes it back."

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(answer.lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            if answer.tryOn != nil {
                if explain {
                    Text(Self.explanation).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Got it", action: understood).controlSize(.small)
                }
                if let name = answer.tryOn, let c = answer.cores {
                    Button("Try \(AppText.number(c)) cores for \(name), 15 minutes…", action: tryIt).controlSize(.small)
                }
            }
        }
        .scaledFont(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
