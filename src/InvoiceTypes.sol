// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// forgefmt: disable-next-line
enum Status { PENDING, REJECTED, CONFIRMED, POOLED, FUNDED, SETTLED, DEFAULTED }

struct Invoice {
    address seller;
    uint64 dueDate;
    Status status;
    address buyer;
    uint96 value;
    string invoiceNumber;
}

// Errors used by more than one contract live here. Errors used by a single contract stay in that contract.
error ZeroAddress();

/// @dev Uniqueness key of an invoice. Built from legal entity ids (see EntityRegistry), not wallet addresses,
///      so a party that uses several wallets has a single key.
function getKey(bytes32 sellerId, bytes32 buyerId, string memory invoiceNumber) pure returns (bytes32) {
    return keccak256(abi.encode(sellerId, buyerId, invoiceNumber));
}
