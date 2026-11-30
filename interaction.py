import json
import time
import os
from dotenv import load_dotenv
from web3 import Web3
import warnings


warnings.filterwarnings("ignore", module="eth_utils")

load_dotenv()

RPC_URL = os.getenv("SEPOLIA_RPC_URL")
w3 = Web3(Web3.HTTPProvider(RPC_URL))

CHAIN_ID = 11155111  # Sepolia
# CHAIN_ID = 31337       # Anvil local network

DECIMALS = 6  # Sepolia
# DECIMALS = 18   # Anvil local network

if not w3.is_connected():
    raise ConnectionError("Failed to connect to RPC provider.")

# Contract address on sepolia
ADDRESSES = {
    "EntityRegistry":     "0x598F9E12488D4BA328201169C74c98c0aC11Be1d",
    "InvoiceNFT":         "0x5958237128b58646071C2C901345D4B381FE0751",
    "FactoringPoolNFT":   "0x6F878cD93cd2ccfD02038d363776342F31e81093",
    "InvoiceRegistry":    "0xc0f65783710F99Ef0D0deBf8259E89Be1aD025aC",
}

# # Contract address on anvil
# ADDRESSES = {
#     "EntityRegistry":     "0xB82008565FdC7e44609fA118A4a681E92581e680",
#     "InvoiceNFT":         "0x2a810409872AfC346F9B5b26571Fd6eC42EA4849",
#     "FactoringPoolNFT":   "0xb9bEECD1A582768711dE1EE7B0A1d582D9d72a6C",
#     "InvoiceRegistry":    "0x8A93d247134d91e0de6f96547cB0204e5BE8e5D8",
# }

admin_pk = os.getenv("PRIVATE_KEY")
admin_account = w3.eth.account.from_key(admin_pk)
admin_address = admin_account.address

payment_token_address = os.getenv("PAYMENT_TOKEN")

admin_nonce = w3.eth.get_transaction_count(admin_address, block_identifier='pending')

SELLER_ROLE = w3.keccak(text="SELLER_ROLE")
BUYER_ROLE = w3.keccak(text="BUYER_ROLE")
FINANCIER_ROLE = w3.keccak(text="FINANCIER_ROLE")

def load_contract(contract_name):
    artifact_path = os.path.join("out", f"{contract_name}.sol", f"{contract_name}.json")
    if not os.path.exists(artifact_path):
        raise FileNotFoundError(f"Missing {artifact_path}. Run 'forge build' first.")
    
    with open(artifact_path, "r") as f:
        abi = json.load(f)["abi"]
        
    return w3.eth.contract(
        address=Web3.to_checksum_address(ADDRESSES[contract_name]),
        abi=abi
    )

entity_registry = load_contract("EntityRegistry")
invoice_nft = load_contract("InvoiceNFT")
factoring_pool_nft = load_contract("FactoringPoolNFT")
invoice_registry = load_contract("InvoiceRegistry")

ERC20_ABI = [
    {
        "constant": False,
        "inputs": [{"name": "recipient", "type": "address"}, {"name": "amount", "type": "uint256"}],
        "name": "transfer",
        "outputs": [{"name": "", "type": "bool"}],
        "type": "function"
    },
    {
        "constant": False,
        "inputs": [{"name": "_spender", "type": "address"}, {"name": "_value", "type": "uint256"}],
        "name": "approve",
        "outputs": [{"name": "", "type": "bool"}],
        "type": "function"
    },
    {
        "constant": True,
        "inputs": [{"name": "_owner", "type": "address"}],
        "name": "balanceOf",
        "outputs": [{"name": "balance", "type": "uint256"}],
        "type": "function"
    }
]

def get_payment_token_contract():
    if not payment_token_address:
        raise ValueError("PAYMENT_TOKEN address is not set in environment variables.")
    return w3.eth.contract(address=Web3.to_checksum_address(payment_token_address), abi=ERC20_ABI)

def generate_dummy_account():
    new_account = w3.eth.account.create()
    print(f"\n[Generated Dummy Account]")
    print(f"Address:    {new_account.address}")
    print(f"Private Key: {new_account.key.hex()}")
    return new_account.address, new_account.key.hex()

