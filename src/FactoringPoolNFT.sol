// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Invoice, Status, getKey, ZeroAddress, WrongStatus, Pool } from "./InvoiceTypes.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { NonTransferable } from "./NonTransferable.sol";
import { InvoiceNFT } from "./InvoiceNFT.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

contract FactoringPoolNFT is NonTransferable, Ownable {
    InvoiceNFT public immutable invoices;
    uint32 public immutable MAX_NUM_INVOICES = 5;

    mapping(uint256 => Pool) private pools;

    error InvoiceNotConfirmed(uint256 invoiceId);
    error TooManyInvoices(uint256 num);

    constructor(IEntityRegistry entities_, InvoiceNFT invoices_, uint32 MAX_NUM_INVOICES_) NonTransferable(entities_, "Factoring Pool NFT", "FCP") Ownable(msg.sender) {
        invoices = invoices_;
        MAX_NUM_INVOICES = MAX_NUM_INVOICES_;
    }

    function spinUp(bytes32 fEntity, uint256[] calldata invoiceIds) public onlyOwner returns (uint256 poolId) {
        uint256 numI = invoiceIds.length;
        if (numI > MAX_NUM_INVOICES) revert TooManyInvoices(numI);

        poolId = _nextTokenId++;

        for (uint256 i = 0; i < numI; i++) {
            uint256 invoiceId = invoiceIds[i];
            Status status = invoices.getStatus(invoiceId);
            if (status != Status.CONFIRMED) revert WrongStatus(invoiceId, Status.CONFIRMED, status);

            invoices.setStatus(invoiceId, Status.POOLED);
        }

        pools[poolId] = Pool(fEntity, invoiceIds);

        // Minted to platform/registry entity (bytes32(0)) until funded
        _entityOwners[poolId] = bytes32(0);
        _entityBalances[bytes32(0)] += 1;
        _mint(msg.sender, poolId);
    }

    function move(bytes32 from, bytes32 to, uint256 tokenId) public virtual override onlyOwner {
        super.move(from, to, tokenId);
    }

    function getPool(uint256 poolId) public view returns (Pool memory) {
        _requireOwned(poolId);
        return pools[poolId];
    }
}
