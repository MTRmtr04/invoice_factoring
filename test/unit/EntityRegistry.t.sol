// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test, Vm } from "forge-std/Test.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { ZeroAddress, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";

contract EntityRegistryTest is Test {
    EntityRegistry internal er;

    address internal operator = makeAddr("operator");
    address internal stranger = makeAddr("stranger");
    address internal w1 = makeAddr("w1");
    address internal w2 = makeAddr("w2");
    address internal w3 = makeAddr("w3");

    bytes32 internal constant E1 = keccak256("entity-1");
    bytes32 internal constant E2 = keccak256("entity-2");

    function setUp() public {
        er = new EntityRegistry();
        er.grantRole(er.OPERATOR_ROLE(), operator);
    }

    function _unauthorized(address who, bytes32 role) internal {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, who, role));
    }

    function test_constructor_grantsAdminAndOperatorToDeployer() public view {
        assertTrue(er.hasRole(er.DEFAULT_ADMIN_ROLE(), address(this)));
        assertTrue(er.hasRole(er.OPERATOR_ROLE(), address(this)));
        assertFalse(er.hasRole(er.OPERATOR_ROLE(), stranger));
    }

    function test_adminCanGrantAndRevokeOperator() public {
        er.grantRole(er.OPERATOR_ROLE(), stranger);
        vm.prank(stranger);
        er.link(w1, E1);

        er.revokeRole(er.OPERATOR_ROLE(), stranger);
        bytes32 op = er.OPERATOR_ROLE();
        _unauthorized(stranger, op);
        vm.prank(stranger);
        er.link(w2, E1);
    }

    function test_operatorCannotGrantOperator() public {
        bytes32 op = er.OPERATOR_ROLE();
        bytes32 admin = er.DEFAULT_ADMIN_ROLE();
        _unauthorized(operator, admin);
        vm.prank(operator);
        er.grantRole(op, stranger);
    }

    function test_link_setsEntityAndEmits() public {
        vm.expectEmit(true, true, false, true);
        emit EntityRegistry.WalletLinked(w1, E1);
        vm.prank(operator);
        er.link(w1, E1);

        assertEq(er.entityOf(w1), E1);
    }

    function test_link_multipleWalletsToOneEntity() public {
        er.link(w1, E1);
        er.link(w2, E1);
        assertEq(er.entityOf(w1), E1);
        assertEq(er.entityOf(w2), E1);
        assertEq(er.getAddresses(E1).length, 2);
    }

    function test_link_revertsForNonOperator() public {
        bytes32 op = er.OPERATOR_ROLE();
        _unauthorized(stranger, op);
        vm.prank(stranger);
        er.link(w1, E1);
    }

    function test_link_revertsOnZeroWallet() public {
        vm.expectRevert(ZeroAddress.selector);
        er.link(address(0), E1);
    }

    function test_link_revertsOnEmptyEntity() public {
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.link(w1, bytes32(0));
    }

    function test_link_revertsIfAlreadyLinked(address wallet, bytes32 entity) public {
        vm.assume(wallet != address(0) && entity != bytes32(0));
        er.link(wallet, entity);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.AlreadyLinked.selector, wallet, entity));
        er.link(wallet, entity);
    }

    function test_link(address wallet, bytes32 entity) public {
        vm.assume(wallet != address(0) && entity != bytes32(0));
        er.link(wallet, entity);
        assertEq(er.entityOf(wallet), entity);
    }

    function test_unlink_removesWalletAndEmits() public {
        er.link(w1, E1);
        er.link(w2, E1);

        vm.expectEmit(true, true, false, true);
        emit EntityRegistry.WalletUnlinked(w1, E1);
        vm.prank(operator);
        er.unlink(w1);

        assertEq(er.entityOf(w1), bytes32(0));
        assertEq(er.entityOf(w2), E1);
        address[] memory left = er.getAddresses(E1);
        assertEq(left.length, 1);
        assertEq(left[0], w2);
    }

    function test_unlink_revertsForNonOperator() public {
        er.link(w1, E1);
        er.link(w2, E1);
        bytes32 op = er.OPERATOR_ROLE();
        _unauthorized(stranger, op);
        vm.prank(stranger);
        er.unlink(w1);
    }

    function test_unlink_revertsIfNotLinked() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.NotLinked.selector, w1));
        er.unlink(w1);
    }

    function test_unlink_revertsForLastAddress() public {
        er.link(w1, E1);
        vm.expectRevert(EntityRegistry.CannotUnlinkLastAddress.selector);
        er.unlink(w1);
        assertEq(er.entityOf(w1), E1);
    }

    function test_unlink_thenRelinkToDifferentEntity() public {
        er.link(w1, E1);
        er.link(w2, E1);
        er.unlink(w1);
        er.link(w1, E2);
        assertEq(er.entityOf(w1), E2);
    }

    function test_grantEntityRole_setsRoleAndEmits() public {
        vm.expectEmit(true, true, false, true);
        emit EntityRegistry.EntityRoleGranted(E1, SELLER_ROLE);
        vm.prank(operator);
        er.grantEntityRole(E1, SELLER_ROLE);

        assertTrue(er.entityHasRole(E1, SELLER_ROLE));
        assertFalse(er.entityHasRole(E1, BUYER_ROLE));
        assertFalse(er.entityHasRole(E2, SELLER_ROLE));
    }

    function test_grantEntityRole_isIdempotentAndEmitsOnce() public {
        er.grantEntityRole(E1, SELLER_ROLE);

        vm.recordLogs();
        er.grantEntityRole(E1, SELLER_ROLE);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0);
        assertTrue(er.entityHasRole(E1, SELLER_ROLE));
    }

    function test_grantEntityRole_revertsForNonOperator() public {
        bytes32 op = er.OPERATOR_ROLE();
        _unauthorized(stranger, op);
        vm.prank(stranger);
        er.grantEntityRole(E1, SELLER_ROLE);
    }

    function test_grantEntityRole_revertsOnEmptyEntity() public {
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.grantEntityRole(bytes32(0), SELLER_ROLE);
    }

    function test_grantEntityRole_revertsOnUnknownRole() public {
        bytes32 bogus = keccak256("BOGUS_ROLE");
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnknownRole.selector, bogus));
        er.grantEntityRole(E1, bogus);

        // the OPERATOR_ROLE is an access-control role, not a party role
        bytes32 op = er.OPERATOR_ROLE();
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnknownRole.selector, op));
        er.grantEntityRole(E1, op);
    }

    function test_revokeEntityRole_clearsRoleAndEmits() public {
        er.grantEntityRole(E1, BUYER_ROLE);

        vm.expectEmit(true, true, false, true);
        emit EntityRegistry.EntityRoleRevoked(E1, BUYER_ROLE);
        vm.prank(operator);
        er.revokeEntityRole(E1, BUYER_ROLE);

        assertFalse(er.entityHasRole(E1, BUYER_ROLE));
    }

    function test_revokeEntityRole_isIdempotentAndSilentIfNotGranted() public {
        vm.recordLogs();
        er.revokeEntityRole(E1, BUYER_ROLE);
        assertEq(vm.getRecordedLogs().length, 0);
    }

    function test_revokeEntityRole_onlyAffectsThatRole() public {
        er.grantEntityRole(E1, BUYER_ROLE);
        er.grantEntityRole(E1, SELLER_ROLE);
        er.revokeEntityRole(E1, BUYER_ROLE);
        assertTrue(er.entityHasRole(E1, SELLER_ROLE));
    }

    function test_revokeEntityRole_revertsForNonOperator() public {
        bytes32 op = er.OPERATOR_ROLE();
        _unauthorized(stranger, op);
        vm.prank(stranger);
        er.revokeEntityRole(E1, SELLER_ROLE);
    }

    function test_revokeEntityRole_revertsOnEmptyEntity() public {
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.revokeEntityRole(bytes32(0), SELLER_ROLE);
    }

    function test_zeroEntity_meansNoEntity_cannotBeLinkedOrGrantedAnything() public {
        bytes32[3] memory roles = [SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE];
        for (uint256 i; i < roles.length; i++) {
            vm.expectRevert(EntityRegistry.EmptyEntity.selector);
            er.grantEntityRole(bytes32(0), roles[i]);
            vm.expectRevert(EntityRegistry.EmptyEntity.selector);
            er.revokeEntityRole(bytes32(0), roles[i]);
            assertFalse(er.entityHasRole(bytes32(0), roles[i]));
        }
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.link(w1, bytes32(0));
    }

    function test_ownerEntity_canBeLinkedToWallets() public {
        vm.expectEmit(true, true, false, true);
        emit EntityRegistry.WalletLinked(w1, OWNER_ENTITY);
        vm.prank(operator);
        er.link(w1, OWNER_ENTITY);

        assertEq(er.entityOf(w1), OWNER_ENTITY);
        assertEq(er.getAddress(OWNER_ENTITY), w1);
        er.checkAddress(w1);
        assertEq(er.getAddresses(OWNER_ENTITY).length, 1);
    }

    function test_ownerEntity_canHaveSeveralWalletsAndUnlink() public {
        er.link(w1, OWNER_ENTITY);
        er.link(w2, OWNER_ENTITY);
        er.unlink(w1);
        assertEq(er.entityOf(w1), bytes32(0));
        vm.expectRevert(EntityRegistry.CannotUnlinkLastAddress.selector);
        er.unlink(w2);
    }

    function test_ownerEntity_cannotBeGrantedOrRevokedAnyRole() public {
        bytes32[3] memory roles = [SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE];
        for (uint256 i; i < roles.length; i++) {
            vm.expectRevert(EntityRegistry.ReservedEntity.selector);
            er.grantEntityRole(OWNER_ENTITY, roles[i]);
            vm.expectRevert(EntityRegistry.ReservedEntity.selector);
            vm.prank(operator);
            er.revokeEntityRole(OWNER_ENTITY, roles[i]);
            assertFalse(er.entityHasRole(OWNER_ENTITY, roles[i]));
        }
    }

    function test_ownerEntity_walletsFailEveryRoleCheck() public {
        er.link(w1, OWNER_ENTITY);
        bytes32[3] memory roles = [SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE];
        for (uint256 i; i < roles.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, roles[i], w1));
            er.checkEntityRole(w1, roles[i]);
        }
    }

    function test_unlinkedWallet_failsEveryRoleCheck() public {
        bytes32[3] memory roles = [SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE];
        for (uint256 i; i < roles.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, roles[i], w1));
            er.checkEntityRole(w1, roles[i]);
        }
    }

    function test_revokeEntityRole_revertsOnUnknownRole() public {
        bytes32 bogus = keccak256("BOGUS_ROLE");
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnknownRole.selector, bogus));
        er.revokeEntityRole(E1, bogus);
    }

    function test_checkEntityRole_passesForEveryWalletOfTheEntity() public {
        er.link(w1, E1);
        er.link(w2, E1);
        er.grantEntityRole(E1, SELLER_ROLE);

        er.checkEntityRole(w1, SELLER_ROLE);
        er.checkEntityRole(w2, SELLER_ROLE);
    }

    function test_checkEntityRole_revertsForUnlinkedWallet() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, w1));
        er.checkEntityRole(w1, SELLER_ROLE);
    }

    function test_checkEntityRole_revertsWhenEntityLacksRole() public {
        er.link(w1, E1);
        er.grantEntityRole(E1, SELLER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, w1));
        er.checkEntityRole(w1, BUYER_ROLE);
    }

    function test_checkEntityRole_revertsAfterRoleRevoked() public {
        er.link(w1, E1);
        er.grantEntityRole(E1, SELLER_ROLE);
        er.revokeEntityRole(E1, SELLER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, w1));
        er.checkEntityRole(w1, SELLER_ROLE);
    }

    function test_checkEntityRole_roleGrantedBeforeLinkApplies() public {
        er.grantEntityRole(E1, SELLER_ROLE);
        er.link(w1, E1);
        er.checkEntityRole(w1, SELLER_ROLE);
    }

    function test_checkEntityRole_unlinkedWalletLosesRole() public {
        er.link(w1, E1);
        er.link(w2, E1);
        er.grantEntityRole(E1, SELLER_ROLE);
        er.unlink(w1);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, SELLER_ROLE, w1));
        er.checkEntityRole(w1, SELLER_ROLE);
    }

    function test_checkAddress() public {
        er.link(w1, E1);
        er.checkAddress(w1);

        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnverifiedParty.selector, w2));
        er.checkAddress(w2);
    }

    function test_checkSame_revertsForSameEntity() public {
        er.link(w1, E1);
        er.link(w2, E1);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.SameEntity.selector, w1, w2));
        er.checkSame(w1, w2);
    }

    function test_checkSame_revertsForSameWallet() public {
        er.link(w1, E1);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.SameEntity.selector, w1, w1));
        er.checkSame(w1, w1);
    }

    function test_checkSame_passesForDifferentEntities() public {
        er.link(w1, E1);
        er.link(w2, E2);
        er.checkSame(w1, w2);
    }

    function test_checkSame_passesIfEitherOrBothAreUnlinked() public view {
        // unverified wallets are not "the same entity" - rejecting them is checkAddress's job
        er.checkSame(w1, w2);
    }

    function test_entityOf_isZeroForUnknownWallet() public view {
        assertEq(er.entityOf(stranger), bytes32(0));
    }

    function test_getAddress_returnsAWalletOfTheEntity() public {
        er.link(w1, E1);
        assertEq(er.getAddress(E1), w1);
    }

    function test_getAddress_revertsOnEmptyEntity() public {
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.getAddress(bytes32(0));
    }

    function test_getAddress_revertsOnUnknownEntity() public {
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.UnknownEntity.selector, E1));
        er.getAddress(E1);
    }

    function test_getAddresses_listsAllWallets() public {
        er.link(w1, E1);
        er.link(w2, E1);
        er.link(w3, E2);
        address[] memory list = er.getAddresses(E1);
        assertEq(list.length, 2);
        assertEq(list[0], w1);
        assertEq(list[1], w2);
        assertEq(er.getAddresses(E2).length, 1);
    }

    function test_getAddresses_emptyForUnknownEntityAndRevertsOnZero() public {
        assertEq(er.getAddresses(E1).length, 0);
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        er.getAddresses(bytes32(0));
    }

    function test_supportsAccessControlInterface() public view {
        assertTrue(er.supportsInterface(type(IAccessControl).interfaceId));
    }
}
