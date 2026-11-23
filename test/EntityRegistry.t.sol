// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test } from "forge-std/Test.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { EntityRegistry } from "../src/EntityRegistry.sol";
import { ZeroAddress } from "../src/InvoiceTypes.sol";

contract EntityRegistryTest is Test {
    event WalletLinked(address indexed wallet, bytes32 indexed entityId);
    event WalletUnlinked(address indexed wallet, bytes32 indexed entityId);

    EntityRegistry internal reg;

    address internal admin = makeAddr("admin");
    address internal operator = makeAddr("operator");

    bytes32 internal operatorRole;
    bytes32 internal adminRole;

    function setUp() public {
        vm.prank(admin);
        reg = new EntityRegistry();
        operatorRole = reg.OPERATOR_ROLE();
        adminRole = reg.DEFAULT_ADMIN_ROLE();

        vm.prank(admin);
        reg.grantRole(operatorRole, operator);
    }

    function _unauthorized(address who, bytes32 role) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, who, role);
    }

    function _link(address wallet, bytes32 entity) internal {
        vm.prank(operator);
        reg.link(wallet, entity);
    }

    function test_deployment_Roles() public view {
        assertTrue(reg.hasRole(adminRole, admin));
        assertTrue(reg.hasRole(operatorRole, operator));
        // the admin only manages roles; it cannot link wallets unless it also holds the operator role
        assertFalse(reg.hasRole(operatorRole, admin));
    }

    function test_link_LinksWalletAndEmits(address wallet, bytes32 entity) public {
        vm.assume(wallet != address(0) && entity != bytes32(0));

        vm.expectEmit(true, true, false, true, address(reg));
        emit WalletLinked(wallet, entity);
        _link(wallet, entity);

        assertEq(reg.entityOf(wallet), entity);
    }

    function test_link_ManyWalletsCanShareOneEntity(address a, address b, bytes32 entity) public {
        vm.assume(a != address(0) && b != address(0) && a != b && entity != bytes32(0));

        _link(a, entity);
        _link(b, entity);

        assertEq(reg.entityOf(a), entity);
        assertEq(reg.entityOf(b), entity);
    }

    function test_link_UnlinkedWalletIsUnverified(address wallet) public view {
        assertEq(reg.entityOf(wallet), bytes32(0));
    }

    /// Covers strangers and the admin (who has no operator role).
    function test_link_RevertsForNonOperator(address caller, address wallet, bytes32 entity) public {
        vm.assume(caller != operator);

        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller, operatorRole));
        reg.link(wallet, entity);

        assertEq(reg.entityOf(wallet), bytes32(0));
    }

    function test_link_RevertsForZeroWallet(bytes32 entity) public {
        vm.prank(operator);
        vm.expectRevert(ZeroAddress.selector);
        reg.link(address(0), entity);
    }

    function test_link_RevertsForEmptyEntity(address wallet) public {
        vm.assume(wallet != address(0));

        vm.prank(operator);
        vm.expectRevert(EntityRegistry.EmptyEntity.selector);
        reg.link(wallet, bytes32(0));
    }

    /// A wallet cannot be silently moved to another entity, or linked twice to the same one.
    function test_link_RevertsWhenAlreadyLinked(address wallet, bytes32 first, bytes32 second) public {
        vm.assume(wallet != address(0) && first != bytes32(0) && second != bytes32(0));
        _link(wallet, first);

        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.AlreadyLinked.selector, wallet, first));
        reg.link(wallet, second);

        assertEq(reg.entityOf(wallet), first);
    }

    function test_unlink_ClearsWalletAndEmits(address wallet, bytes32 entity) public {
        vm.assume(wallet != address(0) && entity != bytes32(0));
        _link(wallet, entity);

        vm.expectEmit(true, true, false, true, address(reg));
        emit WalletUnlinked(wallet, entity);
        vm.prank(operator);
        reg.unlink(wallet);

        assertEq(reg.entityOf(wallet), bytes32(0));
    }

    function test_unlink_OnlyAffectsThatWallet(address a, address b, bytes32 entity) public {
        vm.assume(a != address(0) && b != address(0) && a != b && entity != bytes32(0));
        _link(a, entity);
        _link(b, entity);

        vm.prank(operator);
        reg.unlink(a);

        assertEq(reg.entityOf(a), bytes32(0));
        assertEq(reg.entityOf(b), entity);
    }

    function test_unlink_RevertsWhenNotLinked(address wallet) public {
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.NotLinked.selector, wallet));
        reg.unlink(wallet);
    }

    function test_unlink_RevertsForNonOperator(address caller, address wallet, bytes32 entity) public {
        vm.assume(caller != operator && wallet != address(0) && entity != bytes32(0));
        _link(wallet, entity);

        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller, operatorRole));
        reg.unlink(wallet);

        assertEq(reg.entityOf(wallet), entity);
    }

    /// The supported way to move a wallet between entities: unlink first, then link.
    function test_unlink_ThenRelinkToDifferentEntity(address wallet, bytes32 first, bytes32 second) public {
        vm.assume(wallet != address(0) && first != bytes32(0) && second != bytes32(0));
        _link(wallet, first);

        vm.startPrank(operator);
        reg.unlink(wallet);
        reg.link(wallet, second);
        vm.stopPrank();

        assertEq(reg.entityOf(wallet), second);
    }

    function test_roles_AdminGrantsAndRevokesOperator(address newOperator, address wallet, bytes32 entity) public {
        vm.assume(newOperator != operator && wallet != address(0) && entity != bytes32(0));

        vm.prank(admin);
        reg.grantRole(operatorRole, newOperator);
        vm.prank(newOperator);
        reg.link(wallet, entity);
        assertEq(reg.entityOf(wallet), entity);

        vm.prank(admin);
        reg.revokeRole(operatorRole, newOperator);
        vm.prank(newOperator);
        vm.expectRevert(_unauthorized(newOperator, operatorRole));
        reg.unlink(wallet);
    }

    function test_roles_OperatorCannotGrantRoles(address other) public {
        vm.prank(operator);
        vm.expectRevert(_unauthorized(operator, adminRole));
        reg.grantRole(operatorRole, other);
    }
}
