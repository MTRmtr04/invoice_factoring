# Blockchain-Based Invoice Factoring on Ethereum

Nov 9, 2026 · @TR

## Executive summary

We propose building the factoring platform on Ethereum, with each invoice represented as a token and its financing and settlement executed by Solidity smart contracts. The key gain is on the funding side: instead of a single financier, invoices can be funded by a decentralised pool of investors who hold shares in a diversified portfolio of invoices. The blockchain layer also gives all parties one shared, tamper-proof record of each invoice, which removes double financing and shortens settlement.

## What factoring is

Factoring lets a seller turn unpaid invoices into immediate cash. The seller assigns the invoice to a financier, who pays most of its value upfront and collects the full amount from the buyer at maturity. The financier's return is the difference, the discount.

| Party | Role | Gets |
| --- | --- | --- |
| Seller (supplier) | Delivers goods or services, issues the invoice and assigns it to the financier | Cash today instead of at the due date, net of the discount |
| Buyer (debtor) | Confirms the invoice is valid and pays its full amount at maturity | Keeps its normal payment terms |
| Financier | Advances the funds and bears the credit risk on the buyer | The discount as return on the capital advanced |

The usual flow:

1. The seller delivers and issues the invoice to the buyer.
2. The buyer confirms the invoice (approved amount and due date).
3. The seller assigns the invoice to the financier and receives the advance.
4. At maturity, the buyer pays the full amount to the financier.

Today these steps rely on documents, emails and bank transfers reconciled by hand. That makes verification slow, settlement late, and the same invoice can be financed twice by different financiers.

## Implementation on Ethereum

Each invoice becomes a non-fungible token, and a small set of Solidity contracts moves it through its life: issued, confirmed, financed, paid, settled or defaulted. Payments are made in a euro or dollar stablecoin, so funds and invoice ownership move together in the same transaction.

&#91;embedded content: invoice financing flow · 7 steps\]

Shaded boxes are smart contracts. Steps 4 and 5 happen in a single transaction: the token moves to the pool and the advance moves to the seller.

| Contract | Standard | Purpose |
| --- | --- | --- |
| InvoiceToken | ERC-721 | One token per invoice: amount, currency, due date, seller, buyer, and a hash of the invoice document. A registry of hashes blocks the same invoice from being tokenised twice. |
| InvoiceRegistry | Custom | Holds each invoice's state and enforces valid transitions (e.g. only a confirmed invoice can be financed). |
| FactoringPool | ERC-4626 | Vault where investors deposit stablecoins and receive shares; buys eligible invoice tokens and receives repayments. |
| AccessControl | OpenZeppelin | Roles and a KYC allow-list for sellers, buyers, investors and the operator. |
| PaymentOracle | Custom | Lets an authorised party confirm a buyer payment made by bank transfer, when the buyer does not pay on-chain. |

Design choices:

- **Confidentiality:** invoice documents stay off-chain (private storage or IPFS, encrypted); only their hash and the financial fields go on-chain.
- **Buyer confirmation:** the buyer confirms with an on-chain transaction or an EIP-712 signature, which turns the invoice into a verifiable, approved receivable.
- **Network:** contracts are written for the EVM and deployed on an Ethereum layer 2 (e.g. Arbitrum, Base or Optimism) to keep transaction costs low, with Ethereum mainnet as the settlement layer.
- **Tooling:** Solidity with OpenZeppelin libraries, Foundry or Hardhat for testing, and an independent audit before any production use.

## Decentralised financing

The financier no longer has to be one bank: any approved investor (a fund, a treasury, a DAO or a qualified individual) can fund invoices by holding shares in a pool. Each share is a claim on a diversified portfolio of invoices rather than on a single buyer.

- **Deposits:** investors deposit stablecoins into the FactoringPool and receive ERC-4626 shares.
- **Eligibility rules in code:** the pool buys only confirmed invoices that meet its rules: approved buyers, maximum tenor, and concentration limits per buyer and per seller.
- **Return:** repayments at face value flow back into the pool, so the discount accrues to the share price. Investors redeem shares for stablecoins, subject to available liquidity.
- **Risk tranches:** a pool can issue senior shares (paid first) and junior shares (first loss, higher yield). The junior tranche can be held by the originator to align incentives.
- **Several pools:** separate pools can follow different risk profiles, for example by buyer rating, sector or currency.
- **Defaults:** an invoice unpaid after a grace period is marked defaulted and written down in the share price. Recovery is handled off-chain by a servicer, and any amount recovered is paid back into the pool.

Opening the pool to outside investors is a regulated activity in most jurisdictions (securities rules, MiCA, AML/KYC), so investor access should start restricted to allow-listed, qualified investors.

## Benefits and risks

**Benefits**

- **One shared record:** seller, buyer and financiers see the same invoice state, with no reconciliation between systems.
- **No double financing:** an invoice hash can be tokenised only once, and token ownership shows who holds the receivable.
- **Faster settlement:** advances and repayments settle in minutes, at any hour, instead of over bank cycles.
- **Wider funding base:** sellers reach many investors through the pool, and investors reach a diversified asset class.
- **Rules enforced by code:** eligibility, concentration limits and waterfall payments run automatically and can be audited by anyone with access.

**Risks**

- **Legal enforceability:** an on-chain transfer must also be a valid assignment of the receivable under the applicable law, including notice to the buyer.
- **Off-chain payments:** when buyers pay by bank transfer, the platform depends on a trusted oracle to confirm payment.
- **Smart contract risk:** bugs can lock or lose funds, which requires audits, limits on pool size at launch and an upgrade or pause mechanism.
- **Regulation:** investor access, stablecoin use and KYC/AML fall under financial regulation that must be reviewed per jurisdiction.
- **Confidentiality:** commercial data must be kept off-chain; even amounts and counterparties on a public chain may need to be pseudonymised.

## Next steps

We suggest a phased rollout, each phase gated on the previous one:

1. **Proof of concept:** InvoiceToken, InvoiceRegistry and a single FactoringPool on an Ethereum testnet (Sepolia), run end to end with test sellers, buyers and investors.
2. **Legal and compliance review:** opinion on the assignment of receivables via token transfer, investor eligibility and KYC/AML requirements.
3. **Audit and pilot:** independent smart contract audit, then a capped pilot on a layer 2 with a small group of known sellers, buyers and investors.
4. **Scale:** additional pools and risk tranches, integration with bank payment confirmation, and wider access for qualified external investors.
