// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {IERC721} from "@openzeppelin/contracts/interfaces/IERC721.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {InvoiceNFT} from "../src/InvoiceNFT.sol";
import {Invoice, Status, getKey} from "../src/InvoiceTypes.sol";


contract InvoiceNFTTest is Test {
    InvoiceNFT internal nft;

    address internal owner = makeAddr("registry");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");

    string internal constant URI = "ipfs://bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    uint8 internal constant STATUS_COUNT = uint8(type(Status).max) + 1;
    uint256 internal _nonce;


    function setUp() public {
        vm.prank(owner);
        nft = new InvoiceNFT();
    }

    function _invoice(address s, address b, string memory number) internal pure returns (Invoice memory) {
        return Invoice({
            seller: s, dueDate: 1_800_000_000, status: Status.PENDING, buyer: b, value: 1_000_000, invoiceNumber: number
        });
    }

    function _mintInvoice(Invoice memory inv) internal returns (uint256 id) {
        vm.prank(owner);
        id = nft.mint(inv, URI);
    }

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
    }

    /// Mints to the owner (never to the seller), stores any URI, and emits Transfer.
    function test_mint_MintsToOwnerWithURI(string calldata uri) public {
        vm.expectEmit(true, true, true, true, address(nft));
        emit IERC721.Transfer(address(0), owner, 1);

        vm.prank(owner);
        uint256 id = nft.mint(_invoice(seller, buyer, "INV-1"), uri);

        assertEq(id, 1);
        assertEq(nft.ownerOf(id), owner);
        assertEq(nft.balanceOf(owner), 1);
        assertEq(nft.balanceOf(seller), 0);
        assertEq(nft.tokenURI(id), uri);
    }

    /// Every invoice field round-trips through both getters.
    function test_mint_StoresInvoiceData(address s, address b, uint64 dueDate, uint96 value, string calldata number) public {
        Invoice memory inv = Invoice(s, dueDate, Status.PENDING, b, value, number);
        uint256 id = _mintInvoice(inv);

        _assertInvoice(nft.getDataById(id), s, b, dueDate, value, number, Status.PENDING);
        _assertInvoice(nft.getDataByKey(getKey(s, b, number)), s, b, dueDate, value, number, Status.PENDING);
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
        for (uint256 i = 1; i <= count; ++i) {
            assertEq(_mintAsOwner(), i);
        }
        assertEq(nft.balanceOf(owner), count);
    }

    function test_mint_RevertsForNonOwner(address caller, string calldata uri) public {
        vm.assume(caller != owner && caller != address(0));

        vm.prank(caller);
        vm.expectRevert(_unauthorized(caller));
        nft.mint(_invoice(seller, buyer, "INV-1"), uri);

        // The failed mint must not have consumed an id or reserved the key
        assertEq(_mintAsOwner(), 1);
    }

    /// The key is (seller, buyer, invoiceNumber). dueDate, value and URI are NOT part of it,
    /// so changing them cannot be used to resubmit the same invoice.
    function test_mint_RevertsOnDuplicateKey(address s, address b, string calldata number, uint64 otherDueDate, uint96 otherValue) public {
        uint256 first = _mintInvoice(Invoice(s, 1, Status.PENDING, b, 1, number));
        bytes32 key = getKey(s, b, number);

        Invoice memory dupe = Invoice(s, otherDueDate, Status.PENDING, b, otherValue, number);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(InvoiceNFT.DuplicateInvoice.selector, key, first));
        nft.mint(dupe, "ipfs://different-uri");

        // The failed mint must not consume an id
        assertEq(_mintAsOwner(), first + 1);
    }

    /// Changing any one of seller, buyer or invoiceNumber yields a distinct, mintable invoice.
    function test_mint_DifferentKeysMint(address otherSeller, address otherBuyer, string calldata otherNumber) public {
        vm.assume(otherSeller != seller && otherBuyer != buyer);
        vm.assume(keccak256(bytes(otherNumber)) != keccak256(bytes("INV-1")));

        assertEq(_mintInvoice(_invoice(seller, buyer, "INV-1")), 1);
        assertEq(_mintInvoice(_invoice(otherSeller, buyer, "INV-1")), 2);
        assertEq(_mintInvoice(_invoice(seller, otherBuyer, "INV-1")), 3);
        assertEq(_mintInvoice(_invoice(seller, buyer, otherNumber)), 4);
    }

    /// Moves to any recipient with no approval, emits Transfer, updates balances, keeps URI and data.
    function test_move_TransfersToken(address to) public {
        vm.assume(to != address(0) && to != owner);
        uint256 id = _mintAsOwner();

        vm.expectEmit(true, true, true, true, address(nft));
        emit IERC721.Transfer(owner, to, id);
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
        // No tokens have been minted, so every id is nonexistent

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
        emit InvoiceNFT.StatusChanged(id, Status.PENDING, first);
        vm.prank(owner);
        nft.setStatus(id, first);
        assertEq(uint8(nft.getDataById(id).status), uint8(first));

        vm.expectEmit(true, false, false, true, address(nft));
        emit InvoiceNFT.StatusChanged(id, first, second);
        vm.prank(owner);
        nft.setStatus(id, second);

        _assertInvoice(nft.getDataById(id), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", second);
    }

    /// Status is also visible through the key lookup
    function test_setStatus_VisibleByKey(uint8 rawStatus) public {
        Status status = _status(rawStatus);
        uint256 id = _mintAsOwner();

        vm.prank(owner);
        nft.setStatus(id, status);

        assertEq(uint8(nft.getDataByKey(getKey(seller, buyer, "INV-1")).status), uint8(status));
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
        _assertInvoice(nft.getDataByKey(getKey(seller, buyer, "INV-1")), seller, buyer, 1_800_000_000, 1_000_000, "INV-1", Status.PENDING);
    }

    function test_transferFrom_AlwaysReverts(address caller, address from, address to) public {
        vm.assume(caller != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(InvoiceNFT.UserTransferDisabled.selector);
        nft.transferFrom(from, to, id);

        assertEq(nft.ownerOf(id), owner);
    }

    function test_safeTransferFrom_AlwaysReverts(address caller, address from, address to, bytes calldata data) public {
        vm.assume(caller != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.startPrank(caller);
        vm.expectRevert(InvoiceNFT.UserTransferDisabled.selector);
        nft.safeTransferFrom(from, to, id);
        vm.expectRevert(InvoiceNFT.UserTransferDisabled.selector);
        nft.safeTransferFrom(from, to, id, data);
        vm.stopPrank();

        assertEq(nft.ownerOf(id), owner);
    }

    function test_approve_AlwaysReverts(address caller, address spender) public {
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(InvoiceNFT.ApprovalsDisabled.selector);
        nft.approve(spender, id);

        assertEq(nft.getApproved(id), address(0));
    }

    function test_setApprovalForAll_AlwaysReverts(address caller, address operator, bool approved) public {
        vm.prank(caller);
        vm.expectRevert(InvoiceNFT.ApprovalsDisabled.selector);
        nft.setApprovalForAll(operator, approved);

        assertFalse(nft.isApprovedForAll(caller, operator));
    }
}