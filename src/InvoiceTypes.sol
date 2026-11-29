// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// forgefmt: disable-next-line
enum Status { PENDING, REJECTED, CONFIRMED, POOLED, FUNDED, SETTLED, DEFAULTED }

struct Invoice {
    bytes32 seller;
    bytes32 buyer;
    uint64 dueDate;
    uint96 value;
    Status status;
    string invoiceNumber;
}

struct Pool {
    bytes32 financier;
    uint256[] invoiceIds;
}

// Errors used by more than one contract live here. Errors used by a single contract stay in that contract.
error ZeroAddress();

error WrongStatus(uint256 invoiceId, Status expected, Status current);

/// @dev Uniqueness key of an invoice. Built from legal entity ids (see EntityRegistry), not wallet addresses,
///      so a party that uses several wallets has a single key.
function getKey(bytes32 sellerId, bytes32 buyerId, string memory invoiceNumber) pure returns (bytes32) {
    return keccak256(abi.encode(sellerId, buyerId, invoiceNumber));
}

bytes32 constant BUYER_ROLE = keccak256("BUYER_ROLE");
bytes32 constant SELLER_ROLE = keccak256("SELLER_ROLE");
bytes32 constant FINANCIER_ROLE = keccak256("FINANCIER_ROLE");

bytes32 constant OWNER_ENTITY = ~bytes32(0);

function calcPercentage(uint256 amount, uint256 percentage, uint256 denominator) pure returns (uint256 value) {
    value = (amount * percentage) / denominator;
}
