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
    uint256 public constant BACKSTOP_CAP_PRECISION = 10_000;

    uint256 public totalDeposits;
    uint256 public totalBorrowed;
    uint256 public totalQueued;
    uint256 public queuedEntries;
    uint256 public backstopReserve;
    uint256 public backstopCapBps;
    uint256 public constant TIMELOCK_DURATION = 2 days;

    uint256 public head;
    uint256 public tail;
    address public authorizedSettler;
    address public pendingAuthorizedSettler;
    uint256 public authorizedSettlerUpdateTime;
    uint256 public authorizedSettlerChangeProposalTime;
    uint256 public constant AUTHORIZED_SETTLER_UPDATE_DELAY = 2 days;
    mapping(uint256 => QueueEntry) public queue;
    mapping(address => uint256) public deposits;
    mapping(address => uint256) public borrowLimits;
    mapping(address => uint256) public borrowerDebtLimit;
    mapping(address => uint256) public borrowerDebt;
    mapping(address => bool) public authorizedBorrowers;

    event Deposit(address indexed user, uint256 amount, uint256 timestamp);
    event Borrow(address indexed borrower, uint256 amount, uint256 timestamp);
    event Repay(address indexed borrower, uint256 amount, uint256 timestamp);
    event LiquidityAdded(address indexed provider, uint256 amount, uint256 timestamp);
    event BackstopFunded(address indexed provider, uint256 amount, uint256 timestamp);
    event BackstopUnlocked(uint256 amount, uint256 timestamp);
    event BackstopCapUpdated(uint256 newCapBps, uint256 timestamp);
    event WithdrawImmediate(address indexed user, uint256 amount, uint256 timestamp);
    event WithdrawQueued(uint256 indexed queueId, address indexed user, uint256 amount, uint256 timestamp);
    event QueueCancelled(uint256 indexed queueId, address indexed user, uint256 amount, uint256 timestamp);
    event BorrowerLimitUpdated(address indexed borrower, uint256 limit, uint256 timestamp);
    event AuthorizedSettlerUpdateProposed(address indexed settler, uint256 executableAt, uint256 timestamp);
    event AuthorizedSettlerUpdated(address indexed settler, uint256 timestamp);
    event AuthorizedSettlerUpdateCancelled(address indexed settler, uint256 timestamp);
    event AuthorizedSettlerProposed(address indexed settler, uint256 proposalTime);
    event AuthorizedSettlerChanged(address indexed settler, uint256 timestamp);
    event AuthorizedSettlerChangeCancelled(address indexed settler, uint256 timestamp);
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
    error UnauthorizedBorrower();
    error BorrowLimitExceeded();
    error InsufficientDebt();
    error InvalidQueueEntry();
    error SettlerUpdatePending();
    error SettlerUpdateNotReady();
    error NoSettlerUpdatePending();
    error InvalidSettler();
    error QueuePending();
    error Unauthorized();
    error AlreadySettled();
    error InvalidQueueId();
    error NoDebtToRepay();
    error TimelockNotExpired();
    error NoPendingSettlerChange();
    error SameSettler();
    error BackstopCapExceeded();
    error InvalidCapBps();

    constructor(
        address _asset,
        address _callbackProxy,
        address _callbackSender,
        address _initialOwner
    ) AbstractCallback(IPayable(payable(_callbackProxy)), _callbackSender) Ownable(_initialOwner) {
        asset = IERC20(_asset);
        authorizedSettler = _callbackSender;
        backstopCapBps = 5_000;
    }

    function setAuthorizedSettler(address _settler) external onlyOwner {
        proposeAuthorizedSettler(_settler);
    }

    function executeAuthorizedSettlerUpdate() external onlyOwner {
        executeAuthorizedSettlerChange();
    }

    function cancelAuthorizedSettlerUpdate() external onlyOwner {
        cancelAuthorizedSettlerChange();
    }

    function proposeAuthorizedSettler(address _settler) public onlyOwner {
        if (_settler == address(0)) revert InvalidSettler();
        if (_settler == authorizedSettler) revert SameSettler();
        if (pendingAuthorizedSettler != address(0)) revert SettlerUpdatePending();
        pendingAuthorizedSettler = _settler;
        authorizedSettlerChangeProposalTime = block.timestamp;
        authorizedSettlerUpdateTime = block.timestamp + TIMELOCK_DURATION;
        emit AuthorizedSettlerProposed(_settler, block.timestamp);
        emit AuthorizedSettlerUpdateProposed(_settler, authorizedSettlerUpdateTime, block.timestamp);
    }

    function executeAuthorizedSettlerChange() public onlyOwner {
        if (pendingAuthorizedSettler == address(0)) revert NoPendingSettlerChange();
        if (block.timestamp <= authorizedSettlerChangeProposalTime + TIMELOCK_DURATION) {
            revert TimelockNotExpired();
        }
        address newSettler = pendingAuthorizedSettler;
        authorizedSettler = newSettler;
        pendingAuthorizedSettler = address(0);
        authorizedSettlerChangeProposalTime = 0;
        authorizedSettlerUpdateTime = 0;
        emit AuthorizedSettlerChanged(newSettler, block.timestamp);
        emit AuthorizedSettlerUpdated(newSettler, block.timestamp);
    }

    function cancelAuthorizedSettlerChange() public onlyOwner {
        if (pendingAuthorizedSettler == address(0)) revert NoPendingSettlerChange();
        address cancelledSettler = pendingAuthorizedSettler;
        pendingAuthorizedSettler = address(0);
        authorizedSettlerChangeProposalTime = 0;
        authorizedSettlerUpdateTime = 0;
        emit AuthorizedSettlerChangeCancelled(cancelledSettler, block.timestamp);
        emit AuthorizedSettlerUpdateCancelled(cancelledSettler, block.timestamp);
    }

    function setBorrowerLimit(address borrower, uint256 limit) public onlyOwner {
        if (borrower == address(0)) revert UnauthorizedBorrower();
        if (borrowerDebt[borrower] > limit) revert BorrowLimitExceeded();
        borrowLimits[borrower] = limit;
        borrowerDebtLimit[borrower] = limit;
        emit BorrowerLimitUpdated(borrower, limit, block.timestamp);
    }

    function addAuthorizedBorrower(address borrower) external onlyOwner {
        if (borrower == address(0)) revert UnauthorizedBorrower();
        authorizedBorrowers[borrower] = true;
    }

    function removeAuthorizedBorrower(address borrower) external onlyOwner {
        authorizedBorrowers[borrower] = false;
        borrowLimits[borrower] = 0;
        borrowerDebtLimit[borrower] = 0;
    }

    function setBorrowerDebtLimit(address borrower, uint256 limit) external onlyOwner {
        setBorrowerLimit(borrower, limit);
    }

    function coverDebt() external {
        _coverDebt();
    }

    /// @notice Sets the funding-time backstop limit as a percentage of total deposits.
    /// @param capBps Cap in basis points (0 disables the cap, 10_000 is 100%).
    function setBackstopCap(uint256 capBps) external onlyOwner {
        if (capBps > BACKSTOP_CAP_PRECISION) revert InvalidCapBps();
        backstopCapBps = capBps;
        emit BackstopCapUpdated(capBps, block.timestamp);
    }

    /// @notice Returns the current maximum backstop reserve in token units.
    /// @dev The cap applies when funding; withdrawals can reduce totalDeposits below
    ///      a reserve that was funded earlier.
    function backstopCap() public view returns (uint256) {
        if (backstopCapBps == 0) return type(uint256).max;
        uint256 wholeUnits = totalDeposits / BACKSTOP_CAP_PRECISION;
        uint256 remainder = totalDeposits % BACKSTOP_CAP_PRECISION;
        // This decomposition preserves basis-point rounding while avoiding overflow.
        // forge-lint: disable-next-line(divide-before-multiply)
        return wholeUnits * backstopCapBps
            + remainder * backstopCapBps / BACKSTOP_CAP_PRECISION;
    }

    /// @notice Active liquid balance available to pay withdrawals (excludes locked backstopReserve).
    function availableLiquidity() public view returns (uint256) {
        uint256 bal = asset.balanceOf(address(this));
        return bal > backstopReserve ? bal - backstopReserve : 0;
    }

    function pendingQueueCount() external view returns (uint256) {
        return queuedEntries;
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
        if (!authorizedBorrowers[msg.sender] && borrowLimits[msg.sender] == 0) revert UnauthorizedBorrower();
        if (head != tail) revert QueuePending();
        uint256 limit = authorizedBorrowers[msg.sender] ? borrowerDebtLimit[msg.sender] : borrowLimits[msg.sender];
        if (limit == 0) revert UnauthorizedBorrower();
        if (amount > limit || borrowerDebt[msg.sender] > limit - amount) {
            revert BorrowLimitExceeded();
        }
        if (amount > availableLiquidity()) revert InsufficientLiquidity();
        borrowerDebt[msg.sender] += amount;
        totalBorrowed += amount;
        asset.safeTransfer(msg.sender, amount);
        emit Borrow(msg.sender, amount, block.timestamp);
    }

    function repay(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        uint256 borrowerOwed = borrowerDebt[msg.sender];
        if (borrowerOwed == 0) revert NoDebtToRepay();
        uint256 repaid = amount > borrowerOwed ? borrowerOwed : amount;
        borrowerDebt[msg.sender] -= repaid;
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
        uint256 newReserve = backstopReserve + amount;
        if (newReserve > backstopCap()) revert BackstopCapExceeded();
        backstopReserve = newReserve;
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
        queuedEntries += 1;

        emit WithdrawQueued(queueId, msg.sender, amount, block.timestamp);
    }

    function cancelWithdraw(uint256 queueId) external nonReentrant {
        QueueEntry storage entry = queue[queueId];
        if (entry.user != msg.sender || entry.remaining == 0) revert InvalidQueueEntry();

        uint256 cancelledAmount = entry.remaining;
        entry.remaining = 0;
        entry.amount = 0;
        deposits[msg.sender] += cancelledAmount;
        totalDeposits += cancelledAmount;
        totalQueued -= cancelledAmount;
        queuedEntries -= 1;

        _pruneCancelledHead();
        emit QueueCancelled(queueId, msg.sender, cancelledAmount, block.timestamp);
    }

    function cancelQueuedWithdraw(uint256 queueId) external nonReentrant {
        if (queueId >= tail) revert InvalidQueueId();
        QueueEntry storage entry = queue[queueId];
        if (entry.user == address(0)) revert InvalidQueueId();
        if (entry.user != msg.sender) revert Unauthorized();
        if (entry.remaining == 0) revert AlreadySettled();

        uint256 cancelledAmount = entry.remaining;
        entry.remaining = 0;
        entry.amount = 0;
        deposits[msg.sender] += cancelledAmount;
        totalDeposits += cancelledAmount;
        totalQueued -= cancelledAmount;
        queuedEntries -= 1;

        _pruneCancelledHead();
        emit QueueCancelled(queueId, msg.sender, cancelledAmount, block.timestamp);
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

            if (rem == 0) {
                currentHead += 1;
                head = currentHead;
                continue;
            }

            if (avail >= rem) {
                // Full settlement of head entry (CEI before transfer)
                entry.remaining = 0;
                totalQueued -= rem;
                queuedEntries -= 1;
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
            emit BatchSettled(settledCount, queuedEntries, block.timestamp);
        }
    }

    function _pruneCancelledHead() internal {
        while (head < tail && queue[head].remaining == 0) {
            head += 1;
        }
    }
}
