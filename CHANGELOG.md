## 0.6.3 (2027-01-01)

### Fix

- **deps**: require swift-cardano-core 0.13.1
- **deps**: resolve on Swift 6.2.0 to 6.2.2 again

## 0.6.2 (2026-12-31)

### Fix

- **run**: pass on only the first stop to a running service

## 0.6.1 (2026-12-31)

### Fix

- stop the node, ogmios and kupo and wait for them to end

## 0.6.0 (2026-12-30)

### Fix

- refuse unknown networks, hide secrets and stop child processes reliably

## 0.5.14 (2026-12-28)

### Fix

- keep the bytes of an inline datum from cardano-cli
- limit the total time of a pool metadata download
- unwrap reference scripts with unusual encodings from cardano-cli

## 0.5.13 (2026-12-23)

### Fix

- read native, Plutus V3 and double-wrapped reference scripts

## 0.5.12 (2026-11-07)

## 0.5.11 (2026-11-06)

## 0.5.10 (2026-10-30)

### Fix

- **cardano-cli**: read a UTxO's inline datum from its CBOR

## 0.5.9 (2026-10-30)

### Fix

- **pool-state**: read a pool margin as the exact fraction of its decimal
- build against swift-cardano-core 0.10

## 0.5.8 (2026-10-08)

### Fix

- **query**: decode object-form stake and vote delegations from stake-address-info

## 0.5.7 (2026-09-22)

### Fix

- **config**: read a custom network magic written as an integer

## 0.5.6 (2026-09-16)

### Fix

- **query**: parse JSON output of query stake-pools

## 0.5.5 (2026-07-08)

### Fix

- **network**: source Network Codable/CustomStringConvertible from swift-cardano-core (require 0.5.0)

## 0.5.4 (2026-06-25)

### Fix

- tolerate unverifiable pool metadata unless strict (keep on-chain url+hash)

## 0.5.3 (2026-06-25)

### Fix

- decode cardano-cli 11.0 pool-state (spsAccountId reward account, network via userInfo)

## 0.5.2 (2026-06-02)

### Fix

- use correct version command

## 0.5.1 (2026-05-29)

### Fix

- update dependencies

## 0.5.0 (2026-05-26)

## 0.4.6 (2026-05-15)

### Fix

- set swift-tools-version to 6.1

## 0.4.5 (2026-05-11)

### Fix

- check if file exists in tests

## 0.4.4 (2026-05-11)

### Fix

- improve platform compatibility

## 0.4.3 (2026-05-01)

### Fix

- make errorDescription public and fix TestLogHandler

## 0.4.2 (2026-05-01)

### Fix

- make Error enum public

## 0.4.1 (2026-05-01)

### Fix

- update packages

## 0.4.0 (2026-04-10)

### Feat

- add YAML and TOML support

## 0.3.4 (2026-03-07)

### Fix

- use latest Core to fetch pool metadata

## 0.3.3 (2026-03-07)

### Fix

- update Command package and fix error handling

## 0.3.2 (2026-03-06)

### Fix

- add convenience method for stakePools

## 0.3.1 (2026-03-06)

### Fix

- add PoolStateParams and typed query
- add StakeSnapshot and typed query
- add ProtocolState and typed query

## 0.3.0 (2026-03-03)

### Feat

- Implement containerization support for CLI tools, introducing `ContainerConfig`, `ContainerizedCommandRunner`, and integrating with various CLI tool configurations and protocols.

## 0.2.2 (2026-02-19)

### Fix

- package name

## 0.2.1 (2026-02-19)

### Fix

- make cardano config optional

## 0.2.0 (2026-02-18)

### Feat

- add mithril client

## 0.1.23 (2025-11-11)

### Fix

- lowercase era value and update core

## 0.1.22 (2025-11-10)

### Fix

- return error from stderr

## 0.1.21 (2025-11-05)

### Fix

- use coorect node socket env var

## 0.1.20 (2025-11-02)

### Fix

- update core

## 0.1.19 (2025-11-01)

### Fix

- handle multiple witness

## 0.1.18 (2025-10-29)

### Fix

- update core and cleanup fixtures

## 0.1.17 (2025-10-28)

### Fix

- handle plutus data dict and add tests for utxos

## 0.1.16 (2025-10-28)

### Fix

- updates for latest core version

## 0.1.15 (2025-10-26)

### Fix

- bump to latest core version

## 0.1.14 (2025-10-23)

### Fix

- bump core version

## 0.1.13 (2025-10-23)

### Fix

- updated min core version

## 0.1.12 (2025-10-21)

### Fix

- update for latest core

## 0.1.11 (2025-10-20)

### Fix

- use ChainTip from core

## 0.1.10 (2025-10-19)

### Fix

- updates for latest core

## 0.1.9 (2025-10-16)

### Fix

- update core and add proper test for stake address info

## 0.1.8 (2025-10-15)

### Fix

- use Network from Core

## 0.1.7 (2025-10-15)

### Fix

- use Command package and refactor

## 0.1.6 (2025-10-13)

### Fix

- set shutdownOnSlotSynced to nil instead of 0

## 0.1.5 (2025-10-13)

### Refactor

- rename package

## 0.1.4 (2025-10-11)

### Fix

- add commands to CardanoHWCLI and improve docs

## 0.1.3 (2025-10-09)

### Fix

- make properties public

## 0.1.2 (2025-10-09)

### Fix

- add proper FilePath encoding/decoding
- add CaseIterable

## 0.1.1 (2025-10-07)

### Fix

- improve cross platform compatibility and add docs

## 0.1.0 (2025-09-30)
