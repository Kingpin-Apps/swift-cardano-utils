# Ogmios

WebSocket API server service management for Cardano blockchain data access.

## Overview

``Ogmios`` provides process management for the Ogmios WebSocket API server that connects to a Cardano node.

### Requirements

- macOS 14.0+
- Swift 6.0+
- Ogmios 6.13.0+ (installed separately)
- Running Cardano node with accessible socket

## Installation

Ensure Ogmios is installed and available in your PATH. Download from the [official releases](https://github.com/CardanoSolutions/ogmios/releases) or use Docker.

## Configuration

```swift
import SwiftCardanoUtils
import System

let ogmiosConfig = OgmiosConfig(
    binary: FilePath("/usr/local/bin/ogmios"),
    host: "127.0.0.1",
    port: 1337,
    timeout: 90,
    maxInFlight: 100,
    logLevel: "info",
    workingDir: FilePath("/tmp"),
    showOutput: true
)

let cardanoConfig = CardanoConfig(
    cli: FilePath("/usr/local/bin/cardano-cli"),
    node: FilePath("/usr/local/bin/cardano-node"),
    socket: FilePath("/tmp/cardano-node.socket"),
    config: FilePath("/path/to/config.json"),
    network: .preview,
    era: .conway,
    workingDir: FilePath("/tmp")
)

let configuration = Configuration(
    cardano: cardanoConfig,
    ogmios: ogmiosConfig,
    kupo: nil
)

var ogmios = try await Ogmios(configuration: configuration)
```

## Service Management

### Starting Ogmios

```swift
// Returns when the process has ended
try await ogmios.start()
```

### Stopping Ogmios

Run `start()` in a task, and cancel the task to stop the process:

```swift
let task = Task { try await ogmios.start() }

task.cancel()
try await task.value // Waits until the process has shut down
```

A cancelled task sends `SIGINT`. `start()` also passes on a `SIGINT` (Ctrl-C) or `SIGTERM` that your app gets, and returns after the process has ended. Only the first stop is passed on, so a second Ctrl-C does not cut the shutdown short.

If you pass your own `commandRunner`, it has to stop the process when its stream is cancelled, and `start()` does not wait for it.

## Error Handling

```swift
do {
    try ogmios.start()
} catch SwiftCardanoUtilsError.binaryNotFound(let path) {
    print("Ogmios not found at: \(path)")
} catch SwiftCardanoUtilsError.processAlreadyRunning {
    print("Ogmios already running")
} catch {
    print("Failed to start Ogmios: \(error)")
}
```

## Container Mode

Run Ogmios inside Docker or Apple Container instead of a locally-installed binary. See <doc:ContainerSupport> for full details.

```swift
let container = ContainerConfig(
    runtime: .docker,
    imageName: "cardanosolutions/ogmios:v6.13",
    containerName: "ogmios",
    volumes: ["/ipc:/ipc"],
    ports: ["127.0.0.1:1337:1337"],
    restart: "unless-stopped",
    detach: true
)

let ogmiosConfig = OgmiosConfig(
    host: "0.0.0.0",
    port: 1337,
    container: container
)
```

Ogmios provides WebSocket API access to blockchain data. For blockchain operations, see <doc:CardanoCLI>. For node management, see <doc:CardanoNode>.
