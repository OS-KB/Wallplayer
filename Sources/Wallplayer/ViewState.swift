import SwiftUI

// Avoid the optional @State macro plug-in in standalone Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>
