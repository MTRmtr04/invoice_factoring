// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { InvoiceNFT } from "../../src/InvoiceNFT.sol";
import { FactoringPoolNFT } from "../../src/FactoringPoolNFT.sol";
import { InvoiceRegistry } from "../../src/InvoiceRegistry.sol";
import { Status, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @dev Full-system fixture: deploys and wires every contract exactly like script/Deploy.s.sol does, then
///      registers one seller, two buyers and two financiers. `address(this)` is the platform owner/operator.
abstract contract BaseTest is Test {
    EntityRegistry internal entities;
    InvoiceNFT internal inft;
    FactoringPoolNFT internal pnft;
    InvoiceRegistry internal reg;
    MockERC20 internal token;

    bytes32 internal constant SELLER_ENT = keccak256("seller-co");
    bytes32 internal constant BUYER_ENT = keccak256("buyer-co");
    bytes32 internal constant BUYER2_ENT = keccak256("buyer2-co");
    bytes32 internal constant FIN_ENT = keccak256("financier-co");
    bytes32 internal constant FIN2_ENT = keccak256("financier2-co");

    address internal seller = makeAddr("seller");
    address internal sellerAlt = makeAddr("sellerAlt");
    address internal buyer = makeAddr("buyer");
    address internal buyer2 = makeAddr("buyer2");
    address internal financier = makeAddr("financier");
    address internal financier2 = makeAddr("financier2");
    address internal outsider = makeAddr("outsider");

    uint96 internal constant VALUE = 1_000e18;
    string internal constant URI = "ipfs://invoice";
    uint64 internal due;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        due = uint64(block.timestamp + 30 days);

        _deployAll(new MockERC20());
        _registerParties();
    }

    function _deployAll(MockERC20 token_) internal {
        token = token_;
        entities = new EntityRegistry();
        inft = new InvoiceNFT(entities);
        pnft = new FactoringPoolNFT(entities, inft);
        reg = new InvoiceRegistry(entities, inft, pnft, IERC20(address(token)));

        entities.link(address(reg), OWNER_ENTITY);
        inft.grantRole(inft.MINTER_ROLE(), address(reg));
        inft.grantRole(inft.UPDATER_ROLE(), address(reg));
        inft.grantRole(inft.UPDATER_ROLE(), address(pnft));
        pnft.transferOwnership(address(reg));

        inft.revokeRole(inft.MINTER_ROLE(), address(this));
        inft.revokeRole(inft.UPDATER_ROLE(), address(this));
    }

    function _registerParties() internal {
        entities.link(seller, SELLER_ENT);
        entities.link(sellerAlt, SELLER_ENT);
        entities.link(buyer, BUYER_ENT);
        entities.link(buyer2, BUYER2_ENT);
        entities.link(financier, FIN_ENT);
        entities.link(financier2, FIN2_ENT);

        entities.grantEntityRole(SELLER_ENT, SELLER_ROLE);
        entities.grantEntityRole(BUYER_ENT, BUYER_ROLE);
        entities.grantEntityRole(BUYER2_ENT, BUYER_ROLE);
        entities.grantEntityRole(FIN_ENT, FINANCIER_ROLE);
        entities.grantEntityRole(FIN2_ENT, FINANCIER_ROLE);
    }

    function _tokenise(address from, address to, uint96 value, uint64 dueDate, string memory number) internal returns (uint256 id) {
        vm.prank(from);
        id = reg.tokeniseInvoice(to, value, dueDate, number, URI);
    }

    function _confirmed(string memory number) internal returns (uint256 id) {
        id = _tokenise(seller, buyer, VALUE, due, number);
        vm.prank(buyer);
        reg.confirmInvoice(id);
    }

    function _confirmed(address from, address to, uint96 value, uint64 dueDate, string memory number) internal returns (uint256 id) {
        id = _tokenise(from, to, value, dueDate, number);
        vm.prank(to);
        reg.confirmInvoice(id);
    }

    function _deposit(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(reg), amount);
        reg.deposit(amount);
        vm.stopPrank();
    }

    function _pool(address who, uint256[] memory ids) internal returns (uint256 poolId) {
        vm.prank(who);
        poolId = reg.spinUpPool(ids);
    }

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _ids(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
    }

    function _status(uint256 id) internal view returns (Status) {
        return inft.getStatus(id);
    }

    /// @dev Every token held by the registry must be backed by exactly one ledger entry.
    function _assertSolvent() internal view {
        uint256 sum = reg.claimable(OWNER_ENTITY) + reg.claimable(SELLER_ENT) + reg.claimable(BUYER_ENT) + reg.claimable(BUYER2_ENT) + reg.claimable(FIN_ENT) + reg.claimable(FIN2_ENT);
        assertEq(token.balanceOf(address(reg)), sum, "ledger != token balance");
    }
}
