// The Command package generates `MockCommandRunning` only on macOS.
#if !os(macOS)
import Command
import Mockable
import Path

@Mockable
protocol PortableCommandRunning: CommandRunning {
    func run(
        arguments: [String],
        environment: [String: String],
        workingDirectory: Path.AbsolutePath?
    ) -> AsyncThrowingStream<CommandEvent, any Error>
}

typealias MockCommandRunning = MockPortableCommandRunning
#endif
