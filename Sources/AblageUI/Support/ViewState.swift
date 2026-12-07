import SwiftUI

/// `@State` as a property wrapper. The macOS 27 SDK also declares a `State` macro whose plugin
/// (SwiftUIMacros) ships only with Xcode, not with the Command Line Tools, so `@State` fails to build here.
/// The type alias resolves to the property wrapper type and avoids the macro.
typealias ViewState<Value> = SwiftUI.State<Value>
