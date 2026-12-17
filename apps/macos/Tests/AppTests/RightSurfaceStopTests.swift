import AppKit
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor @Suite struct RightSurfaceStopTests {
  @Test func przyciskNiePrzesuwaTytuluPoZatrzymaniu() {
    func size(_ state: OwnLiveStop) -> CGSize {
      NSHostingView(rootView: SurfaceStopButton(state: state, action: {})).fittingSize
    }
    let active = size(.active("Stop turn"))
    #expect(active.width == SurfaceTokens.stopIcon && active.height == SurfaceTokens.stopHit)
    #expect(size(.inactive("Stop turn")) == active)
    #expect(size(.none) == .zero)
  }
}
