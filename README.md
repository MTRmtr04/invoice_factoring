# Invoice NFT and Entity Registry

Design notes for the token layer of the Blockchain-Based Invoice Factoring project (CSIT5760).
This document covers `InvoiceNFT`, `EntityRegistry` and the shared definitions in `InvoiceTypes.sol`.
The `InvoiceRegistry`, `FactoringPoolFactory` and `FactoringPool` contracts are described only where they interact with these.

---

## 1. Overview

Each invoice is represented by one ERC-721 token. The token layer is responsible for four things:

1. **Representing** an invoice as a token, together with its core data (seller, buyer, value, due date, status, invoice number).
2. **Preventing double financing** by refusing to mint a second token for the same real-world invoice (OBJ-01).
3. **Controlling custody**: tokens move only when the `InvoiceRegistry` says so, never by user action.
4. **Knowing who is who**: wallets are mapped to legal entities, so uniqueness holds even when a party uses several wallets.

| Contract | Purpose |
|---|---|
| `InvoiceNFT` | ERC-721 token, invoice data and status, uniqueness enforcement, controlled transfers. |
| `EntityRegistry` | Maps verified wallets to the legal entity that controls them. |
| `IEntityRegistry` | Interface the NFT uses to read the entity registry. |
| `InvoiceTypes.sol` | Shared `Status` enum, `Invoice` struct, `getKey` function and errors used by more than one contract. |

### Deployment order

```
EntityRegistry(admin)
        │
        ▼
InvoiceRegistry(entityRegistry)      ← deploys InvoiceNFT in its constructor
        │
        ▼
InvoiceNFT(entityRegistry)           ← owner = InvoiceRegistry (msg.sender at deployment)
```

Because the registry deploys the NFT, the registry is the NFT's `Ownable` owner from the first transaction. There is no window in which another account can hold that role.

---

## 2. The invoice token

### 2.1 Data layout

```solidity
struct Invoice {
    address seller;       // 20 bytes
    uint64  dueDate;      //  8 bytes   } slot 0 (29 bytes)
    Status  status;       //  1 byte    }
    address buyer;        // 20 bytes   } slot 1 (32 bytes)
    uint96  value;        // 12 bytes   }
    string  invoiceNumber;              // slot 2 (short strings are stored inline)
}
```

- **Packing.** `seller + dueDate + status` fill one slot and `buyer + value` fill exactly one slot, so an invoice costs three storage slots. A `string` always starts its own slot, so it is placed last.
- **`value`** is an integer in the base units of the settlement stablecoin (for a 6-decimal token, 12.34 is stored as `12_340_000`). Solidity has no decimals, and using the token's own units avoids conversions in advance and repayment calculations. `uint96` holds about 7.9 × 10²⁸, far above any real invoice.
- **`dueDate`** is a Unix timestamp in seconds. `uint64` will not overflow for hundreds of billions of years.
- **Document hash and URI.** The document hash is not part of the struct. The token URI (an IPFS CID of the encrypted invoice) is stored once, through `ERC721URIStorage`, so it is not duplicated in the struct.

### 2.2 Why the invoice data lives in the NFT

The NFT stores the invoice data and its status so that **one contract owns the token, the data and the uniqueness check**. Uniqueness can then be enforced inside `mint`, the only place a token can be created, and cannot be bypassed by whatever the registry passes in. The registry stays focused on lifecycle rules and caller checks.

Trade-offs accepted:

- The registry makes an external call to read or update an invoice.
- The NFT has to be trusted to hold the data correctly, so it is kept small and heavily tested.
- `setStatus` accepts any status. Valid transitions are enforced by the `InvoiceRegistry`, which is the only account allowed to call it.

### 2.3 Controlled transfers

The token is a receipt that moves through the protocol, not a freely tradable asset.

| Function | Who can call | Behaviour |
|---|---|---|
| `mint(invoice, uri)` | Owner (registry) only | Mints to the owner, never to the seller. Status is forced to `PENDING`. |
| `move(from, to, tokenId)` | Owner only | Moves a token without approval. `from` must be the current holder. |
| `setStatus(tokenId, status)` | Owner only | Updates the status and emits `StatusChanged`. |
| `transferFrom`, `safeTransferFrom` | Nobody | Always revert with `UserTransferDisabled`. |
| `approve`, `setApprovalForAll` | Nobody | Always revert with `ApprovalsDisabled`. |
| `getDataById`, `getDataByKey`, `ownerOf`, `tokenURI` | Anyone | Read-only. |

Design points:

