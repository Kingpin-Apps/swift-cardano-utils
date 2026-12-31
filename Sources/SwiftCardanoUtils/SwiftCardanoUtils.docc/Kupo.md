# Kupo

UTxO indexer service management for Cardano blockchain data.

## Overview

``Kupo`` provides process management for the Kupo UTxO indexer service.

### Requirements

- macOS 14.0+
- Swift 6.0+
- Kupo binary (installed separately)
- Running Cardano node

## Configuration

```swift
import SwiftCardanoUtils

let configuration = Configuration(
    cardano: cardanoConfig,
    kupo: kupoConfig
)

var kupo = try await Kupo(configuration: configuration)
```

## Basic Operations

### Starting Kupo

```swift
// Returns when the process has ended
try await kupo.start()
```

### Stopping Kupo

Run `start()` in a task, and cancel the task to stop the process:

```swift
let task = Task { try await kupo.start() }

task.cancel()
try await task.value // Waits until the process has shut down
```

A cancelled task sends `SIGINT`. `start()` also passes on a `SIGINT` (Ctrl-C) or `SIGTERM` that your app gets, and returns after the process has ended. Only the first stop is passed on, so a second Ctrl-C does not cut the shutdown short.

If you pass your own `commandRunner`, it has to stop the process when its stream is cancelled, and `start()` does not wait for it.

## Container Mode

Run Kupo inside Docker or Apple Container instead of a locally-installed binary. See <doc:ContainerSupport> for full details.

```swift
let container = ContainerConfig(
    runtime: .docker,
    imageName: "cardanosolutions/kupo:v2.10",
    containerName: "kupo",
    volumes: ["/data:/db", "/ipc:/ipc"],
    ports: ["127.0.0.1:1442:1442"],
    restart: "unless-stopped",
    detach: true
)

let kupoConfig = KupoConfig(
    host: "0.0.0.0",
    port: 1442,
    container: container
)
```
