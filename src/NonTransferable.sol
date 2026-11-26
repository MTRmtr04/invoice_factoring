// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { IERC721 } from "@openzeppelin/contracts/interfaces/IERC721.sol";
import { Invoice, Status, getKey, ZeroAddress } from "./InvoiceTypes.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";

abstract contract NonTransferable is ERC721URIStorage {
    uint256 internal _nextTokenId = 1;

    IEntityRegistry public immutable entities;

    // bytes32(0) represents the platform / registry contract
    mapping(uint256 => bytes32) internal _entityOwners;
    mapping(bytes32 => uint256) internal _entityBalances;

    error ApprovalsDisabled();
    error UserTransferDisabled();
    error IncorrectEntityOwner(bytes32 expected, bytes32 actual);

    constructor(IEntityRegistry entities_, string memory name, string memory symbol) ERC721(name, symbol) {
        if (address(entities_) == address(0)) revert ZeroAddress();
        entities = entities_;
    }

    function entityOwnerOf(uint256 tokenId) public view returns (bytes32) {
        _requireOwned(tokenId);
        return _entityOwners[tokenId];
    }

    function _update(address to, uint256 tokenId, address auth) internal virtual override returns (address) {
        if (auth != address(0)) revert UserTransferDisabled();
        return super._update(to, tokenId, auth);
    }

    function move(bytes32 from, bytes32 to, uint256 tokenId) public virtual {
        _requireOwned(tokenId);

        bytes32 current = _entityOwners[tokenId];
        if (current != from) revert IncorrectEntityOwner(from, current);

        _entityOwners[tokenId] = to;
        _entityBalances[from] -= 1;
        _entityBalances[to] += 1;
    }

    function approve(address, uint256) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }

    function setApprovalForAll(address, bool) public pure override(ERC721, IERC721) {
        revert ApprovalsDisabled();
    }
}
