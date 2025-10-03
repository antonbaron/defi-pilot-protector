// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IStrategyFollowingContract {
    function changeLiquidity(address protector, int256 _main_token_amount) external;
}
