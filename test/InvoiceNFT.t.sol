// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { Test } from "forge-std/Test.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { InvoiceNFT } from "../src/InvoiceNFT.sol";
import { NonTransferable } from "../src/NonTransferable.sol";
import { EntityRegistry } from "../src/EntityRegistry.sol";
import { IEntityRegistry } from "../src/interfaces/IEntityRegistry.sol";
import { Invoice, Status, getKey, ZeroAddress } from "../src/InvoiceTypes.sol";

contract InvoiceNFTTest is Test {
    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event StatusChanged(uint256 indexed tokenId, Status oldStatus, Status newStatus);

    InvoiceNFT internal nft;
    EntityRegistry internal entities;

    address internal owner = makeAddr("registry"); // deploys the NFT, so it is the owner
    address internal admin = makeAddr("admin");
    address internal operator = makeAddr("operator");

    // Two wallets per legal entity, plus a second seller entity and a second buyer entity.
    address internal seller = makeAddr("seller");
    address internal seller2 = makeAddr("seller2");
    address internal buyer = makeAddr("buyer");
    address internal buyer2 = makeAddr("buyer2");
    address internal otherSeller = makeAddr("otherSeller");
    address internal otherBuyer = makeAddr("otherBuyer");

    bytes32 internal constant SELLER_ENTITY = keccak256("seller-entity");
    bytes32 internal constant BUYER_ENTITY = keccak256("buyer-entity");
    bytes32 internal constant OTHER_SELLER_ENTITY = keccak256("other-seller-entity");
    bytes32 internal constant OTHER_BUYER_ENTITY = keccak256("other-buyer-entity");

    string internal constant URI = "ipfs://bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    uint8 internal constant STATUS_COUNT = uint8(type(Status).max) + 1;
    uint256 internal _nonce;

    // Note: fuzzed callers exclude address(0) because no one can send a transaction from it.

    function setUp() public {
        vm.prank(admin);
        entities = new EntityRegistry();
        bytes32 operatorRole = entities.OPERATOR_ROLE();
        vm.prank(admin);
        entities.grantRole(operatorRole, operator);

        _link(seller, SELLER_ENTITY);
        _link(seller2, SELLER_ENTITY);
        _link(buyer, BUYER_ENTITY);
        _link(buyer2, BUYER_ENTITY);
        _link(otherSeller, OTHER_SELLER_ENTITY);
        _link(otherBuyer, OTHER_BUYER_ENTITY);

        vm.prank(owner);
        nft = new InvoiceNFT(entities);
    }

    function _link(address wallet, bytes32 entity) internal {
        vm.prank(operator);
        entities.link(wallet, entity);
    }

    /// Fuzzed wallets must not collide with the wallets that setUp already linked.
    function _assumeFresh(address w) internal view {
        vm.assume(w != address(0) && w != seller && w != seller2 && w != buyer && w != buyer2 && w != otherSeller && w != otherBuyer);
    }

    // Helpers that build structs must not call cheatcodes, or they would consume a pending vm.prank.
    function _invoice(address s, address b, string memory number) internal pure returns (Invoice memory) {
        return Invoice({ seller: s, dueDate: 1_800_000_000, status: Status.PENDING, buyer: b, value: 1_000_000, invoiceNumber: number });
    }

    function _mintInvoice(Invoice memory inv) internal returns (uint256 id) {
        vm.prank(owner);
        id = nft.mint(inv, URI);
    }

    /// Mints a fresh invoice with a unique invoice number each call.
    function _mintAsOwner() internal returns (uint256 id) {
        string memory number = string.concat("INV-", vm.toString(++_nonce));
        id = _mintInvoice(_invoice(seller, buyer, number));
    }

    function _unauthorized(address who) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who);
    }

    function _status(uint8 raw) internal pure returns (Status) {
        return Status(bound(raw, 0, STATUS_COUNT - 1));
    }

    function _assertInvoice(Invoice memory got, address s, address b, uint64 dueDate, uint96 value, string memory number, Status status) internal pure {
        assertEq(got.seller, s);
        assertEq(got.buyer, b);
        assertEq(got.dueDate, dueDate);
        assertEq(got.value, value);
        assertEq(got.invoiceNumber, number);
        assertEq(uint8(got.status), uint8(status));
    }

    function test_deployment() public view {
        assertEq(nft.name(), "Invoice NFT");
        assertEq(nft.symbol(), "INV");
        assertEq(nft.owner(), owner);
        assertEq(address(nft.entities()), address(entities));
    }

    function test_deployment_RevertsForZeroEntityRegistry() public {
        vm.expectRevert(ZeroAddress.selector);
        new InvoiceNFT(IEntityRegistry(address(0)));
    }

    /// Mints to the owner (never to the seller), stores any URI, and emits Transfer.
    function test_mint_MintsToOwnerWithURI(string calldata uri) public {
        vm.expectEmit(true, true, true, true, address(nft));
        emit Transfer(address(0), owner, 1);

        vm.prank(owner);
        uint256 id = nft.mint(_invoice(seller, buyer, "INV-1"), uri);

        assertEq(id, 1);
        assertEq(nft.ownerOf(id), owner);
        assertEq(nft.balanceOf(owner), 1);
        assertEq(nft.balanceOf(seller), 0);
        assertEq(nft.tokenURI(id), uri);
    }

    /// Every invoice field round-trips through both getters, for any verified wallets.
    function test_mint_StoresInvoiceData(address s, address b, uint64 dueDate, uint96 value, string calldata number) public {
        _assumeFresh(s);
        _assumeFresh(b);
        vm.assume(s != b);
        bytes32 sId = keccak256("fuzz-seller-entity");
        bytes32 bId = keccak256("fuzz-buyer-entity");
        _link(s, sId);
        _link(b, bId);

        uint256 id = _mintInvoice(Invoice(s, dueDate, Status.PENDING, b, value, number));

        _assertInvoice(nft.getDataById(id), s, b, dueDate, value, number, Status.PENDING);
        _assertInvoice(nft.getDataByKey(getKey(sId, bId, number)), s, b, dueDate, value, number, Status.PENDING);
    }

    /// Whatever status the caller supplies, a new invoice always starts as PENDING.
    function test_mint_ForcesPendingStatus(uint8 rawStatus) public {
        Invoice memory inv = _invoice(seller, buyer, "INV-1");
        inv.status = _status(rawStatus);

        uint256 id = _mintInvoice(inv);

        assertEq(uint8(nft.getDataById(id).status), uint8(Status.PENDING));
    }

    function test_mint_IdsAreSequential(uint8 rawCount) public {
        uint256 count = bound(rawCount, 1, 50);
        for (uint256 i = 1; i <= count; ++i) assertEq(_mintAsOwner(), i);
        assertEq(nft.balanceOf(owner), count);
    }

    function test_mint_RevertsForNonOwner(address caller, string calldata uri) public {
        vm.assume(caller != owner && caller != address(0));

        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller));
        nft.mint(_invoice(seller, buyer, "INV-1"), uri);

        // the failed mint must not have consumed an id or reserved the key
        assertEq(_mintAsOwner(), 1);
    }

    /// The key is (seller entity, buyer entity, invoiceNumber). dueDate, value and URI are NOT part of it,
    /// so changing them cannot be used to resubmit the same invoice.
    function test_mint_RevertsOnDuplicateKey(string calldata number, uint64 otherDueDate, uint96 otherValue) public {
        uint256 first = _mintInvoice(Invoice(seller, 1, Status.PENDING, buyer, 1, number));
        bytes32 key = getKey(SELLER_ENTITY, BUYER_ENTITY, number);

        Invoice memory dupe = Invoice(seller, otherDueDate, Status.PENDING, buyer, otherValue, number);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, first));
        nft.mint(dupe, "ipfs://different-uri");

        // the failed mint must not consume an id (a different seller entity can never collide with `number`)
        assertEq(_mintInvoice(_invoice(otherSeller, buyer, number)), first + 1);
    }

    /// The point of the entity registry: a seller or buyer with several wallets cannot
    /// resubmit the same invoice from a different wallet.
    function test_mint_RevertsOnDuplicateAcrossWalletsOfSameEntity(string calldata number) public {
        uint256 first = _mintInvoice(_invoice(seller, buyer, number));
        bytes32 key = getKey(SELLER_ENTITY, BUYER_ENTITY, number);
        bytes memory dupeError = abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, first);

        vm.startPrank(owner);
        vm.expectRevert(dupeError);
        nft.mint(_invoice(seller2, buyer, number), URI); // other seller wallet
        vm.expectRevert(dupeError);
        nft.mint(_invoice(seller, buyer2, number), URI); // other buyer wallet
        vm.expectRevert(dupeError);
        nft.mint(_invoice(seller2, buyer2, number), URI); // both
        vm.stopPrank();
    }

    /// Changing the seller entity, the buyer entity or the invoice number gives a distinct, mintable invoice.
    function test_mint_DifferentKeysMint(string calldata otherNumber) public {
        vm.assume(keccak256(bytes(otherNumber)) != keccak256(bytes("INV-1")));

        assertEq(_mintInvoice(_invoice(seller, buyer, "INV-1")), 1);
        assertEq(_mintInvoice(_invoice(otherSeller, buyer, "INV-1")), 2);
        assertEq(_mintInvoice(_invoice(seller, otherBuyer, "INV-1")), 3);
        assertEq(_mintInvoice(_invoice(seller, buyer, otherNumber)), 4);
    }

    function test_mint_RevertsForUnverifiedParty(address stranger) public {
        _assumeFresh(stranger);

        vm.startPrank(owner);
        vm.expectRevert(EntityRegistry.UnverifiedParty.selector);
        nft.mint(_invoice(stranger, buyer, "INV-1"), URI); // unverified seller
        vm.expectRevert(EntityRegistry.UnverifiedParty.selector);
        nft.mint(_invoice(seller, stranger, "INV-1"), URI); // unverified buyer
        vm.expectRevert(EntityRegistry.UnverifiedParty.selector);
        nft.mint(_invoice(stranger, stranger, "INV-1"), URI); // both
        vm.expectRevert(EntityRegistry.UnverifiedParty.selector);
        nft.mint(_invoice(address(0), buyer, "INV-1"), URI); // zero address is never verified
        vm.stopPrank();

        assertEq(nft.balanceOf(owner), 0);
    }

    /// A party cannot invoice itself, even through two different wallets of the same entity.
    function test_mint_RevertsWhenSellerAndBuyerAreSameEntity() public {
        vm.startPrank(owner);
        vm.expectRevert(NonTransferable.SameEntity.selector);
        nft.mint(_invoice(seller, seller2, "INV-1"), URI);
        vm.expectRevert(NonTransferable.SameEntity.selector);
        nft.mint(_invoice(seller, seller, "INV-1"), URI);
        vm.stopPrank();
    }

    /// Unlinking a wallet stops new mints, but invoices that already exist stay readable.
    function test_mint_AfterUnlink_BlocksNewMintsKeepsExistingInvoices() public {
        uint256 id = _mintInvoice(_invoice(seller, buyer, "INV-1"));

        vm.prank(operator);
        entities.unlink(seller);

        vm.prank(owner);
        vm.expectRevert(NonTransferable.UnverifiedParty.selector);
        nft.mint(_invoice(seller, buyer, "INV-2"), URI);

        // seller2 shares the entity and still works
        assertEq(_mintInvoice(_invoice(seller2, buyer, "INV-2")), id + 1);
        _assertInvoice(nft.getDataById(id), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", Status.PENDING);
    }

    /// Relinking a wallet to a different entity moves it to that entity's key space.
    function test_mint_AfterRelinkUsesNewEntityKeySpace() public {
        uint256 first = _mintInvoice(_invoice(seller, buyer, "INV-1"));

        vm.startPrank(operator);
        entities.unlink(seller);
        entities.link(seller, OTHER_SELLER_ENTITY);
        vm.stopPrank();

        // same number, but the seller now belongs to another entity, so it is a different key
        uint256 second = _mintInvoice(_invoice(seller, buyer, "INV-1"));
        assertEq(second, first + 1);
        assertEq(nft.getDataByKey(getKey(SELLER_ENTITY, BUYER_ENTITY, "INV-1")).seller, seller);
        assertEq(nft.getDataByKey(getKey(OTHER_SELLER_ENTITY, BUYER_ENTITY, "INV-1")).seller, seller);
    }

    /// Moves to any recipient with no approval, emits Transfer, updates balances, keeps URI and data.
    function test_move_TransfersToken(address to) public {
        vm.assume(to != address(0) && to != owner);
        uint256 id = _mintAsOwner();

        vm.expectEmit(true, true, true, true, address(nft));
        emit Transfer(owner, to, id);
        vm.prank(owner);
        nft.move(owner, to, id);

        assertEq(nft.ownerOf(id), to);
        assertEq(nft.balanceOf(owner), 0);
        assertEq(nft.balanceOf(to), 1);
        assertEq(nft.tokenURI(id), URI);
        _assertInvoice(nft.getDataById(id), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", Status.PENDING);
    }

    /// The owner can pull a token from any holder without that holder approving anything.
    function test_move_PullsFromAnyHolderWithoutApproval(address holder, address to) public {
        vm.assume(holder != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.startPrank(owner);
        nft.move(owner, holder, id);
        nft.move(holder, to, id);
        vm.stopPrank();

        assertEq(nft.ownerOf(id), to);
    }

    /// Strangers and the current holder alike cannot call move.
    function test_move_RevertsForNonOwner(address caller, address to) public {
        vm.assume(caller != owner && caller != address(0));
        uint256 id = _mintAsOwner();

        // caller is a stranger
        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller));
        nft.move(owner, to, id);

        // caller is the holder
        vm.prank(owner);
        nft.move(owner, caller, id);
        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller));
        nft.move(caller, to, id);

        assertEq(nft.ownerOf(id), caller);
    }

    function test_move_RevertsOnWrongFrom(address wrongFrom, address to) public {
        vm.assume(wrongFrom != owner && wrongFrom != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721IncorrectOwner.selector, wrongFrom, id, owner));
        nft.move(wrongFrom, to, id);

        assertEq(nft.ownerOf(id), owner);
    }

    /// Covers unminted ids, token 0, and a zero `from` (which must not mint a token).
    function test_move_RevertsForNonexistentToken(address from, address to, uint256 id) public {
        vm.assume(to != address(0));
        // no tokens have been minted, so every id is nonexistent

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        nft.move(from, to, id);

        assertEq(nft.balanceOf(to), 0);
    }

    /// Moving to address(0) would burn the token and leave its key reserved, so it is blocked.
    function test_move_RevertsForZeroReceiver() public {
        uint256 id = _mintAsOwner();

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        nft.move(owner, address(0), id);

        assertEq(nft.ownerOf(id), owner);
    }

    /// Any status can be set, the event carries old and new, and no other field changes.
    function test_setStatus_UpdatesStatusAndEmits(uint8 rawFirst, uint8 rawSecond) public {
        Status first = _status(rawFirst);
        Status second = _status(rawSecond);
        uint256 id = _mintAsOwner();

        vm.expectEmit(true, false, false, true, address(nft));
        emit StatusChanged(id, Status.PENDING, first);
        vm.prank(owner);
        nft.setStatus(id, first);
        assertEq(uint8(nft.getDataById(id).status), uint8(first));

        vm.expectEmit(true, false, false, true, address(nft));
        emit StatusChanged(id, first, second);
        vm.prank(owner);
        nft.setStatus(id, second);

        _assertInvoice(nft.getDataById(id), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", second);
    }

    /// Status is also visible through the key lookup, and does not affect token ownership.
    function test_setStatus_VisibleByKeyAndDoesNotMoveToken(uint8 rawStatus) public {
        Status status = _status(rawStatus);
        uint256 id = _mintAsOwner();

        vm.prank(owner);
        nft.setStatus(id, status);

        assertEq(uint8(nft.getDataByKey(getKey(SELLER_ENTITY, BUYER_ENTITY, "INV-1")).status), uint8(status));
        assertEq(nft.ownerOf(id), owner);
    }

    function test_setStatus_RevertsForNonOwner(address caller, uint8 rawStatus) public {
        vm.assume(caller != owner && caller != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller));
        nft.setStatus(id, _status(rawStatus));

        assertEq(uint8(nft.getDataById(id).status), uint8(Status.PENDING));
    }

    /// Covers token 0 and any id that was never minted.
    function test_setStatus_RevertsForNonexistentToken(uint256 id, uint8 rawStatus) public {
        vm.assume(id != 1);
        _mintAsOwner(); // token 1 exists

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        nft.setStatus(id, _status(rawStatus));
    }

    function test_getDataById_RevertsForNonexistentToken(uint256 id) public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        nft.getDataById(id);
    }

    function test_getDataByKey_RevertsForUnknownKey(bytes32 key) public {
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.NoSuchInvoice.selector, key));
        nft.getDataByKey(key);
    }

    /// Invoices stay readable after the token moves to another holder.
    function test_getters_WorkAfterMove(address to) public {
        vm.assume(to != address(0));
        uint256 id = _mintAsOwner();
        vm.prank(owner);
        nft.move(owner, to, id);

        _assertInvoice(nft.getDataById(id), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", Status.PENDING);
        _assertInvoice(nft.getDataByKey(getKey(SELLER_ENTITY, BUYER_ENTITY, "INV-1")), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", Status.PENDING);
    }

    function test_transferFrom_AlwaysReverts(address caller, address from, address to) public {
        vm.assume(caller != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.transferFrom(from, to, id);

        assertEq(nft.ownerOf(id), owner);
    }

    function test_safeTransferFrom_AlwaysReverts(address caller, address from, address to, bytes calldata data) public {
        vm.assume(caller != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.startPrank(caller);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.safeTransferFrom(from, to, id);
        vm.expectRevert(NonTransferable.UserTransferDisabled.selector);
        nft.safeTransferFrom(from, to, id, data);
        vm.stopPrank();

        assertEq(nft.ownerOf(id), owner);
    }

    function test_approve_AlwaysReverts(address caller, address spender) public {
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        nft.approve(spender, id);

        assertEq(nft.getApproved(id), address(0));
    }

    function test_setApprovalForAll_AlwaysReverts(address caller, address operator_, bool approved) public {
        vm.prank(caller);
        vm.expectRevert(NonTransferable.ApprovalsDisabled.selector);
        nft.setApprovalForAll(operator_, approved);

        assertFalse(nft.isApprovedForAll(caller, operator_));
    }
}
