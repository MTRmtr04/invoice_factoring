// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { BaseTest } from "../utils/BaseTest.sol";
import { MockERC20, ReentrantToken } from "../mocks/MockERC20.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { InvoiceNFT } from "../../src/InvoiceNFT.sol";
import { FactoringPoolNFT } from "../../src/FactoringPoolNFT.sol";
import { InvoiceRegistry } from "../../src/InvoiceRegistry.sol";
import { NonTransferable } from "../../src/NonTransferable.sol";
import { Invoice, Pool, Status, WrongStatus, ZeroAddress, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, getKey, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";

contract InvoiceRegistryTest is BaseTest {
    address internal newOwner = makeAddr("newOwner");

    function test_constructor_setsDependenciesAndOwner() public view {
        assertEq(address(reg.entities()), address(entities));
        assertEq(address(reg.inft()), address(inft));
        assertEq(address(reg.pnft()), address(pnft));
        assertEq(address(reg.paymentToken()), address(token));
        assertTrue(reg.hasRole(reg.OWNER_ROLE(), address(this)));
        assertEq(reg.DISCOUNT(), 10);
        assertEq(reg.COMMISSION(), 1);
    }

    function test_constructor_revertsOnAnyZeroDependency() public {
        IERC20 t = IERC20(address(token));
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceRegistry(EntityRegistry(address(0)), inft, pnft, t);
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceRegistry(entities, InvoiceNFT(address(0)), pnft, t);
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceRegistry(entities, inft, FactoringPoolNFT(address(0)), t);
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceRegistry(entities, inft, pnft, IERC20(address(0)));
    }

    function test_transferOwnership_movesRoleAndEmits() public {
        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.OwnershipTransferred(address(this), newOwner);
        reg.transferOwnership(newOwner);

        assertFalse(reg.hasRole(reg.OWNER_ROLE(), address(this)));
        assertTrue(reg.hasRole(reg.OWNER_ROLE(), newOwner));
    }

    function test_transferOwnership_revertsOnZeroAddress() public {
        vm.expectRevert(ZeroAddress.selector);
        reg.transferOwnership(address(0));
    }

    function test_transferOwnership_revertsForNonOwner() public {
        bytes32 role = reg.OWNER_ROLE();
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, outsider, role));
        vm.prank(outsider);
        reg.transferOwnership(outsider);
    }

    function test_transferOwnership_oldOwnerLosesPower() public {
        reg.transferOwnership(newOwner);
        bytes32 role = reg.OWNER_ROLE();
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, address(this), role));
        reg.transferOwnership(address(this));
    }

    function test_ownerRole_cannotBeGrantedRevokedOrRenouncedDirectly() public {
        bytes32 role = reg.OWNER_ROLE();

        // by the owner
        vm.expectRevert(InvoiceRegistry.OnlyTransferOwnershipAllowed.selector);
        reg.grantRole(role, newOwner);
        vm.expectRevert(InvoiceRegistry.OnlyTransferOwnershipAllowed.selector);
        reg.revokeRole(role, address(this));
        vm.expectRevert(InvoiceRegistry.OnlyTransferOwnershipAllowed.selector);
        reg.renounceRole(role, address(this));

        // by anybody else: same error, not an access-control one
        vm.startPrank(outsider);
        vm.expectRevert(InvoiceRegistry.OnlyTransferOwnershipAllowed.selector);
        reg.grantRole(role, outsider);
        vm.expectRevert(InvoiceRegistry.OnlyTransferOwnershipAllowed.selector);
        reg.revokeRole(role, address(this));
        vm.stopPrank();

        assertTrue(reg.hasRole(role, address(this)));
        assertFalse(reg.hasRole(role, outsider));
    }

    function test_otherRoles_followNormalAccessControl() public {
        bytes32 other = keccak256("OTHER");
        bytes32 admin = reg.DEFAULT_ADMIN_ROLE();
        // nobody holds DEFAULT_ADMIN_ROLE, so nobody can hand out other roles either
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, address(this), admin));
        reg.grantRole(other, outsider);
        // renouncing a role you do not hold is a harmless no-op
        vm.prank(outsider);
        reg.renounceRole(other, outsider);
    }

    function test_deposit_creditsEntityLedgerAndPullsTokens() public {
        token.mint(buyer, 500e18);
        vm.startPrank(buyer);
        token.approve(address(reg), 500e18);

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.Deposited(BUYER_ENT, buyer, 500e18);
        reg.deposit(500e18);
        vm.stopPrank();

        assertEq(reg.claimable(BUYER_ENT), 500e18);
        assertEq(token.balanceOf(address(reg)), 500e18);
        assertEq(token.balanceOf(buyer), 0);
    }

    function test_deposit_creditsTheEntityNotTheWallet() public {
        _deposit(seller, 100e18);
        _deposit(sellerAlt, 50e18);
        assertEq(reg.claimable(SELLER_ENT), 150e18);
    }

    function test_deposit_revertsOnZeroAmount() public {
        vm.expectRevert(InvoiceRegistry.ZeroAmount.selector);
        vm.prank(buyer);
        reg.deposit(0);
    }

    function test_deposit_revertsForUnverifiedWallet() public {
        token.mint(outsider, 1e18);
        vm.startPrank(outsider);
        token.approve(address(reg), 1e18);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, outsider));
        reg.deposit(1e18);
        vm.stopPrank();
    }

    function test_deposit_revertsWithoutAllowanceOrBalance() public {
        token.mint(buyer, 1e18);
        vm.prank(buyer);
        vm.expectRevert();
        reg.deposit(1e18);

        vm.startPrank(buyer);
        token.approve(address(reg), 10e18);
        vm.expectRevert();
        reg.deposit(10e18);
        vm.stopPrank();
        assertEq(reg.claimable(BUYER_ENT), 0);
    }

    function testFuzz_deposit_withdraw_roundTrip(uint128 amount, uint128 part) public {
        amount = uint128(bound(amount, 1, type(uint128).max));
        part = uint128(bound(part, 1, amount));
        _deposit(buyer, amount);

        vm.prank(buyer);
        reg.withdraw(part);

        assertEq(reg.claimable(BUYER_ENT), amount - part);
        assertEq(token.balanceOf(buyer), part);
        _assertSolvent();
    }

    function test_withdraw_paysOutAndEmits() public {
        _deposit(buyer, 300e18);

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.Withdrawn(BUYER_ENT, buyer, 120e18);
        vm.prank(buyer);
        reg.withdraw(120e18);

        assertEq(reg.claimable(BUYER_ENT), 180e18);
        assertEq(token.balanceOf(buyer), 120e18);
    }

    function test_withdraw_anyWalletOfTheEntityCanWithdraw() public {
        _deposit(seller, 100e18);
        vm.prank(sellerAlt);
        reg.withdraw(100e18);
        assertEq(token.balanceOf(sellerAlt), 100e18);
    }

    function test_withdraw_revertsOnZeroAmount() public {
        vm.expectRevert(InvoiceRegistry.ZeroAmount.selector);
        vm.prank(buyer);
        reg.withdraw(0);
    }

    function test_withdraw_revertsOnInsufficientBalance() public {
        _deposit(buyer, 10e18);
        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        vm.prank(buyer);
        reg.withdraw(10e18 + 1);
    }

    function test_withdraw_revertsForUnverifiedWallet() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, outsider));
        vm.prank(outsider);
        reg.withdraw(1);
    }

    function test_withdraw_cannotTouchAnotherEntitysBalance() public {
        _deposit(buyer, 100e18);
        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        vm.prank(buyer2);
        reg.withdraw(1);
    }

    function test_withdraw_ownerWithdrawsPlatformBalanceOnly() public {
        // owner is not linked to any entity; platform balance is empty at first
        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        reg.withdraw(1);
    }

    function test_withdraw_isProtectedAgainstReentrancy() public {
        ReentrantToken evil = new ReentrantToken();
        _deployAll(MockERC20(address(evil)));
        _registerParties();

        evil.mint(buyer, 100e18);
        vm.startPrank(buyer);
        evil.approve(address(reg), 100e18);
        reg.deposit(100e18);
        vm.stopPrank();

        // while the registry pays out, the token tries to call withdraw again
        evil.arm(address(reg), abi.encodeCall(InvoiceRegistry.withdraw, (1)));
        vm.prank(buyer);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        reg.withdraw(10e18);

        assertEq(reg.claimable(BUYER_ENT), 100e18, "reverted call must not change the ledger");
    }

    function test_deposit_isProtectedAgainstReentrancy() public {
        ReentrantToken evil = new ReentrantToken();
        _deployAll(MockERC20(address(evil)));
        _registerParties();

        evil.mint(buyer, 100e18);
        vm.startPrank(buyer);
        evil.approve(address(reg), 100e18);
        evil.arm(address(reg), abi.encodeCall(InvoiceRegistry.deposit, (1)));
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        reg.deposit(100e18);
        vm.stopPrank();
    }

    function test_tokenise_createsInvoiceAndEmits() public {
        vm.expectEmit(true, true, true, true);
        emit InvoiceRegistry.InvoiceTokenised(1, seller, buyer, VALUE, due, "INV-1", URI);
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");

        assertEq(id, 1);
        Invoice memory inv = inft.getDataById(id);
        assertEq(inv.seller, SELLER_ENT);
        assertEq(inv.buyer, BUYER_ENT);
        assertEq(inv.value, VALUE);
        assertEq(inv.dueDate, due);
        assertEq(uint8(inv.status), uint8(Status.PENDING));
        assertEq(inft.tokenURI(id), URI);
        assertEq(inft.entityOwnerOf(id), OWNER_ENTITY);
        assertEq(inft.ownerOf(id), address(reg));
    }

    function test_tokenise_revertsForNonSeller() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, buyer));
        vm.prank(buyer);
        reg.tokeniseInvoice(buyer2, VALUE, due, "X", URI);
    }

    function test_tokenise_revertsForUnverifiedSeller() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, outsider));
        vm.prank(outsider);
        reg.tokeniseInvoice(buyer, VALUE, due, "X", URI);
    }

    function test_tokenise_revertsIfCounterpartyIsNotABuyer() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, financier));
        vm.prank(seller);
        reg.tokeniseInvoice(financier, VALUE, due, "X", URI);
    }

    function test_tokenise_revertsIfBuyerIsSameEntityAsSeller() public {
        // give the seller entity the buyer role too, then try to invoice itself through another wallet
        entities.grantEntityRole(SELLER_ENT, BUYER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.SameEntity.selector, seller, sellerAlt));
        vm.prank(seller);
        reg.tokeniseInvoice(sellerAlt, VALUE, due, "X", URI);
    }

    function test_tokenise_revertsOnPastDueDate() public {
        vm.expectRevert(InvoiceRegistry.PastInvoiceNotAllowed.selector);
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, uint64(block.timestamp - 1), "X", URI);
    }

    function test_tokenise_acceptsDueDateEqualToNow() public {
        uint256 id = _tokenise(seller, buyer, VALUE, uint64(block.timestamp), "X");
        assertEq(id, 1);
    }

    function test_tokenise_revertsOnEmptyNumber() public {
        vm.expectRevert(InvoiceRegistry.EmptyInvoiceNumber.selector);
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, due, "", URI);
    }

    function test_tokenise_revertsOnEmptyUri() public {
        vm.expectRevert(InvoiceRegistry.EmptyURI.selector);
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, due, "X", "");
    }

    function test_tokenise_revertsOnZeroValue() public {
        vm.expectRevert(InvoiceRegistry.ZeroValue.selector);
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, 0, due, "X", URI);
    }

    function test_tokenise_revertsOnDuplicate_evenFromAnotherWalletOfTheSeller() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        bytes32 key = getKey(SELLER_ENT, BUYER_ENT, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, id));
        vm.prank(sellerAlt);
        reg.tokeniseInvoice(buyer, VALUE, due, "INV-1", URI);
    }

    function test_tokenise_revertsIfSellerRoleRevoked() public {
        entities.revokeEntityRole(SELLER_ENT, SELLER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, seller));
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, due, "X", URI);
    }

    function test_confirm_setsStatusAndMovesNftToSeller() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.InvoiceConfirmed(id, BUYER_ENT);
        vm.prank(buyer);
        reg.confirmInvoice(id);

        assertEq(uint8(_status(id)), uint8(Status.CONFIRMED));
        assertEq(inft.entityOwnerOf(id), SELLER_ENT);
    }

    function test_confirm_revertsForNonBuyerRole() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, seller));
        vm.prank(seller);
        reg.confirmInvoice(id);
    }

    function test_confirm_revertsForTheWrongBuyer() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToConfirm.selector, id, buyer2));
        vm.prank(buyer2);
        reg.confirmInvoice(id);
    }

    function test_confirm_revertsIfNotPending() public {
        uint256 id = _confirmed("INV-1");
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.PENDING, Status.CONFIRMED));
        vm.prank(buyer);
        reg.confirmInvoice(id);
    }

    function test_confirm_revertsAfterRejection() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.prank(buyer);
        reg.rejectInvoice(id);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.PENDING, Status.REJECTED));
        vm.prank(buyer);
        reg.confirmInvoice(id);
    }

    function test_confirm_revertsWhenOverdue_andDoesNotChangeStatus() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.warp(due + 1);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.InvoiceOverdue.selector, id));
        vm.prank(buyer);
        reg.confirmInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.PENDING));
    }

    function test_confirm_onDueDateItselfStillWorks() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.warp(due);
        vm.prank(buyer);
        reg.confirmInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.CONFIRMED));
    }

    function test_confirm_revertsForMissingInvoice() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 9));
        vm.prank(buyer);
        reg.confirmInvoice(9);
    }

    function test_reject_setsStatusAndEmits_nftStaysWithPlatform() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.InvoiceRejected(id, BUYER_ENT);
        vm.prank(buyer);
        reg.rejectInvoice(id);

        assertEq(uint8(_status(id)), uint8(Status.REJECTED));
        assertEq(inft.entityOwnerOf(id), OWNER_ENTITY);
    }

    function test_reject_revertsForWrongBuyerNonBuyerAndWrongStatus() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToReject.selector, id, buyer2));
        vm.prank(buyer2);
        reg.rejectInvoice(id);

        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, seller));
        vm.prank(seller);
        reg.rejectInvoice(id);

        vm.prank(buyer);
        reg.confirmInvoice(id);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.PENDING, Status.CONFIRMED));
        vm.prank(buyer);
        reg.rejectInvoice(id);
    }

    function test_reject_revertsWhenOverdue() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.warp(due + 1);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.InvoiceOverdue.selector, id));
        vm.prank(buyer);
        reg.rejectInvoice(id);
    }

    function test_markDefaulted_pendingInvoice_byAnyone() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.warp(due + 1);

        vm.expectEmit(true, false, false, true);
        emit InvoiceRegistry.InvoiceDefaulted(id);
        vm.prank(outsider);
        reg.markDefaulted(id);

        assertEq(uint8(_status(id)), uint8(Status.DEFAULTED));
    }

    function test_markDefaulted_confirmedPooledAndFundedInvoices() public {
        uint256 a = _confirmed("A");
        uint256 b = _confirmed("B");
        uint256 c = _confirmed("C");
        _deposit(financier, 10_000e18);
        _pool(financier, _ids(b)); // b -> POOLED
        uint256 pc = _pool(financier, _ids(c));
        vm.prank(financier);
        reg.fundPool(pc); // c -> FUNDED

        vm.warp(due + 1);
        reg.markDefaulted(a);
        reg.markDefaulted(b);
        reg.markDefaulted(c);

        assertEq(uint8(_status(a)), uint8(Status.DEFAULTED));
        assertEq(uint8(_status(b)), uint8(Status.DEFAULTED));
        assertEq(uint8(_status(c)), uint8(Status.DEFAULTED));
    }

    function test_markDefaulted_revertsIfNotOverdue() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotOverdue.selector, id));
        reg.markDefaulted(id);

        vm.warp(due); // due date itself is not overdue
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotOverdue.selector, id));
        reg.markDefaulted(id);
    }

    function test_markDefaulted_revertsOnFinalStatuses() public {
        // REJECTED
        uint256 rej = _tokenise(seller, buyer, VALUE, due, "R");
        vm.prank(buyer);
        reg.rejectInvoice(rej);

        // SETTLED
        uint256 set = _confirmed("S");
        _deposit(financier, 10_000e18);
        _deposit(buyer, 10_000e18);
        uint256 p = _pool(financier, _ids(set));
        vm.prank(financier);
        reg.fundPool(p);
        vm.prank(buyer);
        reg.settleInvoice(set);

        // DEFAULTED
        uint256 def = _tokenise(seller, buyer, VALUE, due, "D");

        vm.warp(due + 1);
        reg.markDefaulted(def);

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotDefaultable.selector, rej, Status.REJECTED));
        reg.markDefaulted(rej);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotDefaultable.selector, set, Status.SETTLED));
        reg.markDefaulted(set);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotDefaultable.selector, def, Status.DEFAULTED));
        reg.markDefaulted(def);
    }

    function test_markDefaulted_revertsForMissingInvoice() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 1));
        reg.markDefaulted(1);
    }

    function test_spinUpPool_poolsConfirmedInvoicesForTheFinancierEntity() public {
        uint256 a = _confirmed("A");
        uint256 b = _confirmed("B");
        uint256 poolId = _pool(financier, _ids(a, b));

        Pool memory p = pnft.getPool(poolId);
        assertEq(p.financier, FIN_ENT);
        assertEq(p.invoiceIds.length, 2);
        assertEq(uint8(_status(a)), uint8(Status.POOLED));
        assertEq(uint8(_status(b)), uint8(Status.POOLED));
        assertEq(pnft.entityOwnerOf(poolId), OWNER_ENTITY);
    }

    function test_spinUpPool_revertsForNonFinancier() public {
        uint256 a = _confirmed("A");
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, FINANCIER_ROLE, seller));
        vm.prank(seller);
        reg.spinUpPool(_ids(a));
    }

    function test_spinUpPool_revertsForUnconfirmedInvoice() public {
        uint256 pending = _tokenise(seller, buyer, VALUE, due, "P");
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, pending, Status.CONFIRMED, Status.PENDING));
        vm.prank(financier);
        reg.spinUpPool(_ids(pending));
    }

    function test_spinUpPool_revertsOnEmptyAndOversizedLists() public {
        vm.expectRevert(abi.encodeWithSelector(FactoringPoolNFT.NotEnoughInvoices.selector, 0));
        vm.prank(financier);
        reg.spinUpPool(new uint256[](0));

        uint256[] memory ids = new uint256[](6);
        for (uint256 i = 0; i < 6; i++) ids[i] = _confirmed(vm.toString(i));
        vm.expectRevert(abi.encodeWithSelector(FactoringPoolNFT.TooManyInvoices.selector, 6));
        vm.prank(financier);
        reg.spinUpPool(ids);
    }

    function test_spinUpPool_sameInvoiceCannotBeInTwoPools() public {
        uint256 a = _confirmed("A");
        _pool(financier, _ids(a));
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, a, Status.CONFIRMED, Status.POOLED));
        vm.prank(financier2);
        reg.spinUpPool(_ids(a));
    }

    function test_cancelPool_releasesInvoicesAndBurnsPool() public {
        uint256 a = _confirmed("A");
        uint256 b = _confirmed("B");
        uint256 poolId = _pool(financier, _ids(a, b));

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.PoolCancelled(poolId, FIN_ENT);
        vm.prank(financier);
        reg.cancelPool(poolId);

        assertEq(uint8(_status(a)), uint8(Status.CONFIRMED));
        assertEq(uint8(_status(b)), uint8(Status.CONFIRMED));
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", poolId));
        pnft.getPool(poolId);
    }

    function test_cancelPool_releasedInvoicesCanBePooledByAnotherFinancier() public {
        uint256 a = _confirmed("A");
        uint256 first = _pool(financier, _ids(a));
        vm.prank(financier);
        reg.cancelPool(first);

        uint256 second = _pool(financier2, _ids(a));
        assertEq(pnft.getPool(second).financier, FIN2_ENT);
        assertEq(uint8(_status(a)), uint8(Status.POOLED));
    }

    function test_cancelPool_keepsDefaultedInvoicesDefaulted() public {
        uint256 a = _confirmed("A");
        uint256 poolId = _pool(financier, _ids(a));
        vm.warp(due + 1);
        reg.markDefaulted(a);

        vm.prank(financier);
        reg.cancelPool(poolId);
        assertEq(uint8(_status(a)), uint8(Status.DEFAULTED));
    }

    function test_cancelPool_revertsForOtherFinancierAndNonFinancier() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToCancel.selector, poolId, financier2));
        vm.prank(financier2);
        reg.cancelPool(poolId);

        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, FINANCIER_ROLE, buyer));
        vm.prank(buyer);
        reg.cancelPool(poolId);
    }

    function test_cancelPool_revertsOnceFunded() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        _deposit(financier, 10_000e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.PoolAlreadyFunded.selector, poolId));
        vm.prank(financier);
        reg.cancelPool(poolId);
    }

    function test_cancelPool_revertsForMissingAndAlreadyCancelledPool() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 5));
        vm.prank(financier);
        reg.cancelPool(5);

        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        vm.prank(financier);
        reg.cancelPool(poolId);
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", poolId));
        vm.prank(financier);
        reg.cancelPool(poolId);
    }

    function test_fundPool_paysSellerNinetyPercentAndMovesNfts() public {
        uint256 a = _confirmed("A");
        uint256 b = _confirmed("B");
        uint256 poolId = _pool(financier, _ids(a, b));
        _deposit(financier, 2_000e18);

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.PoolFunded(poolId, FIN_ENT);
        vm.expectEmit(true, true, true, true);
        emit InvoiceRegistry.InvoiceFunded(a, FIN_ENT, SELLER_ENT, 900e18);
        vm.expectEmit(true, true, true, true);
        emit InvoiceRegistry.InvoiceFunded(b, FIN_ENT, SELLER_ENT, 900e18);
        vm.expectEmit(true, true, true, true);
        emit NonTransferable.EntityOwnerChanged(poolId, OWNER_ENTITY, FIN_ENT);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(reg.claimable(FIN_ENT), 200e18);
        assertEq(reg.claimable(SELLER_ENT), 1_800e18);
        assertEq(uint8(_status(a)), uint8(Status.FUNDED));
        assertEq(uint8(_status(b)), uint8(Status.FUNDED));
        assertEq(inft.entityOwnerOf(a), FIN_ENT);
        assertEq(inft.entityOwnerOf(b), FIN_ENT);
        assertEq(pnft.entityOwnerOf(poolId), FIN_ENT);
        _assertSolvent();
    }

    function test_fundPool_sellerCanWithdrawProceeds() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.prank(seller);
        reg.withdraw(900e18);
        assertEq(token.balanceOf(seller), 900e18);
    }

    function test_fundPool_worksWithAnyWalletOfTheFinancierEntity() public {
        address finAlt = makeAddr("finAlt");
        entities.link(finAlt, FIN_ENT);
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        _deposit(financier, 900e18);

        vm.prank(finAlt);
        reg.fundPool(poolId);
        assertEq(pnft.entityOwnerOf(poolId), FIN_ENT);
    }

    function test_fundPool_revertsWithoutEnoughFunds_andLeavesNothingBehind() public {
        uint256 a = _confirmed("A");
        uint256 b = _confirmed("B");
        uint256 poolId = _pool(financier, _ids(a, b));
        _deposit(financier, 1_000e18); // enough for one invoice (900), not two

        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(uint8(_status(a)), uint8(Status.POOLED));
        assertEq(inft.entityOwnerOf(a), SELLER_ENT);
        assertEq(reg.claimable(FIN_ENT), 1_000e18);
        assertEq(reg.claimable(SELLER_ENT), 0);
        assertEq(pnft.entityOwnerOf(poolId), OWNER_ENTITY);
    }

    function test_fundPool_revertsForOtherFinancier() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        _deposit(financier2, 10_000e18);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToFund.selector, poolId, financier2));
        vm.prank(financier2);
        reg.fundPool(poolId);
    }

    function test_fundPool_revertsForNonFinancierRole() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, FINANCIER_ROLE, seller));
        vm.prank(seller);
        reg.fundPool(poolId);
    }

    function test_fundPool_revertsIfFinancierRoleRevoked() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        entities.revokeEntityRole(FIN_ENT, FINANCIER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, FINANCIER_ROLE, financier));
        vm.prank(financier);
        reg.fundPool(poolId);
    }

    function test_fundPool_revertsForMissingPool() public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 1));
        vm.prank(financier);
        reg.fundPool(1);
    }

    function test_fundPool_cannotBeFundedTwice() public {
        uint256 poolId = _pool(financier, _ids(_confirmed("A")));
        _deposit(financier, 10_000e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.PoolAlreadyFunded.selector, poolId));
        vm.prank(financier);
        reg.fundPool(poolId);
    }

    function test_fundPool_overdueInvoiceIsSkippedAndMarkedDefaulted_othersFunded() public {
        // a is due earlier than b
        uint256 a = _tokenise(seller, buyer, VALUE, uint64(block.timestamp + 5 days), "A");
        uint256 b = _tokenise(seller, buyer, VALUE, due, "B");
        vm.startPrank(buyer);
        reg.confirmInvoice(a);
        reg.confirmInvoice(b);
        vm.stopPrank();
        uint256 poolId = _pool(financier, _ids(a, b));
        _deposit(financier, 10_000e18);

        vm.warp(block.timestamp + 6 days);

        vm.expectEmit(true, false, false, true);
        emit InvoiceRegistry.InvoiceDefaulted(a);
        vm.expectEmit(true, false, false, true);
        emit InvoiceRegistry.FailedToFund(a);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(uint8(_status(a)), uint8(Status.DEFAULTED), "default must persist");
        assertEq(uint8(_status(b)), uint8(Status.FUNDED));
        assertEq(inft.entityOwnerOf(a), SELLER_ENT);
        assertEq(inft.entityOwnerOf(b), FIN_ENT);
        assertEq(reg.claimable(SELLER_ENT), 900e18, "seller is paid for b only");
        assertEq(reg.claimable(FIN_ENT), 10_000e18 - 900e18);
        assertEq(pnft.entityOwnerOf(poolId), FIN_ENT);
    }

    function test_fundPool_invoiceDefaultedWhilePooledEmitsFailedToFundOnly() public {
        uint256 a = _confirmed("A");
        uint256 poolId = _pool(financier, _ids(a));
        vm.warp(due + 1);
        reg.markDefaulted(a);
        _deposit(financier, 1_000e18);

        vm.expectEmit(true, false, false, true);
        emit InvoiceRegistry.FailedToFund(a);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(reg.claimable(FIN_ENT), 1_000e18, "nothing charged");
        assertEq(reg.claimable(SELLER_ENT), 0);
    }

    function testFuzz_fundPool_amountIsNinetyPercentRoundedDown(uint96 value) public {
        value = uint96(bound(value, 1, type(uint96).max));
        uint256 id = _tokenise(seller, buyer, value, due, "F");
        vm.prank(buyer);
        reg.confirmInvoice(id);
        uint256 poolId = _pool(financier, _ids(id));

        uint256 expected = (uint256(value) * 90) / 100;
        if (expected > 0) _deposit(financier, expected); // 90% of 1 wei rounds down to 0

        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(reg.claimable(SELLER_ENT), expected);
        assertEq(reg.claimable(FIN_ENT), 0);
        _assertSolvent();
    }

    function _fundedInvoice() internal returns (uint256 id) {
        id = _confirmed("INV-S");
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);
    }

    function test_settle_distributesBuyerPaymentToFinancierAndPlatform() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);

        // platform fee = 1% of the 10% discount = 0.1% of 1000 = 1
        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.InvoiceSettled(id, FIN_ENT, 999e18, 1e18);
        vm.prank(buyer);
        reg.settleInvoice(id);

        assertEq(uint8(_status(id)), uint8(Status.SETTLED));
        assertEq(reg.claimable(BUYER_ENT), 0);
        assertEq(reg.claimable(FIN_ENT), 999e18);
        assertEq(reg.claimable(OWNER_ENTITY), 1e18);
        assertEq(inft.entityOwnerOf(id), FIN_ENT);
        _assertSolvent();
    }

    function test_settle_buyerMayOverFundAndKeepsTheRest() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE + 77e18);
        vm.prank(buyer);
        reg.settleInvoice(id);
        assertEq(reg.claimable(BUYER_ENT), 77e18);
    }

    function test_settle_revertsWithoutEnoughFunds() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE - 1);
        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        vm.prank(buyer);
        reg.settleInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.FUNDED));
    }

    function test_settle_revertsForWrongBuyerAndNonBuyer() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer2, VALUE);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToSettle.selector, id, buyer2));
        vm.prank(buyer2);
        reg.settleInvoice(id);

        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, seller));
        vm.prank(seller);
        reg.settleInvoice(id);
    }

    function test_settle_revertsIfNotFunded() public {
        uint256 id = _confirmed("INV-C");
        _deposit(buyer, VALUE);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.FUNDED, Status.CONFIRMED));
        vm.prank(buyer);
        reg.settleInvoice(id);
    }

    function test_settle_cannotSettleTwice() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, 2 * VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.FUNDED, Status.SETTLED));
        vm.prank(buyer);
        reg.settleInvoice(id);
    }

    function test_settle_revertsWhenOverdue_andInvoiceCanThenBeMarkedDefaulted() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.warp(due + 1);

        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.InvoiceOverdue.selector, id));
        vm.prank(buyer);
        reg.settleInvoice(id);

        reg.markDefaulted(id);
        assertEq(uint8(_status(id)), uint8(Status.DEFAULTED));
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.FUNDED, Status.DEFAULTED));
        vm.prank(buyer);
        reg.settleInvoice(id);
    }

    function test_settle_onTheDueDateStillWorks() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.warp(due);
        vm.prank(buyer);
        reg.settleInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.SETTLED));
    }

    function test_settle_smallInvoicePlatformFeeRoundsToZero() public {
        uint256 id = _tokenise(seller, buyer, 999, due, "tiny");
        vm.prank(buyer);
        reg.confirmInvoice(id);
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 899);
        vm.prank(financier);
        reg.fundPool(poolId);
        _deposit(buyer, 999);
        vm.prank(buyer);
        reg.settleInvoice(id);

        assertEq(reg.claimable(OWNER_ENTITY), 0);
        assertEq(reg.claimable(FIN_ENT), 999);
        _assertSolvent();
    }

    function testFuzz_settle_conservesValue(uint96 value) public {
        value = uint96(bound(value, 1, type(uint96).max));
        uint256 id = _tokenise(seller, buyer, value, due, "Z");
        vm.prank(buyer);
        reg.confirmInvoice(id);
        uint256 poolId = _pool(financier, _ids(id));
        uint256 funding = (uint256(value) * 90) / 100;
        if (funding > 0) _deposit(financier, funding);
        vm.prank(financier);
        reg.fundPool(poolId);
        _deposit(buyer, value);
        vm.prank(buyer);
        reg.settleInvoice(id);

        uint256 fee = (uint256(value) * 10 * 1) / 10_000;
        assertEq(reg.claimable(OWNER_ENTITY), fee);
        assertEq(reg.claimable(FIN_ENT), value - fee);
        assertEq(reg.claimable(SELLER_ENT), funding);
        assertEq(reg.claimable(BUYER_ENT), 0);
        _assertSolvent();
    }

    function test_owner_withdrawsCommission_andEventUsesPlatformEntity() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);

        vm.expectEmit(true, true, false, true);
        emit InvoiceRegistry.Withdrawn(OWNER_ENTITY, address(this), 1e18);
        reg.withdraw(1e18);

        assertEq(token.balanceOf(address(this)), 1e18);
        assertEq(reg.claimable(OWNER_ENTITY), 0);
        _assertSolvent();
    }

    function test_owner_cannotWithdrawMoreThanPlatformBalance() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);
        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        reg.withdraw(1e18 + 1);
    }

    function test_nonOwnerCannotWithdrawPlatformBalance() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);

        vm.expectRevert(InvoiceRegistry.NotEnoughFunds.selector);
        vm.prank(financier2); // linked wallet, empty entity balance
        reg.withdraw(1);
    }

    function test_newOwnerWithdrawsPlatformBalance_oldOwnerCannot() public {
        uint256 id = _fundedInvoice();
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);

        reg.transferOwnership(newOwner);

        // the old owner is now an ordinary unverified wallet
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, address(this)));
        reg.withdraw(1e18);

        vm.prank(newOwner);
        reg.withdraw(1e18);
        assertEq(token.balanceOf(newOwner), 1e18);
    }
}
