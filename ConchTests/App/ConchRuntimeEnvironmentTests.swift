import Testing

@testable import Conch

struct ConchRuntimeEnvironmentTests {
    @Test func isRunningUnitTestsReturnsTrueWhenConfigPathIsPresent() {
        let env = ["XCTestConfigurationFilePath": "/tmp/ConchTests.xctestconfiguration"]
        #expect(ConchRuntimeEnvironment.isRunningUnitTests(environment: env))
    }

    @Test func isRunningUnitTestsReturnsFalseWhenConfigPathIsAbsent() {
        #expect(!ConchRuntimeEnvironment.isRunningUnitTests(environment: [:]))
        #expect(!ConchRuntimeEnvironment.isRunningUnitTests(environment: ["PATH": "/usr/bin"]))
    }

    @Test func isRunningUnitTestsReturnsFalseWhenConfigPathIsEmpty() {
        #expect(!ConchRuntimeEnvironment.isRunningUnitTests(environment: ["XCTestConfigurationFilePath": ""]))
    }
}
