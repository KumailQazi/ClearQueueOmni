// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {CrossChainQueueSettler} from "../src/CrossChainQueueSettler.sol";

/// @notice Deploys CrossChainQueueSettler to Reactive Lasna (5318007) with 0.1 lREACT value for subscriptions.
contract DeploySettler is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address baseVault = vm.envAddress("BASE_VAULT_ADDRESS");
        address unichainVault = vm.envOr("UNICHAIN_VAULT_ADDRESS", address(0));

        vm.startBroadcast(deployerKey);

        CrossChainQueueSettler settler = new CrossChainQueueSettler{value: 0.05 ether}(
            84532,
            baseVault,
            1301,
            unichainVault
        );

        vm.stopBroadcast();

        console.log("CrossChainQueueSettler:", address(settler));
    }
}