def transfer_eth(to_address, amount_in_eth, sender_pk):
    global admin_nonce

    sender_account = w3.eth.account.from_key(sender_pk)
    sender_address = sender_account.address
    
    # Convert ETH amount to Wei
    value_in_wei = w3.to_wei(amount_in_eth, 'ether')
    
    # Standard ETH transfer requires 21,000 gas
    gas_limit = 1000000
    base_fee = w3.eth.get_block('latest')['baseFeePerGas']
    priority_fee = w3.to_wei('1', 'gwei')

    txn = {
        'chainId': CHAIN_ID,
        'to': Web3.to_checksum_address(to_address),
        'value': value_in_wei,
        'gas': gas_limit,
        'maxFeePerGas': (base_fee * 2) + priority_fee,
        'maxPriorityFeePerGas': priority_fee,
        'nonce': admin_nonce,
        'type': '0x2'
    }

    admin_nonce += 1
    
    signed_txn = w3.eth.account.sign_transaction(txn, private_key=sender_pk)
    tx_hash = w3.eth.send_raw_transaction(signed_txn.raw_transaction)
    print(f"Transferring {amount_in_eth} Sepolia ETH from {sender_address[:8]}... to {to_address[:8]}...")
    print(f"Tx sent: {w3.to_hex(tx_hash)}")
    
    receipt = w3.eth.wait_for_transaction_receipt(tx_hash)
    print(f"Transfer confirmed in block {receipt.blockNumber}!\n")
    return receipt

def fund_erc20_tokens(to_address, amount_in_tokens, sender_pk):
    token_contract = get_payment_token_contract()
    func = token_contract.functions.transfer(Web3.to_checksum_address(to_address), amount_in_tokens)
    return send_tx(func, sender_pk)

def send_tx(function_call, signer_private_key):
    account = w3.eth.account.from_key(signer_private_key)
    sender = account.address
    
    estimated_gas = function_call.estimate_gas({'from': sender})
    base_fee = w3.eth.get_block('latest')['baseFeePerGas']
    priority_fee = w3.to_wei('1', 'gwei')

    txn = function_call.build_transaction({
        'from': sender,
        'nonce': w3.eth.get_transaction_count(sender, block_identifier='pending'),
        'gas': int(estimated_gas * 1.5),
        'maxFeePerGas': (base_fee * 2) + priority_fee,
        'maxPriorityFeePerGas': priority_fee,
    })

    signed_txn = w3.eth.account.sign_transaction(txn, private_key=signer_private_key)
    tx_hash = w3.eth.send_raw_transaction(signed_txn.raw_transaction)
    receipt = w3.eth.wait_for_transaction_receipt(tx_hash)
    return receipt

def link_wallet_to_entity(wallet_addr, entity_id, admin_pk):
    func = entity_registry.functions.link(Web3.to_checksum_address(wallet_addr), entity_id)
    return send_tx(func, admin_pk)

def grant_entity_role(entity_id, role, admin_pk):
    func = entity_registry.functions.grantEntityRole(entity_id, role)
    return send_tx(func, admin_pk)

def deposit_tokens(amount, signer_pk):
    token_contract = get_payment_token_contract()
    approve_func = token_contract.functions.approve(ADDRESSES["InvoiceRegistry"], amount)
    send_tx(approve_func, signer_pk)
    
    deposit_func = invoice_registry.functions.deposit(amount)
    return send_tx(deposit_func, signer_pk)

def token_amount(amount):
    return amount * 10**DECIMALS

def withdraw_tokens(amount, signer_pk):
    withdraw_func = invoice_registry.functions.withdraw(amount)
    return send_tx(withdraw_func, signer_pk)

def tokenise_invoice(buyer_addr, value, due_date, invoice_number, uri, seller_pk):
    func = invoice_registry.functions.tokeniseInvoice(
        Web3.to_checksum_address(buyer_addr),
        value,
        due_date,
        invoice_number,
        uri
    )
    receipt = send_tx(func, seller_pk)
    logs = invoice_registry.events.InvoiceTokenised().process_receipt(receipt)
    if logs:
        token_id = logs[0]['args']['tokenId']
        print(f"-> Tokenised Invoice ID {token_id} ({invoice_number})")
        return token_id
    return None