- **Public transfers are blocked in `_update`.** OpenZeppelin v5 passes a non-zero `auth` to `_update` for user-initiated transfers and zero for internal ones, so rejecting non-zero `auth` blocks every user path while `mint` and `move` still work.
- **`move` needs no approval**, so the registry can pull a token from a seller or pool without extra transactions.
- **`move` rejects a zero receiver.** Moving to `address(0)` would burn the token while leaving its uniqueness key reserved, so it is not allowed. Tokens cannot be burned.
- **`move` rejects nonexistent tokens.** Without that check, `move(address(0), to, unmintedId)` would pass the owner comparison (both zero) and mint a token that bypasses `mint`, the id counter and the URI.
- **`_mint`, not `_safeMint`.** Tokens are only ever minted to the owner, a known contract, so no `onERC721Received` callback is made and there is no reentrancy surface.

### 2.4 Intended custody and lifecycle

The NFT does not enforce lifecycle rules; the `InvoiceRegistry` does. The intended custody at each status is:

| Status | Meaning | Token held by |
|---|---|---|
| `PENDING` | Minted by the registry for a seller, waiting for the buyer | Registry (escrow) |
| `REJECTED` | Buyer rejected the invoice | Registry |
| `CONFIRMED` | Buyer confirmed it | Seller |
| `POOLED` | A financier created a pool containing it | Pool (escrow) |
| `FUNDED` | The advance was paid to the seller | Financier |
| `SETTLED` | The buyer repaid the full value | Financier (frozen) |
| `DEFAULTED` | The buyer did not repay | Financier (frozen) |

Making ownership mirror the status gives a simple test oracle: after each registry step, `ownerOf` must match this table.

---

## 3. Uniqueness: preventing double financing

### 3.1 Why a document hash and URI are not enough

The contract cannot open the document, so a hash only proves the caller sent *some* 32 bytes. Re-exporting the same invoice as a new PDF changes the file hash. Encrypting identical plaintext twice with a random nonce gives different ciphertext and a different hash. An IPFS CID is itself a content hash, so adding the URI adds no strength. A hash-based check only stops the lazy case of resubmitting a byte-identical file.

### 3.2 The uniqueness key

The key is built from fields that identify the invoice in the real world and that the seller cannot vary freely:

```solidity
key = keccak256(abi.encode(sellerEntityId, buyerEntityId, invoiceNumber));
```

| Field | In the key | Reason |
|---|---|---|
| Seller entity | Yes | Invoice numbers are only unique per issuer. |
| Buyer entity | Yes | Separates one seller's numbering across customers. |
| Invoice number | Yes | The identifier itself. |
| `dueDate`, `value`, URI, document hash | No | The seller chooses these, so changing one by a single unit would otherwise produce a "new" invoice. |

- The key is computed **on-chain** from the same data that is stored, so a seller cannot submit an unrelated key.
- `abi.encode` is used rather than `abi.encodePacked`. Packed encoding drops field boundaries, so with two adjacent dynamic fields different inputs can produce identical bytes (`"ab","c"` vs `"a","bc"`). `abi.encode` keeps lengths and remains safe if more fields are added later.
- The document is hashed **off-chain**. Sending a file as calldata would cost about 16 gas per byte, and calldata is public and permanent, which conflicts with OBJ-04 and with the "no on-chain document storage" exclusion.

### 3.3 Limits of on-chain uniqueness

No contract can prove that two submissions are the same real invoice. The scheme blocks the cheap attacks (same key from any wallet, trivial edits to value or date, re-exported documents) and relies on the buyer's confirmation as the final check, since a real buyer will not confirm an invoice they have already confirmed.

Known limitations:

- **Normalization.** `INV-001`, `inv-001` and `INV-001 ` produce different keys. The frontend must trim and uppercase invoice numbers before submitting.
- **Colluding entities.** Two entities controlled by the same real party, registered as separate entities, are indistinguishable on-chain. This is prevented by the operator's verification process, not by code.
- **No key release.** A rejected, cancelled or abandoned invoice keeps its key reserved, so the same `(seller entity, buyer entity, invoice number)` cannot be submitted again. A corrected invoice needs a new invoice number. This is a deliberate simplification and should be revisited if resubmission is required.

---

## 4. Entities: handling parties with several wallets

### 4.1 The problem

A key built from wallet addresses is only unique if each seller has exactly one wallet. A seller with two wallets could submit the same invoice from each and obtain two different keys, so both mints succeed. The same applies to buyers.

### 4.2 Options considered

| Option | Result |
|---|---|
| Drop the seller from the key (`buyer + invoiceNumber`) | Rejected. Two different suppliers may legitimately use the same invoice number with one buyer, and anyone could squat a key and block the real supplier. |
| **Map wallets to a legal entity and key on the entity (chosen)** | Any number of wallets share one key space. Needs a trusted party to say which wallets belong together. |
| Reserve the key at buyer confirmation instead of mint | Not chosen for now. Duplicates would sit in `PENDING` and could not be financed, and squatting disappears. Can be added later alongside the entity mapping. |

