import Foundation
import SystemPackage
import Testing
@testable import SwiftCardanoUtils

/// Tools in containers, with a script in place of `docker`. Serialized, because the script is found
/// through the `PATH` of the process and some tests look at signal handlers.
@Suite("Containerized Tool Tests", .serialized)
struct ContainerizedToolTests {
    private let nodeContainer = ContainerConfig(
        imageName: "node:1", containerName: "node", volumes: ["/keys:/keys"], ports: ["3001:3001"])

    @Test("Exec mode runs the tool in the container")
    func execRunsTheTool() async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("case \"$*\" in *--version) echo 'cardano-cli 10.8.0.0';; *) echo \"$@\";; esac") {
            let config = Config(cardano: tools.cardanoConfig(container: nodeContainer))
            let cli = try await CardanoCLI(configuration: config)
            #expect(try await cli.runCommand(["query"]) == "exec node cardano-cli query\n")
            #expect(try await CardanoSigner(configuration: config).keygen() == "exec node cardano-signer keygen\n")
        }
    }

    @Test("Run mode starts cardano-cli through the image's entrypoint")
    func runModeUsesTheEntrypointWord() async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("case \"$*\" in *--version) echo 'cardano-cli 10.8.0.0';; *) echo \"$@\";; esac") {
            let container = ContainerConfig(imageName: "node:1", detach: false)
            let cli = try await CardanoCLI(
                configuration: Config(cardano: tools.cardanoConfig(container: container)))
            #expect(try await cli.runCommand(["query"]) == "run node:1 cli query\n")
        }
    }

    @Test("A daemon starts in its own container, not in that of the node")
    func daemonUsesItsOwnContainer() async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("echo \"$@\" > '\(tools.path("arguments"))'") {
            let kupo = try await Kupo(configuration: Config(
                cardano: tools.cardanoConfig(container: nodeContainer),
                kupo: KupoConfig(container: ContainerConfig(imageName: "kupo:1", containerName: "kupo"))))
            try await kupo.start()
            #expect(try tools.contents("arguments").hasPrefix("run --name kupo kupo:1 --node-socket"))

            let ogmios = try await Ogmios(configuration: Config(
                cardano: tools.cardanoConfig(container: nodeContainer),
                ogmios: OgmiosConfig(container: ContainerConfig(imageName: "ogmios:1"))))
            try await ogmios.start()
            #expect(try tools.contents("arguments").hasPrefix("run ogmios:1 --node-config"))

            let node = try await CardanoNode(
                configuration: Config(cardano: tools.cardanoConfig(container: nodeContainer)))
            try await node.start()
            #expect(try tools.contents("arguments").contains(" node:1 run --config "))
        }
    }

    @Test("A daemon on the host runs there although the node is in a container")
    func hostDaemonWithNodeInContainer() async throws {
        let tools = try ScriptedTools()
        let binary = try tools.script("kupo", version: "v2.11.0", "touch '\(tools.path("ran"))'")
        let kupo = try await Kupo(configuration: Config(
            cardano: tools.cardanoConfig(container: nodeContainer), kupo: KupoConfig(binary: binary)))
        try await kupo.start()
        #expect(FileManager.default.fileExists(atPath: tools.path("ran")))
    }

    @Test("Container secrets reach the runtime but not its arguments")
    func containerSecretsAreNotArguments() async throws {
        let tools = try ScriptedTools()
        var container = nodeContainer
        container.environment = ["DB_PASSWORD=hunter2"]
        Environment.withLock { _ = setenv("DOCKER_HOST", "tcp://remote", 1) }
        defer { Environment.withLock { _ = unsetenv("DOCKER_HOST") } }
        try await tools.withDocker(
            "echo \"$* | $DB_PASSWORD $DOCKER_HOST\" > '\(tools.path("call"))'"
        ) {
            let config = Config(cardano: tools.cardanoConfig(container: container))
            _ = try await CardanoSigner(configuration: config).runCommand(["x"])
            #expect(try tools.contents("call")
                == "exec --env DB_PASSWORD node cardano-signer x | hunter2 tcp://remote\n")
            try await CardanoNode(configuration: config).start()
            #expect(try tools.contents("call").contains("--env DB_PASSWORD --publish"))
            #expect(try tools.contents("call").hasSuffix("| hunter2 tcp://remote\n"))
        }
    }

    @Test("A container that fails to start throws")
    func containerFailureThrows() async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("exit 125") {
            let node = try await CardanoNode(
                configuration: Config(cardano: tools.cardanoConfig(container: nodeContainer)))
            await #expect(throws: SwiftCardanoUtilsError.self) { try await node.start() }
        }
    }

    @Test("Cancelling start() or Ctrl-C interrupts the container", arguments: [false, true])
    func cancelledStartInterruptsTheContainer(withSignal: Bool) async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("""
            trap "touch '\(tools.path("interrupted"))'; exit 130" INT
            touch '\(tools.path("started"))'
            for i in {1..100}; do sleep 0.1; done
            """) {
            let node = try await CardanoNode(
                configuration: Config(cardano: tools.cardanoConfig(container: nodeContainer)))
            let start = ContinuousClock.now
            let task = Task { try await node.start() }
            try await tools.waitForFile("started")
            if withSignal { kill(getpid(), SIGINT) } else { task.cancel() }
            try await task.value
            #expect(FileManager.default.fileExists(atPath: tools.path("interrupted")))
            #expect(ContinuousClock.now - start < .seconds(9))
        }
    }

    @Test("A runtime that cannot answer is reported as such, not as a missing image")
    func imageCheckReportsRuntimeFailure() async throws {
        let tools = try ScriptedTools()
        try await tools.withDocker("") {
            try tools.script("docker", "echo id; exit 1")
            let error = #expect(throws: SwiftCardanoUtilsError.self) {
                try ContainerChecks.checkImage(config: nodeContainer)
            }
            guard case .commandFailed = error else { Issue.record("Unexpected: \(String(describing: error))"); return }
        }
    }

    @Test("The host app's signal handlers are put back after the last overlapping run")
    func signalHandlersAreRestored() {
        func handler(_ number: Int32) -> UInt {
            var action = sigaction()
            sigaction(number, nil, &action)
            #if canImport(Darwin)
            return unsafeBitCast(action.__sigaction_u.__sa_handler, to: UInt.self)
            #else
            return unsafeBitCast(action.__sigaction_handler.sa_handler, to: UInt.self)
            #endif
        }
        let original = signal(SIGTERM, SIG_IGN)
        defer { signal(SIGTERM, original) }
        let own = handler(SIGTERM)

        let signals = TerminationSignals()
        let first = signals.begin { _ in }
        let second = signals.begin { _ in }
        // Neither ignored, which a child would inherit on Linux, nor the default
        #expect(![0, own].contains(handler(SIGTERM)))
        signals.end(first)
        #expect(![0, own].contains(handler(SIGTERM)))
        signals.end(second)
        #expect(handler(SIGTERM) == own)
    }
}