def confirm_invoice(invoice_id, buyer_pk):
    func = invoice_registry.functions.confirmInvoice(invoice_id)
    return send_tx(func, buyer_pk)

def reject_invoice(invoice_id, buyer_pk):
    func = invoice_registry.functions.rejectInvoice(invoice_id)
    return send_tx(func, buyer_pk)

def spin_up_pool(invoice_ids, financier_pk):
    func = invoice_registry.functions.spinUpPool(invoice_ids)
    receipt = send_tx(func, financier_pk)
    logs = factoring_pool_nft.events.PoolCreated().process_receipt(receipt)
    if logs:
        pool_id = logs[0]['args']['poolId']
        print(f"-> Spun up Pool ID {pool_id} with invoices {invoice_ids}")
        return pool_id
    return None

def cancel_pool(pool_id, financier_pk):
    func = invoice_registry.functions.cancelPool(pool_id)
    return send_tx(func, financier_pk)

def fund_pool(pool_id, financier_pk):
    func = invoice_registry.functions.fundPool(pool_id)
    return send_tx(func, financier_pk)

def settle_invoice(invoice_id, buyer_pk):
    func = invoice_registry.functions.settleInvoice(invoice_id)
    return send_tx(func, buyer_pk)

def reclaim_all_tokens(participant_accounts, admin_addr, admin_pk):
    """Withdraws any remaining claimable balances from the registry and sweeps all ERC-20 tokens back to admin."""
    token_contract = get_payment_token_contract()
    OWNER_ENTITY = b'\xff' * 32  # ~bytes32(0)

    # 1. Withdraw each participant's full claimable balance from InvoiceRegistry
    for name, addr, pk, entity_id in participant_accounts:
        claimable = invoice_registry.functions.claimable(entity_id).call()
        if claimable > 0:
            print(f"Withdrawing {w3.from_wei(claimable, 'ether')} claimable tokens for {name}...")
            withdraw_tokens(claimable, pk)

    # 2. Withdraw platform commission balance held under OWNER_ENTITY
    platform_claimable = invoice_registry.functions.claimable(OWNER_ENTITY).call()
    if platform_claimable > 0:
        print(f"Withdrawing {w3.from_wei(platform_claimable, 'ether')} platform commission tokens for Admin...")
        withdraw_tokens(platform_claimable, admin_pk)

    # 3. Transfer all wallet ERC-20 balances from dummy accounts back to Admin
    for name, addr, pk, _ in participant_accounts:
        wallet_bal = token_contract.functions.balanceOf(Web3.to_checksum_address(addr)).call()
        if wallet_bal > 0:
            print(f"Sweeping {w3.from_wei(wallet_bal, 'ether')} wallet tokens from {name} back to Admin...")
            fund_erc20_tokens(admin_addr, wallet_bal, pk)


