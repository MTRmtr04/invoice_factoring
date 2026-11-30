// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Script } from "forge-std/Script.sol";
import { MockERC20 } from "../test/mocks/MockERC20.sol";

contract DeployMockToken is Script {
    function run() external {
        vm.startBroadcast();
        MockERC20 token = new MockERC20();
        token.mint(msg.sender, 1_000_000 * 10**18);
        vm.stopBroadcast();
    }
}