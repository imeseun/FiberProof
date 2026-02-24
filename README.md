# FiberProof

FiberProof is a Stacks smart contract that tokenizes physical cotton batches as on-chain records, enforcing fair trade and sustainability compliance at every step of the supply chain through oracle-verified attestations. Each batch moves through defined processing stages—from harvest to export—and can only advance when attestation requirements are met, creating a tamper-evident provenance trail.

---

## Features

- **Batch Tokenization** — Mint on-chain records for cotton batches with origin, season, quantity, and pricing data.
- **Oracle Attestation System** — Registered oracles submit bitmask attestations covering fair trade, organic, water safety, labor safety, and CO2 neutrality. Attestations expire after approximately 30 days (~4320 blocks).
- **Staged Supply Chain Enforcement** — Custody transfers are gated by stage authorization and a valid fair-trade attestation. Stages progress sequentially from HARVESTED through EXPORTED.
- **Sustainability Scoring** — A 0–100 score is derived from the five attestation flags (20 points each).
- **Marketplace** — Custodians can list batches for sale. Purchases execute atomic STX transfers with a configurable platform fee routed to a treasury address.
- **Dispute Resolution** — Producers or custodians can raise disputes that lock a batch; the contract owner issues rulings and unlocks batches.
- **Immutable Transfer Log** — Every custody change is appended to a sequential, per-batch log.
- **Admin Controls** — Owner can pause the contract, adjust the platform fee (up to 5%), rotate the treasury address, and manage oracle and stage-operator registries.

---

## Supply Chain Stages

| Constant | Value | Description |
|---|---|---|
| `STAGE-HARVESTED` | 1 | Raw cotton harvested |
| `STAGE-GINNED` | 2 | Fiber separated from seed |
| `STAGE-SPUN` | 3 | Fiber spun into yarn |
| `STAGE-WOVEN` | 4 | Yarn woven into fabric |
| `STAGE-DYED` | 5 | Fabric dyed |
| `STAGE-FINISHED` | 6 | Finishing treatments applied |
| `STAGE-EXPORTED` | 7 | Batch ready for export |

---

## Attestation Flags

Attestations are stored as a bitmask. Oracles combine any of the following flags using bitwise OR.

| Constant | Bit Value | Meaning |
|---|---|---|
| `ATTEST-FAIR-TRADE` | 1 | Fair trade certification |
| `ATTEST-ORGANIC` | 2 | Organic cultivation |
| `ATTEST-WATER-SAFE` | 4 | Responsible water usage |
| `ATTEST-LABOR-SAFE` | 8 | Safe labor conditions |
| `ATTEST-CO2-NEUTRAL` | 16 | Carbon-neutral processing |
| `ATTEST-ALL` | 31 | All five flags set |

---

## Contract Functions

### Admin

#### `set-paused`
```
(set-paused (state bool))
```
Pauses or unpauses the contract. When paused, minting, attestation, transfers, listings, purchases, and disputes are blocked. Only the contract owner can call this.

#### `set-platform-fee`
```
(set-platform-fee (bps uint))
```
Sets the marketplace platform fee in basis points. Maximum allowed value is 500 (5%). Only the contract owner can call this.

#### `set-treasury`
```
(set-treasury (new-treasury principal))
```
Updates the treasury address that receives platform fees from purchases. Only the contract owner can call this.

---

### Oracle Management

#### `register-oracle`
```
(register-oracle (oracle principal) (name (string-ascii 64)))
```
Registers a new oracle with a display name and marks it active. Only the contract owner can call this. Fails if the principal is already registered.

#### `deactivate-oracle`
```
(deactivate-oracle (oracle principal))
```
Marks a registered oracle as inactive, preventing it from submitting new attestations. Only the contract owner can call this.

#### `reactivate-oracle`
```
(reactivate-oracle (oracle principal))
```
Restores an inactive oracle to active status. Only the contract owner can call this.

---

### Stage Operator Management

#### `authorize-stage-operator`
```
(authorize-stage-operator (stage uint) (operator principal))
```
Grants a principal the right to receive custody at a specific supply chain stage. Only the contract owner can call this.

#### `revoke-stage-operator`
```
(revoke-stage-operator (stage uint) (operator principal))
```
Removes a principal's authorization to receive custody at a specific stage. Only the contract owner can call this.

---

### Batch Minting

#### `mint-batch`
```
(mint-batch
  (origin-region  (string-ascii 64))
  (harvest-season (string-ascii 16))
  (quantity-kg    uint)
  (price-per-kg   uint)
  (metadata-uri   (string-ascii 256)))
```
Creates a new cotton batch record. The caller becomes both the producer and initial custodian. The batch starts at `STAGE-HARVESTED` with no attestation flags set. Returns the new batch ID.

