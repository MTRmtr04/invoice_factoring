// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test } from "forge-std/Test.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import { IERC721Metadata } from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Metadata.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { InvoiceNFT } from "../../src/InvoiceNFT.sol";
import { NonTransferable } from "../../src/NonTransferable.sol";
import { Invoice, Status, ZeroAddress, getKey, SELLER_ROLE, BUYER_ROLE, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";
import { IEntityRegistry } from "../../src/interfaces/IEntityRegistry.sol";

contract InvoiceNFTTest is Test {
    EntityRegistry internal er;
    InvoiceNFT internal nft;

    address internal seller = makeAddr("seller");
    address internal sellerAlt = makeAddr("sellerAlt");
    address internal buyer = makeAddr("buyer");
    address internal buyer2 = makeAddr("buyer2");
    address internal stranger = makeAddr("stranger");
    address internal unverified = makeAddr("unverified");

    bytes32 internal constant S = keccak256("seller-co");
    bytes32 internal constant B = keccak256("buyer-co");
    bytes32 internal constant B2 = keccak256("buyer2-co");

    uint64 internal constant DUE = 2_000_000_000;
    uint96 internal constant VALUE = 1_000e18;
    string internal constant URI = "ipfs://abc";

    function setUp() public {
        er = new EntityRegistry();
        nft = new InvoiceNFT(er);

        er.link(seller, S);
        er.link(sellerAlt, S);
        er.link(buyer, B);
        er.link(buyer2, B2);
    }

    function _mint(string memory number) internal returns (uint256) {
        return nft.mint(seller, buyer, DUE, VALUE, number, URI);
    }

    function _unauthorized(address who, bytes32 role) internal {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, who, role));
    }

    function test_constructor_setsMetadataAndRoles() public view {
        assertEq(nft.name(), "Invoice NFT");
        assertEq(nft.symbol(), "INV");
        assertEq(address(nft.entities()), address(er));
        assertTrue(nft.hasRole(nft.DEFAULT_ADMIN_ROLE(), address(this)));
        assertTrue(nft.hasRole(nft.MINTER_ROLE(), address(this)));
        assertTrue(nft.hasRole(nft.UPDATER_ROLE(), address(this)));
    }

    function test_constructor_revertsOnZeroRegistry() public {
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceNFT(IEntityRegistry(address(0)));
    }

    function test_mint_storesInvoiceAndMintsToCaller() public {
        uint256 id = _mint("INV-1");

        assertEq(id, 1);
        assertEq(nft.ownerOf(id), address(this));
        assertEq(nft.balanceOf(address(this)), 1);
        assertEq(nft.tokenURI(id), URI);
        assertEq(nft.entityOwnerOf(id), OWNER_ENTITY);

        Invoice memory inv = nft.getDataById(id);
        assertEq(inv.seller, S);
        assertEq(inv.buyer, B);
        assertEq(inv.dueDate, DUE);
        assertEq(inv.value, VALUE);
        assertEq(uint8(inv.status), uint8(Status.PENDING));
        assertEq(inv.invoiceNumber, "INV-1");
    }

    function test_mint_idsIncrement() public {
        assertEq(_mint("A"), 1);
        assertEq(_mint("B"), 2);
        assertEq(_mint("C"), 3);
    }

    function test_mint_revertsForNonMinter() public {
        bytes32 role = nft.MINTER_ROLE();
        _unauthorized(stranger, role);
        vm.prank(stranger);
        nft.mint(seller, buyer, DUE, VALUE, "X", URI);
    }

    function test_mint_revertsForUnverifiedSeller() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, unverified));
        nft.mint(unverified, buyer, DUE, VALUE, "X", URI);
    }

    function test_mint_revertsForUnverifiedBuyer() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, unverified));
        nft.mint(seller, unverified, DUE, VALUE, "X", URI);
    }

    function test_mint_revertsWhenSellerAndBuyerAreTheSameEntity() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.SameEntity.selector, seller, sellerAlt));
        nft.mint(seller, sellerAlt, DUE, VALUE, "X", URI);
    }

    function test_mint_revertsOnDuplicateKey() public {
        uint256 id = _mint("INV-1");
        bytes32 key = getKey(S, B, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, id));
        _mint("INV-1");
    }

    function test_mint_duplicateIsDetectedAcrossWalletsOfTheSameEntity() public {
        uint256 id = _mint("INV-1");
        bytes32 key = getKey(S, B, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, id));
        nft.mint(sellerAlt, buyer, DUE, VALUE, "INV-1", URI);
    }

    function test_mint_sameNumberAllowedForDifferentBuyer() public {
        _mint("INV-1");
        uint256 id2 = nft.mint(seller, buyer2, DUE, VALUE, "INV-1", URI);
        assertEq(id2, 2);
    }

    function test_setStatus_updatesAndEmits() public {
        uint256 id = _mint("INV-1");

        vm.expectEmit(true, false, false, true);
        emit InvoiceNFT.StatusChanged(id, Status.PENDING, Status.CONFIRMED);
        nft.setStatus(id, Status.CONFIRMED);

        assertEq(uint8(nft.getStatus(id)), uint8(Status.CONFIRMED));
        assertEq(uint8(nft.getDataById(id).status), uint8(Status.CONFIRMED));
    }

    function test_setStatus_revertsForNonUpdater() public {
        uint256 id = _mint("INV-1");
        bytes32 role = nft.UPDATER_ROLE();
        _unauthorized(stranger, role);
        vm.prank(stranger);
        nft.setStatus(id, Status.CONFIRMED);
    }

    function test_setStatus_revertsForMissingToken() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 99));
        nft.setStatus(99, Status.CONFIRMED);
    }

    function test_minterWithoutUpdaterRoleCannotSetStatus() public {
        uint256 id = _mint("INV-1");
        nft.grantRole(nft.MINTER_ROLE(), stranger);
        bytes32 role = nft.UPDATER_ROLE();
        _unauthorized(stranger, role);
        vm.prank(stranger);
        nft.setStatus(id, Status.CONFIRMED);
    }

    function test_move_changesEntityOwnerAndEmits() public {
        uint256 id = _mint("INV-1");

        vm.expectEmit(true, true, true, true);
        emit NonTransferable.EntityOwnerChanged(id, OWNER_ENTITY, S);
        nft.move(OWNER_ENTITY, S, id);

        assertEq(nft.entityOwnerOf(id), S);
        // the ERC721 owner never changes
        assertEq(nft.ownerOf(id), address(this));
    }

    function test_move_revertsOnWrongCurrentOwner() public {
        uint256 id = _mint("INV-1");
        vm.expectRevert(abi.encodeWithSelector(NonTransferable.IncorrectEntityOwner.selector, S, OWNER_ENTITY));
        nft.move(S, B, id);
    }

    function test_move_revertsForNonUpdater() public {
        uint256 id = _mint("INV-1");
        bytes32 role = nft.UPDATER_ROLE();
        _unauthorized(stranger, role);
        vm.prank(stranger);
        nft.move(OWNER_ENTITY, S, id);
    }

    function test_move_revertsForMissingToken() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 5));
        nft.move(OWNER_ENTITY, S, 5);
    }

    function test_entityOwnerOf_revertsForMissingToken() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 5));
        nft.entityOwnerOf(5);
    }

    function test_getters_revertForMissingToken() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 1));
        nft.getStatus(1);
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 1));
        nft.getDataById(1);
    }

    function test_getDataByKey_andTokenIdByKey() public {
        uint256 id = _mint("INV-1");
        bytes32 key = getKey(S, B, "INV-1");

        assertEq(nft.tokenIdByKey(key), id);
        Invoice memory inv = nft.getDataByKey(key);
        assertEq(inv.invoiceNumber, "INV-1");
        assertEq(inv.value, VALUE);
    }

    function test_getDataByKey_revertsOnUnknownKey() public {
        bytes32 key = getKey(S, B, "nope");
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.NoSuchInvoice.selector, key));
        nft.getDataByKey(key);
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.NoSuchInvoice.selector, key));
        nft.tokenIdByKey(key);
    }

    function test_transferFrom_alwaysReverts_evenForTheHolder() public {
        uint256 id = _mint("INV-1");
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.transferFrom(address(this), stranger, id);
        assertEq(nft.ownerOf(id), address(this));
    }

    function test_safeTransferFrom_alwaysReverts() public {
        uint256 id = _mint("INV-1");
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.safeTransferFrom(address(this), stranger, id);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.safeTransferFrom(address(this), stranger, id, "");
    }

    function test_approvals_areDisabled() public {
        uint256 id = _mint("INV-1");
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        nft.approve(stranger, id);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        nft.setApprovalForAll(stranger, true);
        assertEq(nft.getApproved(id), address(0));
        assertFalse(nft.isApprovedForAll(address(this), stranger));
    }

    function test_supportsInterface() public view {
        assertTrue(nft.supportsInterface(type(IERC721).interfaceId));
        assertTrue(nft.supportsInterface(type(IERC721Metadata).interfaceId));
        assertTrue(nft.supportsInterface(type(IAccessControl).interfaceId));
        assertTrue(nft.supportsInterface(type(IERC165).interfaceId));
        assertFalse(nft.supportsInterface(0xffffffff));
    }

    function testFuzz_mint_storesWhatItIsGiven(uint64 dueDate, uint96 value, string calldata number) public {
        uint256 id = nft.mint(seller, buyer, dueDate, value, number, URI);
        Invoice memory inv = nft.getDataById(id);
        assertEq(inv.dueDate, dueDate);
        assertEq(inv.value, value);
        assertEq(inv.invoiceNumber, number);
        assertEq(nft.tokenIdByKey(getKey(S, B, number)), id);
    }
}
