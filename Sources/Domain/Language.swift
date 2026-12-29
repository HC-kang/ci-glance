import Foundation

/// 화면의 언어. macOS에서 이 앱에 정한 언어를 따르고, 한국어가 아니면 영어로 보인다.
/// 쓸 수 있는 언어는 `build.sh`가 Info.plist에 적는다.
enum Language {
    nonisolated(unsafe) static var isKorean = Bundle.main.preferredLocalizations.first?.hasPrefix("ko") ?? false
}

/// 두 언어의 글을 쓰는 자리에 나란히 둔다. 빠뜨린 번역은 컴파일되지 않는다.
// ponytail: 언어가 셋이 되면 문자열 카탈로그로 옮긴다.
func L(_ korean: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    Language.isKorean ? korean() : english()
}

/// 영어의 수와 단위. `2 repos`, `1 branch`.
func plural(_ number: Int, _ one: String, _ many: String? = nil) -> String {
    "\(number) \(number == 1 ? one : many ?? one + "s")"
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// ASCII 영문자와 숫자, 그리고 `extra`에 있는 글자만 썼는가.
    func isASCIIName(allowing extra: String) -> Bool {
        allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || extra.contains($0)) }
    }
}

extension Set {
    /// 있으면 빼고 없으면 넣는다.
    mutating func toggle(_ member: Element) {
        if remove(member) == nil { insert(member) }
    }
}
