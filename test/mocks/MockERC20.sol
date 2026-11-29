// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev 18-decimals payment token. Amounts in the tests are written as e.g. `1_000e18` = 1,000 tokens.
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock USD", "mUSD") { }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev ERC20 that calls back into a target contract while a transfer involving that target is in flight.
///      Used to prove the reentrancy guards of InvoiceRegistry.
contract ReentrantToken is ERC20 {
    address public target;
    bytes public payload;
    bool public armed;

    constructor() ERC20("Evil USD", "eUSD") { }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(address target_, bytes calldata payload_) external {
        target = target_;
        payload = payload_;
        armed = true;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (armed && (from == target || to == target)) {
            armed = false;
            (bool ok, bytes memory ret) = target.call(payload);
            if (!ok) {
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
        }
    }
}
