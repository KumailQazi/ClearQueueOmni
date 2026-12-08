// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import "forge-std/Test.sol";
import "../src/FifoLiquidityVault.sol";
import "../src/MockUSDC.sol";

/// @title FifoLiquidityVaultBackstopCapTest
/// @notice Foundry test suite for the H-02 defense-in-depth backstop cap mechanism.
/// @dev Tests all new state variables, functions, and error conditions added
///      to enforce a dynamic backstopReserve cap as a percentage of totalDeposits.
contract FifoLiquidityVaultBackstopCapTest is Test {
    FifoLiquidityVault vault;
    MockUSDC usdc;

    address owner = makeAddr("owner");
    address lp = makeAddr("lp");
    address lp2 = makeAddr("lp2");
    address backstopFunder = makeAddr("backstopFunder");
    address borrower = makeAddr("borrower");
    address callbackProxy = makeAddr("callbackProxy");
    address callbackSender = makeAddr("callbackSender");

    uint256 constant INITIAL_MINT = 1_000_000e6;
    uint256 constant LP_DEPOSIT = 100_000e6;

    function setUp() public {
        vm.startPrank(owner);
        usdc = new MockUSDC(owner);
        vault = new FifoLiquidityVault(
            address(usdc),
            callbackProxy,
            callbackSender,
            owner
        );
        vm.stopPrank();

        // Mint USDC to all actors
        vm.startPrank(owner);
        usdc.mint(lp, INITIAL_MINT);
        usdc.mint(lp2, INITIAL_MINT);
        usdc.mint(backstopFunder, INITIAL_MINT);
        usdc.mint(borrower, INITIAL_MINT);
        vm.stopPrank();

        // Approve vault for all actors
        vm.prank(lp);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(lp2);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(backstopFunder);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(borrower);
        usdc.approve(address(vault), type(uint256).max);
    }

    // ================================================================
    // HELPERS
    // ================================================================

    function _lpDeposit(address lpAddr, uint256 amount) internal {
        vm.prank(lpAddr);
        vault.deposit(amount);
    }

    function _fundBackstop(address funder, uint256 amount) internal {
        vm.prank(funder);
        vault.fundBackstop(amount);
    }

    // ================================================================
    // TEST 1: Default Backstop Cap Configuration
    // ================================================================

    function test_DefaultBackstopCap_Is5000Bps() public view {
        // Default cap should be 50% of totalDeposits (5000 basis points)
        assertEq(vault.backstopCapBps(), 5000, "Default cap should be 5000 bps (50%)");
    }

    function test_DefaultBackstopCapPrecision() public view {
        assertEq(vault.BACKSTOP_CAP_PRECISION(), 10_000, "Precision should be 10000 bps");
    }

    // ================================================================
    // TEST 2: backstopCap() View Function
    // ================================================================

    function test_BackstopCap_EmptyVault() public view {
        // With no deposits, cap should be 0
        assertEq(vault.backstopCap(), 0, "Cap with 0 deposits should be 0");
    }

    function test_BackstopCap_WithDeposits() public {
        _lpDeposit(lp, LP_DEPOSIT);

        uint256 expectedCap = (LP_DEPOSIT * 5000) / 10_000; // 50% of 100k = 50k
        assertEq(vault.backstopCap(), expectedCap, "Cap should be 50% of deposits");
    }

    function test_BackstopCap_UpdatesWhenDepositsChange() public {
        _lpDeposit(lp, LP_DEPOSIT);
        assertEq(vault.backstopCap(), 50_000e6, "Cap after first deposit");

        _lpDeposit(lp2, LP_DEPOSIT);
        assertEq(vault.backstopCap(), 100_000e6, "Cap after second deposit (50% of 200k)");
    }

    function test_BackstopCap_AfterWithdrawal() public {
        _lpDeposit(lp, LP_DEPOSIT);
        _fundBackstop(backstopFunder, LP_DEPOSIT / 2);
        assertEq(vault.backstopCap(), 50_000e6);

        // Queue and cancel withdrawal to reduce deposits
        vm.startPrank(owner);
        vault.addAuthorizedBorrower(borrower);
        vault.setBorrowerDebtLimit(borrower, LP_DEPOSIT);
        vm.stopPrank();

        vm.prank(borrower);
        vault.borrow(LP_DEPOSIT);

        vm.prank(lp);
        vault.requestWithdraw(LP_DEPOSIT);

        // Cap should still be based on totalDeposits before withdrawal is finalized
        // Actually, requestWithdraw reduces totalDeposits immediately
        assertEq(vault.totalDeposits(), 0, "Deposits should be 0 after queue");
        assertEq(vault.backstopCap(), 0, "Cap should be 0 after all deposits withdrawn");
        assertEq(vault.backstopReserve(), LP_DEPOSIT / 2, "Existing reserve remains funded above the new cap");
    }

    // ================================================================
    // TEST 3: fundBackstop Within Cap
    // ================================================================

    function test_FundBackstop_WithinCap_Succeeds() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        uint256 fundAmount = 30_000e6; // Under the 50k cap

        uint256 funderBalBefore = usdc.balanceOf(backstopFunder);
        uint256 vaultBalBefore = usdc.balanceOf(address(vault));

        vm.prank(backstopFunder);
        vault.fundBackstop(fundAmount);

        assertEq(vault.backstopReserve(), fundAmount, "Reserve should equal funded amount");
        assertEq(usdc.balanceOf(backstopFunder), funderBalBefore - fundAmount, "Funder balance should decrease");
        assertEq(usdc.balanceOf(address(vault)), vaultBalBefore + fundAmount, "Vault balance should increase");
    }

    function test_FundBackstop_AtExactCap_Succeeds() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        uint256 fundAmount = 50_000e6; // Exactly at cap

        vm.prank(backstopFunder);
        vault.fundBackstop(fundAmount);

        assertEq(vault.backstopReserve(), fundAmount, "Reserve should equal cap");
    }

    function test_FundBackstop_MultipleTimesWithinCap_Succeeds() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        vm.prank(backstopFunder);
        vault.fundBackstop(20_000e6);

        vm.prank(backstopFunder);
        vault.fundBackstop(20_000e6);

        assertEq(vault.backstopReserve(), 40_000e6, "Reserve should accumulate");
    }

    function test_FundBackstop_EmitsEvent() public {
        _lpDeposit(lp, LP_DEPOSIT);

        vm.expectEmit(true, false, false, true);
        emit FifoLiquidityVault.BackstopFunded(backstopFunder, 10_000e6, block.timestamp);

        vm.prank(backstopFunder);
        vault.fundBackstop(10_000e6);
    }

    // ================================================================
    // TEST 4: fundBackstop Exceeds Cap (Core H-02 Defense)
    // ================================================================

    function test_FundBackstop_ExceedsCap_Reverts() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        uint256 fundAmount = 60_000e6; // Exceeds 50k cap

        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(fundAmount);
    }

    function test_FundBackstop_CumulativeExceedsCap_Reverts() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        vm.prank(backstopFunder);
        vault.fundBackstop(30_000e6); // First funding OK

        // Second funding would push total to 70k > 50k cap
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(30_000e6);
    }

    function test_FundBackstop_ExceedsCap_AfterDepositIncrease() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50,000e6

        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6); // At cap

        // More deposits increase cap
        _lpDeposit(lp2, LP_DEPOSIT); // Cap now = 100,000e6

        // Now can fund more
        vm.prank(backstopFunder);
        vault.fundBackstop(30_000e6); // Should succeed

        assertEq(vault.backstopReserve(), 80_000e6, "Reserve should be 80k after cap increase");
    }

    // ================================================================
    // TEST 5: Zero Cap (Disabled) Behavior
    // ================================================================

    function test_SetBackstopCapToZero_DisablesCap() public {
        _lpDeposit(lp, LP_DEPOSIT);

        vm.prank(owner);
        vault.setBackstopCap(0); // Disable cap

        assertEq(vault.backstopCapBps(), 0, "Cap should be 0");

        // With cap disabled, backstopCap() returns type(uint256).max
        assertEq(vault.backstopCap(), type(uint256).max, "Disabled cap should be max uint");

        // Should be able to fund any amount
        vm.prank(backstopFunder);
        vault.fundBackstop(500_000e6); // Large amount should succeed

        assertEq(vault.backstopReserve(), 500_000e6, "Large funding should succeed with disabled cap");
    }

    // ================================================================
    // TEST 6: setBackstopCap Access Control
    // ================================================================

    function test_SetBackstopCap_OnlyOwner() public {
        vm.prank(owner);
        vault.setBackstopCap(3000); // 30%

        assertEq(vault.backstopCapBps(), 3000, "Owner should be able to set cap");
    }

    function test_SetBackstopCap_NonOwner_Reverts() public {
        vm.prank(lp);
        vm.expectRevert();
        vault.setBackstopCap(3000);
    }

    function test_SetBackstopCap_ExceedsPrecision_Reverts() public {
        vm.prank(owner);
        vm.expectRevert(FifoLiquidityVault.InvalidCapBps.selector);
        vault.setBackstopCap(10_001); // Exceeds 10000 precision
    }

    function test_SetBackstopCap_AtPrecision_Succeeds() public {
        vm.prank(owner);
        vault.setBackstopCap(10_000); // 100%

        assertEq(vault.backstopCapBps(), 10_000, "Should allow 100% cap");
    }

    function test_SetBackstopCap_EmitsEvent() public {
        vm.expectEmit(false, false, false, true);
        emit FifoLiquidityVault.BackstopCapUpdated(2500, block.timestamp);

        vm.prank(owner);
        vault.setBackstopCap(2500); // 25%
    }

    // ================================================================
    // TEST 7: Cap Integration with availableLiquidity()
    // ================================================================

    function test_AvailableLiquidity_WithBackstopReserve() public {
        _lpDeposit(lp, LP_DEPOSIT); // Vault has 100k

        vm.prank(backstopFunder);
        vault.fundBackstop(30_000e6); // Reserve = 30k

        // availableLiquidity = balance - backstopReserve
        // balance = 100k (deposits) + 30k (backstop) = 130k
        // available = 130k - 30k = 100k
        assertEq(vault.availableLiquidity(), LP_DEPOSIT, "Available should equal deposits");
    }

    function test_AvailableLiquidity_BackstopEqualsBalance() public {
        _lpDeposit(lp, LP_DEPOSIT); // Vault has 100k

        // Fund exactly enough to make backstopReserve approach the balance
        // Note: With exact-transfer MockUSDC, balance increases by same amount
        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6); // At cap

        // balance = 100k + 50k = 150k, reserve = 50k
        // available = 150k - 50k = 100k
        assertEq(vault.availableLiquidity(), LP_DEPOSIT, "Available should still equal deposits");
    }

    // ================================================================
    // TEST 8: Cap Integration with Withdrawal Queue
    // ================================================================

    function test_BackstopCap_PreventsGriefingQueueFreeze() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50k

        // Without cap, attacker could fund huge backstop to freeze withdrawals
        // With cap, maximum reserve is limited to 50k
        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6); // At cap

        // Attacker tries to fund more - should revert
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(1e6);

        // LP can still withdraw because availableLiquidity is preserved
        assertEq(vault.availableLiquidity(), LP_DEPOSIT, "Liquidity should remain available");
    }

    // ================================================================
    // TEST 9: Cap Edge Cases
    // ================================================================

    function test_FundBackstop_ZeroAmount_Reverts() public {
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.ZeroAmount.selector);
        vault.fundBackstop(0);
    }

    function test_BackstopCap_WithNoDeposits_AnyFundingReverts() public {
        // Cap = 0 when no deposits, so any funding should revert
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(1e6);
    }

    function test_BackstopCap_AfterFullWithdrawal() public {
        _lpDeposit(lp, LP_DEPOSIT);

        vm.startPrank(owner);
        vault.addAuthorizedBorrower(borrower);
        vault.setBorrowerDebtLimit(borrower, LP_DEPOSIT);
        vm.stopPrank();

        vm.prank(borrower);
        vault.borrow(LP_DEPOSIT);

        // LP queues withdrawal (reduces totalDeposits to 0)
        vm.prank(lp);
        vault.requestWithdraw(LP_DEPOSIT);

        // Now cap = 0, so funding should revert
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(1e6);
    }

    // ================================================================
    // TEST 10: Reentrancy Protection
    // ================================================================

    function test_FundBackstop_NonReentrant() public {
        _lpDeposit(lp, LP_DEPOSIT);

        // The nonReentrant modifier is present on fundBackstop
        // This test verifies the function is callable (modifier doesn't block normal flow)
        vm.prank(backstopFunder);
        vault.fundBackstop(10_000e6);

        assertEq(vault.backstopReserve(), 10_000e6, "Should succeed with nonReentrant");
    }

    // ================================================================
    // TEST 11: Backstop Unlock Reduces Reserve
    // ================================================================

    function test_CommitBackstopAndSettle_ReducesReserve() public {
        _lpDeposit(lp, LP_DEPOSIT);

        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6);

        assertEq(vault.backstopReserve(), 50_000e6);

        // Simulate Reactive callback unlocking backstop
        vm.prank(callbackProxy);
        vault.commitBackstopAndSettle(callbackSender, 20_000e6, 10);

        assertEq(vault.backstopReserve(), 30_000e6, "Reserve should decrease after unlock");
    }

    function test_CommitBackstopAndSettle_UnlockAmountExceedsReserve() public {
        _lpDeposit(lp, LP_DEPOSIT);

        vm.prank(backstopFunder);
        vault.fundBackstop(10_000e6);

        // Try to unlock more than reserve
        vm.prank(callbackProxy);
        vault.commitBackstopAndSettle(callbackSender, 100_000e6, 10);

        // Should cap at full reserve
        assertEq(vault.backstopReserve(), 0, "Reserve should be fully unlocked");
    }

    // ================================================================
    // TEST 12: Integration - Full Flow with Cap
    // ================================================================

    function test_FullFlow_BackstopCapEnforced() public {
        // 1. LP deposits
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50k

        // 2. Backstop funder fills to cap
        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6);

        assertEq(vault.backstopReserve(), 50_000e6);
        assertEq(vault.backstopCap(), 50_000e6);

        // 3. Another LP deposits, increasing cap
        _lpDeposit(lp2, LP_DEPOSIT); // Cap now = 100k
        assertEq(vault.backstopCap(), 100_000e6);

        // 4. Can fund more now
        vm.prank(backstopFunder);
        vault.fundBackstop(30_000e6);

        assertEq(vault.backstopReserve(), 80_000e6);

        // 5. Owner lowers cap
        vm.prank(owner);
        vault.setBackstopCap(7000); // 70%

        // Cap is now 70% of 200k = 140k, so current 80k reserve is still valid
        assertEq(vault.backstopCap(), 140_000e6);

        // 6. Can fund up to new cap
        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6); // 80k + 50k = 130k < 140k

        assertEq(vault.backstopReserve(), 130_000e6);

        // 7. Next funding would exceed
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(20_000e6); // 130k + 20k = 150k > 140k
    }

    // ================================================================
    // TEST 13: Cap Doesn't Affect Existing Reserve Above New Cap
    // ================================================================

    function test_ExistingReserve_AboveNewCap_NotAutoReduced() public {
        _lpDeposit(lp, LP_DEPOSIT); // Cap = 50k

        vm.prank(backstopFunder);
        vault.fundBackstop(50_000e6); // At cap

        // Owner lowers cap
        vm.prank(owner);
        vault.setBackstopCap(2000); // 20% = 20k cap

        // Existing reserve is NOT automatically reduced
        // (This is by design - cap only affects NEW funding)
        assertEq(vault.backstopReserve(), 50_000e6, "Existing reserve should not be auto-reduced");
        assertEq(vault.backstopCap(), 20_000e6, "New cap should be lower");

        // New funding should revert
        vm.prank(backstopFunder);
        vm.expectRevert(FifoLiquidityVault.BackstopCapExceeded.selector);
        vault.fundBackstop(1e6);
    }
}
