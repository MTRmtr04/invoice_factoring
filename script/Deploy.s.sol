// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import "forge-std/Script.sol";
import "../src/InvoiceRegistry.sol";
import "../src/EntityRegistry.sol";
import "../src/InvoiceNFT.sol";
import "../src/FactoringPoolNFT.sol";

contract DeployScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address tokenAddress = vm.envAddress("PAYMENT_TOKEN");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying EntityRegistry with deployer:", deployer);
        console.log("Deploying InvoiceNFT with deployer:", deployer);
        console.log("Deploying FactoringPoolNFT with deployer:", deployer);
        console.log("Deploying InvoiceRegistry with deployer:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        EntityRegistry entities = new EntityRegistry();
        InvoiceNFT inft = new InvoiceNFT(entities);
        FactoringPoolNFT pnft = new FactoringPoolNFT(entities, inft, 5);
        InvoiceRegistry ir = new InvoiceRegistry(entities, inft, pnft, IERC20(tokenAddress));

        entities.link(address(ir), bytes32(0));
        inft.grantRole(inft.MINTER_ROLE(), address(ir));
        inft.grantRole(inft.UPDATER_ROLE(), address(ir));
        inft.grantRole(inft.UPDATER_ROLE(), address(pnft));
        pnft.transferOwnership(address(ir));

        console.log("EntityRegistry deployed at:", address(entities));
        console.log("InvoiceNFT deployed at:", address(inft));
        console.log("FactoringPoolNFT deployed at:", address(pnft));
        console.log("InvoiceRegistry deployed at:", address(ir));

        vm.stopBroadcast();
    }
}
