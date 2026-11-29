// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Status, ZeroAddress, WrongStatus, Pool, OWNER_ENTITY } from "./InvoiceTypes.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { NonTransferable } from "./NonTransferable.sol";
import { InvoiceNFT } from "./InvoiceNFT.sol";

contract FactoringPoolNFT is NonTransferable, Ownable {
    InvoiceNFT public immutable invoices;
    uint256 public constant MAX_NUM_INVOICES = 5;

    mapping(uint256 => Pool) private pools;

    error TooManyInvoices(uint256 num);
    error NotEnoughInvoices(uint256 num);

    event PoolCreated(uint256 indexed poolId, bytes32 indexed financier, uint256[] invoiceIds);
    event PoolCancelled(uint256 indexed poolId);

    constructor(IEntityRegistry entities_, InvoiceNFT invoices_) NonTransferable(entities_, "Factoring Pool NFT", "FCP") Ownable(msg.sender) {
        if (address(invoices_) == address(0)) revert ZeroAddress();
        invoices = invoices_;
    }

    function spinUp(bytes32 fEntity, uint256[] calldata invoiceIds) public onlyOwner returns (uint256 poolId) {
        uint256 numI = invoiceIds.length;
        if (numI == 0) revert NotEnoughInvoices(numI);
        if (numI > MAX_NUM_INVOICES) revert TooManyInvoices(numI);

        poolId = _nextTokenId++;

        for (uint256 i = 0; i < numI; i++) {
            uint256 invoiceId = invoiceIds[i];
            Status status = invoices.getStatus(invoiceId);
            if (status != Status.CONFIRMED) revert WrongStatus(invoiceId, Status.CONFIRMED, status);

            // A duplicate id in the list fails on its second visit because the status is already POOLED.
            invoices.setStatus(invoiceId, Status.POOLED);
        }

        pools[poolId] = Pool(fEntity, invoiceIds);

        // Minted to the platform entity until funded
        _entityOwners[poolId] = OWNER_ENTITY;
        _mint(msg.sender, poolId);

        emit PoolCreated(poolId, fEntity, invoiceIds);
    }

    /// @notice Destroys a pool that has not been funded yet. The caller (InvoiceRegistry) releases the invoices.
    function cancel(uint256 poolId) external onlyOwner {
        _requireOwned(poolId);
        bytes32 current = _entityOwners[poolId];
        if (current != OWNER_ENTITY) revert IncorrectEntityOwner(OWNER_ENTITY, current);

        delete pools[poolId];
        delete _entityOwners[poolId];
        _burn(poolId);

        emit PoolCancelled(poolId);
    }

    function move(bytes32 from, bytes32 to, uint256 tokenId) external onlyOwner {
        _move(from, to, tokenId);
    }

    function getPool(uint256 poolId) public view returns (Pool memory) {
        _requireOwned(poolId);
        return pools[poolId];
    }
}