The entity mapping is applied to **both sellers and buyers**, since a buyer with several wallets could otherwise receive the same invoice under each.

### 4.3 `EntityRegistry`

A small, separate contract:

```solidity
mapping(address => bytes32) public entityOf;   // 0 = not verified
function link(address wallet, bytes32 entityId) external onlyRole(OPERATOR_ROLE);
function unlink(address wallet) external onlyRole(OPERATOR_ROLE);
```

| Aspect | Decision |
|---|---|
| Roles | `DEFAULT_ADMIN_ROLE` grants and revokes `OPERATOR_ROLE`. Only operators can link and unlink. The admin has no linking power unless it also holds the operator role. The admin should be a multisig. |
| Wallets per entity | Any number. |
| Entities per wallet | At most one. Moving a wallet requires an explicit `unlink` first, so it cannot be silently reassigned. |
| Entity ids | Random 32-byte values generated off-chain per company. They should **not** be a hash of a public registration number, because anyone could hash a known number and discover which wallets belong to that company (OBJ-04). |
| Verification | A wallet that is not linked has entity `0` and cannot be a seller or buyer. This is also the project's address whitelisting. |

### 4.4 Why a separate contract

- **Different owner.** The NFT's owner is the `InvoiceRegistry`, so an operator could not call an admin function on the NFT directly, and the NFT would need pass-through functions.
- **Different job.** Identity management has nothing to do with tokens. Keeping it out keeps the NFT small and its test suite focused.
- **Shared by other contracts.** The registry, factory and pools also need to know whether a wallet (including a financier's) is verified, so one source of truth is better than separate lists.

### 4.5 How the NFT uses it

`InvoiceNFT` holds an `immutable` reference to the entity registry, set in its constructor and never changeable. On `mint` it:

1. Looks up the seller's and buyer's entity ids.
2. Reverts with `UnverifiedParty` if either is `0` (this also rejects the zero address).
3. Reverts with `SameEntity` if they are equal, so a party cannot invoice itself, even through two wallets. Otherwise an entity controlling both sides could create and "confirm" a fake invoice.
4. Builds the key from the entity ids and reverts with `DuplicateInvoice` if it already exists.

### 4.6 Behaviour when wallets change

- **Unlinking a wallet** stops it from being used for new invoices. Invoices that already exist are unaffected, and other wallets of the same entity keep working.
- **Re-linking a wallet to another entity** moves it into that entity's key space. Earlier invoices keep their original keys.
- **Open point for the registry.** Invoices store the seller and buyer *wallet addresses*. If a wallet is rotated while an invoice is in flight, permission checks that compare `msg.sender` with the stored address would point at the old wallet. Either the registry authorizes by entity (`entityOf(msg.sender)` compared with the stored party's entity), or rotation mid-invoice needs operator help.

---

## 5. Shared definitions (`InvoiceTypes.sol`)

`InvoiceTypes.sol` is the shared "header" for the protocol. Solidity has no header files, so file-level declarations are imported by name.

| Item | Why it is shared |
|---|---|
| `enum Status`, `struct Invoice` | Used by the NFT, registry and pools. |
| `getKey` | Single definition of the uniqueness key, used by the NFT and by tests. |
| `error ZeroAddress` | Reverted by both `InvoiceNFT` and `EntityRegistry`. |

**Convention:** an error or event that is used by more than one contract is declared in `InvoiceTypes.sol`. One used by a single contract stays in that contract so it appears in that contract's ABI and documentation. `getKey` takes `string memory` (not `calldata`) so any caller, including tests, can use it.

---

## 6. Access control summary

| Contract | Privileged account | Powers |
|---|---|---|
| `InvoiceNFT` | Owner = `InvoiceRegistry` | `mint`, `move`, `setStatus`. Ownership is never transferred or renounced by the registry. |
| `EntityRegistry` | `DEFAULT_ADMIN_ROLE` | Grant and revoke operators. |
| `EntityRegistry` | `OPERATOR_ROLE` | `link`, `unlink`. |

Trust assumptions to state in the report:

- The `InvoiceRegistry` is trusted to apply valid status transitions and to move tokens only according to the lifecycle.
- The entity operator is trusted to verify wallets correctly and to decide which wallets form one entity.
- The `InvoiceNFT` owner can in principle call `transferOwnership` or `renounceOwnership` (inherited from `Ownable`). The registry never does, but this could be removed by replacing `Ownable` with an `immutable registry` address.

---

## 7. Events and errors

| Contract | Events | Errors |
|---|---|---|
| `InvoiceNFT` | `StatusChanged(tokenId, oldStatus, newStatus)`, ERC-721 `Transfer` | `ApprovalsDisabled`, `UserTransferDisabled`, `DuplicateInvoice(key, existingTokenId)`, `NoSuchInvoice(key)`, `UnverifiedParty`, `SameEntity` |
| `EntityRegistry` | `WalletLinked(wallet, entityId)`, `WalletUnlinked(wallet, entityId)` | `EmptyEntity`, `AlreadyLinked(wallet, currentEntity)`, `NotLinked(wallet)` |
| Shared (`InvoiceTypes`) | none yet | `ZeroAddress` |

Protocol-level events such as `InvoiceTokenized` and `InvoiceConfirmed` are emitted by the `InvoiceRegistry`, which holds the caller context and the full invoice information. The NFT emits only the standard ERC-721 `Transfer` and its own `StatusChanged`.

---

## 8. Security considerations

| Risk | Mitigation | Verified by |
|---|---|---|
| Double financing from one wallet | Key reserved in `mint`; duplicate reverts. | Duplicate-key tests, including different value, due date and URI. |
| Double financing through several wallets | Key built from entity ids, not wallets. | Test minting the same invoice from every wallet combination of two entities. |
| Seller invoices itself | `SameEntity` check. | Same-entity tests (different and identical wallets). |
| Unverified party | `UnverifiedParty`; zero address is never verified. | Unverified seller, buyer, both and zero address. |
| Tokens moved by users | `_update` rejects user transfers; approvals disabled. | Fuzzed callers, senders and recipients on every transfer and approval function. |
| Unauthorized mint, move or status change | `onlyOwner`. | Fuzzed non-owner callers, including the current holder. |
| Minting through `move` | Nonexistent-token check in `move`. | Fuzzed `from`, `to` and token id with no tokens minted. |
| Token burn leaving a key reserved | Zero receiver rejected in `move`. | Dedicated test. |
| Reentrancy through ERC-721 callbacks | `_mint` to the owner only; `move` uses `_update` with no receiver call. | No receiver hook exists in the flow. |
| Wallet reassigned between entities | `link` reverts if already linked. | Link and relink tests. |

---

## 9. Testing

Foundry, 47 tests: 31 for `InvoiceNFT` and 16 for `EntityRegistry`. Most are fuzz tests (256 runs each by default). Where a unit test and a fuzz test would check the same thing, they are combined into one fuzz test.

- **`InvoiceNFT`:** minting (owner, URI, data round-trip, forced `PENDING`, sequential ids, duplicates, entity rules, unlink and relink), `move`, `setStatus`, getters, and the disabled transfers and approvals.
- **`EntityRegistry`:** deployment and roles, `link`, `unlink`, relinking, and role management.

Fuzz tests exclude `address(0)` as a caller because no one can send a transaction from it. Fuzzed wallets are also filtered so they do not collide with wallets the test setup already linked.

Beyond line coverage, the suite was checked by mutation: the contracts were deliberately broken (removing each guard, event, stored field and key component, and swapping lookups) and the tests were required to fail each time. Every real mutant was caught.

Environment: Foundry 1.10.0, solc 0.8.38, OpenZeppelin Contracts v5.1.0.

```bash
forge build
forge test
forge fmt --check
```

---

## 10. Differences from the project proposal

- **Compiler and tooling.** The proposal lists Solidity 0.8.34 and the Remix IDE. The code uses `^0.8.38` and is built and tested with Foundry. Update section 5 of the proposal text accordingly.
- **Where invoice data lives.** The proposal places `InvoiceData` and the hash registry in `InvoiceRegistry`. The implementation keeps the data, status and uniqueness in `InvoiceNFT`, with the registry holding lifecycle rules.
- **Uniqueness mechanism.** The proposal describes document-hash uniqueness. The implementation uses an entity-based invoice key, because a document hash does not identify an invoice (section 3.1).
- **Entity layer.** `EntityRegistry` is new. It implements the proposal's address whitelisting and also supports parties with several wallets.
- **Events.** The proposal lists `InvoiceTokenized` and `InvoiceConfirmed`. These belong to the registry; the NFT adds `StatusChanged`.

---

## 11. Open points

1. **Key release.** Decide whether a rejected or cancelled invoice should free its key (needs a `CANCELLED` status and an owner-only release function) or whether keys are permanent.
2. **Authorization by entity or by wallet** in the registry, for wallet rotation during an invoice's life (section 4.6).
3. **Status transitions** are not validated by the NFT. If desired, add a guard such as "never leave a terminal status".
4. **Input validation** (empty invoice number, zero value) is assumed to happen in the `InvoiceRegistry` before `mint`; the NFT does not check them.
5. **Removing `Ownable`'s transfer and renounce functions** by using an `immutable registry` address instead.
6. **Shared errors and events.** When the `InvoiceRegistry` and pool contracts are written, move any error or event they share with the NFT (for example `UnverifiedParty` or `NoSuchInvoice`) into `InvoiceTypes.sol`.
