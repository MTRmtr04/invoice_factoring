// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC721} from "@openzeppelin/contracts/interfaces/IERC721.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Invoice, Status, getKey} from "./InvoiceTypes.sol";


contract InvoiceNFT is ERC721URIStorage, Ownable {
    // id 0 reserved for non existent invoices.
    uint256 private _nextTokenId = 1;

    // Maps invoice hash to token id to guarantee invoice uniqueness.
    mapping(bytes32 => uint256) private keys;

    mapping(uint256 => Invoice) private invoices;

    error ApprovalsDisabled();

    error UserTransferDisabled();

    error DuplicateInvoice(bytes32 key, uint256 existingTokenId);

    error NoSuchInvoice(bytes32 key);

    event StatusChanged(uint256 indexed tokenId, Status oldStatus, Status newStatus);

    constructor() ERC721("Invoice NFT", "INV") Ownable(msg.sender) {}

    // We are assuming that the Invoice registry already checks if the invoice is valid.
    function mint(Invoice calldata invoice, string calldata uri) external onlyOwner returns (uint256 tokenId) {
        bytes32 key = getKey(invoice.seller, invoice.buyer, invoice.invoiceNumber);
        uint256 id = keys[key];
        if (id != 0) revert DuplicateInvoice(key, id);

        tokenId = _nextTokenId++;
        keys[key] = tokenId;
        invoices[tokenId] = invoice;
        invoices[tokenId].status = Status.PENDING;
        _mint(msg.sender, tokenId);
        _setTokenURI(tokenId, uri);
    }

    // Registry-only move; auth = address(0) skips the approval check
    function move(address from, address to, uint256 tokenId) external onlyOwner {
        if (to == address(0)) revert ERC721InvalidReceiver(address(0));

        address current = _ownerOf(tokenId);
        if (current == address(0)) revert ERC721NonexistentToken(tokenId);
        if (current != from) revert ERC721IncorrectOwner(from, tokenId, current);

        _update(to, tokenId, address(0));
    }

    // This function blocks public transfers (transferFrom/safeTransferFrom) by checking if auth is non-zero and reverting
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        if (auth != address(0)) revert UserTransferDisabled();
        return super._update(to, tokenId, auth);
    }

    function setStatus(uint256 tokenId, Status status) external onlyOwner {
        _requireOwned(tokenId);
        emit StatusChanged(tokenId, invoices[tokenId].status, status);
        invoices[tokenId].status = status;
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

    function approve(address, uint256) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }

    function setApprovalForAll(address, bool) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }
}
