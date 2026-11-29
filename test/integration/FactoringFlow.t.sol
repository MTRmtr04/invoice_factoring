// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test, console } from "forge-std/Test.sol";
import { StdInvariant } from "forge-std/StdInvariant.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { BaseTest } from "../utils/BaseTest.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";
import { DeployScript } from "../../script/Deploy.s.sol";
import { EntityRegistry } from "../../src/EntityRegistry.sol";
import { InvoiceNFT } from "../../src/InvoiceNFT.sol";
import { FactoringPoolNFT } from "../../src/FactoringPoolNFT.sol";
import { InvoiceRegistry } from "../../src/InvoiceRegistry.sol";
import { NonTransferable } from "../../src/NonTransferable.sol";
import { Invoice, Pool, Status, WrongStatus, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, getKey, OWNER_ENTITY } from "../../src/InvoiceTypes.sol";


contract DeploymentIntegrationTest is Test {
    uint256 internal constant DEPLOYER_KEY = 0xA11CE;
    address internal deployer;

    EntityRegistry internal entities;
    InvoiceNFT internal inft;
    FactoringPoolNFT internal pnft;
    InvoiceRegistry internal reg;
    MockERC20 internal token;

    function setUp() public {
        deployer = vm.addr(DEPLOYER_KEY);
        token = new MockERC20();
        vm.setEnv("PRIVATE_KEY", vm.toString(DEPLOYER_KEY));
        vm.setEnv("PAYMENT_TOKEN", vm.toString(address(token)));
        (entities, inft, pnft, reg) = new DeployScript().run();
    }

    function test_deploy_wiresAllContractsTogether() public view {
        assertEq(address(reg.entities()), address(entities));
        assertEq(address(reg.inft()), address(inft));
        assertEq(address(reg.pnft()), address(pnft));
        assertEq(address(reg.paymentToken()), address(token));
        assertEq(address(inft.entities()), address(entities));
        assertEq(address(pnft.entities()), address(entities));
        assertEq(address(pnft.invoices()), address(inft));
    }

    function test_deploy_registryIsTheWalletOfThePlatformEntity() public view {
        assertEq(entities.entityOf(address(reg)), OWNER_ENTITY);
        assertEq(entities.getAddress(OWNER_ENTITY), address(reg));
        assertFalse(entities.entityHasRole(OWNER_ENTITY, SELLER_ROLE));
        assertFalse(entities.entityHasRole(OWNER_ENTITY, BUYER_ROLE));
        assertFalse(entities.entityHasRole(OWNER_ENTITY, FINANCIER_ROLE));
    }

    function test_deploy_registryAndPoolHaveExactlyTheRolesTheyNeed() public view {
        assertTrue(inft.hasRole(inft.MINTER_ROLE(), address(reg)));
        assertTrue(inft.hasRole(inft.UPDATER_ROLE(), address(reg)));
        assertTrue(inft.hasRole(inft.UPDATER_ROLE(), address(pnft)));
        assertFalse(inft.hasRole(inft.MINTER_ROLE(), address(pnft)));
        assertEq(pnft.owner(), address(reg));
    }

    function test_deploy_deployerKeepsNoOperationalPowerOverInvoices() public view {
        assertFalse(inft.hasRole(inft.MINTER_ROLE(), deployer));
        assertFalse(inft.hasRole(inft.UPDATER_ROLE(), deployer));

        assertTrue(reg.hasRole(reg.OWNER_ROLE(), deployer));
        assertTrue(entities.hasRole(entities.OPERATOR_ROLE(), deployer));
        assertTrue(inft.hasRole(inft.DEFAULT_ADMIN_ROLE(), deployer));
    }

    function test_deploy_deployerCannotMintOrRewriteInvoices() public {
        bytes32 minter = inft.MINTER_ROLE();
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, deployer, minter));
        vm.prank(deployer);
        inft.mint(address(1), address(2), 1, 1, "x", "y");

        bytes32 updater = inft.UPDATER_ROLE();
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, deployer, updater));
        vm.prank(deployer);
        inft.setStatus(1, Status.SETTLED);
    }

    function test_deploy_systemWorksEndToEnd() public {
        address s = makeAddr("s");
        address b = makeAddr("b");
        address f = makeAddr("f");
        vm.startPrank(deployer);
        entities.link(s, keccak256("S"));
        entities.link(b, keccak256("B"));
        entities.link(f, keccak256("F"));
        entities.grantEntityRole(keccak256("S"), SELLER_ROLE);
        entities.grantEntityRole(keccak256("B"), BUYER_ROLE);
        entities.grantEntityRole(keccak256("F"), FINANCIER_ROLE);
        vm.stopPrank();

        vm.prank(s);
        uint256 id = reg.tokeniseInvoice(b, 100e18, uint64(block.timestamp + 1 days), "N1", "ipfs://1");
        vm.prank(b);
        reg.confirmInvoice(id);
        assertEq(uint8(inft.getStatus(id)), uint8(Status.CONFIRMED));
    }
}

