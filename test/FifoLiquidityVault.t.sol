// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {FifoLiquidityVault} from "../src/FifoLiquidityVault.sol";

contract FifoLiquidityVaultTest is Test {
    MockUSDC internal usdc;
    FifoLiquidityVault internal vault;

    address internal owner = address(this);
    address internal callbackProxy = makeAddr("callbackProxy");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal borrower = makeAddr("borrower");

    uint256 internal constant ONE_K = 1_000e6;

    function setUp() public {
        usdc = new MockUSDC(owner);
        // Deployer (owner) is the initial rvm_id recorded by AbstractCallback
        vault = new FifoLiquidityVault(address(usdc), callbackProxy, owner, owner);

        usdc.mint(alice, 10_000e6);
        usdc.mint(bob, 10_000e6);
        usdc.mint(borrower, 10_000e6);
        usdc.mint(owner, 10_000e6);

        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(borrower);
        usdc.approve(address(vault), type(uint256).max);
        usdc.approve(address(vault), type(uint256).max);

        vault.setBorrowerLimit(borrower, 50_000e6);
        vault.setBorrowerLimit(owner, 50_000e6);
    }

    function test_ImmediateWithdrawWhenLiquidAndQueueEmpty() public {
        vm.prank(alice);
        vault.deposit(ONE_K);

        uint256 beforeBal = usdc.balanceOf(alice);
        vm.prank(alice);
        uint256 qId = vault.requestWithdraw(ONE_K);

        assertEq(qId, type(uint256).max);
        assertEq(usdc.balanceOf(alice), beforeBal + ONE_K);
        assertEq(vault.pendingQueueCount(), 0);
    }

    function test_StrictFifoOrderAndPartialFill() public {
        // Alice and Bob deposit 1000 each (2000 total)
        vm.prank(alice);
        vault.deposit(ONE_K);
        vm.prank(bob);
        vault.deposit(ONE_K);

        // Borrower borrows all 2000 (100% utilization)
        vm.prank(borrower);
        vault.borrow(2 * ONE_K);
        assertEq(vault.availableLiquidity(), 0);

        // Alice queues 1000, Bob queues 1000
        vm.prank(alice);
        uint256 q0 = vault.requestWithdraw(ONE_K);
        vm.prank(bob);
        uint256 q1 = vault.requestWithdraw(ONE_K);
        assertEq(q0, 0);
        assertEq(q1, 1);
        assertEq(vault.pendingQueueCount(), 2);
        assertEq(vault.totalQueued(), 2 * ONE_K);

        // Borrower repays 600 -> partial fill for Alice only (FIFO!)
        vm.prank(borrower);
        vault.repay(600e6);

        uint256 aliceBefore = usdc.balanceOf(alice);
        uint256 bobBefore = usdc.balanceOf(bob);

        vm.prank(callbackProxy);
        vault.settleQueue(owner, 10);

        assertEq(usdc.balanceOf(alice), aliceBefore + 600e6);
        assertEq(usdc.balanceOf(bob), bobBefore); // Bob waits behind Alice
        assertEq(vault.head(), 0);
        assertEq(vault.totalQueued(), 1_400e6);

        // Borrower repays remaining 1400 -> Alice gets remaining 400, Bob gets 1000
        vm.prank(borrower);
        vault.repay(1_400e6);

        vm.prank(callbackProxy);
        vault.settleQueue(owner, 10);

        assertEq(usdc.balanceOf(alice), aliceBefore + ONE_K);
        assertEq(usdc.balanceOf(bob), bobBefore + ONE_K);
        assertEq(vault.head(), 2);
        assertEq(vault.pendingQueueCount(), 0);
        assertEq(vault.totalQueued(), 0);
    }

    function test_BackstopUnlockAndSettle() public {
        vm.prank(alice);
        vault.deposit(ONE_K);
        vault.setBackstopCap(10_000);
        vault.fundBackstop(ONE_K);

        vm.prank(borrower);
        vault.borrow(ONE_K);

        // Backstop is locked, so availableLiquidity is 0
        assertEq(vault.availableLiquidity(), 0);

        vm.prank(alice);
        vault.requestWithdraw(ONE_K);
        assertEq(vault.pendingQueueCount(), 1);

        uint256 aliceBefore = usdc.balanceOf(alice);
        vm.prank(callbackProxy);
        vault.commitBackstopAndSettle(owner, ONE_K, 10);

        assertEq(usdc.balanceOf(alice), aliceBefore + ONE_K);
        assertEq(vault.pendingQueueCount(), 0);
        assertEq(vault.backstopReserve(), 0);
    }

    function test_RevertUnauthorizedCallbackSender() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.settleQueue(owner, 5);
    }

    function test_RevertWrongRvmId() public {
        vm.prank(callbackProxy);
        vm.expectRevert(FifoLiquidityVault.UnauthorizedSettler.selector);
        vault.settleQueue(alice, 5);
    }

    function test_BorrowerAccessAndDebtAreEnforced() public {
        address unauthorized = makeAddr("unauthorized");

        vm.prank(unauthorized);
        vm.expectRevert(FifoLiquidityVault.UnauthorizedBorrower.selector);
        vault.borrow(1e6);

        vm.prank(alice);
        vault.deposit(ONE_K);
        vm.prank(borrower);
        vault.borrow(ONE_K);

        assertEq(vault.borrowerDebt(borrower), ONE_K);
        assertEq(vault.totalBorrowed(), ONE_K);

        vm.prank(alice);
        vm.expectRevert(FifoLiquidityVault.NoDebtToRepay.selector);
        vault.repay(1e6);
    }

    function test_CancelQueuedWithdrawalRestoresDeposit() public {
        vm.prank(alice);
        vault.deposit(ONE_K);
        vm.prank(borrower);
        vault.borrow(ONE_K);

        vm.prank(alice);
        uint256 queueId = vault.requestWithdraw(ONE_K);
        assertEq(vault.pendingQueueCount(), 1);

        vm.recordLogs();
        vm.prank(alice);
        vault.cancelWithdraw(queueId);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(vault.pendingQueueCount(), 0);
        assertEq(vault.totalQueued(), 0);
        assertEq(vault.deposits(alice), ONE_K);
        assertEq(logs.length, 1);
        assertEq(logs[0].topics[0], keccak256("QueueCancelled(uint256,address,uint256,uint256)"));
    }

    function test_AuthorizedSettlerChangeUsesTimelock() public {
        address newSettler = makeAddr("newSettler");

        vault.setAuthorizedSettler(newSettler);
        assertEq(vault.pendingAuthorizedSettler(), newSettler);
        assertEq(vault.authorizedSettler(), owner);

        vm.expectRevert(FifoLiquidityVault.TimelockNotExpired.selector);
        vault.executeAuthorizedSettlerUpdate();

        vm.warp(block.timestamp + vault.AUTHORIZED_SETTLER_UPDATE_DELAY() + 1);
        vault.executeAuthorizedSettlerUpdate();

        assertEq(vault.authorizedSettler(), newSettler);
        assertEq(vault.pendingAuthorizedSettler(), address(0));
    }

    function testFuzz_FifoConservation(uint96 depositAmt, uint96 borrowAmt, uint96 repayAmt) public {
        uint256 dep = bound(uint256(depositAmt), 1e6, 50_000e6);
        uint256 bor = bound(uint256(borrowAmt), 1e6, dep);
        uint256 rep = bound(uint256(repayAmt), 1e6, bor);

        usdc.mint(alice, dep);
        usdc.mint(borrower, rep);

        vm.prank(alice);
        vault.deposit(dep);
        vm.prank(borrower);
        vault.borrow(bor);

        uint256 aliceBefore = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.requestWithdraw(dep);

        vm.prank(borrower);
        vault.repay(rep);

        vm.prank(callbackProxy);
        vault.settleQueue(owner, 10);

        uint256 received = usdc.balanceOf(alice) - aliceBefore;
        assertEq(received + vault.totalQueued(), dep);
    }
}