- `origin-region` — Geographic origin (e.g., `"Gujarat, India"`).
- `harvest-season` — Season identifier (e.g., `"2024-Q4"`).
- `quantity-kg` — Batch weight in kilograms; must be greater than zero.
- `price-per-kg` — Unit price in microSTX; must be greater than zero.
- `metadata-uri` — URI pointing to off-chain batch documentation.

---

### Oracle Attestation

#### `attest-batch`
```
(attest-batch (batch-id uint) (flags uint) (notes (string-ascii 256)))
```
Submits an attestation for a batch. The caller must be a registered, active oracle. `flags` is the bitwise OR of one or more `ATTEST-*` constants. New flags are merged into the existing bitmask. Updates the attestation block timestamp, resetting the TTL window. Returns the updated combined flags value.

#### `revoke-attestation`
```
(revoke-attestation (batch-id uint))
```
Removes the calling oracle's attestation contribution from a batch. The oracle's previously submitted flags are cleared from the batch bitmask via bitwise AND-NOT. The per-batch-per-oracle record is deleted. Returns the remaining flags value.

---

### Supply Chain Transfer

#### `transfer-custody`
```
(transfer-custody
  (batch-id  uint)
  (to        principal)
  (new-stage uint)
  (notes     (string-ascii 128)))
```
Transfers custodianship of a batch to the next supply chain participant. The caller must be the current custodian. The following conditions must all be satisfied:

- The batch is not locked.
- `new-stage` is greater than or equal to the current stage.
- `to` is authorized as a stage operator for `new-stage`.
- The batch holds the `ATTEST-FAIR-TRADE` flag.
- The attestation was updated within the last 4320 blocks.

The transfer is appended to the immutable transfer log.

---

### Marketplace

#### `list-batch`
```
(list-batch (batch-id uint) (ask-price uint))
```
Lists a batch for sale at a specified total price in microSTX. The caller must be the current custodian, the batch must not be locked, and a valid fair-trade attestation must be present.

#### `cancel-listing`
```
(cancel-listing (batch-id uint))
```
Deactivates an active listing. Only the original seller can cancel.

#### `purchase-batch`
```
(purchase-batch (batch-id uint))
```
Purchases a listed batch. The buyer sends the full ask price in STX. The platform fee is transferred to the treasury, and the remainder goes to the seller. Custodianship transfers to the buyer immediately. The transaction is recorded in the transfer log.

---

### Dispute Resolution

#### `raise-dispute`
```
(raise-dispute (batch-id uint) (reason (string-ascii 256)))
```
Opens a dispute against a batch, locking it to prevent transfers, listings, and purchases. Only the batch producer or current custodian can raise a dispute. Returns the new dispute ID.

#### `resolve-dispute`
```
(resolve-dispute (dispute-id uint) (ruling (string-ascii 128)) (unlock bool))
```
Records a ruling on a dispute. Pass `unlock: true` to re-enable the batch for normal operations. Pass `unlock: false` to keep the batch locked. Only the contract owner can call this.

---

### Metadata

#### `update-metadata-uri`
```
(update-metadata-uri (batch-id uint) (new-uri (string-ascii 256)))
```
Updates the off-chain metadata URI for a batch. Only the original producer can call this, and only when the batch is not locked.

---

### Read-Only Functions

