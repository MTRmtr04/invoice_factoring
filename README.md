# Blockchain-Based Invoice Factoring

**Author:** Max Ribeiro  
**Student No.:** 21415533  
**Course:** CSIT5760 Blockchain and Smart Contracts  
**Network:** Ethereum Sepolia Testnet (Chain ID: 11155111)  

---

## Project Summary
This project implements an on-chain invoice factoring platform in Solidity, built and tested with Foundry. Invoices are tokenised as non-transferable ERC-721 tokens (`InvoiceNFT`) whose ownership is tracked per legal entity via `EntityRegistry`. A uniqueness key built from the seller entity, buyer entity, and invoice number prevents double-financing. Financiers can group up to five confirmed invoices into a pool NFT (`FactoringPoolNFT`) and fund them atomically through `InvoiceRegistry` (receiving a 90% advance to the seller, with a 10% discount and 1% platform commission on that discount, i.e., 0.1% of the invoice value). Settlement automatically splits buyer payments between the financier and the platform commission, while overdue invoices can be marked as defaulted permissionlessly.

---

## Software Prerequisites
To compile, test, deploy, and interact with this project, ensure you have the following installed:
* **Foundry** (`forge` v1.10.0 or later) — installation instructions available on the official Foundry webpage.
* **Git**
* **Python 3.x** with the following modules for running post-deployment interaction scripts:
  ```bash
  pip install web3 python-dotenv
  ```

---

## Installation Instructions
1. Clone the repository and navigate to the project directory:
   ```bash
   git clone https://github.com/MTRmtr04/invoice_factoring.git
   cd invoice_factoring
   ```
2. Install Solidity dependencies (`forge-std` and `openzeppelin-contracts`):
   ```bash
   forge install
   ```
3. Install Python dependencies for interaction scripts:
   ```bash
   pip install web3 python-dotenv
   ```

---

## Compilation Instructions
To compile all smart contracts, only one command is necessary:
```bash
forge build
```

---

## Test Instructions and Commands
The test suite includes unit tests, integration tests, fuzz tests (256 runs), and invariant tests (64 runs, depth 60) covering all contract functionalities.

* Run the full test suite with verbose output:
  ```bash
  forge test -vvv
  ```
* Run the test suite and generate code coverage metrics:
  ```bash
  forge coverage --no-match-coverage "^(test|script)/"
  ```

---

## Deployment Instructions

### Local Deployment using Anvil
1. Create a `.env.anvil` file in the project root with the following variables:
   ```env
   PRIVATE_KEY=<ANVIL KEY WALLET>
   SEPOLIA_RPC_URL=[http://127.0.0.1:8545](http://127.0.0.1:8545)
   PAYMENT_TOKEN=<PAYMENT ADDRESS>
   ```
2. Start Anvil and run the deployment scripts:
   ```bash
   anvil
   # In a separate terminal:
   set -a && source .env.anvil && set +a
   forge script script/DeployMockToken.s.sol:DeployMockToken --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast -vvvv
   # Copy the deployment address and paste it into the .env.anvil PAYMENT_TOKEN variable.
   set -a && source .env.anvil && set +a
   forge script script/Deploy.s.sol --target-contract DeployScript --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast -vvvv
   ```

### Sepolia Testnet Deployment
1. Create a `.env` file in the project root with the following variables:
   ```env
   PRIVATE_KEY=<WALLET KEY METAMASK OR PRIVATE>
   SEPOLIA_RPC_URL=<SEPOLIA RPC TESTNET URL>
   ETHERSCAN_API_KEY=<ETHERSCAN API KEY>
   PAYMENT_TOKEN=<EURC ADDRESS SEPOLIA TOKEN>
   ```
2. Execute the deployment and automated Etherscan verification command:
   ```bash
   set -a && source .env && set +a
   forge script script/Deploy.s.sol:DeployScript --rpc-url sepolia --broadcast --verify -vvvv
   ```

---

## Deployed Contract Addresses & Verified Etherscan URLs

