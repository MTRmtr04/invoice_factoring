// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC721} from "@openzeppelin/contracts/interfaces/IERC721.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract InvoiceNFT is ERC721URIStorage, Ownable {
    uint256 private _nextTokenId = 1;

    error ApprovalsDisabled();

    error UserTransferDisabled();

    constructor() ERC721("Invoice NFT", "INV") Ownable(msg.sender) {}

    function mint(string calldata uri) external onlyOwner returns (uint256 tokenId) {
        tokenId = _nextTokenId++;
        _mint(msg.sender, tokenId);
        _setTokenURI(tokenId, uri);
    }

    // Registry-only move; auth = address(0) skips the approval check
    function move(address from, address to, uint256 tokenId) external onlyOwner {
        address current = _ownerOf(tokenId);
        if (current != from) revert ERC721IncorrectOwner(from, tokenId, current);
        _update(to, tokenId, address(0));
    }

    // This function blocks public transfers (transferFrom/safeTransferFrom) by checking if auth is non-zero and reverting
    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        if (auth != address(0)) revert UserTransferDisabled();
        return super._update(to, tokenId, auth);
    }

    function approve(address, uint256) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }

    function setApprovalForAll(address, bool) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }
}
