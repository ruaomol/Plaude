import Combine
import SwiftUI

/// CommandLineTools-compatible SwiftUI local state property wrapper (avoids Xcode-only SwiftUIMacros plugin).
@MainActor
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    private final class Storage: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }
    @StateObject private var storage: Storage

    init(wrappedValue: Value) {
        _storage = StateObject(wrappedValue: Storage(wrappedValue))
    }

    var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { storage.value }, set: { storage.value = $0 })
    }
}
