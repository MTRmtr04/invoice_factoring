// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Invoice, Status, getKey, ZeroAddress } from "./InvoiceTypes.sol";
import { IEntityRegistry } from "./interfaces/IEntityRegistry.sol";
import { NonTransferable } from "./NonTransferable.sol";
import { InvoiceNFT } from "./InvoiceNFT.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";


contract FactoringPoolNFT is NonTransferable, Ownable {

    struct Pool {
        address financier;
        uint256[] invoiceIds;
    }

    InvoiceNFT public immutable invoices;

    uint32 public constant MAX_NUM_INVOICES = 5;

    // Maps token id to the pool information.
    mapping(uint256 => Pool) private pools;

    error InvoiceNotConfirmed(uint256 invoiceId);
    
    error TooManyInvoices(uint256 num);

    constructor(IEntityRegistry entities_, InvoiceNFT invoices_) NonTransferable(entities_, "Factoring Pool NFT", "FCP") Ownable(msg.sender) {
        invoices = invoices_;
    }

    function spinUp(address financier, uint256[] calldata invoiceIds) public onlyOwner returns (uint256 poolId) {
        entities.checkAddress(financier);
        uint256 numI = invoiceIds.length;
        if (numI > MAX_NUM_INVOICES) revert TooManyInvoices(numI);

        poolId = _nextTokenId++;

        for (uint256 i = 0; i < numI; i++) {
            uint256 invoiceId = invoiceIds[i];
            if (invoices.getStatus(invoiceId) != Status.CONFIRMED) revert InvoiceNotConfirmed(invoiceId);

            invoices.setStatus(invoiceId, Status.POOLED);
        }

        pools[poolId] = Pool(financier, invoiceIds);
        _mint(msg.sender, poolId);
    }

    function move(address from, address to, uint256 tokenId) virtual public override onlyOwner { super.move(from, to, tokenId); }

    function getPool(uint256 poolId) public view returns (Pool memory) {
        _requireOwned(poolId);
        return pools[poolId];
    }
}