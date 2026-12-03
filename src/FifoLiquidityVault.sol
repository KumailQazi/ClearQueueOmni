// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {AbstractCallback} from "reactive-lib-omni/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

/// @title FifoLiquidityVault
/// @notice Lending/yield vault with a strict FIFO withdrawal queue and JIT backstop reserve
///         settled automatically via Reactive Network callbacks.
/// @dev Uses block.timestamp exclusively (Base Sepolia produces blocks every 200ms).
contract FifoLiquidityVault is AbstractCallback, ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;

    struct QueueEntry {
        address user;
        uint256 amount;
        uint256 remaining;
        uint256 requestedAt;
    }

    IERC20 public immutable asset;
    uint256 public constant MAX_BATCH = 20;

    uint256 public totalDeposits;
    uint256 public totalBorrowed;
    uint256 public totalQueued;
    uint256 public backstopReserve;

    uint256 public head;
    uint256 public tail;
    address public authorizedSettler;
    mapping(uint256 => QueueEntry) public queue;
    mapping(address => uint256) public deposits;

    event Deposit(address indexed user, uint256 amount, uint256 timestamp);
    event Borrow(address indexed borrower, uint256 amount, uint256 timestamp);
    event Repay(address indexed borrower, uint256 amount, uint256 timestamp);
    event LiquidityAdded(address indexed provider, uint256 amount, uint256 timestamp);
    event BackstopFunded(address indexed provider, uint256 amount, uint256 timestamp);
    event BackstopUnlocked(uint256 amount, uint256 timestamp);
    event WithdrawImmediate(address indexed user, uint256 amount, uint256 timestamp);
    event WithdrawQueued(uint256 indexed queueId, address indexed user, uint256 amount, uint256 timestamp);
    event QueueSettled(
        uint256 indexed queueId,
        address indexed user,
        uint256 paidAmount,
        uint256 remainingAmount,
        uint256 timestamp
    );
    event BatchSettled(uint256 settledCount, uint256 remainingQueueCount, uint256 timestamp);

    error ZeroAmount();
    error InsufficientBalance();
    error InsufficientLiquidity();
    error InvalidBatchSize();
    error UnauthorizedSettler();

    constructor(
        address _asset,
        address _callbackProxy,
        address _callbackSender,
        address _initialOwner
    ) AbstractCallback(IPayable(payable(_callbackProxy)), _callbackSender) Ownable(_initialOwner) {
        asset = IERC20(_asset);
        authorizedSettler = _callbackSender;
    }

    function setAuthorizedSettler(address _settler) external onlyOwner {
        authorizedSettler = _settler;
    }

    function coverDebt() external {
        _coverDebt();
    }

    /// @notice Active liquid balance available to pay withdrawals (excludes locked backstopReserve).
    function availableLiquidity() public view returns (uint256) {
        uint256 bal = asset.balanceOf(address(this));
        return bal > backstopReserve ? bal - backstopReserve : 0;
    }

    function pendingQueueCount() external view returns (uint256) {
        return tail - head;
    }

    function deposit(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        deposits[msg.sender] += amount;
        totalDeposits += amount;
        asset.safeTransferFrom(msg.sender, address(this), amount);
        emit Deposit(msg.sender, amount, block.timestamp);
    }

    function borrow(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (amount > availableLiquidity()) revert InsufficientLiquidity();
        totalBorrowed += amount;
        asset.safeTransfer(msg.sender, amount);
        emit Borrow(msg.sender, amount, block.timestamp);
    }

    function repay(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        uint256 repaid = amount > totalBorrowed ? totalBorrowed : amount;
        totalBorrowed -= repaid;
        asset.safeTransferFrom(msg.sender, address(this), repaid);
        emit Repay(msg.sender, repaid, block.timestamp);
    }

    function addLiquidity(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        deposits[msg.sender] += amount;
        totalDeposits += amount;
        asset.safeTransferFrom(msg.sender, address(this), amount);
        emit LiquidityAdded(msg.sender, amount, block.timestamp);
    }

    /// @notice Pre-funds the JIT backstop reserve unlocked by Reactive when sibling chains confirm liquidity.
    function fundBackstop(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        backstopReserve += amount;
        asset.safeTransferFrom(msg.sender, address(this), amount);
        emit BackstopFunded(msg.sender, amount, block.timestamp);
    }

    /// @notice Withdraws immediately if liquid and queue is empty; otherwise enters strict FIFO queue.
    function requestWithdraw(uint256 amount) external nonReentrant returns (uint256 queueId) {
        if (amount == 0) revert ZeroAmount();
        if (deposits[msg.sender] < amount) revert InsufficientBalance();

        // Effects first (CEI): reserve user's deposit share immediately
        deposits[msg.sender] -= amount;
        totalDeposits -= amount;

        if (head == tail && availableLiquidity() >= amount) {
            asset.safeTransfer(msg.sender, amount);
            emit WithdrawImmediate(msg.sender, amount, block.timestamp);
            return type(uint256).max;
        }

        queueId = tail;
        queue[queueId] = QueueEntry({
            user: msg.sender,
            amount: amount,
            remaining: amount,
            requestedAt: block.timestamp
        });
        tail = queueId + 1;
        totalQueued += amount;

        emit WithdrawQueued(queueId, msg.sender, amount, block.timestamp);
    }

    /// @notice Reactive Network callback: settles queued withdrawals in strict FIFO order.
    function settleQueue(
        address callbackSender_,
        uint256 maxBatch
    ) external onlyServiceProvider nonReentrant returns (uint256 settledCount) {
        if (callbackSender_ != authorizedSettler) revert UnauthorizedSettler();
        if (maxBatch == 0 || maxBatch > MAX_BATCH) revert InvalidBatchSize();
        settledCount = _settle(maxBatch);
    }

    /// @notice Reactive Network callback: unlocks JIT backstop reserve and immediately settles FIFO queue.
    function commitBackstopAndSettle(
        address callbackSender_,
        uint256 unlockAmount,
        uint256 maxBatch
    ) external onlyServiceProvider nonReentrant returns (uint256 settledCount) {
        if (callbackSender_ != authorizedSettler) revert UnauthorizedSettler();
        if (maxBatch == 0 || maxBatch > MAX_BATCH) revert InvalidBatchSize();
        uint256 unlocked = unlockAmount > backstopReserve ? backstopReserve : unlockAmount;
        if (unlocked > 0) {
            backstopReserve -= unlocked;
            emit BackstopUnlocked(unlocked, block.timestamp);
        }
        settledCount = _settle(maxBatch);
    }

    function _settle(uint256 maxBatch) internal returns (uint256 settledCount) {
        uint256 avail = availableLiquidity();
        uint256 currentHead = head;
        uint256 currentTail = tail;

        while (currentHead < currentTail && settledCount < maxBatch && avail > 0) {
            QueueEntry storage entry = queue[currentHead];
            uint256 rem = entry.remaining;

            if (avail >= rem) {
                // Full settlement of head entry (CEI before transfer)
                entry.remaining = 0;
                totalQueued -= rem;
                avail -= rem;
                currentHead += 1;
                head = currentHead;
                settledCount += 1;

                asset.safeTransfer(entry.user, rem);
                emit QueueSettled(currentHead - 1, entry.user, rem, 0, block.timestamp);
            } else {
                // Partial fill prevents head-of-line blocking when partial liquidity arrives
                entry.remaining = rem - avail;
                totalQueued -= avail;
                uint256 paid = avail;
                avail = 0;
                settledCount += 1;

                asset.safeTransfer(entry.user, paid);
                emit QueueSettled(currentHead, entry.user, paid, entry.remaining, block.timestamp);
                break;
            }
        }

        if (settledCount > 0) {
            emit BatchSettled(settledCount, tail - head, block.timestamp);
        }
    }
}
