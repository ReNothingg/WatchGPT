import SwiftUI

enum Route: Hashable {
    case settings, models, usage, voice, history, diagnostics, clientVersion, quickPrompts, claude, apple, places, privacy
    case gptChat(id: String, title: String)
    case attachment(AttachmentSource, gallery: [AttachmentSource])
}