| Function | Parameters | Returns |
|---|---|---|
| `get-batch` | `batch-id uint` | Full batch record or `none` |
| `get-oracle-info` | `oracle principal` | Oracle record or `none` |
| `get-batch-attestation` | `batch-id uint, oracle principal` | Per-oracle attestation record or `none` |
| `get-listing` | `batch-id uint` | Listing record or `none` |
| `get-dispute` | `dispute-id uint` | Dispute record or `none` |
| `get-transfer-log-entry` | `batch-id uint, seq uint` | Transfer log entry or `none` |
| `get-transfer-count` | `batch-id uint` | Total number of custody transfers |
| `get-contract-stats` | — | Total batches, next ID, fee, treasury, paused state |
| `check-attestation-flag` | `batch-id uint, flag uint` | `true` if the specified flag is set |
| `is-attestation-valid` | `batch-id uint` | `true` if attestation is within the TTL window |
| `is-fully-attested` | `batch-id uint` | `true` if all five flags are set and fresh |
| `is-stage-operator` | `stage uint, operator principal` | `true` if operator is authorized for that stage |
| `get-sustainability-score` | `batch-id uint` | Integer 0–100 (20 points per flag) |
| `get-batch-value` | `batch-id uint` | Total face value in microSTX (`quantity-kg * price-per-kg`) |

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | `ERR-NOT-OWNER` | Caller is not the contract owner |
| u101 | `ERR-NOT-AUTHORIZED` | Caller lacks permission for the operation |
| u102 | `ERR-BATCH-NOT-FOUND` | Batch ID does not exist |
| u103 | `ERR-BATCH-ALREADY-EXISTS` | Batch ID is already registered |
| u104 | `ERR-INVALID-QUANTITY` | Quantity must be greater than zero |
| u105 | `ERR-INVALID-PRICE` | Price is zero or exceeds the allowed maximum |
| u106 | `ERR-ORACLE-NOT-REGISTERED` | Oracle is not registered or is inactive |
| u107 | `ERR-ALREADY-ATTESTED` | Attestation record already exists |
| u108 | `ERR-NOT-ATTESTED` | Required attestation flag is not present |
| u109 | `ERR-TRANSFER-FAILED` | STX transfer failed |
| u110 | `ERR-INVALID-STAGE` | Stage value is out of the valid range |
| u111 | `ERR-BATCH-LOCKED` | Batch is locked due to an active dispute or paused contract |
| u112 | `ERR-INSUFFICIENT-FUNDS` | Caller does not have enough STX |
| u113 | `ERR-ORACLE-ALREADY-EXISTS` | Oracle principal is already registered |
| u114 | `ERR-SELF-TRANSFER` | Caller cannot transfer to themselves |
| u115 | `ERR-INVALID-STRING` | String value or flag bitmask is invalid |
| u116 | `ERR-CUSTODIAN-MISMATCH` | Caller is not the current custodian |
| u117 | `ERR-DISPUTE-ACTIVE` | A dispute is already open on this batch |
| u118 | `ERR-NO-DISPUTE` | Dispute ID does not exist or is already resolved |
| u119 | `ERR-ATTESTATION-EXPIRED` | Attestation was last updated outside the TTL window |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) v18 or later (for testing)
- [Stacks CLI](https://docs.hiro.so/stacks-cli) (for mainnet/testnet deployment)

### Setup

1. Install Clarinet:

```bash
brew install clarinet
```

Or using the installer script:

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

2. Clone the repository:

```bash
git clone https://github.com/your-org/fiberproof.git
cd fiberproof
```

3. Verify the project structure:

```bash
clarinet check
```

The project expects the following layout:

```
fiberproof/
  Clarinet.toml
  contracts/
    fiberproof.clar
  tests/
    fiberproof_test.ts
  settings/
    Devnet.toml
    Testnet.toml
    Mainnet.toml
```

---

## Running Tests

Start a local Clarinet console session:

```bash
clarinet console
```

Run the full test suite:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/fiberproof_test.ts
```

---

## Local Development

Launch a local devnet with the contract pre-deployed:

```bash
clarinet integrate
```

This starts a local Stacks node along with a Stacks API node and an Explorer instance. The contract is deployed automatically using the address defined in `Clarinet.toml`.

Use the Clarinet console to interact with the contract manually:

```clarity
(contract-call? .fiberproof mint-batch "Gujarat, India" "2024-Q4" u5000 u1000000 "ipfs://Qm...")
```

---

## Deployment

### Testnet

1. Configure your deployer account in `settings/Testnet.toml` with a funded testnet address. You can obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Deploy using the Stacks CLI:

```bash
stx deploy_contract contracts/fiberproof.clar fiberproof 2000 0 --testnet
```

Or using Clarinet with deployment plans:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

### Mainnet

1. Ensure your deployer wallet is funded with sufficient STX to cover the deployment transaction fee.

2. Generate and review the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. After deployment, initialize the contract:

```clarity
;; Register the first oracle
(contract-call? .fiberproof register-oracle 'SP... "Certifield Org Name")

;; Authorize stage operators
(contract-call? .fiberproof authorize-stage-operator u2 'SP...)  ;; Ginning facility
(contract-call? .fiberproof authorize-stage-operator u3 'SP...)  ;; Spinning mill

;; Set treasury address
(contract-call? .fiberproof set-treasury 'SP...)
```

---

## Configuration

The `Clarinet.toml` file defines contract dependencies and deployer settings. Key parameters in the contract itself:

| Parameter | Default | Description |
|---|---|---|
| `platform-fee-bps` | 50 (0.5%) | Marketplace fee in basis points |
| `ATTESTATION-TTL` | 4320 blocks | Attestation validity window (~30 days) |
| `treasury` | Contract deployer | Address receiving platform fees |

The platform fee can be updated post-deployment by the contract owner via `set-platform-fee`. The maximum allowed fee is 500 basis points (5%).

---

## License

MIT