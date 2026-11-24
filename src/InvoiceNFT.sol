// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { IERC721 } from "@openzeppelin/contracts/interfaces/IERC721.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { Invoice, Status, getKey, ZeroAddress } from "./InvoiceTypes.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { NonTransferable } from "./NonTransferable.sol";
import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";


contract InvoiceNFT is NonTransferable, AccessControl {

    bytes32 public constant MINTER_ROLE  = keccak256("MINTER_ROLE");

    bytes32 public constant UPDATER_ROLE = keccak256("UPDATER_ROLE");

    // Maps invoice key (seller entity, buyer entity, invoice number) to token id to guarantee invoice uniqueness.
    mapping(bytes32 => uint256) private keys;

    mapping(uint256 => Invoice) private invoices;

    error DuplicateInvoice(bytes32 key, uint256 existingTokenId);

    error NoSuchInvoice(bytes32 key);

    event StatusChanged(uint256 indexed tokenId, Status oldStatus, Status newStatus);

    constructor(IEntityRegistry entities_) NonTransferable(entities_, "Invoice NFT", "INV") {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);   // the registry, as deployer
        _grantRole(MINTER_ROLE, msg.sender);
        _grantRole(UPDATER_ROLE, msg.sender);
    }

    // We are assuming that the Invoice registry already checks if the invoice is valid.
    function mint(Invoice calldata invoice, string calldata uri) external onlyRole(MINTER_ROLE) returns (uint256 tokenId) {
        entities.checkAddress(invoice.seller);
        entities.checkAddress(invoice.buyer);
        entities.checkSame(invoice.seller, invoice.buyer);

        bytes32 key = getKey(entities.entityOf(invoice.seller), entities.entityOf(invoice.seller), invoice.invoiceNumber);
        uint256 id = keys[key];
        if (id != 0) revert DuplicateInvoice(key, id);

        tokenId = _nextTokenId++;
        keys[key] = tokenId;
        invoices[tokenId] = invoice;
        invoices[tokenId].status = Status.PENDING;
        _mint(msg.sender, tokenId);
        _setTokenURI(tokenId, uri);
    }

    function move(address from, address to, uint256 tokenId) virtual public override onlyRole(UPDATER_ROLE) { super.move(from, to, tokenId); }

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
        uint256 tokenId = keys[key];
        if (tokenId == 0) revert NoSuchInvoice(key);
        return invoices[tokenId];
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC721URIStorage, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}
