// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test } from "forge-std/Test.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { InvoiceNFT } from "../../src/InvoiceNFT.sol";
import { FactoringPoolNFT } from "../../src/FactoringPoolNFT.sol";
import { NonTransferable } from "../../src/NonTransferable.sol";
import { Pool, Status, ZeroAddress, WrongStatus, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";
import { IEntityRegistry } from "../../src/interfaces/IEntityRegistry.sol";

contract FactoringPoolNFTTest is Test {
    EntityRegistry internal er;
    InvoiceNFT internal inft;
    FactoringPoolNFT internal pnft;

    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal stranger = makeAddr("stranger");

    bytes32 internal constant S = keccak256("seller-co");
    bytes32 internal constant B = keccak256("buyer-co");
    bytes32 internal constant F = keccak256("financier-co");
    bytes32 internal constant F2 = keccak256("financier2-co");

    function setUp() public {
        er = new EntityRegistry();
        inft = new InvoiceNFT(er);
        pnft = new FactoringPoolNFT(er, inft);
        inft.grantRole(inft.UPDATER_ROLE(), address(pnft));

        er.link(seller, S);
        er.link(buyer, B);
    }

    uint256 internal _counter;

    /// @dev mints `n` invoices and sets them to `status`; returns ids.
    function _invoices(uint256 n, Status status) internal returns (uint256[] memory ids) {
        ids = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            ids[i] = inft.mint(seller, buyer, 2_000_000_000, 100e18, vm.toString(++_counter), "uri");
            inft.setStatus(ids[i], status);
        }
    }

    function test_constructor() public view {
        assertEq(pnft.name(), "Factoring Pool NFT");
        assertEq(pnft.symbol(), "FCP");
        assertEq(pnft.owner(), address(this));
        assertEq(address(pnft.invoices()), address(inft));
        assertEq(address(pnft.entities()), address(er));
        assertEq(pnft.MAX_NUM_INVOICES(), 5);
    }

    function test_constructor_revertsOnZeroDependencies() public {
        vm.expectRevert(ZeroAddress.selector);
        new FactoringPoolNFT(IEntityRegistry(address(0)), inft);
        vm.expectRevert(ZeroAddress.selector);
        new FactoringPoolNFT(er, InvoiceNFT(address(0)));
    }

    function test_spinUp_createsPoolAndPoolsInvoices() public {
        uint256[] memory ids = _invoices(3, Status.CONFIRMED);

        vm.expectEmit(true, true, false, true);
        emit FactoringPoolNFT.PoolCreated(1, F, ids);
        uint256 poolId = pnft.spinUp(F, ids);

        assertEq(poolId, 1);
        assertEq(pnft.ownerOf(poolId), address(this));
        assertEq(pnft.entityOwnerOf(poolId), OWNER_ENTITY);

        Pool memory p = pnft.getPool(poolId);
        assertEq(p.financier, F);
        assertEq(p.invoiceIds.length, 3);
        for (uint256 i = 0; i < 3; i++) {
            assertEq(p.invoiceIds[i], ids[i]);
            assertEq(uint8(inft.getStatus(ids[i])), uint8(Status.POOLED));
        }
    }

    function test_spinUp_idsIncrement() public {
        uint256 a = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        uint256 b = pnft.spinUp(F2, _invoices(1, Status.CONFIRMED));
        assertEq(a, 1);
        assertEq(b, 2);
    }

    function test_spinUp_revertsIfAnyInvoiceIsNotConfirmed() public {
        uint256[] memory ids = _invoices(2, Status.CONFIRMED);
        inft.setStatus(ids[1], Status.PENDING);

        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, ids[1], Status.CONFIRMED, Status.PENDING));
        pnft.spinUp(F, ids);

        // the revert rolled everything back: the first invoice is not stuck in POOLED
        assertEq(uint8(inft.getStatus(ids[0])), uint8(Status.CONFIRMED));
    }

    function test_spinUp_revertsOnAlreadyPooledInvoice() public {
        uint256[] memory ids = _invoices(1, Status.CONFIRMED);
        pnft.spinUp(F, ids);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, ids[0], Status.CONFIRMED, Status.POOLED));
        pnft.spinUp(F2, ids);
    }

    function test_spinUp_revertsOnDuplicateIdInSameList() public {
        uint256[] memory one = _invoices(1, Status.CONFIRMED);
        uint256[] memory ids = new uint256[](2);
        ids[0] = one[0];
        ids[1] = one[0];
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, one[0], Status.CONFIRMED, Status.POOLED));
        pnft.spinUp(F, ids);
    }

    function test_spinUp_revertsOnNonexistentInvoice() public {
        uint256[] memory ids = new uint256[](1);
        ids[0] = 42;
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 42));
        pnft.spinUp(F, ids);
    }

    function test_spinUp_revertsForNonOwner() public {
        uint256[] memory ids = _invoices(1, Status.CONFIRMED);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vm.prank(stranger);
        pnft.spinUp(F, ids);
    }

    function test_spinUp_revertsIfPoolContractIsNotInvoiceUpdater() public {
        inft.revokeRole(inft.UPDATER_ROLE(), address(pnft));
        uint256[] memory ids = _invoices(1, Status.CONFIRMED);
        vm.expectRevert();
        pnft.spinUp(F, ids);
    }

    function test_cancel_burnsUnfundedPool() public {
        uint256 poolId = pnft.spinUp(F, _invoices(2, Status.CONFIRMED));

        vm.expectEmit(true, false, false, true);
        emit FactoringPoolNFT.PoolCancelled(poolId);
        pnft.cancel(poolId);

        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", poolId));
        pnft.getPool(poolId);
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", poolId));
        pnft.ownerOf(poolId);
        assertEq(pnft.balanceOf(address(this)), 0);
    }

    function test_cancel_doesNotTouchInvoiceStatuses() public {
        uint256[] memory ids = _invoices(1, Status.CONFIRMED);
        uint256 poolId = pnft.spinUp(F, ids);
        pnft.cancel(poolId);
        // releasing the invoices is the InvoiceRegistry's job
        assertEq(uint8(inft.getStatus(ids[0])), uint8(Status.POOLED));
    }

    function test_cancel_revertsOnceFunded() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        pnft.move(OWNER_ENTITY, F, poolId);
        vm.expectRevert(abi.encodeWithSelector(NonTransferable.IncorrectEntityOwner.selector, OWNER_ENTITY, F));
        pnft.cancel(poolId);
    }

    function test_cancel_revertsForNonOwnerAndMissingPool() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vm.prank(stranger);
        pnft.cancel(poolId);

        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 77));
        pnft.cancel(77);
    }

    function test_cancel_idNotReused() public {
        uint256 a = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        pnft.cancel(a);
        uint256 b = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        assertEq(b, a + 1);
    }

    function test_move_changesEntityOwner() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));

        vm.expectEmit(true, true, true, true);
        emit NonTransferable.EntityOwnerChanged(poolId, OWNER_ENTITY, F);
        pnft.move(OWNER_ENTITY, F, poolId);

        assertEq(pnft.entityOwnerOf(poolId), F);
        assertEq(pnft.ownerOf(poolId), address(this));
    }

    function test_move_revertsOnWrongFrom() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        vm.expectRevert(abi.encodeWithSelector(NonTransferable.IncorrectEntityOwner.selector, F, OWNER_ENTITY));
        pnft.move(F, F2, poolId);
    }

    function test_move_revertsForNonOwner() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        vm.prank(stranger);
        pnft.move(OWNER_ENTITY, F, poolId);
    }

    function test_move_revertsForMissingPool() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 3));
        pnft.move(OWNER_ENTITY, F, 3);
    }

    function test_getPool_revertsForMissingPool() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 1));
        pnft.getPool(1);
    }

    function test_poolNftCannotBeTransferredOrApproved() public {
        uint256 poolId = pnft.spinUp(F, _invoices(1, Status.CONFIRMED));
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        pnft.transferFrom(address(this), stranger, poolId);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        pnft.safeTransferFrom(address(this), stranger, poolId);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        pnft.approve(stranger, poolId);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        pnft.setApprovalForAll(stranger, true);
    }

    function test_transferOwnership() public {
        pnft.transferOwnership(stranger);
        assertEq(pnft.owner(), stranger);
        uint256[] memory ids = _invoices(1, Status.CONFIRMED);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(this)));
        pnft.spinUp(F, ids);
    }

    function testFuzz_spinUp_poolSizeBounds(uint8 n) public {
        n = uint8(bound(n, 0, 8));
        uint256[] memory ids = n == 0 ? new uint256[](0) : _invoices(n, Status.CONFIRMED);
        if (n == 0) vm.expectRevert(abi.encodeWithSelector(FactoringPoolNFT.NotEnoughInvoices.selector, 0));
        else if (n > pnft.MAX_NUM_INVOICES()) vm.expectRevert(abi.encodeWithSelector(FactoringPoolNFT.TooManyInvoices.selector, n));
        pnft.spinUp(F, ids);
    }
}
