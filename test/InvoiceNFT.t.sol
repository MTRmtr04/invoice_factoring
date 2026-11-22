// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {InvoiceNFT} from "../src/InvoiceNFT.sol";

contract InvoiceNFTTest is Test {
    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);

    InvoiceNFT internal nft;

    address internal owner = makeAddr("registry");

    string internal constant URI = "ipfs://bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    function setUp() public {
        vm.prank(owner);
        nft = new InvoiceNFT();
    }

    function _mintAsOwner() internal returns (uint256 id) {
        vm.prank(owner);
        id = nft.mint(URI);
    }

    function _unauthorized(address who) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who);
    }

    function test_deployment() public view {
        assertEq(nft.name(), "Invoice NFT");
        assertEq(nft.symbol(), "INV");
        assertEq(nft.owner(), owner);
    }

    /// Mints to the owner (never anyone else), stores any URI, and emits Transfer.
    function test_mint_MintsToOwnerWithURI(string calldata uri) public {
        vm.expectEmit(true, true, true, true, address(nft));
        emit Transfer(address(0), owner, 1);

        vm.prank(owner);
        uint256 id = nft.mint(uri);

        assertEq(id, 1);
        assertEq(nft.ownerOf(id), owner);
        assertEq(nft.balanceOf(owner), 1);
        assertEq(nft.tokenURI(id), uri);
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
        nft.mint(uri);

        // the failed mint must not have consumed an id
        assertEq(_mintAsOwner(), 1);
    }

    /// Moves to any recipient with no approval, emits Transfer, updates balances, keeps the URI.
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
        vm.assume(wrongFrom != owner && wrongFrom != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721IncorrectOwner.selector, wrongFrom, id, owner));
        nft.move(wrongFrom, to, id);

        assertEq(nft.ownerOf(id), owner);
    }

    function test_transferFrom_AlwaysReverts(address caller, address from, address to) public {
        vm.assume(caller != address(0) && to != address(0));
        uint256 id = _mintAsOwner();

        vm.prank(caller);
        vm.expectRevert(InvoiceNFT.UserTransferDisabled.selector);
        nft.transferFrom(from, to, id);

        assertEq(nft.ownerOf(id), owner);
    }

    function test_safeTransferFrom_AlwaysReverts(address caller, address from, address to, bytes calldata data)
        public
    {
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
