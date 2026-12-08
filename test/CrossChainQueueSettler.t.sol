// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {CrossChainQueueSettler} from "../src/CrossChainQueueSettler.sol";

contract CrossChainQueueSettlerTest is Test {
    CrossChainQueueSettler internal settler;

    address internal constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant UNICHAIN_SEPOLIA = 1301;
    address internal baseVault = makeAddr("baseVault");
    address internal unichainVault = makeAddr("unichainVault");

    function setUp() public {
        settler = new CrossChainQueueSettler(BASE_SEPOLIA, baseVault, UNICHAIN_SEPOLIA, unichainVault);
    }

    function test_ReactOnWithdrawQueuedAndRepayDispatchesCallbacks() public {
        IReactive.LogRecord memory queuedLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_WITHDRAW_QUEUED(),
            topic1: 0,
            topic2: uint256(uint160(makeAddr("alice"))),
            topic3: 0,
            data: abi.encode(uint256(500e6), block.timestamp),
            blockNumber: 100,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });

        vm.prank(SYSTEM);
        settler.react(queuedLog);

        assertEq(settler.pendingQueueEstimate(BASE_SEPOLIA), 1);
        assertEq(settler.callbacksDispatched(BASE_SEPOLIA), 1);

        IReactive.LogRecord memory repayLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_REPAY(),
            topic1: uint256(uint160(makeAddr("borrower"))),
            topic2: 0,
            topic3: 0,
            data: abi.encode(uint256(500e6), block.timestamp),
            blockNumber: 105,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });

        vm.prank(SYSTEM);
        settler.react(repayLog);

        assertEq(settler.callbacksDispatched(BASE_SEPOLIA), 2);
    }

    function test_QueueCancelledDecrementsQueueEstimateOnce() public {
        IReactive.LogRecord memory queuedLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_WITHDRAW_QUEUED(),
            topic1: 0,
            topic2: uint256(uint160(makeAddr("alice"))),
            topic3: 0,
            data: abi.encode(uint256(500e6), block.timestamp),
            blockNumber: 100,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
        vm.prank(SYSTEM);
        settler.react(queuedLog);
        vm.prank(SYSTEM);
        settler.react(queuedLog);
        assertEq(settler.pendingQueueEstimate(BASE_SEPOLIA), 2);

        IReactive.LogRecord memory cancelledLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_QUEUE_CANCELLED(),
            topic1: 0,
            topic2: uint256(uint160(makeAddr("alice"))),
            topic3: 0,
            data: abi.encode(uint256(500e6), block.timestamp),
            blockNumber: 101,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
        vm.prank(SYSTEM);
        settler.react(cancelledLog);

        assertEq(settler.pendingQueueEstimate(BASE_SEPOLIA), 1);
    }

    function test_BatchSettledSyncsQueueEstimateAndAvoidsExtraCallbacks() public {
        IReactive.LogRecord memory batchDoneLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_BATCH_SETTLED(),
            topic1: 0,
            topic2: 0,
            topic3: 0,
            data: abi.encode(uint256(5), uint256(0), block.timestamp),
            blockNumber: 110,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });

        vm.prank(SYSTEM);
        settler.react(batchDoneLog);
        assertEq(settler.pendingQueueEstimate(BASE_SEPOLIA), 0);
        assertEq(settler.callbacksDispatched(BASE_SEPOLIA), 0);

        IReactive.LogRecord memory batchMoreLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: baseVault,
            topic0: settler.TOPIC_BATCH_SETTLED(),
            topic1: 0,
            topic2: 0,
            topic3: 0,
            data: abi.encode(uint256(8), uint256(3), block.timestamp),
            blockNumber: 111,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });

        vm.prank(SYSTEM);
        settler.react(batchMoreLog);
        assertEq(settler.pendingQueueEstimate(BASE_SEPOLIA), 3);
        assertEq(settler.callbacksDispatched(BASE_SEPOLIA), 1);
    }

    function test_RevertUnknownOriginVault() public {
        IReactive.LogRecord memory badLog = IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: makeAddr("attackerVault"),
            topic0: settler.TOPIC_REPAY(),
            topic1: 0,
            topic2: 0,
            topic3: 0,
            data: abi.encode(uint256(100e6), block.timestamp),
            blockNumber: 120,
            opCode: 0,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });

        vm.prank(SYSTEM);
        vm.expectRevert("Unknown origin vault");
        settler.react(badLog);
    }
}
