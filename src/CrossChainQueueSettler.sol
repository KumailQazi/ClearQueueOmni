// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib-omni/base/AbstractReactive.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib-omni/interfaces/ISystemContract.sol";

/// @title CrossChainQueueSettler
/// @notice Deployed on Reactive Lasna (5318007) using reactive-lib-omni.
///         Subscribes to Repay, Deposit, LiquidityAdded, WithdrawQueued, and BatchSettled
///         across Base Sepolia (84532) and Unichain Sepolia (1301) and requests callbacks
///         via SYSTEM.requestCallbackV_1_0.
contract CrossChainQueueSettler is AbstractReactive {
    uint64 public constant CALLBACK_GAS_LIMIT = 750_000;
    uint256 public constant DEFAULT_BATCH = 8;

    uint256 public constant TOPIC_REPAY = uint256(keccak256("Repay(address,uint256,uint256)"));
    uint256 public constant TOPIC_DEPOSIT = uint256(keccak256("Deposit(address,uint256,uint256)"));
    uint256 public constant TOPIC_LIQUIDITY_ADDED = uint256(keccak256("LiquidityAdded(address,uint256,uint256)"));
    uint256 public constant TOPIC_WITHDRAW_QUEUED = uint256(keccak256("WithdrawQueued(uint256,address,uint256,uint256)"));
    uint256 public constant TOPIC_WITHDRAW_CANCELLED = uint256(keccak256("WithdrawCancelled(uint256,address,uint256,uint256)"));
    uint256 public constant TOPIC_QUEUE_CANCELLED = uint256(keccak256("QueueCancelled(uint256,address,uint256,uint256)"));
    uint256 public constant TOPIC_BATCH_SETTLED = uint256(keccak256("BatchSettled(uint256,uint256,uint256)"));

    uint256 public immutable baseChainId;
    uint256 public immutable unichainChainId;
    address public immutable baseVault;
    address public immutable unichainVault;

    mapping(uint256 => uint256) public pendingQueueEstimate;
    mapping(uint256 => uint256) public callbacksDispatched;

    event SettlerCallbackDispatched(
        uint256 indexed targetChainId,
        address indexed targetVault,
        bytes4 selector,
        uint256 pendingEstimate
    );

    constructor(
        uint256 _baseChainId,
        address _baseVault,
        uint256 _unichainChainId,
        address _unichainVault
    ) payable {
        baseChainId = _baseChainId;
        baseVault = _baseVault;
        unichainChainId = _unichainChainId;
        unichainVault = _unichainVault;

        if (address(SYSTEM).code.length > 0) {
            _subscribeVault(_baseChainId, _baseVault);
            if (_unichainVault != address(0)) {
                _subscribeVault(_unichainChainId, _unichainVault);
            }
        }
    }

    function _subscribeVault(uint256 chainId, address vault) internal {
        uint256[7] memory topics = [
            TOPIC_REPAY,
            TOPIC_DEPOSIT,
            TOPIC_LIQUIDITY_ADDED,
            TOPIC_WITHDRAW_QUEUED,
            TOPIC_WITHDRAW_CANCELLED,
            TOPIC_QUEUE_CANCELLED,
            TOPIC_BATCH_SETTLED
        ];
        for (uint256 i = 0; i < topics.length; i++) {
            SYSTEM.subscribe(
                chainId,
                vault,
                topics[i],
                REACTIVE_IGNORE,
                REACTIVE_IGNORE,
                REACTIVE_IGNORE
            );
        }
    }

    /// @notice Entry point called by Reactive Omni SYSTEM contract (0x8888...8888).
    function react(IReactive.LogRecord calldata log_) external onlySystem {
        uint256 chainId = log_.chainId;
        address vault = log_.contractAddress;
        uint256 topic0 = log_.topic0;

        require(
            (chainId == baseChainId && vault == baseVault) ||
                (unichainVault != address(0) && chainId == unichainChainId && vault == unichainVault),
            "Unknown origin vault"
        );

        if (topic0 == TOPIC_WITHDRAW_QUEUED) {
            pendingQueueEstimate[chainId] += 1;
            if (unichainVault != address(0)) {
                uint256 requestedAmount = abi.decode(log_.data, (uint256));
                bytes memory payload = abi.encodeWithSignature(
                    "commitBackstopAndSettle(address,uint256,uint256)",
                    address(0),
                    requestedAmount,
                    DEFAULT_BATCH
                );
                _requestCallback(chainId, vault, payload);
            }
            return;
        }

        if (topic0 == TOPIC_WITHDRAW_CANCELLED || topic0 == TOPIC_QUEUE_CANCELLED) {
            uint256 remaining = pendingQueueEstimate[chainId];
            pendingQueueEstimate[chainId] = remaining > 0 ? remaining - 1 : 0;
            if (pendingQueueEstimate[chainId] > 0) {
                _dispatchSettle(chainId, vault);
            }
            return;
        }

        if (topic0 == TOPIC_BATCH_SETTLED) {
            (, uint256 remainingQueueCount, ) = abi.decode(log_.data, (uint256, uint256, uint256));
            pendingQueueEstimate[chainId] = remainingQueueCount;
            if (remainingQueueCount > 0) {
                _dispatchSettle(chainId, vault);
            }
            return;
        }

        if (topic0 == TOPIC_REPAY || topic0 == TOPIC_DEPOSIT || topic0 == TOPIC_LIQUIDITY_ADDED) {
            if (pendingQueueEstimate[chainId] > 0) {
                _dispatchSettle(chainId, vault);
            }
        }
    }

    function _dispatchSettle(uint256 chainId, address vault) internal {
        bytes memory payload = abi.encodeWithSignature(
            "settleQueue(address,uint256)",
            address(0),
            DEFAULT_BATCH
        );
        _requestCallback(chainId, vault, payload);
    }

    function _requestCallback(uint256 chainId, address vault, bytes memory payload) internal {
        callbacksDispatched[chainId] += 1;
        if (address(SYSTEM).code.length > 0) {
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0({
                    chainId: chainId,
                    recipient: vault,
                    gasLimit: CALLBACK_GAS_LIMIT,
                    payload: payload
                })
            );
        }
        emit SettlerCallbackDispatched(chainId, vault, bytes4(payload), pendingQueueEstimate[chainId]);
    }
}
