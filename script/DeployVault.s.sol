// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {FifoLiquidityVault} from "../src/FifoLiquidityVault.sol";

/// @notice Deploys MockUSDC + FifoLiquidityVault to Base Sepolia (84532) or Unichain Sepolia (1301).
contract DeployVault is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address callbackProxy = vm.envAddress("CALLBACK_PROXY");

        vm.startBroadcast(deployerKey);

        MockUSDC usdc = new MockUSDC(deployer);
        // The deployer is temporary until the Reactive settler is deployed and authorized.
        FifoLiquidityVault vault = new FifoLiquidityVault(address(usdc), callbackProxy, deployer, deployer);
        vault.setBorrowerLimit(deployer, 50_000e6);

        // Seed deposits before funding the deposit-based JIT backstop cap.
        usdc.mint(deployer, 50_000e6);
        usdc.approve(address(vault), type(uint256).max);
        vault.deposit(40_000e6);
        vault.fundBackstop(10_000e6);

        vm.stopBroadcast();

        console.log("Deployer:", deployer);
        console.log("MockUSDC:", address(usdc));
        console.log("FifoLiquidityVault:", address(vault));
    }
}
