// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { ZeroAddress, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, OWNER_ENTITY } from "./InvoiceTypes.sol";
import { EnumerableSet } from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

// bytes32(0) means "no entity" (unlinked wallet). OWNER_ENTITY (~bytes32(0)) is reserved for the platform.
contract EntityRegistry is IEntityRegistry, AccessControl {
    using EnumerableSet for EnumerableSet.AddressSet;

    // Access-control role of the people or services that manage this registry.
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    mapping(address => bytes32) public entityOf;

    mapping(bytes32 => EnumerableSet.AddressSet) private addresses;

    // entity id => party role => granted
    mapping(bytes32 => mapping(bytes32 => bool)) private _entityRoles;

    error EmptyEntity();
    error ReservedEntity();
    error AlreadyLinked(address wallet, bytes32 currentEntity);
    error NotLinked(address wallet);
    error UnknownRole(bytes32 role);
    error UnverifiedParty(address wallet);
    error SameEntity(address w1, address w2);
    error MissingRole(bytes32 role, address wallet);
    error CannotUnlinkLastAddress();
    error UnknownEntity(bytes32 entityId);

    event WalletLinked(address indexed wallet, bytes32 indexed entityId);
    event WalletUnlinked(address indexed wallet, bytes32 indexed entityId);
    event EntityRoleGranted(bytes32 indexed entityId, bytes32 indexed role);
    event EntityRoleRevoked(bytes32 indexed entityId, bytes32 indexed role);

    modifier requireKnownRole(bytes32 role) {
        if (role != SELLER_ROLE && role != BUYER_ROLE && role != FINANCIER_ROLE) revert UnknownRole(role);
        _;
    }

    modifier nonEmptyEntity(bytes32 entity) {
        if (entity == bytes32(0)) revert EmptyEntity();
        _;
    }

    /// @dev OWNER_ENTITY is the platform. It may be linked to wallets (the InvoiceRegistry itself) but must never
    ///      hold a party role, so the platform can never act as seller, buyer or financier.
    modifier notOwnerEntity(bytes32 entity) {
        if (entity == OWNER_ENTITY) revert ReservedEntity();
        _;
    }

    modifier nonZeroAddress(address wallet) {
        if (wallet == address(0)) revert ZeroAddress();
        _;
    }

    constructor() {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(OPERATOR_ROLE, msg.sender);
    }

    function link(address wallet, bytes32 entityId) external onlyRole(OPERATOR_ROLE) nonZeroAddress(wallet) nonEmptyEntity(entityId) {
        bytes32 current = entityOf[wallet];
        if (current != bytes32(0)) revert AlreadyLinked(wallet, current);

        entityOf[wallet] = entityId;
        addresses[entityId].add(wallet);
        emit WalletLinked(wallet, entityId);
    }

    function unlink(address wallet) external onlyRole(OPERATOR_ROLE) {
        bytes32 current = entityOf[wallet];
        if (current == bytes32(0)) revert NotLinked(wallet);
        if (addresses[current].length() == 1) revert CannotUnlinkLastAddress();

        delete entityOf[wallet];
        addresses[current].remove(wallet);
        emit WalletUnlinked(wallet, current);
    }

    function grantEntityRole(bytes32 entityId, bytes32 role) external onlyRole(OPERATOR_ROLE) nonEmptyEntity(entityId) notOwnerEntity(entityId) requireKnownRole(role) {
        if (!_entityRoles[entityId][role]) {
            _entityRoles[entityId][role] = true;
            emit EntityRoleGranted(entityId, role);
        }
    }

    function revokeEntityRole(bytes32 entityId, bytes32 role) external onlyRole(OPERATOR_ROLE) nonEmptyEntity(entityId) notOwnerEntity(entityId) requireKnownRole(role) {
        if (_entityRoles[entityId][role]) {
            _entityRoles[entityId][role] = false;
            emit EntityRoleRevoked(entityId, role);
        }
    }

    function entityHasRole(bytes32 entityId, bytes32 role) public view returns (bool) {
        return _entityRoles[entityId][role];
    }

    function checkEntityRole(address wallet, bytes32 role) external view {
        bytes32 entityId = entityOf[wallet];
        if (!(entityId != bytes32(0) && entityHasRole(entityId, role))) revert MissingRole(role, wallet);
    }

    // Reverts if the address does not belong to any entity.
    function checkAddress(address wallet) external view override {
        bytes32 current = entityOf[wallet];
        if (current == bytes32(0)) revert UnverifiedParty(wallet);
    }

    // Reverts if the wallets are registered to the same entity.
    function checkSame(address w1, address w2) external view override {
        bytes32 e1 = entityOf[w1];
        bytes32 e2 = entityOf[w2];
        if (e1 != bytes32(0) && e2 != bytes32(0) && e1 == e2) revert SameEntity(w1, w2);
    }

    /// @notice One of the wallets of the entity. NOTE: which wallet is returned can change after `unlink`
    ///         (EnumerableSet swaps the last element into the removed slot); use `getAddresses` for the full list.
    function getAddress(bytes32 entityId) external view nonEmptyEntity(entityId) returns (address) {
        if (addresses[entityId].length() == 0) revert UnknownEntity(entityId);
        return addresses[entityId].at(0);
    }

    function getAddresses(bytes32 entityId) external view nonEmptyEntity(entityId) returns (address[] memory) {
        return addresses[entityId].values();
    }
}