* **EntityRegistry**
  * **Address:** `0x598F9E12488D4BA328201169C74c98c0aC11Be1d`
  * **Deployment Tx Hash:** `0xe07bdd7430d5348715b75c6307d61040c64f8342a11ae9a26d2fb08ee1186572`
  * **Verified URL:** [https://sepolia.etherscan.io/address/0x598F9E12488D4BA328201169C74c98c0aC11Be1d#code](https://sepolia.etherscan.io/address/0x598F9E12488D4BA328201169C74c98c0aC11Be1d#code)

* **InvoiceNFT**
  * **Address:** `0x5958237128b58646071C2C901345D4B381FE0751`
  * **Deployment Tx Hash:** `0x13d0920644d987c96d3de87a028b282eb977bfcf1c4fcc4f98f60393b95d4e2d`
  * **Verified URL:** [https://sepolia.etherscan.io/address/0x5958237128b58646071C2C901345D4B381FE0751#code](https://sepolia.etherscan.io/address/0x5958237128b58646071C2C901345D4B381FE0751#code)

* **FactoringPoolNFT**
  * **Address:** `0x6F878cD93cd2ccfD02038d363776342F31e81093`
  * **Deployment Tx Hash:** `0x8fd73badf2e17340feb052308527f14222f3ae765737ad1ae3d98ba437497b90`
  * **Verified URL:** [https://sepolia.etherscan.io/address/0x6F878cD93cd2ccfD02038d363776342F31e81093#code](https://sepolia.etherscan.io/address/0x6F878cD93cd2ccfD02038d363776342F31e81093#code)

* **InvoiceRegistry**
  * **Address:** `0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC`
  * **Deployment Tx Hash:** `0xc58001abeab16e00cdfa9657f4ac5f06dd5f5cb7acae03cf127178c063e75d76`
  * **Verified URL:** [https://sepolia.etherscan.io/address/0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC#code](https://sepolia.etherscan.io/address/0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC#code)

* **Payment Token (EURC, existing Sepolia ERC-20 token)**
  * **Address:** `0x08210F9170F89Ab7658F0B5E3fF39b0E03C594D4`

---

## External Libraries and Exact Versions
* **Solidity Compiler:** `pragma ^0.8.38` (No optimiser enabled, EVM target: Osaka)
* **Foundry (`forge`):** `v1.10.0`
* **forge-std:** `v1.17.0` (`Test`, `StdInvariant`, `Script`)
* **OpenZeppelin Contracts:** `v5.7.0` (`ERC721URIStorage`, `AccessControl`, `Ownable`, `ReentrancyGuard`, `SafeERC20`, `EnumerableSet`)

---

## Role and Account Assumptions
* **Platform Operator / Admin (`EntityRegistry`):** The deployer retains `DEFAULT_ADMIN_ROLE` and `OPERATOR_ROLE` on `EntityRegistry` (as well as `DEFAULT_ADMIN_ROLE` on `InvoiceNFT`). The operator is trusted to perform off-chain KYC/AML verification, link/unlink wallets to legal-entity identifiers (`bytes32`), and grant or revoke business roles (`SELLER_ROLE`, `BUYER_ROLE`, `FINANCIER_ROLE`).
* **Entity-Based RBAC:** Business roles and NFT ownership attach to legal-entity IDs rather than individual wallet addresses. Any wallet linked to an entity can act on its behalf, allowing wallet rotation without moving funds or changing ownership.
* **Platform Owner (`InvoiceRegistry`):** Holds `OWNER_ROLE` to withdraw accumulated platform commissions stored under the reserved `OWNER_ENTITY`. Ownership can only be transferred via `transferOwnership`.
* **Contract Wiring:** During deployment, `InvoiceRegistry` is linked to `OWNER_ENTITY`, granted `MINTER_ROLE` and `UPDATER_ROLE` on `InvoiceNFT`, and given ownership (`Ownable`) of `FactoringPoolNFT`. `FactoringPoolNFT` holds `UPDATER_ROLE` on `InvoiceNFT`, while the deployer's temporary minter and updater roles are revoked.

---

## Instructions for Interacting with the Contract
Interactions can be executed using the provided Python script (`web3.py`), Forge scripts, or Etherscan's "Write Contract" interface:

1. **Setup & Role Assignment (Operator):** Call `EntityRegistry.link(wallet, entityId)` to link participant wallets to unique `bytes32` entity IDs, then call `EntityRegistry.grantEntityRole(entityId, role)` for `SELLER_ROLE`, `BUYER_ROLE`, and `FINANCIER_ROLE`.
2. **Funding the Internal Ledger (Financier & Buyer):** First, call `approve(InvoiceRegistry, amount)` directly on the ERC-20 payment token contract (`0x08210F9170F89Ab7658F0B5E3fF39b0E03C594D4`) to grant spending allowance. Once approved, call `InvoiceRegistry.deposit(amount)` to transfer the tokens into the platform and credit the entity's internal `claimable` balance.
3. **Invoice Tokenisation (Seller):** Call `InvoiceRegistry.tokeniseInvoice(buyerAddress, value, dueDate, invoiceNumber, uri)` to mint a `PENDING` invoice NFT.
4. **Confirmation or Rejection (Buyer):** Call `InvoiceRegistry.confirmInvoice(invoiceId)` (moves status to `CONFIRMED` and entity ownership to the seller) or `InvoiceRegistry.rejectInvoice(invoiceId)`.
5. **Pool Creation & Funding (Financier):** Call `InvoiceRegistry.spinUpPool([invoiceIds])` with 1 to 5 confirmed invoice IDs, then call `InvoiceRegistry.fundPool(poolId)`. This transfers 90% of each invoice's value on the internal ledger from the financier to the seller and moves the NFTs to the financier. Unfunded pools can be released via `InvoiceRegistry.cancelPool(poolId)`.
6. **Settlement or Default:** Before or on the due date, the buyer calls `InvoiceRegistry.settleInvoice(invoiceId)` to pay the full invoice value from their internal balance (crediting 99.9% to the financier and 0.1% to `OWNER_ENTITY`). If `block.timestamp > dueDate`, anyone may call `InvoiceRegistry.markDefaulted(invoiceId)`.
7. **Withdrawals:** Any entity (or the platform owner) can withdraw their available ledger balance at any time by calling `InvoiceRegistry.withdraw(amount)`.

## Known Limitations
* **Fixed Financial Parameters:** The 10% financing discount and 1% platform commission on that discount (0.1% of invoice face value) are hardcoded and cannot be negotiated per deal.
* **Single-Financier Pools:** Each factoring pool is owned by a single financier entity; fractional financing and crowdfunding are not supported.
* **No On-Chain Default Recourse:** Settlement is blocked once `block.timestamp` exceeds the due date. Overdue invoices transition to `DEFAULTED` with no automated late-payment window or on-chain recourse mechanism; defaults must be resolved off-chain.
* **Non-Transferable NFTs:** Both `InvoiceNFT` and `FactoringPoolNFT` disable user transfers and approvals (`UserTransferDisabled`, `ApprovalsDisabled`), preventing secondary market trading.
* **On-Chain Metadata Visibility:** While invoice documents are stored off-chain via URI, invoice amounts, due dates, invoice numbers, entity IDs, and wallet addresses in events are publicly visible on-chain.
* **Centralised Operator Trust & One-Step Ownership:** The operator can link arbitrary wallets to entities, and `InvoiceRegistry.transferOwnership` executes in a single step without a two-step acceptance pattern.

---

## Security Considerations
* **Checks-Effects-Interactions & Reentrancy Protection:** All state transitions and internal `claimable` ledger updates are performed before external calls. Functions handling token movements or state mutations (`deposit`, `withdraw`, `cancelPool`, `fundPool`, `settleInvoice`) are guarded with OpenZeppelin's `ReentrancyGuard` (`nonReentrant`) and `SafeERC20`.
* **Pull-Payment Architecture:** Counterparty payments during funding and settlement update internal ledger balances rather than pushing ERC-20 transfers directly, preventing a malicious or failing recipient from blocking batch pool operations.
* **Bounded Loops:** Pool sizes are strictly capped at `MAX_NUM_INVOICES = 5` to prevent block gas limit exhaustion during batch operations.
* **Access Control & Input Validation:** Strict role modifiers, entity ownership checks, terminal status guards (`REJECTED`, `SETTLED`, `DEFAULTED`), and input checks (zero addresses, zero amounts, past due dates, duplicate invoice keys) are enforced across all entry points.
* **Static Analysis:** Analysed with Slither `0.11.6`. Initial medium reentrancy, event-ordering, and variable-shadowing findings in project contracts were remediated and verified absent in a second Slither pass.

---

## Use of AI
Some portions of the final report and documentation were written with the assistance of AI tools, namely Gemini and Claude. All AI-assisted text was carefully checked afterwards for correctness, and relevance.