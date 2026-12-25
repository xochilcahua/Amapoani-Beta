import Foundation
import Synchronization
import Testing
import AmapoaniCore
import AmapoaniDesktop
@testable import AmapoaniFeatures

private final class CommittedCounter: Sendable {
    private let count = Mutex(0)

    func add() {
        count.withLock { $0 += 1 }
    }

    var value: Int {
        count.withLock { $0 }
    }
}

@Test func invocationDestinationOwnerTellsWhenThePasteIsSent() async {
    let deliverer = FakeDestinationDeliverer()
    let owner = InvocationDestinationOwner(deliverer: deliverer)
    let counter = CommittedCounter()
    let destination = await ShellHarness.verifiedDestination()

    let result = await owner.deliver("Words", to: destination, committed: { counter.add() })

    #expect(result == .delivered)
    #expect(counter.value == 1)
    #expect(await deliverer.deliveredTexts == ["Words"])
}
