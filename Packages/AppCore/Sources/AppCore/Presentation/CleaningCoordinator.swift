import Foundation
import Observation

/// Owns one `CleaningViewModel` per registered provider and decides which one the UI shows.
///
/// Providers stay isolated: each model has its own `CleaningService`, so selection, scan results, undo window
/// and progress never mix. The one thing they share is a lock: while any provider is cleaning or in its undo
/// window, the others cannot start a cleaning.
@MainActor
@Observable
public final class CleaningCoordinator {
    public let registry: ProviderRegistry
    /// One model per provider, in registry order.
    public let models: [CleaningViewModel]
    public private(set) var activeModel: CleaningViewModel

    public var isAnyBusy: Bool { models.contains { $0.isBusy } }

    public var totalCleanableBytes: Int64 { models.reduce(0) { $0 + $1.cleanableBytes } }

    public init(
        registry: ProviderRegistry,
        makeModel: (any CacheProvider) -> CleaningViewModel = { CleaningViewModel.make(provider: $0) }
    ) {
        self.registry = registry
        let primary = makeModel(registry.first)
        let rest = registry.others.map(makeModel)
        models = [primary] + rest
        activeModel = primary
        for model in models {
            model.blockingReasonProvider = { [weak self, weak model] in
                guard let self, let model,
                      let other = self.models.first(where: { $0 !== model && $0.isBusy })
                else { return nil }
                return "Идёт очистка: \(other.provider.displayName)"
            }
        }
    }

    /// Production wiring: the built-in providers. `capCutUserDataURL` points CapCut at a test copy.
    public static func standard(
        capCutUserDataURL: URL? = nil, undoWindow: Duration = .seconds(5)
    ) -> CleaningCoordinator {
        CleaningCoordinator(registry: .builtIn(capCutUserDataURL: capCutUserDataURL)) {
            CleaningViewModel.make(provider: $0, undoWindow: undoWindow)
        }
    }

    public func model(forProviderID id: String) -> CleaningViewModel? {
        models.first { $0.provider.id == id }
    }

    /// Makes `id` the shown provider; unknown ids and switching away from a busy provider are ignored.
    @discardableResult
    public func select(providerID id: String) -> Bool {
        guard let model = model(forProviderID: id), !activeModel.isBusy else { return false }
        activeModel = model
        return true
    }

    /// Quiet refresh of every provider (see `CleaningViewModel.refresh(reason:)`).
    public func refreshAll(reason: CleaningViewModel.RefreshReason) async {
        for model in models { await model.refresh(reason: reason) }
    }
}
