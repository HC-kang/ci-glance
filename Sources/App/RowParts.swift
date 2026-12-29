import SwiftUI

/// 실행 줄과 레포 묶음 줄의 공통 뼈대. 왼쪽에 펼치기, 오른쪽에 확인함 단추를 두고, 펼치면 아래에 `detail`을 보인다.
struct RowFrame<Summary: View, Detail: View>: View {
    struct Review {
        var reviewed: Bool
        /// 화면을 읽어 줄 때 단추 이름 앞에 붙일 말.
        var subject: String
        var note = ""
        var action: () -> Void
        var label: String { Wording.review(reviewed) }
    }

    let isOpen: Bool
    let selected: Bool
    let toggleLabel: String
    var toggle: () -> Void
    /// 확인함으로 표시할 수 없는 줄이면 nil이다.
    var review: Review?
    /// 바탕에 깔 색. 색을 깐 줄은 한 줄짜리라 위아래 여백을 두지 않는다.
    var tint: Color?
    @ViewBuilder var summary: Summary
    @ViewBuilder var detail: Detail
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button(action: toggle) {
                    Chevron(isOpen: isOpen).foregroundColor(Style.secondary).frame(height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel(toggleLabel)
                summary
                // 나타날 때 옆의 글이 밀리지 않게 자리를 늘 차지하고, 평소에는 흐리게 둔다.
                if let review {
                    Button(action: review.action) {
                        Image(systemName: review.reviewed ? "arrow.uturn.backward" : "eye").font(Style.label).frame(width: 26, height: 26)
                    }
                    .opacity(hovering || selected || isOpen ? 1 : 0.48)
                    .help("\(review.label) (⌘K)\(review.note)")
                    .accessibilityLabel("\(review.subject), \(review.label)")
                }
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: Style.gap) { detail }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading).card()
                    .padding(.leading, 24).padding(.top, 8)
            }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, tint == nil ? Style.gap : 0)
        .card(hovering ? Style.hover : .clear)
        .card(tint ?? .clear)
        .onHover { hovering = $0 }
    }
}

struct Chevron: View {
    let isOpen: Bool
    var body: some View {
        Image(systemName: isOpen ? "chevron.down" : "chevron.right").imageScale(.small).frame(width: 18)
    }
}

/// 브랜치 이름.
struct Tag: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Style.code).foregroundColor(Style.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Style.hover, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// 프로필 사진과 닉네임.
struct Person: View {
    let login: String
    let avatar: URL?

    var body: some View {
        HStack(spacing: 4) {
            Avatar(url: avatar).alignmentGuide(.firstTextBaseline) { $0.height * 0.78 }
            Text(login).fontWeight(.medium).foregroundColor(.primary.opacity(0.75)).lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: 120, alignment: .leading).fixedSize()
    }
}

extension View {
    func card(_ fill: Color = Style.hover) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: Style.radius))
    }
}
