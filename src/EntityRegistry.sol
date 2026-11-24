// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { ZeroAddress } from "./InvoiceTypes.sol";

/// @title EntityRegistry
/// @notice Maps verified wallets to the legal entity that controls them.
/// @dev Many wallets can belong to one entity, but a wallet belongs to at most one entity at a time.
///      Entity ids are opaque 32-byte values generated off-chain. They should be random per company, not
///      a hash of a public registration number, so wallet ownership cannot be reverse-engineered.
///      The operator is trusted: it decides which wallets are the same entity.
contract EntityRegistry is IEntityRegistry, AccessControl {
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    /// @inheritdoc IEntityRegistry
    mapping(address => bytes32) public entityOf;

    error EmptyEntity();

    error AlreadyLinked(address wallet, bytes32 currentEntity);

    error NotLinked(address wallet);

    error UnverifiedParty(address wallet);
    
    error SameEntity(address w1, address w2);

    event WalletLinked(address indexed wallet, bytes32 indexed entityId);

    event WalletUnlinked(address indexed wallet, bytes32 indexed entityId);

    constructor() {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
    }

    /// @notice Verifies `wallet` as belonging to `entityId`.
    /// @dev A wallet must be unlinked before it can be linked to a different entity.
    function link(address wallet, bytes32 entityId) external onlyRole(OPERATOR_ROLE) {
        if (wallet == address(0)) revert ZeroAddress();
        if (entityId == bytes32(0)) revert EmptyEntity();

        bytes32 current = entityOf[wallet];
        if (current != bytes32(0)) revert AlreadyLinked(wallet, current);

        entityOf[wallet] = entityId;
        emit WalletLinked(wallet, entityId);
    }

    /// @notice Removes a wallet's verification. Invoices that already exist are unaffected.
    function unlink(address wallet) external onlyRole(OPERATOR_ROLE) {
        bytes32 current = entityOf[wallet];
        if (current == bytes32(0)) revert NotLinked(wallet);

        delete entityOf[wallet];
        emit WalletUnlinked(wallet, current);
    }

    // Reverts if the wallet is not registered to an entity.
    function checkAddress(address wallet) external view override {
        bytes32 current = entityOf[wallet];
        if (current == bytes32(0)) revert UnverifiedParty(wallet);
    }

    // Reverts if the wallets are registered to the same entity.
    function checkSame(address w1, address w2) external view override{
        bytes32 e1 = entityOf[w1];
        bytes32 e2 = entityOf[w2];
        if (e1 != bytes32(0) && e2 != bytes32(0) && e1 == e2) revert SameEntity(w1, w2);
    }
}
