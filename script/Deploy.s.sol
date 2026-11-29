// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Script, console } from "forge-std/Script.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { OWNER_ENTITY } from "../src/InvoiceTypes.sol";
import { InvoiceRegistry } from "../src/InvoiceRegistry.sol";
import { EntityRegistry } from "../src/EntityRegistry.sol";
import { InvoiceNFT } from "../src/InvoiceNFT.sol";
import { FactoringPoolNFT } from "../src/FactoringPoolNFT.sol";

contract DeployScript is Script {
    function run() external returns (EntityRegistry entities, InvoiceNFT inft, FactoringPoolNFT pnft, InvoiceRegistry ir) {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address tokenAddress = vm.envAddress("PAYMENT_TOKEN");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying with deployer:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        entities = new EntityRegistry();
        inft = new InvoiceNFT(entities);
        pnft = new FactoringPoolNFT(entities, inft);
        ir = new InvoiceRegistry(entities, inft, pnft, IERC20(tokenAddress));

        // The registry contract is the wallet of the platform entity (holds NFTs not yet owned by a party).
        entities.link(address(ir), OWNER_ENTITY);
        inft.grantRole(inft.MINTER_ROLE(), address(ir));
        inft.grantRole(inft.UPDATER_ROLE(), address(ir));
        inft.grantRole(inft.UPDATER_ROLE(), address(pnft));
        pnft.transferOwnership(address(ir));

        // The deployer must not keep the power to mint invoices or rewrite their status.
        // DEFAULT_ADMIN_ROLE of InvoiceNFT (and OPERATOR/ADMIN of EntityRegistry) stays with the deployer: hand
        // those over to a multisig afterwards.
        inft.revokeRole(inft.MINTER_ROLE(), deployer);
        inft.revokeRole(inft.UPDATER_ROLE(), deployer);

        vm.stopBroadcast();

        console.log("EntityRegistry deployed at:", address(entities));
        console.log("InvoiceNFT deployed at:", address(inft));
        console.log("FactoringPoolNFT deployed at:", address(pnft));
        console.log("InvoiceRegistry deployed at:", address(ir));
    }
}
