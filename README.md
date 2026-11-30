# Blockchain Based Invoice Factoring

Author: Max Ribeiro
Student No.: 21415533

---

This README describes the implementation and the deployment of a blockchain base invoice factoring smart contract.

## Software Requirements

To compile, test and deploy this project you must have Foundry installed on your system (installation instructions on the Foundry web page).

To run the interaction script after deployment you need the followign python modules:
```bash
pip install web3 dotenv
```

## Compilation

To compile the project only one command is neccessary:
```
forge build
```

## Testing

To run the test suite:
```
forge coverage --no-match-coverage "^(test|script)/"
# This command also check the tests code coverage.
```
## Deployment 
### Local Deployment using anvil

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

### Sepolia deployment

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

### Etherscan URLs and addresses

[EntityRegistry](https://sepolia.etherscan.io/address/0x598F9E12488D4BA328201169C74c98c0aC11Be1d#code): 0x598F9E12488D4BA328201169C74c98c0aC11Be1d

[InvoiceNFT](https://sepolia.etherscan.io/address/0x5958237128b58646071C2C901345D4B381FE0751#code): 0x5958237128b58646071C2C901345D4B381FE0751

[FactoringPoolNFT](https://sepolia.etherscan.io/address/0x6F878cD93cd2ccfD02038d363776342F31e81093#code): 0x6F878cD93cd2ccfD02038d363776342F31e81093

[InvoiceRegistry](https://sepolia.etherscan.io/address/0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC#code): 0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC

## Use of AI
Some portions of the final report were written with the assistance of AI tools, namely Gemini and Claude. All AI assisted text as carefully check afterwards for correctness and relevance.


## Interaction

```bash
pip install web3 dotenv
```

