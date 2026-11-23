// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;


enum Status { PENDING, REJECTED, CONFIRMED, POOLED, FUNDED, SETTLED, DEFAULTED }

struct Invoice {
    address seller;
    uint64 dueDate;
    Status status;
    address buyer;
    uint96 value;
    string invoiceNumber;
}

function getKey(address seller, address buyer, string memory invoiceNumber) pure returns (bytes32) {
    return keccak256(abi.encode(seller, buyer, invoiceNumber));
}