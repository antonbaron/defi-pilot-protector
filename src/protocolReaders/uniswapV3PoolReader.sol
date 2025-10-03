// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { IERC20Extended } from '../interfaces/IERC20Extended.sol';
import { ProtectorV1, ActionType } from '../ProtectorV1.sol';
import { INonfungiblePositionManager } from '../external/interfaces/uniswap/INonfungiblePositionManager.sol';
import { IUniswapV3Pool } from '../external/interfaces/uniswap/IUniswapV3Pool.sol';
import { IUniswapV3Factory } from '../external/interfaces/uniswap/IUniswapV3Factory.sol';
import { PositionValue } from '../external/libraries/PositionValue.sol';

/// @notice Uniswap V3 position parameters required to evaluate liquidity and unclaimed fees.
/// @dev Packs token pair, fee tier, and current pool sqrt price (Q64.96) used for valuation routines.
struct PositionDataStruct {
    /// @notice Address of the first token in the pool (token0) ordered lexicographically.
    address token0;
    /// @notice Address of the second token in the pool (token1).
    address token1;
    /// @notice Pool fee tier in hundredths of a bip (e.g., 500, 3000, 10000).
    uint24 fee;
    /// @notice Current sqrtPriceX96 for the pool, representing sqrt(token1/token0) * 2^96.
    uint160 sqrt_ratio_x96;
}

