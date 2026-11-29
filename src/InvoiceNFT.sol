// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { Invoice, Status, getKey, OWNER_ENTITY } from "./InvoiceTypes.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { NonTransferable } from "./NonTransferable.sol";

contract InvoiceNFT is NonTransferable, AccessControl {
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");
    bytes32 public constant UPDATER_ROLE = keccak256("UPDATER_ROLE");

    mapping(bytes32 => uint256) private keys;
    mapping(uint256 => Invoice) private invoices;

    error DuplicateInvoice(bytes32 key, uint256 existingTokenId);
    error NoSuchInvoice(bytes32 key);

    event StatusChanged(uint256 indexed tokenId, Status oldStatus, Status newStatus);

    constructor(IEntityRegistry entities_) NonTransferable(entities_, "Invoice NFT", "INV") {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MINTER_ROLE, msg.sender);
        _grantRole(UPDATER_ROLE, msg.sender);
    }

    function mint(address seller, address buyer, uint64 dueDate, uint96 value, string calldata invoiceNumber, string calldata uri) external onlyRole(MINTER_ROLE) returns (uint256 tokenId) {
        entities.checkAddress(seller);
        entities.checkAddress(buyer);
        entities.checkSame(seller, buyer);

        bytes32 sEntity = entities.entityOf(seller);
        bytes32 bEntity = entities.entityOf(buyer);

        bytes32 key = getKey(sEntity, bEntity, invoiceNumber);
        uint256 id = keys[key];
        if (id != 0) revert DuplicateInvoice(key, id);

        tokenId = _nextTokenId++;
        keys[key] = tokenId;
        invoices[tokenId] = Invoice(sEntity, bEntity, dueDate, value, Status.PENDING, invoiceNumber);

        // Minted to the platform entity
        _entityOwners[tokenId] = OWNER_ENTITY;
        _mint(msg.sender, tokenId);
        _setTokenURI(tokenId, uri);
    }

    function move(bytes32 from, bytes32 to, uint256 tokenId) external onlyRole(UPDATER_ROLE) {
        _move(from, to, tokenId);
    }

    function setStatus(uint256 tokenId, Status status) external onlyRole(UPDATER_ROLE) {
        _requireOwned(tokenId);
        emit StatusChanged(tokenId, invoices[tokenId].status, status);
        invoices[tokenId].status = status;
    }

    function getStatus(uint256 tokenId) external view returns (Status) {
        _requireOwned(tokenId);
        return invoices[tokenId].status;
    }

    function getDataById(uint256 tokenId) external view returns (Invoice memory) {
        _requireOwned(tokenId);
        return invoices[tokenId];
    }

    function getDataByKey(bytes32 key) external view returns (Invoice memory) {
        return invoices[tokenIdByKey(key)];
    }

    /// @notice Token id of the invoice with this uniqueness key. Reverts if there is none.
    function tokenIdByKey(bytes32 key) public view returns (uint256 tokenId) {
        tokenId = keys[key];
        if (tokenId == 0) revert NoSuchInvoice(key);
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC721URIStorage, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}
