// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { AccessControl } from "@openzeppelin/contracts/access/AccessControl.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { EntityRegistry } from "./EntityRegistry.sol";
import { InvoiceNFT } from "./InvoiceNFT.sol";
import { FactoringPoolNFT } from "./FactoringPoolNFT.sol";
import { ZeroAddress, SELLER_ROLE, BUYER_ROLE, FINANCIER_ROLE, calcPercentage, WrongStatus, Invoice, Status, Pool, OWNER_ENTITY } from "./InvoiceTypes.sol";

contract InvoiceRegistry is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant OWNER_ROLE = keccak256("OWNER_ROLE");

    // Percentage denominator: percentages are whole numbers out of 100.
    uint256 constant DENOMINATOR = 100;
    /// @dev Percent of the invoice value the financier keeps as its margin (seller receives 100 - DISCOUNT percent).
    uint256 public constant DISCOUNT = 10;
    /// @dev Percent of the discount that goes to the platform.
    uint256 public constant COMMISSION = 1;

    EntityRegistry public immutable entities;
    InvoiceNFT public immutable inft;
    FactoringPoolNFT public immutable pnft;
    IERC20 public immutable paymentToken;

    /// @notice Internal ledger of balances per entity. OWNER_ENTITY is the platform (commission).
    mapping(bytes32 => uint256) public claimable;

    error NotEnoughFunds();
    error PastInvoiceNotAllowed();
    error EmptyInvoiceNumber();
    error EmptyURI();
    error NotAllowedToConfirm(uint256 invoiceId, address sender);
    error NotAllowedToReject(uint256 invoiceId, address sender);
    error NotAllowedToFund(uint256 poolId, address sender);
    error NotAllowedToCancel(uint256 poolId, address sender);
    error NotAllowedToSettle(uint256 invoiceId, address sender);
    error ZeroAmount();
    error ZeroValue();
    error OnlyTransferOwnershipAllowed();
    error InvoiceOverdue(uint256 invoiceId);
    error NotOverdue(uint256 invoiceId);
    error NotDefaultable(uint256 invoiceId, Status current);
    error PoolAlreadyFunded(uint256 poolId);

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event InvoiceTokenised(uint256 indexed tokenId, address indexed seller, address indexed buyer, uint96 value, uint64 dueDate, string invoiceNumber, string uri);
    event InvoiceConfirmed(uint256 indexed invoiceId, bytes32 indexed buyer);
    event InvoiceRejected(uint256 indexed invoiceId, bytes32 indexed buyer);
    event InvoiceFunded(uint256 indexed invoiceId, bytes32 indexed financier, bytes32 indexed seller, uint256 amount);
    event InvoiceSettled(uint256 indexed invoiceId, bytes32 indexed financier, uint256 financierAmount, uint256 platformAmount);
    event PoolFunded(uint256 indexed poolId, bytes32 indexed financier);
    event PoolCancelled(uint256 indexed poolId, bytes32 indexed financier);
    event Deposited(bytes32 indexed entityId, address indexed wallet, uint256 amount);
    event Withdrawn(bytes32 indexed entityId, address indexed wallet, uint256 amount);
    event FailedToFund(uint256 indexed invoiceId);
    event InvoiceDefaulted(uint256 indexed invoiceId);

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
        if (address(entities_) == address(0) || address(inft_) == address(0) || address(pnft_) == address(0) || address(paymentToken_) == address(0)) revert ZeroAddress();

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
    function grantRole(bytes32 role, address account) public virtual override {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.grantRole(role, account);
    }

    // Override to block external/arbitrary revoking of OWNER_ROLE
    function revokeRole(bytes32 role, address account) public virtual override {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.revokeRole(role, account);
    }

    // Override to prevent accidental renouncement of OWNER_ROLE
    function renounceRole(bytes32 role, address account) public virtual override {
        if (role == OWNER_ROLE) revert OnlyTransferOwnershipAllowed();
        super.renounceRole(role, account);
    }

    function deposit(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        entities.checkAddress(msg.sender);
        bytes32 entity = entities.entityOf(msg.sender);

        claimable[entity] += amount;
        paymentToken.safeTransferFrom(msg.sender, address(this), amount);
        emit Deposited(entity, msg.sender, amount);
    }

    function withdraw(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();

        bytes32 entity = OWNER_ENTITY;
        if (hasRole(OWNER_ROLE, msg.sender)) {
            // The owner withdraws the platform balance.
            if (amount > claimable[OWNER_ENTITY]) revert NotEnoughFunds();
            claimable[OWNER_ENTITY] -= amount;
        } else {
            entities.checkAddress(msg.sender);
            entity = entities.entityOf(msg.sender);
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
        if (value == 0) revert ZeroValue();

        tokenId = inft.mint(msg.sender, buyer, dueDate, value, invoiceNumber, uri);

        emit InvoiceTokenised(tokenId, msg.sender, buyer, value, dueDate, invoiceNumber, uri);

    }

    function _isOverdue(Invoice memory invoice) private view returns (bool) {
        return invoice.dueDate < block.timestamp;
    }

    function _setDefaulted(uint256 invoiceId) private {
        emit InvoiceDefaulted(invoiceId);
        inft.setStatus(invoiceId, Status.DEFAULTED);
    }

    /// @notice Anyone can record that an unfinished invoice is past its due date.
    /// @dev A state change made inside a call that later reverts is rolled back, so the default has to be
    ///      recordable in its own transaction (confirm / reject / settle revert on overdue invoices).
    function markDefaulted(uint256 invoiceId) external {
        Invoice memory invoice = inft.getDataById(invoiceId);
        Status status = invoice.status;

        if (status == Status.REJECTED || status == Status.SETTLED || status == Status.DEFAULTED) revert NotDefaultable(invoiceId, status);
        if (!_isOverdue(invoice)) revert NotOverdue(invoiceId);

        _setDefaulted(invoiceId);
    }

    function confirmInvoice(uint256 invoiceId) external onlyBuyer(msg.sender) {
        Invoice memory invoice = inft.getDataById(invoiceId);
        bytes32 bEntity = entities.entityOf(msg.sender);

        if (bEntity != invoice.buyer) revert NotAllowedToConfirm(invoiceId, msg.sender);
        if (invoice.status != Status.PENDING) revert WrongStatus(invoiceId, Status.PENDING, invoice.status);
        if (_isOverdue(invoice)) revert InvoiceOverdue(invoiceId);

        emit InvoiceConfirmed(invoiceId, bEntity);

        inft.setStatus(invoiceId, Status.CONFIRMED);

        // Move from platform/registry entity to seller entity
        inft.move(OWNER_ENTITY, invoice.seller, invoiceId);
    }

    function rejectInvoice(uint256 invoiceId) external onlyBuyer(msg.sender) {
        Invoice memory invoice = inft.getDataById(invoiceId);
        bytes32 bEntity = entities.entityOf(msg.sender);

        if (bEntity != invoice.buyer) revert NotAllowedToReject(invoiceId, msg.sender);
        if (invoice.status != Status.PENDING) revert WrongStatus(invoiceId, Status.PENDING, invoice.status);
        if (_isOverdue(invoice)) revert InvoiceOverdue(invoiceId);

        emit InvoiceRejected(invoiceId, bEntity);

        inft.setStatus(invoiceId, Status.REJECTED);
    }

    function spinUpPool(uint256[] calldata invoiceIds) external onlyFinancier(msg.sender) returns (uint256 poolId) {
        bytes32 fEntity = entities.entityOf(msg.sender);
        poolId = pnft.spinUp(fEntity, invoiceIds);
    }

    /// @notice Releases the invoices of a pool that has not been funded, so they can be pooled again.
    ///         Without this a financier could lock confirmed invoices forever by never funding the pool.
    function cancelPool(uint256 poolId) external nonReentrant onlyFinancier(msg.sender) {
        Pool memory pool = pnft.getPool(poolId);
        bytes32 fEntity = entities.entityOf(msg.sender);

        if (fEntity != pool.financier) revert NotAllowedToCancel(poolId, msg.sender);
        if (pnft.entityOwnerOf(poolId) != OWNER_ENTITY) revert PoolAlreadyFunded(poolId);

        pnft.cancel(poolId);

        for (uint256 i = 0; i < pool.invoiceIds.length; i++) {
            uint256 invoiceId = pool.invoiceIds[i];
            // An invoice that defaulted while pooled stays DEFAULTED.
            if (inft.getStatus(invoiceId) == Status.POOLED) inft.setStatus(invoiceId, Status.CONFIRMED);
        }

        emit PoolCancelled(poolId, fEntity);
    }

    // Helper function to fund a single invoice.
    function _fundInvoice(uint256 invoiceId, bytes32 fEntity) private {
        Invoice memory invoice = inft.getDataById(invoiceId);

        bool defaulted = invoice.status == Status.DEFAULTED;
        if (!defaulted && invoice.status == Status.POOLED && _isOverdue(invoice)) {
            _setDefaulted(invoiceId);
            defaulted = true;
        }

        // Overdue invoices are skipped (not reverted) so one bad invoice cannot block the whole pool.
        if (defaulted) {
            emit FailedToFund(invoiceId);
            return;
        }

        if (invoice.status != Status.POOLED) revert WrongStatus(invoiceId, Status.POOLED, invoice.status);

        uint256 amount = calcPercentage(invoice.value, DENOMINATOR - DISCOUNT, DENOMINATOR);

        if (amount > claimable[fEntity]) revert NotEnoughFunds();

        bytes32 sEntity = invoice.seller;
        claimable[fEntity] -= amount;
        claimable[sEntity] += amount;

        emit InvoiceFunded(invoiceId, fEntity, sEntity, amount);

        inft.setStatus(invoiceId, Status.FUNDED);

        inft.move(sEntity, fEntity, invoiceId);
    }

    function fundPool(uint256 poolId) external nonReentrant onlyFinancier(msg.sender) {
        Pool memory pool = pnft.getPool(poolId);
        bytes32 fEntity = entities.entityOf(msg.sender);

        if (fEntity != pool.financier) revert NotAllowedToFund(poolId, msg.sender);
        if (pnft.entityOwnerOf(poolId) != OWNER_ENTITY) revert PoolAlreadyFunded(poolId);
        
        emit PoolFunded(poolId, fEntity);

        for (uint256 i = 0; i < pool.invoiceIds.length; i++) _fundInvoice(pool.invoiceIds[i], fEntity);

        // Move pool NFT from platform/registry entity to financier entity
        pnft.move(OWNER_ENTITY, fEntity, poolId);
    }

    function settleInvoice(uint256 invoiceId) external nonReentrant onlyBuyer(msg.sender) {
        Invoice memory invoice = inft.getDataById(invoiceId);

        bytes32 bEntity = entities.entityOf(msg.sender);
        if (bEntity != invoice.buyer) revert NotAllowedToSettle(invoiceId, msg.sender);
        if (invoice.status != Status.FUNDED) revert WrongStatus(invoiceId, Status.FUNDED, invoice.status);
        if (_isOverdue(invoice)) revert InvoiceOverdue(invoiceId);
        if (invoice.value > claimable[bEntity]) revert NotEnoughFunds();

        // Platform commission = COMMISSION% of the DISCOUNT% margin, computed in one step to avoid rounding twice.
        uint256 platformAmount = calcPercentage(invoice.value, DISCOUNT * COMMISSION, DENOMINATOR * DENOMINATOR);
        uint256 financierAmount = invoice.value - platformAmount;
        bytes32 fEntity = inft.entityOwnerOf(invoiceId);

        claimable[bEntity] -= invoice.value;
        claimable[fEntity] += financierAmount;
        claimable[OWNER_ENTITY] += platformAmount;
        
        emit InvoiceSettled(invoiceId, fEntity, financierAmount, platformAmount);

        inft.setStatus(invoiceId, Status.SETTLED);

    }
}