/// @notice Reader exposing Protector-owned Uniswap V3 position data and allowable router actions.
contract UniswapV3PoolReader {
    INonfungiblePositionManager public immutable NONFUNGIBLE_POSITION_MANAGER;
    IUniswapV3Factory public immutable UNISWAP_V3_FACTORY;
    /// @notice Mapping from position manager/router selectors to the risk category enforced by Protector.
    /// @dev Keys are 4-byte function selectors; values specify what balance checks Protector should apply.
    mapping(bytes4 => ActionType) public allowed_actions_max_decrease;

    /// @notice Configures the reader with canonical Uniswap V3 manager and factory addresses.
    /// @param _nonfungible_position_manager Address of the Uniswap V3 NFT position manager.
    /// @param _uniswap_v3_factory Address of the Uniswap V3 factory contract.
    constructor(address _nonfungible_position_manager, address _uniswap_v3_factory) {
        NONFUNGIBLE_POSITION_MANAGER = INonfungiblePositionManager(_nonfungible_position_manager);
        UNISWAP_V3_FACTORY = IUniswapV3Factory(_uniswap_v3_factory);

        allowed_actions_max_decrease[
            bytes4(keccak256('mint((address,address,uint24,int24,int24,uint256,uint256,uint256,uint256,address,uint256))'))
        ] = ActionType.ALLOWED_WITH_DECREASE_LIMIT;
        allowed_actions_max_decrease[bytes4(keccak256('collect((uint256,address,uint128,uint128))'))] = ActionType
            .ALLOWED_WITHOUT_BALANCE_CHANGE;
        allowed_actions_max_decrease[
            bytes4(keccak256('decreaseLiquidity((uint256,uint128,uint256,uint256,uint256))'))
        ] = ActionType.ALLOWED_WITH_DECREASE_LIMIT;
        allowed_actions_max_decrease[
            bytes4(keccak256('increaseLiquidity((uint256,uint256,uint256,uint256,uint256))'))
        ] = ActionType.ALLOWED_WITH_DECREASE_LIMIT;
        allowed_actions_max_decrease[
            bytes4(keccak256('exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))'))
        ] = ActionType.ALLOWED_WITH_DECREASE_LIMIT;
    }

    /// @notice Returns Protector-held Uniswap V3 position balances as raw token amounts (principal + fees).
    /// @param _protector Address of ProtectorV1 whose NFT positions are inspected.
    /// @return tokens Flattened list of token0/token1 pairs for each position.
    /// @return amounts Signed balances aligned with `tokens`; fees and liquidity are reported as positives.
    function getRawBalancesArray(
        address _protector
    ) external view returns (IERC20Extended[] memory tokens, int256[] memory amounts) {
        uint256[] memory owned_pools = getOwnedPoolIds(_protector);
        tokens = new IERC20Extended[](owned_pools.length * 2);
        amounts = new int256[](owned_pools.length * 2);
        for (uint256 i; i < owned_pools.length; i++) {
            (uint256 rewards_token0, uint256 rewards_token1) = getRewardsAmountByUniswapPositionTokenId(owned_pools[i]);
            (uint256 amount0, uint256 amount1) = getLiquidityAmountByUniswapPositionTokenId(owned_pools[i]);
            PositionDataStruct memory position_data = getUniswapPositionData(owned_pools[i]);
            uint256 amount_in_token0 = amount0 + rewards_token0;
            uint256 amount_in_token1 = amount1 + rewards_token1;

            tokens[i * 2] = IERC20Extended(position_data.token0);
            amounts[i * 2] = int256(amount_in_token0);
            tokens[i * 2 + 1] = IERC20Extended(position_data.token1);
            amounts[i * 2 + 1] = int256(amount_in_token1);
        }
        return (tokens, amounts);
    }

    /// @notice Returns NFT position IDs owned by Protector that currently hold non-zero liquidity.
    /// @dev Iterates positions by index and filters out empty NFTs to avoid reporting stale entries.
    /// @param _protector Address whose Uniswap V3 NFTs are enumerated.
    /// @return Array of active NFT token IDs.
    function getOwnedPoolIds(address _protector) public view returns (uint256[] memory) {
        uint256 balance = NONFUNGIBLE_POSITION_MANAGER.balanceOf(_protector);

        uint256[] memory all_token_ids = new uint256[](balance);
        uint256 active_positions_count = 0;

        for (uint256 i; i < balance; i++) {
            uint256 token_id = NONFUNGIBLE_POSITION_MANAGER.tokenOfOwnerByIndex(_protector, i);
            (, , , , , , , uint128 liquidity, , , , ) = NONFUNGIBLE_POSITION_MANAGER.positions(token_id);

            if (liquidity > 0) {
                all_token_ids[active_positions_count] = token_id;
                active_positions_count++;
            }
        }

        uint256[] memory active_token_ids = new uint256[](active_positions_count); // Fill list only with active positions
        for (uint256 i; i < active_positions_count; i++) {
            active_token_ids[i] = all_token_ids[i];
        }

        return active_token_ids;
    }

    /// @notice Reads unclaimed fee amounts for a specific Uniswap V3 position.
    /// @param token_id NFT position identifier.
    /// @return amount0 Accrued fees in token0.
    /// @return amount1 Accrued fees in token1.
    function getRewardsAmountByUniswapPositionTokenId(
        uint256 token_id
    ) public view returns (uint256 amount0, uint256 amount1) {
        return PositionValue.fees(NONFUNGIBLE_POSITION_MANAGER, token_id);
    }

    /// @notice Retrieves principal token balances locked in the position's current liquidity range.
    /// @param token_id NFT position identifier.
    /// @return amount0 Principal amount of token0.
    /// @return amount1 Principal amount of token1.
    function getLiquidityAmountByUniswapPositionTokenId(
        uint256 token_id
    ) public view returns (uint256 amount0, uint256 amount1) {
        PositionDataStruct memory position_data = getUniswapPositionData(token_id);
        return PositionValue.principal(NONFUNGIBLE_POSITION_MANAGER, token_id, position_data.sqrt_ratio_x96);
    }

    /// @notice Fetches immutable pool details for a given position and the latest sqrt price.
    /// @param token_id NFT position identifier.
    /// @return data `PositionDataStruct` containing token0/token1 addresses, fee tier, and current sqrt price.
    function getUniswapPositionData(uint256 token_id) public view returns (PositionDataStruct memory data) {
        (, , data.token0, data.token1, data.fee, , , , , , , ) = NONFUNGIBLE_POSITION_MANAGER.positions(token_id);

        IUniswapV3Pool pool = IUniswapV3Pool(UNISWAP_V3_FACTORY.getPool(data.token0, data.token1, data.fee));
        (data.sqrt_ratio_x96, , , , , , ) = pool.slot0();
        return data;
    }
}