if __name__ == "__main__":
    print("\n--- Generating Test Accounts ---")
    s1_addr, s1_pk = generate_dummy_account()
    s2_addr, s2_pk = generate_dummy_account()
    b1_addr, b1_pk = generate_dummy_account()
    b2_addr, b2_pk = generate_dummy_account()
    f1_addr, f1_pk = generate_dummy_account()

    print("\n--- Funding Accounts with ETH ---")
    for addr in [s1_addr, s2_addr, b1_addr, b2_addr, f1_addr]:
        transfer_eth(addr, 0.05, admin_pk)

        print(f"Waiting for RPC node to sync balance for {addr[:8]}...")
        while True:
            balance = w3.eth.get_balance(Web3.to_checksum_address(addr))
            if balance > 0:
                print(f"-> Node synced! Balance: {w3.from_wei(balance, 'ether')} ETH\n")
                break
            else:
                print("Failed. Will test again in 10 seconds.")
            time.sleep(10)

    print("\n--- Setting up Legal Entities and Roles ---")
    s1_entity = w3.keccak(text="SELLER_1" + s1_addr)
    s2_entity = w3.keccak(text="SELLER_2" + s2_addr)
    b1_entity = w3.keccak(text="BUYER_1" + b1_addr)
    b2_entity = w3.keccak(text="BUYER_2" + b2_addr)
    f1_entity = w3.keccak(text="FINANCIER_1" + f1_addr)

    link_wallet_to_entity(s1_addr, s1_entity, admin_pk)
    link_wallet_to_entity(s2_addr, s2_entity, admin_pk)
    link_wallet_to_entity(b1_addr, b1_entity, admin_pk)
    link_wallet_to_entity(b2_addr, b2_entity, admin_pk)
    link_wallet_to_entity(f1_addr, f1_entity, admin_pk)

    grant_entity_role(s1_entity, SELLER_ROLE, admin_pk)
    grant_entity_role(s2_entity, SELLER_ROLE, admin_pk)
    grant_entity_role(b1_entity, BUYER_ROLE, admin_pk)
    grant_entity_role(b2_entity, BUYER_ROLE, admin_pk)
    grant_entity_role(f1_entity, FINANCIER_ROLE, admin_pk)

    if payment_token_address:
        print("\n--- Distributing ERC-20 Tokens ---")
    
        f1_funds = token_amount(15)
        b1_funds = token_amount(10)
        
        fund_erc20_tokens(f1_addr, f1_funds, admin_pk)
        fund_erc20_tokens(b1_addr, b1_funds, admin_pk)

        print("\n--- Financier and Buyer Depositing Tokens into Registry ---")
        deposit_tokens(f1_funds, f1_pk)
        deposit_tokens(b1_funds, b1_pk)

    print("\n--- Tokenising Multiple Invoices ---")
    due_timestamp = int(time.time()) + 86400 * 30  # Due in 30 days
    
    inv1_id = tokenise_invoice(
        buyer_addr=b1_addr,
        value=token_amount(8),
        due_date=due_timestamp,
        invoice_number="INV-2026-001",
        uri="ipfs://meta1",
        seller_pk=s1_pk
    )

    inv2_id = tokenise_invoice(
        buyer_addr=b2_addr,
        value=token_amount(5),
        due_date=due_timestamp,
        invoice_number="INV-2026-002",
        uri="ipfs://meta2",
        seller_pk=s1_pk
    )

    inv3_id = tokenise_invoice(
        buyer_addr=b1_addr,
        value=token_amount(6),
        due_date=due_timestamp,
        invoice_number="INV-2026-003",
        uri="ipfs://meta3",
        seller_pk=s2_pk
    )

    print("\n--- Processing Confirmations and Rejections ---")
    if inv1_id:
        confirm_invoice(inv1_id, b1_pk)
    if inv2_id:
        reject_invoice(inv2_id, b2_pk)
    if inv3_id:
        confirm_invoice(inv3_id, b1_pk)

    print("\n--- Pool Cancellation Test ---")
    temp_pool_id = spin_up_pool([inv3_id], f1_pk)
    if temp_pool_id is not None:
        print(f"Cancelling unfunded pool {temp_pool_id}...")
        cancel_pool(temp_pool_id, f1_pk)

    print("\n--- Real Pool Funding & Invoice Settlement ---")
    pool_id = spin_up_pool([inv1_id], f1_pk)
    if pool_id is not None:
        fund_pool(pool_id, f1_pk)
        settle_invoice(inv1_id, b1_pk)

    print("\n--- Partial Withdrawals Test ---")
    print("Seller 1 withdrawing 1 tokens...")
    withdraw_tokens(token_amount(1), s1_pk)

    print("Financier withdrawing 1 tokens...")
    withdraw_tokens(token_amount(1), f1_pk)

    print("Buyer 1 withdrawing 1 tokens...")
    withdraw_tokens(token_amount(1), b1_pk)

    if payment_token_address:
        print("\n--- Reclaiming All Remaining ERC-20 Tokens Back to Admin ---")
        participants = [
            ("Seller 1", s1_addr, s1_pk, s1_entity),
            ("Seller 2", s2_addr, s2_pk, s2_entity),
            ("Buyer 1", b1_addr, b1_pk, b1_entity),
            ("Buyer 2", b2_addr, b2_pk, b2_entity),
            ("Financier 1", f1_addr, f1_pk, f1_entity),
        ]
        reclaim_all_tokens(participants, admin_address, admin_pk)

    print("\n--- SUCCESS: Full Lifecycle Completed & All Tokens Returned to Admin! ---")