contract FactoringFlowIntegrationTest is BaseTest {

    function test_fullLifecycle_singleInvoice() public {
        // 1. seller tokenises
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-001");
        assertEq(uint8(_status(id)), uint8(Status.PENDING));
        assertEq(inft.entityOwnerOf(id), OWNER_ENTITY);

        // 2. buyer confirms -> NFT belongs to the seller entity
        vm.prank(buyer);
        reg.confirmInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.CONFIRMED));
        assertEq(inft.entityOwnerOf(id), SELLER_ENT);

        // 3. financier pools it
        uint256 poolId = _pool(financier, _ids(id));
        assertEq(uint8(_status(id)), uint8(Status.POOLED));
        assertEq(pnft.entityOwnerOf(poolId), OWNER_ENTITY);
        assertEq(inft.entityOwnerOf(id), SELLER_ENT); // seller still owns the invoice until it is funded

        // 4. financier deposits and funds -> seller gets 90%, NFTs go to the financier
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);
        assertEq(uint8(_status(id)), uint8(Status.FUNDED));
        assertEq(inft.entityOwnerOf(id), FIN_ENT);
        assertEq(pnft.entityOwnerOf(poolId), FIN_ENT);
        assertEq(reg.claimable(SELLER_ENT), 900e18);
        assertEq(reg.claimable(FIN_ENT), 0);

        // 5. seller cashes out real tokens
        vm.prank(seller);
        reg.withdraw(900e18);
        assertEq(token.balanceOf(seller), 900e18);

        // 6. buyer pays the full invoice at maturity
        vm.warp(due);
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.SETTLED));
        assertEq(reg.claimable(FIN_ENT), 999e18);
        assertEq(reg.claimable(OWNER_ENTITY), 1e18);

        // 7. financier and platform withdraw
        vm.prank(financier);
        reg.withdraw(999e18);
        reg.withdraw(1e18); // this contract is the platform owner
        assertEq(token.balanceOf(financier), 999e18);
        assertEq(token.balanceOf(address(this)), 1e18);

        // everyone is paid out, nothing is left in the registry
        assertEq(token.balanceOf(address(reg)), 0);
        assertEq(token.balanceOf(seller) + token.balanceOf(financier) + token.balanceOf(address(this)), 1_900e18);
        _assertSolvent();
    }

    function test_pool_withInvoicesFromDifferentBuyers() public {
        uint256 a = _confirmed(seller, buyer, VALUE, due, "A");
        uint256 b = _confirmed(seller, buyer2, 500e18, due, "B");

        uint256 poolId = _pool(financier, _ids(a, b));
        _deposit(financier, 1_350e18); // 900 + 450
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(reg.claimable(SELLER_ENT), 1_350e18);
        assertEq(inft.entityOwnerOf(a), FIN_ENT);
        assertEq(inft.entityOwnerOf(b), FIN_ENT);

        // buyers settle independently
        _deposit(buyer, 1_000e18);
        _deposit(buyer2, 500e18);
        vm.prank(buyer);
        reg.settleInvoice(a);
        assertEq(uint8(_status(a)), uint8(Status.SETTLED));
        assertEq(uint8(_status(b)), uint8(Status.FUNDED));
        vm.prank(buyer2);
        reg.settleInvoice(b);

        assertEq(reg.claimable(OWNER_ENTITY), 1.5e18);
        assertEq(reg.claimable(FIN_ENT), 1_500e18 - 1.5e18);
        _assertSolvent();
    }

    function test_pool_withFiveInvoicesIsTheMaximum() public {
        uint256[] memory ids = new uint256[](5);
        for (uint256 i = 0; i < 5; i++) ids[i] = _confirmed(vm.toString(i));
        uint256 poolId = _pool(financier, ids);
        _deposit(financier, 5 * 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);
        for (uint256 i = 0; i < 5; i++) assertEq(uint8(_status(ids[i])), uint8(Status.FUNDED));
        assertEq(reg.claimable(SELLER_ENT), 4_500e18);
    }

    function test_entityWithManyWallets_actsAsOneParty() public {
        // seller tokenises with wallet 1, withdraws with wallet 2
        uint256 id = _confirmed("INV-1");

        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.prank(sellerAlt);
        reg.withdraw(900e18);
        assertEq(token.balanceOf(sellerAlt), 900e18);

        // the same number from the other wallet is still the same invoice
        bytes32 key = getKey(SELLER_ENT, BUYER_ENT, "INV-1");
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, id));
        vm.prank(sellerAlt);
        reg.tokeniseInvoice(buyer, VALUE, due, "INV-1", URI);
    }

    function test_walletRotation_newWalletInheritsEverything() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");

        // rotate the buyer's key: new wallet is linked, old one removed
        address buyerNew = makeAddr("buyerNew");
        entities.link(buyerNew, BUYER_ENT);
        entities.link(makeAddr("spare"), BUYER_ENT);
        entities.unlink(buyer);

        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, buyer));
        reg.confirmInvoice(id);

        vm.prank(buyerNew);
        reg.confirmInvoice(id);
        assertEq(uint8(_status(id)), uint8(Status.CONFIRMED));
    }

    function test_rejectedInvoice_isDeadEndAndKeepsItsNumberReserved() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.prank(buyer);
        reg.rejectInvoice(id);

        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.CONFIRMED, Status.REJECTED));
        vm.prank(financier);
        reg.spinUpPool(_ids(id));

        // documented behaviour: the number cannot be re-used, the seller must issue a new one (e.g. INV-1b)
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, getKey(SELLER_ENT, BUYER_ENT, "INV-1"), id));
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, due, "INV-1", URI);
        _tokenise(seller, buyer, VALUE, due, "INV-1b");
    }

    function test_buyerNeverSettles_financierLosesAndInvoiceIsMarkedDefaulted() public {
        uint256 id = _confirmed("INV-1");
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.warp(due + 1);
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.InvoiceOverdue.selector, id));
        reg.settleInvoice(id);

        // anybody can record the default, and it sticks
        vm.prank(outsider);
        reg.markDefaulted(id);
        assertEq(uint8(_status(id)), uint8(Status.DEFAULTED));
        assertEq(inft.entityOwnerOf(id), FIN_ENT, "the financier still holds the (now defaulted) invoice NFT");

        // the seller keeps the advance and the buyer still owns their deposit
        assertEq(reg.claimable(SELLER_ENT), 900e18);
        assertEq(reg.claimable(BUYER_ENT), VALUE);
        _assertSolvent();
    }

    function test_financierNeverFunds_invoicesAreStuckUntilPoolIsCancelled() public {
        uint256 id = _confirmed("INV-1");
        uint256 poolId = _pool(financier, _ids(id));

        // another financier cannot pool or cancel
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.CONFIRMED, Status.POOLED));
        vm.prank(financier2);
        reg.spinUpPool(_ids(id));
        vm.expectRevert(abi.encodeWithSelector(InvoiceRegistry.NotAllowedToCancel.selector, poolId, financier2));
        vm.prank(financier2);
        reg.cancelPool(poolId);

        // the pooling financier can release it...
        vm.prank(financier);
        reg.cancelPool(poolId);

        // ...and a different financier funds it
        uint256 poolId2 = _pool(financier2, _ids(id));
        _deposit(financier2, 900e18);
        vm.prank(financier2);
        reg.fundPool(poolId2);
        assertEq(inft.entityOwnerOf(id), FIN2_ENT);
        assertEq(reg.claimable(SELLER_ENT), 900e18);
    }

    function test_partialDefault_inPool_otherInvoicesStillFundedAndSettleable() public {
        uint256 early = _confirmed(seller, buyer, VALUE, uint64(block.timestamp + 3 days), "EARLY");
        uint256 late = _confirmed("LATE");
    
        uint256 poolId = _pool(financier, _ids(early, late));
        _deposit(financier, 2_000e18);

        vm.warp(block.timestamp + 4 days);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(uint8(_status(early)), uint8(Status.DEFAULTED));
        assertEq(uint8(_status(late)), uint8(Status.FUNDED));
        assertEq(reg.claimable(FIN_ENT), 1_100e18);

        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(late);
        assertEq(uint8(_status(late)), uint8(Status.SETTLED));
        assertEq(reg.claimable(FIN_ENT), 1_100e18 + 999e18);
        _assertSolvent();
    }

    function test_defaultedInvoice_cannotBeConfirmedPooledOrSettled() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        vm.warp(due + 1);
        reg.markDefaulted(id);

        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.PENDING, Status.DEFAULTED));
        vm.prank(buyer);
        reg.confirmInvoice(id);

        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.CONFIRMED, Status.DEFAULTED));
        vm.prank(financier);
        reg.spinUpPool(_ids(id));

        _deposit(buyer, VALUE);
        vm.expectRevert(abi.encodeWithSelector(WrongStatus.selector, id, Status.FUNDED, Status.DEFAULTED));
        vm.prank(buyer);
        reg.settleInvoice(id);
    }

    function test_revokedBuyerRole_blocksConfirmAndSettle() public {
        uint256 id = _tokenise(seller, buyer, VALUE, due, "INV-1");
        entities.revokeEntityRole(BUYER_ENT, BUYER_ROLE);
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, buyer));
        vm.prank(buyer);
        reg.confirmInvoice(id);

        // and no new invoices can be addressed to that buyer
        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, BUYER_ROLE, buyer));
        vm.prank(seller);
        reg.tokeniseInvoice(buyer, VALUE, due, "INV-2", URI);
    }

    function test_revokedFinancierRole_blocksFundingButNotWithdrawal() public {
        uint256 id = _confirmed("INV-1");
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        entities.revokeEntityRole(FIN_ENT, FINANCIER_ROLE);

        vm.expectRevert(abi.encodeWithSelector(EntityRegistry.MissingRole.selector, FINANCIER_ROLE, financier));
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.prank(financier);
        reg.withdraw(900e18); // funds are never trapped by a role change
        assertEq(token.balanceOf(financier), 900e18);
    }

    function test_nfts_neverLeaveTheRegistry_andCannotBeMovedByUsers() public {
        uint256 id = _confirmed("INV-1");
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);

        assertEq(inft.ownerOf(id), address(reg));
        assertEq(pnft.ownerOf(poolId), address(reg));

        // the registry itself exposes no transfer, and the entity owners cannot move tokens through the NFTs
        vm.startPrank(financier);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        inft.transferFrom(financier, outsider, id);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        inft.approve(outsider, id);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        pnft.setApprovalForAll(outsider, true);
        vm.stopPrank();

        // not even the registry (holder of the token) can transfer it
        vm.prank(address(reg));
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        inft.transferFrom(address(reg), outsider, id);

        // nobody but the registry can move entity ownership or change status
        vm.startPrank(outsider);
        vm.expectRevert();
        inft.move(FIN_ENT, OWNER_ENTITY, id);
        vm.expectRevert();
        inft.setStatus(id, Status.SETTLED);
        vm.expectRevert();
        pnft.move(FIN_ENT, OWNER_ENTITY, poolId);
        vm.expectRevert();
        pnft.spinUp(FIN_ENT, _ids(id));
        vm.expectRevert();
        pnft.cancel(poolId);
        vm.stopPrank();
    }

    function test_ownershipTransfer_movesRightToCollectFees() public {
        uint256 id = _confirmed("INV-1");
        uint256 poolId = _pool(financier, _ids(id));
        _deposit(financier, 900e18);
        vm.prank(financier);
        reg.fundPool(poolId);
        _deposit(buyer, VALUE);
        vm.prank(buyer);
        reg.settleInvoice(id);

        address newOwner = makeAddr("newOwner");
        reg.transferOwnership(newOwner);

        vm.prank(newOwner);
        reg.withdraw(1e18);
        assertEq(token.balanceOf(newOwner), 1e18);
        assertEq(reg.claimable(OWNER_ENTITY), 0);
        _assertSolvent();
    }

    function testFuzz_endToEnd_noValueCreatedOrLost(uint96 value, uint32 waitTime) public {
        value = uint96(bound(value, 1, type(uint96).max));
        waitTime = uint32(bound(waitTime, 0, 30 days));

        uint256 id = _tokenise(seller, buyer, value, due, "FUZZ");
        vm.prank(buyer);
        reg.confirmInvoice(id);
        uint256 poolId = _pool(financier, _ids(id));

        uint256 advance = (uint256(value) * 90) / 100;
        if (advance > 0) _deposit(financier, advance);
        vm.prank(financier);
        reg.fundPool(poolId);

        vm.warp(block.timestamp + waitTime); // always <= due
        _deposit(buyer, value);
        vm.prank(buyer);
        reg.settleInvoice(id);

        // collect everything
        uint256 sellerBal = reg.claimable(SELLER_ENT);
        uint256 finBal = reg.claimable(FIN_ENT);
        uint256 platBal = reg.claimable(OWNER_ENTITY);
        assertEq(sellerBal, advance);
        assertEq(sellerBal + finBal + platBal, advance + value, "ledger total == deposits");

        if (sellerBal > 0) {
            vm.prank(seller);
            reg.withdraw(sellerBal);
        }
        vm.prank(financier);
        reg.withdraw(finBal);
        if (platBal > 0) reg.withdraw(platBal);

        assertEq(token.balanceOf(address(reg)), 0);
        assertEq(token.balanceOf(seller) + token.balanceOf(financier) + token.balanceOf(address(this)), uint256(value) + advance);
    }
}

