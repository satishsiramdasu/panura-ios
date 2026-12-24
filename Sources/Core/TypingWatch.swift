#if DEBUG
import UIKit

/// Says in the log what started and ended the typing. A field that loses the
/// keyboard by itself does not say to whom, and the touch test cannot ask. On a
/// busy test Mac it is iOS: its keyboard is a process of its own, and when that
/// one dies UIKit ends the typing (`_UIRemoteKeyboards failedConnection`).
enum TypingWatch {
    private static var watching: [NSObjectProtocol] = []

    @MainActor
    static func start() {
        let ends = [
            UITextField.textDidEndEditingNotification, UIResponder.keyboardWillHideNotification,
            UIWindow.didResignKeyNotification,
        ]
        let names = ends + [
            UITextField.textDidBeginEditingNotification, UIResponder.keyboardWillShowNotification,
            UIWindow.didBecomeKeyNotification, UIApplication.willResignActiveNotification,
            UIApplication.didBecomeActiveNotification,
        ]
        watching = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                say("\(name.rawValue) \(note.object.map { String(describing: type(of: $0)) } ?? "")")
                guard ends.contains(name) else { return }
                // A line each: the log cuts long ones short.
                Thread.callStackSymbols.dropFirst(2).prefix(60).forEach { say($0) }
                DispatchQueue.main.async {
                    let next = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows).compactMap { first(in: $0) }.first
                    say("goes to \(next.map { String(describing: type(of: $0)) } ?? "nobody")")
                }
            }
        }
    }

    private static func say(_ text: String) { NSLog("typing: %@", text) }

    @MainActor
    private static func first(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for child in view.subviews { if let found = first(in: child) { return found } }
        return nil
    }
}
#endif
