// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {FifoLiquidityVault} from "../src/FifoLiquidityVault.sol";
import {CrossChainQueueSettler} from "../src/CrossChainQueueSettler.sol";

/// @title BusinessUseCasesTest
/// @notice Validates ClearQueue Omni against the 4 core business use cases:
///         1. Keeperless Lending Withdrawal Queues (100% utilization + partial fills)
///         2. Cross-Chain Treasury & RWA T+0 Redemption Backstop (Base <-> Unichain)
///         3. Solver / Market-Maker Multi-Batch Float Rebalancing (> MAX_BATCH = 20)
///         4. Base Sepolia 200ms Timestamp Safety & Conservation Invariants
contract BusinessUseCasesTest is Test {
    MockUSDC internal usdc;
    FifoLiquidityVault internal baseVault;
    FifoLiquidityVault internal unichainVault;
    CrossChainQueueSettler internal settler;

    address internal owner = address(this);
    address internal callbackProxy = makeAddr("callbackProxy");
    address internal borrower = makeAddr("borrower");

    address internal constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant UNICHAIN_SEPOLIA = 1301;

    function setUp() public {
        usdc = new MockUSDC(owner);
        baseVault = new FifoLiquidityVault(address(usdc), callbackProxy, owner, owner);
        unichainVault = new FifoLiquidityVault(address(usdc), callbackProxy, owner, owner);
        baseVault.setBorrowerLimit(borrower, 1_000_000e6);
        unichainVault.setBorrowerLimit(borrower, 1_000_000e6);
        settler = new CrossChainQueueSettler(
            BASE_SEPOLIA,
            address(baseVault),
            UNICHAIN_SEPOLIA,
            address(unichainVault)
        );

        usdc.mint(borrower, 1_000_000e6);
        vm.prank(borrower);
        usdc.approve(address(baseVault), type(uint256).max);
    }

    /// @notice Use Case 1: Lending protocol at 100% utilization with 3 LPs and partial repayments.
    function test_UC1_Lending100PercentUtilizationFifo() public {
        address lp1 = makeAddr("lp1");
        address lp2 = makeAddr("lp2");
        address lp3 = makeAddr("lp3");

        address[3] memory lps = [lp1, lp2, lp3];
        for (uint256 i = 0; i < 3; i++) {
            usdc.mint(lps[i], 1_000e6);
            vm.startPrank(lps[i]);
            usdc.approve(address(baseVault), type(uint256).max);
            baseVault.deposit(1_000e6);
            vm.stopPrank();
        }

        // Borrower takes 100% of liquidity (3,000 mUSDC)
        vm.prank(borrower);
        baseVault.borrow(3_000e6);
        assertEq(baseVault.availableLiquidity(), 0);

        // All 3 LPs queue withdrawals in FIFO order
        for (uint256 i = 0; i < 3; i++) {
            vm.prank(lps[i]);
            baseVault.requestWithdraw(1_000e6);
        }
        assertEq(baseVault.pendingQueueCount(), 3);

        // Partial repay of 1,500 -> settles LP1 (1,000) + half of LP2 (500), LP3 waits
        vm.prank(borrower);
        baseVault.repay(1_500e6);

        vm.prank(callbackProxy);
        baseVault.settleQueue(owner, 10);

        assertEq(usdc.balanceOf(lp1), 1_000e6);
        assertEq(usdc.balanceOf(lp2), 500e6);
        assertEq(usdc.balanceOf(lp3), 0);
        assertEq(baseVault.head(), 1);
        assertEq(baseVault.totalQueued(), 1_500e6);
    }

    /// @notice Use Case 2: Cross-Chain Treasury / RWA T+0 Redemption using JIT Backstop.
    function test_UC2_CrossChainTreasuryT0Backstop() public {
        baseVault.setAuthorizedSettler(address(settler));
        vm.warp(vm.getBlockTimestamp() + 2 days + 1);
        baseVault.executeAuthorizedSettlerUpdate();

        address treasuryDesk = makeAddr("treasuryDesk");
        usdc.mint(owner, 10_000e6);
        usdc.approve(address(baseVault), type(uint256).max);
        baseVault.deposit(5_000e6);
        baseVault.setBackstopCap(10_000);
        baseVault.fundBackstop(5_000e6);

        usdc.mint(treasuryDesk, 2_000e6);
        vm.startPrank(treasuryDesk);
        usdc.approve(address(baseVault), type(uint256).max);
        baseVault.deposit(2_000e6);
        vm.stopPrank();

        // Active liquidity fully borrowed -> 100% utilization
        vm.prank(borrower);
        baseVault.borrow(7_000e6);

        // Treasury requests T+0 redemption -> queued
        vm.prank(treasuryDesk);
        baseVault.requestWithdraw(2_000e6);
        assertEq(baseVault.pendingQueueCount(), 1);

        // Reactive Settler sees WithdrawQueued and dispatches commitBackstopAndSettle
        IReactive.LogRecord memory queuedLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: address(baseVault),
            topic0: settler.TOPIC_WITHDRAW_QUEUED(),
            topic1: 0,
            topic2: uint256(uint160(treasuryDesk)),
            topic3: 0,
            data: abi.encode(uint256(2_000e6), block.timestamp),
            blockNumber: 1,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
        vm.prank(SYSTEM);
        settler.react(queuedLog);
        assertEq(settler.callbacksDispatched(BASE_SEPOLIA), 1);

        // The callback proxy injects the Reactive settler address into the address(0) payload slot.
        vm.prank(callbackProxy);
        vm.expectRevert(FifoLiquidityVault.UnauthorizedSettler.selector);
        baseVault.commitBackstopAndSettle(owner, 2_000e6, 10);

        // The authorized Reactive settler unlocks 2,000 and pays the T+0 redemption.
        vm.prank(callbackProxy);
        baseVault.commitBackstopAndSettle(address(settler), 2_000e6, 10);

        assertEq(usdc.balanceOf(treasuryDesk), 2_000e6);
        assertEq(baseVault.backstopReserve(), 3_000e6);
        assertEq(baseVault.pendingQueueCount(), 0);
    }

    /// @notice Use Case 3: Solver / Market-Maker Multi-Batch Settlement (> MAX_BATCH = 20).
    function test_UC3_SolverMultiBatchSettlement() public {
        uint256 totalSolvers = 25;
        uint256 unit = 100e6;

        for (uint256 i = 0; i < totalSolvers; i++) {
            address solver = address(uint160(0x1000 + i));
            usdc.mint(solver, unit);
            vm.startPrank(solver);
            usdc.approve(address(baseVault), unit);
            baseVault.deposit(unit);
            vm.stopPrank();
        }

        vm.prank(borrower);
        baseVault.borrow(totalSolvers * unit);

        for (uint256 i = 0; i < totalSolvers; i++) {
            address solver = address(uint160(0x1000 + i));
            vm.prank(solver);
            baseVault.requestWithdraw(unit);
        }
        assertEq(baseVault.pendingQueueCount(), 25);

        // Full repayment arrives
        vm.prank(borrower);
        baseVault.repay(totalSolvers * unit);

        // Batch 1 (max 20)
        vm.prank(callbackProxy);
        uint256 settled1 = baseVault.settleQueue(owner, 20);
        assertEq(settled1, 20);
        assertEq(baseVault.pendingQueueCount(), 5);

        // Batch 2 (remaining 5)
        vm.prank(callbackProxy);
        uint256 settled2 = baseVault.settleQueue(owner, 20);
        assertEq(settled2, 5);
        assertEq(baseVault.pendingQueueCount(), 0);
        assertEq(baseVault.totalQueued(), 0);
    }

    /// @notice Use Case 4: Base Sepolia 200ms block-time timestamp progression & ordering.
    function test_UC4_BaseSepolia200msTimestampOrdering() public {
        address u1 = makeAddr("u1");
        address u2 = makeAddr("u2");
        usdc.mint(u1, 500e6);
        usdc.mint(u2, 500e6);

        vm.prank(u1);
        usdc.approve(address(baseVault), 500e6);
        vm.prank(u1);
        baseVault.deposit(500e6);

        vm.prank(u2);
        usdc.approve(address(baseVault), 500e6);
        vm.prank(u2);
        baseVault.deposit(500e6);

        vm.prank(borrower);
        baseVault.borrow(1_000e6);

        vm.warp(1_700_000_000);
        vm.prank(u1);
        uint256 id1 = baseVault.requestWithdraw(500e6);

        // Simulate 1 second later (5 Base Sepolia blocks at 200ms)
        vm.roll(block.number + 5);
        vm.warp(1_700_000_001);
        vm.prank(u2);
        uint256 id2 = baseVault.requestWithdraw(500e6);

        (, , , uint256 ts1) = baseVault.queue(id1);
        (, , , uint256 ts2) = baseVault.queue(id2);
        assertLt(ts1, ts2);
    }
}
