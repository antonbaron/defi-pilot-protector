// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { ProtectorV1, ActionType } from '../ProtectorV1.sol';
import { IERC20Extended } from '../interfaces/IERC20Extended.sol';

/// @notice Reader exposing Uniswap V3 swap router integrator data to ProtectorV1.
contract UniswapV3SwapReader {
    /// @notice Mapping from swap function selectors to allowed action types enforced by Protector.
    mapping(bytes4 => ActionType) public allowed_actions_max_decrease;

    /// @notice Registers the Uniswap V3 swap functions Protector may call and their corresponding risk category.
    constructor() {
        allowed_actions_max_decrease[
            bytes4(keccak256('exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))'))
        ] = ActionType.ALLOWED_WITH_DECREASE_LIMIT;
        allowed_actions_max_decrease[bytes4(keccak256('exactInput((bytes,address,uint256,uint256))'))] = ActionType
            .ALLOWED_WITH_DECREASE_LIMIT;
    }

    /// @notice Swap router is stateless for Protector; return empty arrays to indicate no tracked balances.
    function getRawBalancesArray(address) external pure returns (IERC20Extended[] memory tokens, int256[] memory amounts) {
        tokens = new IERC20Extended[](0);
        amounts = new int256[](0);
    }
}
