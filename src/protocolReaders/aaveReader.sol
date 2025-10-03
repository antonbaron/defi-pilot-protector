// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { IERC20Extended } from '../interfaces/IERC20Extended.sol';
import { ProtectorV1, ActionType } from '../ProtectorV1.sol';
import { IAaveDataProvider } from '../interfaces/IAaveDataProvider.sol';

/// @notice Metadata describing how a Protector token maps to its Aave wrappers.
/// @dev Stores the base token, the corresponding wrapper (aToken or debt token), and whether the wrapper tracks debt.
struct AaveTokenInfo {
    /// @notice Base ERC20 token recognised by the strategy.
    IERC20Extended token;
    /// @notice Aave wrapper token paired with the base token (aToken or variableDebtToken).
    IERC20Extended aave_token;
    /// @notice True when the wrapper represents debt (negative balance), false for assets.
    bool is_debt;
}

contract AaveReader {
    IAaveDataProvider public immutable AAVE_DATA_PROVIDER;
    /// @notice Mapping from Aave pool function selectors to allowed action types enforced by Protector.
    mapping(bytes4 => ActionType) public allowed_actions_max_decrease;

    /// @notice Sets up the reader with a concrete Aave data provider instance.
    /// @param _aave_data_provider Address of the IAaveDataProvider contract.
    constructor(address _aave_data_provider) {
        AAVE_DATA_PROVIDER = IAaveDataProvider(_aave_data_provider);

        allowed_actions_max_decrease[bytes4(keccak256('supply(address,uint256,address,uint16)'))] = ActionType
            .ALLOWED_WITH_ROUNDING;
        allowed_actions_max_decrease[bytes4(keccak256('borrow(address,uint256,uint256,uint16,address)'))] = ActionType
            .ALLOWED_WITH_ROUNDING;
        allowed_actions_max_decrease[bytes4(keccak256('withdraw(address,uint256,address)'))] = ActionType
            .ALLOWED_WITH_ROUNDING;
        allowed_actions_max_decrease[bytes4(keccak256('repay(address,uint256,uint256,address)'))] = ActionType
            .ALLOWED_WITH_ROUNDING;
    }

    /// @notice Calculates Protector's net balance in Aave expressed via base tokens.
    /// @dev Sums aToken balances as positives and variable debt balances as negatives using Protector holdings.
    /// @param _protector Address of the Protector contract being inspected.
    /// @return tokens Base token list aligned with returned balances.
    /// @return amounts Signed balances corresponding to `tokens`.
    function getRawBalancesArray(
        address _protector
    ) external view returns (IERC20Extended[] memory tokens, int256[] memory amounts) {
        AaveTokenInfo[] memory aave_token_info_array = getATokens(ProtectorV1(_protector).balanceHoldingTokens());
        tokens = new IERC20Extended[](aave_token_info_array.length);
        amounts = new int256[](aave_token_info_array.length);
        for (uint256 i; i < aave_token_info_array.length; i++) {
            int256 token_balance = int256(aave_token_info_array[i].aave_token.balanceOf(_protector));
            if (aave_token_info_array[i].is_debt) {
                token_balance = -token_balance;
            }
            tokens[i] = aave_token_info_array[i].token;
            amounts[i] = token_balance;
        }
        return (tokens, amounts);
    }

    /// @notice Builds paired aToken and variable debt descriptors for each allowed base token.
    /// @dev Uses `IAaveDataProvider.getReserveTokensAddresses` to resolve wrapper contracts.
    /// @param _allowed_tokens Array of Protector-supported base tokens.
    /// @return AaveTokenInfo array containing asset and debt entries (length is twice the input length).
    function getATokens(IERC20Extended[] memory _allowed_tokens) public view returns (AaveTokenInfo[] memory) {
        AaveTokenInfo[] memory aave_tokens = new AaveTokenInfo[](_allowed_tokens.length * 2);
        for (uint256 i; i < _allowed_tokens.length; i++) {
            (address a_token, , address variable_debt_token) = IAaveDataProvider(AAVE_DATA_PROVIDER)
                .getReserveTokensAddresses(address(_allowed_tokens[i]));
            aave_tokens[i * 2] = AaveTokenInfo(_allowed_tokens[i], IERC20Extended(a_token), false);
            aave_tokens[i * 2 + 1] = AaveTokenInfo(_allowed_tokens[i], IERC20Extended(variable_debt_token), true);
        }
        return aave_tokens;
    }
}