contract RegistryHandler is Test {
    InvoiceRegistry internal reg;
    InvoiceNFT internal inft;
    FactoringPoolNFT internal pnft;
    MockERC20 internal token;

    address[] internal sellers;
    address[] internal buyers;
    address[] internal financiers;
    address[] internal everyone;

    uint256 internal counter;
    uint256[] public invoiceIds;
    uint256[] public poolIds;

    uint256 public totalDeposited;
    uint256 public totalWithdrawn;
    uint256 public settled;
    uint256 public funded;

    constructor(InvoiceRegistry reg_, InvoiceNFT inft_, FactoringPoolNFT pnft_, MockERC20 token_, address[] memory sellers_, address[] memory buyers_, address[] memory financiers_) {
        reg = reg_;
        inft = inft_;
        pnft = pnft_;
        token = token_;
        sellers = sellers_;
        buyers = buyers_;
        financiers = financiers_;
        for (uint256 i; i < sellers_.length; i++) everyone.push(sellers_[i]);
        for (uint256 i; i < buyers_.length; i++) everyone.push(buyers_[i]);
        for (uint256 i; i < financiers_.length; i++) everyone.push(financiers_[i]);
    }

    function invoiceCount() external view returns (uint256) {
        return invoiceIds.length;
    }

    function _depositFor(address a, uint256 amount) internal {
        token.mint(a, amount);
        vm.startPrank(a);
        token.approve(address(reg), amount);
        reg.deposit(amount);
        vm.stopPrank();
        totalDeposited += amount;
    }

    function deposit(uint256 who, uint256 amount) external {
        _depositFor(everyone[who % everyone.length], bound(amount, 1, 5_000e18));
    }

    function withdraw(uint256 who, uint256 amount) external {
        address a = everyone[who % everyone.length];
        uint256 bal = reg.claimable(reg.entities().entityOf(a));
        if (bal == 0) return;
        amount = bound(amount, 1, bal);
        vm.prank(a);
        reg.withdraw(amount);
        totalWithdrawn += amount;
    }

    function issueConfirmAndPool(uint256 s, uint256 b, uint256 f, uint96 value, uint256 days_) external {
        address seller = sellers[s % sellers.length];
        address buyer = buyers[b % buyers.length];
        address fin = financiers[f % financiers.length];
        value = uint96(bound(value, 1, 10_000e18));
        days_ = bound(days_, 1, 60);

        vm.prank(seller);
        uint256 id = reg.tokeniseInvoice(buyer, value, uint64(block.timestamp + days_ * 1 days), vm.toString(++counter), "uri");
        invoiceIds.push(id);

        vm.prank(buyer);
        reg.confirmInvoice(id);

        uint256[] memory ids = new uint256[](1);
        ids[0] = id;
        vm.prank(fin);
        poolIds.push(reg.spinUpPool(ids));
    }

    function fund(uint256 p) external {
        if (poolIds.length == 0) return;
        uint256 poolId = poolIds[p % poolIds.length];
        Pool memory pool;
        try pnft.getPool(poolId) returns (Pool memory got) {
            pool = got;
        } catch {
            return;
        }
        address fin = reg.entities().getAddress(pool.financier);
        uint256 need;
        for (uint256 i; i < pool.invoiceIds.length; i++) need += (uint256(inft.getDataById(pool.invoiceIds[i]).value) * 90) / 100;
        if (need > 0) _depositFor(fin, need);
        vm.prank(fin);
        try reg.fundPool(poolId) {
            funded++;
        } catch { }
    }

    function cancel(uint256 p) external {
        if (poolIds.length == 0) return;
        uint256 poolId = poolIds[p % poolIds.length];
        Pool memory pool;
        try pnft.getPool(poolId) returns (Pool memory got) {
            pool = got;
        } catch {
            return;
        }
        address fin = reg.entities().getAddress(pool.financier);
        vm.prank(fin);
        try reg.cancelPool(poolId) { } catch { }
    }

    function settle(uint256 i) external {
        if (invoiceIds.length == 0) return;
        uint256 id = invoiceIds[i % invoiceIds.length];
        Invoice memory inv = inft.getDataById(id);
        address buyer = reg.entities().getAddress(inv.buyer);
        _depositFor(buyer, inv.value);
        vm.prank(buyer);
        try reg.settleInvoice(id) {
            settled++;
        } catch { }
    }

    function markDefaulted(uint256 i) external {
        if (invoiceIds.length == 0) return;
        try reg.markDefaulted(invoiceIds[i % invoiceIds.length]) { } catch { }
    }

    function warp(uint256 secs) external {
        vm.warp(block.timestamp + bound(secs, 0, 20 days));
    }
}

