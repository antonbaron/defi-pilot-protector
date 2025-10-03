// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { ActionType } from '../ProtectorV1.sol';
import { IERC20Extended } from '../interfaces/IERC20Extended.sol';

/// @title IProtocolReader
/// @notice Interface for DeFi protocol readers
/// @dev Implemented by each protocol reader to standardize retrieval of balance data
interface IProtocolReader {
    /// @notice Returns an array of token balances in the protocol
    /// @dev Each element contains information about the token balance in the protocol
    function getRawBalancesArray(
        address _protector
    ) external view returns (IERC20Extended[] memory tokens, int256[] memory amounts);

    /// @notice Checks whether an action is permitted for the protocol
    /// @param selector Function selector
    /// @return The type of permitted action
    function allowed_actions_max_decrease(bytes4 selector) external view returns (ActionType);
}
