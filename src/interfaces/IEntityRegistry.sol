// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

interface IEntityRegistry {
    /// @notice The legal entity a wallet belongs to, or bytes32(0) if the wallet is not verified.
    function entityOf(address wallet) external view returns (bytes32);

    function checkAddress(address wallet) external view;

    function checkSame(address w1, address w2) external view;

    function getAddress(bytes32 entityId) external view returns (address);
}
