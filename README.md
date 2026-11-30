# Invoice Factoring

## Local deployment

Before deploying you first need to create a `.env.anvil` file (in the project root) with the following:
```.env
PRIVATE_KEY=<ANVIL WALLET KEY>
SEPOLIA_RPC_URL=http://127.0.0.1:8545
PAYMENT_TOKEN=<PAYMENT ADDRESS>
```

```
anvil
set -a && source .env.anvil && set +a
forge script script/DeployMockToken.s.sol:DeployMockToken --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast -vvvv
# Copy the deployment address and past it in the .env.anvil PAYMENT_TOKEN variable.
set -a && source .env.anvil && set +a
forge script script/Deploy.s.sol --target-contract DeployScript --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast -vvvv
```

## Sepolia deployment

Before deploying you first need to create a `.env` file (in the project root) with the following:
```.env
PRIVATE_KEY=<WALLET OR METAMASK PRIVATE KEY>
SEPOLIA_RPC_URL=<SEPOLIA TESTNET RPC URL>
ETHERSCAN_API_KEY=<ETHERSCAN API KEY>
PAYMENT_TOKEN=<EURC SEPOLIA TOKEN ADDRESS>
```

Once this is done the following command can be executed to deploy the contracts:
```bash
set -a && source .env && set +a
forge script script/Deploy.s.sol:DeployScript --rpc-url sepolia --broadcast --verify -vvvv
```


## Interaction

```bash
pip install web3 dotenv
```
