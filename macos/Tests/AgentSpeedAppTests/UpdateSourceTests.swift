import AgentSpeedCore
import Foundation
import Testing
@testable import AgentSpeed

struct UpdateSourceTests {
    let config = UpdateConfiguration.current(environment: [:])

    @Test func checksAndFallbackUseTheFork() {
        let feed = "https://api.github.com/repos/ybbapp/agent-speed/releases/latest"
        let page = "https://github.com/ybbapp/agent-speed/releases/latest"
        #expect(UpdateHTTP(configuration: config).feedRequest().url?.absoluteString == feed)
        #expect(config.policy.permits(config.feedURL))
        #expect(config.pageURL(for: nil).absoluteString == page)
        func release(_ owner: String) -> Release {
            Release(tag: "v1.2.0", version: SemanticVersion(major: 1, minor: 2, patch: 0),
                    pageURL: URL(string: "https://github.com/\(owner)/agent-speed/releases/tag/v1.2.0"))
        }
        #expect(config.pageURL(for: release("zoefix")).absoluteString == page)
        #expect(config.pageURL(for: release("ybbapp")) == release("ybbapp").pageURL)
        #expect(!config.policy.permits(URL(string: "https://api.github.com/repos/zoefix/agent-speed/releases/latest")))
    }

    @Test func downloadsStayInTheForkUntilRedirectedToGitHubStorage() {
        for name in [UpdateConfiguration.assetName, UpdateConfiguration.checksumAssetName] {
            let path = "agent-speed/releases/download/v1.2.0/\(name)"
            #expect(config.policy.permitsReleaseLink(URL(string: "https://github.com/ybbapp/\(path)")!))
            #expect(!config.policy.permitsReleaseLink(URL(string: "https://github.com/zoefix/\(path)")!))
        }
        let cdn = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/123")!
        #expect(config.policy.permits(cdn))
        #expect(!config.policy.permitsReleaseLink(cdn))
        #expect(UpdateURLPolicy.standard.permits(URL(string: "https://github.com/zoefix/agent-speed/releases/download/characters/catalog.json")))
    }

    @Test func missingLatestReleaseRemainsANetworkFailure() {
        #expect(ReleaseFeedClient.failure(for: .status(404)) == .network)
        #expect(ReleaseFeedClient.failure(for: .status(429)) == .rateLimited)
    }
}
