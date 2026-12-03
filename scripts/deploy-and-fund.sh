#!/usr/bin/env bash
set -euo pipefail
export PATH="$HOME/.foundry/bin:$HOME/.pixi/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [ ! -f .env ]; then
  echo "ERROR: .env file not found. Copy .env.example to .env and add your funded PRIVATE_KEY."
  exit 1
fi

set -a
source .env
set +a

if [ -z "${PRIVATE_KEY:-}" ] || [ "$PRIVATE_KEY" = "0x0000000000000000000000000000000000000000000000000000000000000000" ]; then
  echo "ERROR: Set a funded PRIVATE_KEY in .env first."
  exit 1
fi

DEPLOYER=$(cast wallet address --private-key "$PRIVATE_KEY")
echo "Deployer wallet: $DEPLOYER"

BASE_BAL=$(cast balance "$DEPLOYER" --rpc-url "$BASE_SEPOLIA_RPC_URL")
UNI_BAL=$(cast balance "$DEPLOYER" --rpc-url "$UNICHAIN_SEPOLIA_RPC_URL")
LASNA_BAL=$(cast balance "$DEPLOYER" --rpc-url "$REACTIVE_LASNA_RPC_URL")

echo "Balances -> Base Sepolia: $BASE_BAL wei | Unichain Sepolia: $UNI_BAL wei | Lasna lREACT: $LASNA_BAL wei"

# Auto-claim lREACT from Reactive faucet on Base Sepolia if Lasna balance is 0
if [ "$LASNA_BAL" = "0" ]; then
  echo "Lasna lREACT balance is 0. Sending 0.02 Base Sepolia ETH to Reactive faucet (0x2afaFD298b23b62760711756088F75B7409f5967)..."
  cast send 0x2afaFD298b23b62760711756088F75B7409f5967 --value 0.02ether --private-key "$PRIVATE_KEY" --rpc-url "$BASE_SEPOLIA_RPC_URL"
  echo "Waiting 5s for lREACT..."
  sleep 5
fi

echo -e "\n[1/4] Deploying MockUSDC + FifoLiquidityVault to Base Sepolia (84532)..."
CALLBACK_PROXY="$BASE_SEPOLIA_CALLBACK_PROXY" forge script script/DeployVault.s.sol --rpc-url "$BASE_SEPOLIA_RPC_URL" --broadcast

echo -e "\n[2/4] Deploying MockUSDC + FifoLiquidityVault to Unichain Sepolia (1301)..."
CALLBACK_PROXY="$UNICHAIN_SEPOLIA_CALLBACK_PROXY" forge script script/DeployVault.s.sol --rpc-url "$UNICHAIN_SEPOLIA_RPC_URL" --broadcast

echo -e "\nNext: copy BASE_VAULT_ADDRESS, BASE_USDC_ADDRESS, UNICHAIN_VAULT_ADDRESS, UNICHAIN_USDC_ADDRESS into .env,"
echo "then run:"
echo "  forge script script/DeploySettler.s.sol --rpc-url \$REACTIVE_LASNA_RPC_URL --broadcast"
echo "  cast send \$BASE_VAULT_ADDRESS --value 0.01ether --private-key \$PRIVATE_KEY --rpc-url \$BASE_SEPOLIA_RPC_URL"
echo "  cast send \$UNICHAIN_VAULT_ADDRESS --value 0.01ether --private-key \$PRIVATE_KEY --rpc-url \$UNICHAIN_SEPOLIA_RPC_URL"
echo "  cast send \$BASE_SEPOLIA_CALLBACK_PROXY \"depositTo(address)\" \$BASE_VAULT_ADDRESS --value 0.01ether --private-key \$PRIVATE_KEY --rpc-url \$BASE_SEPOLIA_RPC_URL"
echo "  cast send \$UNICHAIN_SEPOLIA_CALLBACK_PROXY \"depositTo(address)\" \$UNICHAIN_VAULT_ADDRESS --value 0.01ether --private-key \$PRIVATE_KEY --rpc-url \$UNICHAIN_SEPOLIA_RPC_URL"
echo "  cd scripts && BENCHMARK_LOOPS=1 npm run benchmark"
