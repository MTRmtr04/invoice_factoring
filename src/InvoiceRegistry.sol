// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { EntityRegistry } from "./EntityRegistry.sol";
import { InvoiceNFT } from "./InvoiceNFT.sol";
import { FactoringPoolNFT } from "./FactoringPoolNFT.sol";
import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { ZeroAddress, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, calcPercentage, WrongStatus, Invoice, Status, getKey, Pool, DENOMINATOR } from "./InvoiceTypes.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract InvoiceRegistry is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant OWNER_ROLE = keccak256("OWNER_ROLE");

    uint256 public constant DISCOUNT = 10;
    uint256 public constant COMMISSION = 1;

    EntityRegistry public immutable entities;
    InvoiceNFT public immutable inft;
    FactoringPoolNFT public immutable pnft;
    IERC20 public immutable paymentToken;

    mapping(bytes32 => uint256) public claimable;

    error NotEnoughFunds();
    error PastInvoiceNotAllowed();
    error EmptyInvoiceNumber();
    error EmptyURI();
    error NotAllowedToConfirm(uint256 invoiceId, address sender);
    error NotAllowedToFund(uint256 poolId, address sender);
    error NotAllowedToSettle(uint256 invoiceId, address sender);
    error ZeroAmount();
    error OnlyTransferOwnershipAllowed();

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event InvoiceTokenised(uint256 indexed tokenId, address indexed seller, address indexed buyer, uint96 value, uint64 dueDate, string invoiceNumber, string uri);
    event Deposited(bytes32 indexed entityId, address indexed wallet, uint256 amount);
    event Withdrawn(bytes32 indexed entityId, address indexed wallet, uint256 amount);

    modifier onlySeller(address wallet) {
        entities.checkEntityRole(wallet, SELLER_ROLE);
        _;
    }

    modifier onlyBuyer(address wallet) {
        entities.checkEntityRole(wallet, BUYER_ROLE);
        _;
    }

    modifier onlyFinancier(address wallet) {
        entities.checkEntityRole(wallet, FINANCIER_ROLE);
        _;
    }

    constructor(EntityRegistry entities_, InvoiceNFT inft_, FactoringPoolNFT pnft_, IERC20 paymentToken_) {
        _grantRole(OWNER_ROLE, msg.sender);
        entities = entities_;
        inft = inft_;
        pnft = pnft_;
        paymentToken = paymentToken_;
    }

    /// @notice Safely transfers the OWNER_ROLE to a new address.
    function transferOwnership(address newOwner) external onlyRole(OWNER_ROLE) {
        if (newOwner == address(0)) revert ZeroAddress();
        address oldOwner = msg.sender;

        // Internal helper functions bypass the public restrictions below
        _revokeRole(OWNER_ROLE, oldOwner);
        _grantRole(OWNER_ROLE, newOwner);

        emit OwnershipTransferred(oldOwner, newOwner);
    }

    // Override to block external/arbitrary granting of OWNER_ROLE
    function grantRole(bytes32 role, address account) public virtual override onlyRole(getRoleAdmin(role)) {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.grantRole(role, account);
    }

    // Override to block external/arbitrary revoking of OWNER_ROLE
    function revokeRole(bytes32 role, address account) public virtual override onlyRole(getRoleAdmin(role)) {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.revokeRole(role, account);
    }

    // Override to prevent accidental renouncement of OWNER_ROLE
    function renounceRole(bytes32 role, address account) public virtual override {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.renounceRole(role, account);
    }

    function deposit(uint256 amount) public nonReentrant {
        if (amount == 0) revert ZeroAmount();
        entities.checkAddress(msg.sender);
        bytes32 entity = entities.entityOf(msg.sender);

        claimable[entity] += amount;
        paymentToken.safeTransferFrom(msg.sender, address(this), amount);
        emit Deposited(entity, msg.sender, amount);
    }

    function withdraw(uint256 amount) public nonReentrant {
        bytes32 entity = entities.entityOf(msg.sender);

        if (hasRole(OWNER_ROLE, msg.sender)) {
            if (amount > claimable[bytes32(0)]) revert NotEnoughFunds();
            claimable[bytes32(0)] -= amount;
        } else {
            entities.checkAddress(msg.sender);
            if (amount > claimable[entity]) revert NotEnoughFunds();
            claimable[entity] -= amount;
        }
        paymentToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(entity, msg.sender, amount);
    }

    function tokeniseInvoice(address buyer, uint96 value, uint64 dueDate, string calldata invoiceNumber, string calldata uri) external onlySeller(msg.sender) onlyBuyer(buyer) returns (uint256 tokenId) {
        if (dueDate < block.timestamp) revert PastInvoiceNotAllowed();
        if (bytes(invoiceNumber).length == 0) revert EmptyInvoiceNumber();
        if (bytes(uri).length == 0) revert EmptyURI();

        tokenId = inft.mint(msg.sender, buyer, dueDate, value, invoiceNumber, uri);
        emit InvoiceTokenised(tokenId, msg.sender, buyer, value, dueDate, invoiceNumber, uri);
    }

    function confirmInvoice(uint256 invoiceId) external onlyBuyer(msg.sender) {
        Invoice memory invoice = inft.getDataById(invoiceId);
        bytes32 bEntity = entities.entityOf(msg.sender);

        if (bEntity != invoice.buyer) revert NotAllowedToConfirm(invoiceId, msg.sender);
        if (invoice.status != Status.PENDING) revert WrongStatus(invoiceId, Status.PENDING, invoice.status);

        inft.setStatus(invoiceId, Status.CONFIRMED);

        // Move from platform/registry entity (bytes32(0)) to seller entity
        inft.move(bytes32(0), invoice.seller, invoiceId);
    }

    function spinUpPool(uint256[] calldata invoiceIds) external onlyFinancier(msg.sender) returns (uint256 poolId) {
        bytes32 fEntity = entities.entityOf(msg.sender);
        poolId = pnft.spinUp(fEntity, invoiceIds);
    }

    function fundInvoice(uint256 invoiceId, bytes32 fEntity) private nonReentrant {
        Invoice memory invoice = inft.getDataById(invoiceId);

        if (invoice.status != Status.POOLED) revert WrongStatus(invoiceId, Status.POOLED, invoice.status);

        uint256 amount = calcPercentage(invoice.value, DENOMINATOR - DISCOUNT);

        if (amount > claimable[fEntity]) revert NotEnoughFunds();

        inft.setStatus(invoiceId, Status.FUNDED);

        bytes32 sEntity = invoice.seller;
        claimable[fEntity] -= amount;
        claimable[sEntity] += amount;

        inft.move(invoice.seller, fEntity, invoiceId);
    }

    function fundPool(uint256 poolId) external onlyFinancier(msg.sender) {
        Pool memory pool = pnft.getPool(poolId);
        bytes32 fEntity = entities.entityOf(msg.sender);

        if (fEntity != pool.financier) revert NotAllowedToFund(poolId, msg.sender);

        for (uint256 i = 0; i < pool.invoiceIds.length; i++) fundInvoice(pool.invoiceIds[i], fEntity);

        // Move pool NFT from platform/registry entity (bytes32(0)) to financier entity
        pnft.move(bytes32(0), fEntity, poolId);
    }

    // Check if an invoice has defaulted and returns the invoice data.
    function checkDefaulted(uint256 invoiceId) private returns (Invoice memory invoice) {
        invoice = inft.getDataById(invoiceId);
        if (invoice.status != Status.DEFAULTED && invoice.dueDate < block.timestamp) inft.setStatus(invoiceId, Status.DEFAULTED);
    }

    function settleInvoice(uint256 invoiceId) external onlyBuyer(msg.sender) {
        Invoice memory invoice = checkDefaulted(invoiceId);

        bytes32 bEntity = entities.entityOf(msg.sender);
        if (bEntity != invoice.buyer) revert NotAllowedToSettle(invoiceId, msg.sender);
        if (invoice.status != Status.FUNDED) revert WrongStatus(invoiceId, Status.FUNDED, invoice.status);
        if (invoice.value > claimable[bEntity]) revert NotEnoughFunds();

        inft.setStatus(invoiceId, Status.SETTLED);

        uint256 platformAmount = calcPercentage(calcPercentage(invoice.value, DISCOUNT), COMMISSION);
        uint256 financierAmount = invoice.value - platformAmount;
        bytes32 fEntity = inft.entityOwnerOf(invoiceId);

        claimable[bEntity] -= invoice.value;
        claimable[fEntity] += financierAmount;
        claimable[bytes32(0)] += platformAmount;
    }
}