contract RegistryInvariantTest is StdInvariant, BaseTest {
    RegistryHandler internal handler;

    function setUp() public override {
        super.setUp();

        address[] memory s = new address[](1);
        s[0] = seller;
        address[] memory b = new address[](2);
        b[0] = buyer;
        b[1] = buyer2;
        address[] memory f = new address[](2);
        f[0] = financier;
        f[1] = financier2;

        handler = new RegistryHandler(reg, inft, pnft, token, s, b, f);
        targetContract(address(handler));
    }

    /// Every token in the registry is backed by exactly one ledger entry.
    function invariant_ledgerMatchesTokenBalance() public view {
        _assertSolvent();
    }

    /// Tokens in the registry == everything deposited minus everything withdrawn.
    function invariant_tokenFlowIsConserved() public view {
        assertEq(token.balanceOf(address(reg)), handler.totalDeposited() - handler.totalWithdrawn());
    }

    /// Sanity check on the handler itself: the interesting paths must actually be exercised.
    function invariant_callSummary() public view {
        console.log("invoices:", handler.invoiceCount(), "funded:", handler.funded());
        console.log("settled:", handler.settled());
    }

    /// An invoice's entity owner always matches its status.
    function invariant_ownershipMatchesStatus() public view {
        uint256 n = handler.invoiceCount();
        for (uint256 i = 0; i < n; i++) {
            uint256 id = handler.invoiceIds(i);
            Invoice memory inv = inft.getDataById(id);
            bytes32 owner = inft.entityOwnerOf(id);

            if (inv.status == Status.PENDING || inv.status == Status.REJECTED) {
                assertEq(owner, OWNER_ENTITY);
            } else if (inv.status == Status.CONFIRMED || inv.status == Status.POOLED) {
                assertEq(owner, inv.seller);
            } else if (inv.status == Status.FUNDED || inv.status == Status.SETTLED) {
                assertTrue(owner == FIN_ENT || owner == FIN2_ENT);
            }
            // the ERC721 holder never changes
            assertEq(inft.ownerOf(id), address(reg));
        }
    }
}
