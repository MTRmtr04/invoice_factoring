// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { IERC721 } from "@openzeppelin/contracts/interfaces/IERC721.sol";
import { Invoice, Status, getKey, ZeroAddress } from "./InvoiceTypes.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";

abstract contract NonTransferable is ERC721URIStorage {
    // id 0 reserved for non existent tokens.
    uint256 internal _nextTokenId = 1;

    // Source of truth for which legal entity a wallet belongs to. Fixed at deployment.
    IEntityRegistry public immutable entities;

    error ApprovalsDisabled();

    error UserTransferDisabled();

    constructor(IEntityRegistry entities_, string memory name, string memory symbol) ERC721(name, symbol) {
        if (address(entities_) == address(0)) revert ZeroAddress();
        entities = entities_;
    }

    // This function blocks public transfers (transferFrom/safeTransferFrom) by checking if auth is non-zero and reverting
    function _update(address to, uint256 tokenId, address auth) virtual internal override returns (address) {
        if (auth != address(0)) revert UserTransferDisabled();
        return super._update(to, tokenId, auth);
    }

    // Registry-only move; auth = address(0) skips the approval check
    function move(address from, address to, uint256 tokenId) virtual public {
        if (to == address(0)) revert ERC721InvalidReceiver(address(0));

        address current = _ownerOf(tokenId);
        if (current == address(0)) revert ERC721NonexistentToken(tokenId);
        if (current != from) revert ERC721IncorrectOwner(from, tokenId, current);

        _update(to, tokenId, address(0));
    }

    function approve(address, uint256) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }

    function setApprovalForAll(address, bool) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }
}
