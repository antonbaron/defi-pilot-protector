// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import { LpToken } from "./LpToken.sol";
import { IERC20Extended } from "./interfaces/IERC20Extended.sol";
import { IChainlinkAggregator } from "./interfaces/IChainlinkAggregator.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { IProtocolReader } from "./interfaces/IProtocolReader.sol";
import { IStrategyFollowingContract } from "./interfaces/IStrategyFollowingContract.sol";

// --- Events ---

/// @notice Event emitted when user's High Water Mark is updated.
/// @param user User address.
/// @param old_HWM Old HWM value.
/// @param new_HWM New HWM value.
/// @param timestamp Update timestamp.
event HighWaterMarkUpdated(address indexed user, uint256 old_HWM, uint256 new_HWM, uint256 timestamp);

/// @notice Event emitted when withdrawal request is created.
/// @param user User address.
/// @param lp_amount Amount of LP tokens to withdraw.
event WithdrawalRequested(address indexed user, uint256 lp_amount);

/// @notice Event emitted when withdrawal is completed immediately without delay.
/// @param user User address.
/// @param lp_amount Amount of LP tokens that were redeemed.
event WithdrawalCompleted(address indexed user, uint256 lp_amount);

/// @notice Event emitted when a previously queued withdrawal is finalized.
/// @param user User address.
/// @param lp_amount Amount of LP tokens that were redeemed.
event WithdrawalAfterWaitingCompleted(address indexed user, uint256 lp_amount);

/// @notice Event emitted when performance fee is charged.
/// @param user User address.
/// @param fee_lp_amount Amount of LP tokens charged as fee.
/// @param nav User NAV in main token units at fee assessment time.
event PerformanceFeeCharged(address indexed user, uint256 fee_lp_amount, uint256 nav);

/// @notice Event emitted when monthly performance fees are distributed.
/// @param total_lp_commission Total amount of fees charged in LP tokens.
/// @param pilot_lp_share Pilot's share of the LP fee.
/// @param platform_lp_share Platform's share of the LP fee.
event MonthlyPerformanceFeesDistributed(uint256 total_lp_commission, uint256 pilot_lp_share, uint256 platform_lp_share);

/// @notice Event emitted when an emergency action is confirmed.
/// @param approver Address that confirmed the action.
/// @param data Hash of calldata that is allowed to bypass limits.
/// @param deadline Deadline for confirmation validity.
event EmergencyActionConfirmed(address indexed approver, bytes32 data, uint40 deadline);

/// @notice Event emitted when the pilot address changes.
/// @param old_address Previous pilot address.
/// @param new_address New pilot address.
event PilotAddressChanged(address old_address, address new_address);

/// @notice Event emitted when the platform address changes.
/// @param old_address Previous platform address.
/// @param new_address New platform address.
event PlatformAddressChanged(address old_address, address new_address);

/// @notice Event emitted when automatic strategy following fails while user-initiated.
event AutoFollowFailed();

// --- Structs and enums ---

/// @notice Structure for transaction confirmation in case of oracle failure.
/// @param approver Address that confirmed the emergency action.
/// @param deadline Deadline for confirmation validity.
/// @param data_hash Hash of calldata granted emergency approval.
struct EmergencyActionData {
    address approver;
    uint40 deadline;
    bytes32 data_hash;
}

struct AccumulatedTotalDecrease {
    uint256 accumulated_decrease;
    uint40 last_decreased_timestamp;
}

struct TokenAllowance {
    uint8 token_index;
    uint8 protocol_index;
    uint256 amount;
}

struct ProtocolAction {
    uint8 protocol_index;
    bytes calldata_bytes;
}

/// @notice High-Water Mark registry (maximum recorded portfolio value of user).
/// @dev Used for performance fee calculation: fee is charged only on growth above HWM.
struct UserHighWaterMark {
    /// @notice Maximum recorded portfolio value of user in main token.
    uint256 highest_water_mark;
    /// @notice Last HWM update timestamp.
    uint40 last_update_timestamp;
}

/// @notice Token configuration used to normalise balances into the main token.
struct TokenConfig {
    /// @notice ERC20 token permitted for protocol interactions.
    IERC20Extended token;

    /// @notice Token decimals for raw balance conversions.
    uint8 token_decimals;

    /// @notice Whether the strategy is allowed to custody this token.
    bool is_balance_holding_allowed;

    /// @notice Chainlink price feed used for conversion.
    IChainlinkAggregator price_feed;

    /// @notice Maximum allowed staleness (in minutes) for price updates.
    uint16 heartbeat_interval_minutes;

    /// @notice Decimals reported by the price feed.
    uint8 feed_decimals;

    /// @notice True if the feed is denominated in USD, false if denominated in ETH.
    bool is_usd_denominated;
}

/// @notice Protocol configuration describing allowed integrations.
struct ProtocolConfig {
    /// @notice Target protocol address the contract calls into.
    address protocol_address;

    /// @notice Reader describing allowed actions and balances.
    IProtocolReader reader;

    /// @notice Whether the protocol is expected to custody strategy balances.
    bool is_balance_holding_allowed;
}

/// @dev Contains all parameters needed for contract initialization.
struct Config {
    address pilot_address;
    address platform_address;
    IERC20Extended main_token;
    uint256 min_amount_for_enter_or_partial_exit;
    uint40 accumulated_decrease_expiry_seconds;
    uint256 accumulated_decrease_limit;
    uint256 max_decrease_limit_for_allowed_with_decrease_limit;
    uint256 max_decrease_limit_for_allowed_with_rounding;
    uint256 max_mt_total_tvl;
    uint256 fee_proportion;
    uint256 performance_fee;
    uint256 exit_fee;
    uint256 entry_fee;
    uint40 regular_hwm_charging_cooldown_seconds;
    TokenConfig[] token_config_array;
    ProtocolConfig[] protocol_config_array;
    IChainlinkAggregator sequencer_feed_address;
    IERC20Extended weth;
}

/// @notice Action type for allowed actions returned by readers.
enum ActionType {
    /// @notice Action cannot be executed.
    NOT_ALLOWED,
    /// @notice Action must not change tracked balances.
    ALLOWED_WITHOUT_BALANCE_CHANGE,
    /// @notice Action may decrease balances within configured limit.
    ALLOWED_WITH_DECREASE_LIMIT,
    /// @notice Action may decrease balances within rounding.
    ALLOWED_WITH_ROUNDING
}

contract ProtectorV1 is ReentrancyGuard {
    using SafeERC20 for IERC20Extended;

    /// @notice Main strategy token accepted for deposits and redemptions.
    IERC20Extended public immutable MAIN_TOKEN;

    /// @notice ERC20 LP token minted and burned to represent user shares.
    LpToken public immutable LP_TOKEN;

    /// @notice Platform address. Recipient of platform fee share.
    address public platform_address;
    /// @notice Pilot address. Recipient of pilot fee share.
    address public pilot_address;

    // configuration
    /// @notice Normalization multiplier for discount factor (1e27 for high precision calculations).
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;
    /// @notice Minimum amount for entering or exiting strategy in main token.
    /// @dev Ignored for full strategy exit, checked for partial exit to ensure remainder is not less than this amount.
    uint256 immutable MIN_AMOUNT_FOR_ENTER_OR_PARTIAL_EXIT;

    // limits
    /// @notice Normalization multiplier for transaction slippage limit (1e4 = 100%).
    uint256 constant DECREASE_LIMIT_SCALE = 1e4;
    /// @notice Maximum decrease limit for allowed with decrease limit, scale = 1e4.
    uint256 public immutable MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_DECREASE_LIMIT;
    /// @notice Maximum decrease limit for allowed with rounding, scale = 1e4.
    uint256 public immutable MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_ROUNDING;
    /// @notice Maximum total main token TVL in main token equivalent.
    uint256 public immutable MAX_MT_TOTAL_TVL;

    // commissions
    /// @notice Normalization multiplier for fees (1e4 = 100%).
    uint256 constant FEE_SCALE = 1e4;
    /// @notice Percentage of performance/exit fees due to the pilot; remainder goes to the platform.
    /// @dev Stored in base points, scale = 1e4. For example, 7000 = 70% goes to the pilot, 30% to the platform.
    uint256 public immutable FEE_PROPORTION;
        /// @notice Performance fee rate in base points, scale = 1e4. Charged on growth above HWM. Paid to pilot and platform.
    uint256 public immutable PERFORMANCE_FEE;
    /// @notice Exit fee rate in base points, scale = 1e4. Charged on user exit. Paid to platform.
    uint256 public immutable EXIT_FEE;
    /// @notice Entry fee rate in base points, scale = 1e4. Charged on user entry. Paid to underlying protocols.
    uint256 public immutable ENTRY_FEE;
    /// @notice Minimum enforced interval between performance fee charges (configured in days, stored in seconds).
    uint40 public immutable REGULAR_HWM_CHARGING_COOLDOWN_SECONDS;

    /// @notice Number of configured tokens (max 16).
    uint8 public immutable TOKEN_COUNT;
    /// @notice Number of configured protocols (max 16).
    uint8 public immutable PROTOCOL_COUNT;

    // Immutable token slots for gas-efficient indexing.
    IERC20Extended immutable T0; IERC20Extended immutable T1; IERC20Extended immutable T2; IERC20Extended immutable T3;
    IERC20Extended immutable T4; IERC20Extended immutable T5; IERC20Extended immutable T6; IERC20Extended immutable T7;
    IERC20Extended immutable T8; IERC20Extended immutable T9; IERC20Extended immutable T10; IERC20Extended immutable T11;
    IERC20Extended immutable T12; IERC20Extended immutable T13; IERC20Extended immutable T14; IERC20Extended immutable T15;

    // Immutable Chainlink feed slots aligned with token slots.
    IChainlinkAggregator immutable F0; IChainlinkAggregator immutable F1; IChainlinkAggregator immutable F2; IChainlinkAggregator immutable F3;
    IChainlinkAggregator immutable F4; IChainlinkAggregator immutable F5; IChainlinkAggregator immutable F6; IChainlinkAggregator immutable F7;
    IChainlinkAggregator immutable F8; IChainlinkAggregator immutable F9; IChainlinkAggregator immutable F10; IChainlinkAggregator immutable F11;
    IChainlinkAggregator immutable F12; IChainlinkAggregator immutable F13; IChainlinkAggregator immutable F14; IChainlinkAggregator immutable F15;

    // Immutable protocol reader slots aligned with token slots.
    IProtocolReader immutable R0; IProtocolReader immutable R1; IProtocolReader immutable R2; IProtocolReader immutable R3;
    IProtocolReader immutable R4; IProtocolReader immutable R5; IProtocolReader immutable R6; IProtocolReader immutable R7;
    IProtocolReader immutable R8; IProtocolReader immutable R9; IProtocolReader immutable R10; IProtocolReader immutable R11;
    IProtocolReader immutable R12; IProtocolReader immutable R13; IProtocolReader immutable R14; IProtocolReader immutable R15;

    // Encoded aux data per slot shared by token/protocol getters.
    bytes32 immutable B0; bytes32 immutable B1; bytes32 immutable B2; bytes32 immutable B3;
    bytes32 immutable B4; bytes32 immutable B5; bytes32 immutable B6; bytes32 immutable B7;
    bytes32 immutable B8; bytes32 immutable B9; bytes32 immutable B10; bytes32 immutable B11;
    bytes32 immutable B12; bytes32 immutable B13; bytes32 immutable B14; bytes32 immutable B15;

    /// @notice Optional sequencer feed to detect L2 sequencer downtime.
    IChainlinkAggregator public immutable SEQUENCER_FEED_ADDRESS;

    /// @notice Contract implementing the strategy auto-follow logic.
    IStrategyFollowingContract public strategy_following_contract;
    /// @notice Auxiliary storage for strategy configuration and protocol-specific payloads.
    mapping(address => bytes) public strategy_data;

    /// @notice Pending user withdrawal requests storing LP amount awaiting available liquidity.
    mapping(address => uint256) public waiting_for_withdraw_amount_lp_dfp;

    /// @notice Registry of user HWM values and last update timestamp.
    mapping(address => UserHighWaterMark) public hwm_registry;

    /// @notice Proposals of pilot or platform address change.
    /// @dev To change Pilot, pilot proposes then platform accepts and vice versa.
    mapping(bytes32 => address) address_change_proposals;

    /// @notice Cached metadata used for WETH-denominated price conversions.
    uint8 immutable public WETH_INDEX;
    int256 immutable public WETH_DECIMALS;
    int256 immutable public WETH_FEED_DECIMALS;
    IChainlinkAggregator immutable public WETH_PRICE_FEED;
    uint16 immutable public WETH_HEARTBEAT_INTERVAL;

    /// @notice Cached metadata that assists main-token conversions and heartbeat checks.
    uint8 immutable public MAIN_TOKEN_INDEX;
    int256 immutable public MAIN_TOKEN_DECIMALS;
    int256 immutable public MAIN_TOKEN_FEED_DECIMALS;
    bool immutable public MAIN_TOKEN_FEED_IS_USD_DENOMINATED;

    /// @notice Chainlink price feed for the main token.
    IChainlinkAggregator immutable public MAIN_TOKEN_PRICE_FEED;

    /// @notice Maximum age (in minutes) for main-token price updates.
    uint16 immutable public MAIN_TOKEN_HEARTBEAT_INTERVAL;

    /// @notice Data for transaction confirmation in case of oracle failure.
    EmergencyActionData public emergency_action_data;

    uint40 immutable public ACCUMULATED_DECREASE_EXPIRY_SECONDS;
    uint256 immutable public ACCUMULATED_DECREASE_LIMIT;
    AccumulatedTotalDecrease public accumulated_total_decrease;

    /// @notice Access modifier allowing calls only by pilot or platform.
    /// @dev Checks that msg.sender equals `pilot_address` or `platform_address`.
    modifier onlyPilotOrPlatform() {
        require(msg.sender == pilot_address || msg.sender == platform_address, "Not allowed");
        _;
    }

    /// @notice Strategy constructor.
    /// @param _config Configuration structure containing all initialization parameters.
    constructor(Config memory _config) {
        require(_config.token_config_array.length <= 16, "Tokens > 16");
        require(_config.protocol_config_array.length <= 16, "Protocols > 16");
        for (uint8 i = 1; i < TOKEN_COUNT; i++) {
            require(_config.token_config_array[i].token > _config.token_config_array[i - 1].token, "Sort tokens");
        }

        MIN_AMOUNT_FOR_ENTER_OR_PARTIAL_EXIT = _config.min_amount_for_enter_or_partial_exit;

        FEE_PROPORTION = _config.fee_proportion;
        PERFORMANCE_FEE = _config.performance_fee;
        EXIT_FEE = _config.exit_fee;

        REGULAR_HWM_CHARGING_COOLDOWN_SECONDS = _config.regular_hwm_charging_cooldown_seconds;

        ACCUMULATED_DECREASE_EXPIRY_SECONDS = _config.accumulated_decrease_expiry_seconds;
        ACCUMULATED_DECREASE_LIMIT = _config.accumulated_decrease_limit;
        MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_DECREASE_LIMIT = _config.max_decrease_limit_for_allowed_with_decrease_limit;
        MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_ROUNDING = _config.max_decrease_limit_for_allowed_with_rounding;
        MAX_MT_TOTAL_TVL = _config.max_mt_total_tvl;
        platform_address = _config.platform_address;
        pilot_address = _config.pilot_address;

        SEQUENCER_FEED_ADDRESS = _config.sequencer_feed_address;

        MAIN_TOKEN = _config.main_token;

        string memory lp_token_name = string(abi.encodePacked("DeFi Pilot Token ", MAIN_TOKEN.symbol(), "-", abi.encodePacked(block.timestamp)));
        string memory lp_token_symbol = string(abi.encodePacked("dfp", MAIN_TOKEN.symbol(), "-", abi.encodePacked(block.timestamp)));
        LP_TOKEN = new LpToken(lp_token_name, lp_token_symbol, MAIN_TOKEN.decimals(), address(this));

        TOKEN_COUNT = uint8(_config.token_config_array.length);
        PROTOCOL_COUNT = uint8(_config.protocol_config_array.length);

        TokenConfig[] memory ts = new TokenConfig[](16);

        for (uint8 i = 0; i < TOKEN_COUNT; i++) ts[i] = _config.token_config_array[i];

        for (uint8 i = TOKEN_COUNT; i < 16; i++) ts[i].token = IERC20Extended(address(bytes20(uint160(int160(-1)))));

        ProtocolConfig[] memory ps = new ProtocolConfig[](16);
        for (uint8 i = 0; i < PROTOCOL_COUNT; i++) ps[i] = _config.protocol_config_array[i];

        T0 = ts[0].token; T1 = ts[1].token; T2 = ts[2].token; T3 = ts[3].token;
        T4 = ts[4].token; T5 = ts[5].token; T6 = ts[6].token; T7 = ts[7].token;
        T8 = ts[8].token; T9 = ts[9].token; T10 = ts[10].token; T11 = ts[11].token;
        T12 = ts[12].token; T13 = ts[13].token; T14 = ts[14].token; T15 = ts[15].token;

        F0 = ts[0].price_feed; F1 = ts[1].price_feed; F2 = ts[2].price_feed; F3 = ts[3].price_feed;
        F4 = ts[4].price_feed; F5 = ts[5].price_feed; F6 = ts[6].price_feed; F7 = ts[7].price_feed;
        F8 = ts[8].price_feed; F9 = ts[9].price_feed; F10 = ts[10].price_feed; F11 = ts[11].price_feed;
        F12 = ts[12].price_feed; F13 = ts[13].price_feed; F14 = ts[14].price_feed; F15 = ts[15].price_feed;

        R0 = ps[0].reader; R1 = ps[1].reader; R2 = ps[2].reader; R3 = ps[3].reader;
        R4 = ps[4].reader; R5 = ps[5].reader; R6 = ps[6].reader; R7 = ps[7].reader;
        R8 = ps[8].reader; R9 = ps[9].reader; R10 = ps[10].reader; R11 = ps[11].reader;
        R12 = ps[12].reader; R13 = ps[13].reader; R14 = ps[14].reader; R15 = ps[15].reader;

        B0 = _encB32(ts, ps, 0); B1 = _encB32(ts, ps, 1); B2 = _encB32(ts, ps, 2); B3 = _encB32(ts, ps, 3);
        B4 = _encB32(ts, ps, 4); B5 = _encB32(ts, ps, 5); B6 = _encB32(ts, ps, 6); B7 = _encB32(ts, ps, 7);
        B8 = _encB32(ts, ps, 8); B9 = _encB32(ts, ps, 9); B10 = _encB32(ts, ps, 10); B11 = _encB32(ts, ps, 11);
        B12 = _encB32(ts, ps, 12); B13 = _encB32(ts, ps, 13); B14 = _encB32(ts, ps, 14); B15 = _encB32(ts, ps, 15);

        MAIN_TOKEN_INDEX = getTokenIndex(MAIN_TOKEN);
        MAIN_TOKEN_DECIMALS = int256(uint256(MAIN_TOKEN.decimals()));
        MAIN_TOKEN_FEED_DECIMALS = int256(uint256(ts[MAIN_TOKEN_INDEX].price_feed.decimals()));
        MAIN_TOKEN_FEED_IS_USD_DENOMINATED = ts[MAIN_TOKEN_INDEX].is_usd_denominated;
        MAIN_TOKEN_PRICE_FEED = ts[MAIN_TOKEN_INDEX].price_feed;
        MAIN_TOKEN_HEARTBEAT_INTERVAL = ts[MAIN_TOKEN_INDEX].heartbeat_interval_minutes;

        WETH_INDEX = getTokenIndex(_config.weth);
        WETH_DECIMALS = int256(uint256(_config.weth.decimals()));
        WETH_FEED_DECIMALS = int256(uint256(ts[WETH_INDEX].price_feed.decimals()));
        WETH_PRICE_FEED = ts[WETH_INDEX].price_feed;
        WETH_HEARTBEAT_INTERVAL = ts[WETH_INDEX].heartbeat_interval_minutes;
    }

    /// @notice User entry into strategy: depositing main token in exchange for LP tokens.
    /// @dev User's HWM is increased by deposited amount (except for pilot and platform); LP minted at current discount factor.
    /// @param _mt_amount Amount of main token for deposit.
    function enterStrategy(uint256 _mt_amount) external nonReentrant {
        require(_mt_amount >= MIN_AMOUNT_FOR_ENTER_OR_PARTIAL_EXIT, "Less than MIN");
        require(uint256(getMainTokenTotalBalance()) + _mt_amount <= MAX_MT_TOTAL_TVL, "Max TVL error");
        uint256 current_discount_factor = getDiscountFactor();
        MAIN_TOKEN.safeTransferFrom(msg.sender, address(this), _mt_amount);
        if (msg.sender != pilot_address && msg.sender != platform_address) {
            uint256 old_HWM = hwm_registry[msg.sender].highest_water_mark;
            hwm_registry[msg.sender].highest_water_mark += _mt_amount;
            emit HighWaterMarkUpdated(msg.sender, old_HWM, hwm_registry[msg.sender].highest_water_mark, block.timestamp);
        }
        uint256 lp_amount = _mt_amount * (FEE_SCALE - ENTRY_FEE) * DISCOUNT_FACTOR_SCALE / current_discount_factor / FEE_SCALE;
        LP_TOKEN.mint(msg.sender, lp_amount);

        if (address(strategy_following_contract) != address(0)) _changeLiquidityInStrategyPositions(int256(_mt_amount));
    }

    /// @notice User exit from strategy by amount of LP tokens.
    /// @dev If liquidity is insufficient - creates delayed withdrawal request. Otherwise - charges fees and withdraws funds.
    /// @param _lp_amount Amount of LP tokens to redeem.
    function requestStrategyExit(uint256 _lp_amount) external nonReentrant {
        uint256 lp_balance = LP_TOKEN.balanceOf(msg.sender);
        require(lp_balance == _lp_amount ||
            (_lp_amount >= MIN_AMOUNT_FOR_ENTER_OR_PARTIAL_EXIT && _lp_amount <= lp_balance), "Part < MINEXIT");


        uint256 current_discount_factor = getDiscountFactor();
        uint256 mt_amount_to_withdraw = _lp_amount * current_discount_factor / DISCOUNT_FACTOR_SCALE;
        
        if (address(strategy_following_contract) != address(0)) _changeLiquidityInStrategyPositions(-int256(mt_amount_to_withdraw));

        if (mt_amount_to_withdraw > MAIN_TOKEN.balanceOf(address(this))) {
            waiting_for_withdraw_amount_lp_dfp[msg.sender] = _lp_amount;
            emit WithdrawalRequested(msg.sender, _lp_amount);
        } else {
            _exitStrategyOfUser(msg.sender, _lp_amount, current_discount_factor);
            emit WithdrawalCompleted(msg.sender, _lp_amount);
        }
    }

    /// @notice Completion of user's delayed exit.
    /// @dev Burns LP, charges and distributes fees, clears waiting record once liquidity is available.
    /// @param _user User address for whom withdrawal is being completed.
    function exitStrategyAfterWaiting(address _user) external nonReentrant onlyPilotOrPlatform {
        uint256 current_discount_factor = getDiscountFactor();
        uint256 lp_amount = waiting_for_withdraw_amount_lp_dfp[_user];

        _exitStrategyOfUser(_user, lp_amount, current_discount_factor);
        emit WithdrawalAfterWaitingCompleted(_user, lp_amount);
    }

    /// @notice Internal workflow for processing user exits including fee distribution.
    /// @param _user Address of exiting user.
    /// @param _lp_amount LP amount requested for redemption.
    /// @param _current_discount_factor Discount factor used for conversions.
    function _exitStrategyOfUser(address _user, uint256 _lp_amount, uint256 _current_discount_factor) internal {
        uint256 user_performance_fee = _chargePerformanceFeeAndUpdateHWM(_user, _lp_amount, _current_discount_factor);
        uint256 user_exit_fee = 0;

        if (_user != pilot_address && _user != platform_address) {
            user_exit_fee = (_lp_amount - user_performance_fee) * EXIT_FEE / FEE_SCALE;
        }

        // Distribute fees between pilot and platform
        uint256 pilot_fee = user_performance_fee * FEE_PROPORTION / FEE_SCALE;
        uint256 platform_fee = user_performance_fee - pilot_fee + user_exit_fee;
        if (pilot_fee > 0) LP_TOKEN.mint(pilot_address, pilot_fee);
        if (platform_fee > 0) LP_TOKEN.mint(platform_address, platform_fee);

        // Burning LP Tokens and transferring Main tokens to user
        waiting_for_withdraw_amount_lp_dfp[_user] = 0;
        LP_TOKEN.burnFrom(_user, _lp_amount);
        uint256 lp_without_commissions = _lp_amount - user_performance_fee - user_exit_fee;
        MAIN_TOKEN.safeTransfer(_user, lp_without_commissions * _current_discount_factor / DISCOUNT_FACTOR_SCALE);
    }

    // -- Functions for autofollowing strategies --

    /// @notice Runs liquidity adjustments provided by the strategy follower contract.
    /// @dev Repeats until the follower indicates completion; reverts for admin callers on failure and logs otherwise.
    /// @param _mt_amount Amount of main token to add/remove from protocols.
    function _changeLiquidityInStrategyPositions(int256 _mt_amount) internal {
        try strategy_following_contract.changeLiquidity(address(this), _mt_amount) {}
        catch { 
            if (msg.sender == pilot_address || msg.sender == platform_address) {
                revert("Follow failed");
            } else {
                emit AutoFollowFailed();
            }
        }
    }

    /// @notice Updates the strategy following contract and performs a dry-run liquidity test.
    /// @param _following_contract New follower contract address.
    /// @param _recipient Relevant address for storing strategy data. 0 if not storing any
    /// @param _data ABI encoded configuration payload for the follower.
    /// @param _test_mt_amount Amount of main token to test increase path with.
    function updateStrategyDataAndFollowingContract(IStrategyFollowingContract _following_contract, 
        address _recipient, bytes calldata _data, uint256 _test_mt_amount)
        external onlyPilotOrPlatform 
    {
        // Updating strategy data
        if(_recipient != address(0)) strategy_data[_recipient] = _data; 

        bool changing_contract = strategy_following_contract != _following_contract;
        if(changing_contract || _recipient == address(_following_contract)) 
        {
            // changing address and cleaning old data if new address given 
            if(changing_contract) {
                strategy_data[address(strategy_following_contract)] = new bytes(0);
                strategy_following_contract = _following_contract;
            }
            // Testing autofollowing if contract changed or following data changed
            require(_test_mt_amount > 0, "Need MT to test");
            _changeLiquidityInStrategyPositions(int256(_test_mt_amount));
        }
    }

    // -- Functions for interactions with DeFi protocols --

    function _setApproves(TokenAllowance[] calldata _allowances, bool reset) internal  
    {
        uint count = _allowances.length;
        TokenAllowance calldata a;
        for(uint i = 0; i < count; i++) {
            a = _allowances[i]; 
            getToken(a.token_index).token.forceApprove(
                getProtocol(a.protocol_index).protocol_address, 
                reset ? 0 : a.amount);
        }
    }

    function performMultipleActions(TokenAllowance[] calldata _allowances, ProtocolAction[] calldata _actions) external {
        require(msg.sender == address(strategy_following_contract) || msg.sender == pilot_address || msg.sender == platform_address, "Prohibited");

        int256[] memory price_cache = new int256[](TOKEN_COUNT);
        int256[] memory balances = new int256[](TOKEN_COUNT * 2); // Layout: [on-contract balances | protocol-held balances]
        bool is_emergency_action = false;

        // emergency actions only enabled if called by pilot of platform
        if (msg.sender != address(strategy_following_contract) && emergency_action_data.deadline > block.timestamp) {
            bytes32 calldata_hash = keccak256(abi.encode(_actions));
            if ((emergency_action_data.data_hash == calldata_hash) && (emergency_action_data.approver != msg.sender)) {
                is_emergency_action = true;
                emergency_action_data.deadline = 0;
                emergency_action_data.approver = address(0);
                emergency_action_data.data_hash = bytes32(0);
            }
        }

        uint256 accumulated_decrease_in_percent = 0; 
        if (!is_emergency_action) {
            // Reading accumulated total decrease value if not expired
            if (block.timestamp < accumulated_total_decrease.last_decreased_timestamp + 
                                    ACCUMULATED_DECREASE_EXPIRY_SECONDS) {
                accumulated_decrease_in_percent += accumulated_total_decrease.accumulated_decrease;
            }

            // Checking sequencer is up
            if (SEQUENCER_FEED_ADDRESS != IChainlinkAggregator(address(0))) {
                require(SEQUENCER_FEED_ADDRESS.latestAnswer() == 0, "Sequencer down");
            }

            // Taking snapshot of balances/asset values before operation
            _getMainTokenTotalBalanceWithTracking(false, balances, price_cache);
        }

        _setApproves(_allowances, false);
        uint count = _actions.length;
        ProtocolAction calldata action;
        for(uint i = 0; i < count; i++) {
            action = _actions[i];
            bytes4 selector = bytes4(action.calldata_bytes[0:4]);
            ProtocolConfig memory protocol = getProtocol(action.protocol_index);
            ActionType protocol_action_type = protocol.reader.allowed_actions_max_decrease(selector);

            require(protocol_action_type != ActionType.NOT_ALLOWED, "Action n/a");

            // 2) Execute call.
            (bool success, bytes memory result) = protocol.protocol_address.call(action.calldata_bytes);
            if (!success) {
                revert(string(result));
            }

            // If this is emergency action, skip balance checks
            if(is_emergency_action) continue;

            // 3) Re-collect balances after operation and get array with deltas
            (int256 total_balance, int256 increase, int256 decrease) = 
                _getMainTokenTotalBalanceWithTracking(true, balances, price_cache);
            require(total_balance >= 0, "Balance < 0");
            uint256 balance_delta = 0;

            if (increase < decrease) {
                balance_delta = uint256(decrease - increase);
                
                // Checking decrease in percent of total balance
                accumulated_decrease_in_percent += balance_delta * DECREASE_LIMIT_SCALE / uint256(total_balance);
                require(accumulated_decrease_in_percent <= ACCUMULATED_DECREASE_LIMIT, "Accumulate loss");


                // Checking decrease in percent of liquidity used in action
                uint256 max_relative_decrease_in_percent = 0;
                if (protocol_action_type == ActionType.ALLOWED_WITH_DECREASE_LIMIT) {
                    max_relative_decrease_in_percent = MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_DECREASE_LIMIT;
                } else if (protocol_action_type == ActionType.ALLOWED_WITH_ROUNDING) {
                    max_relative_decrease_in_percent = MAX_DECREASE_LIMIT_FOR_ALLOWED_WITH_ROUNDING;
                }
                uint256 max_relative_decrease = uint256(decrease) * max_relative_decrease_in_percent / 
                                                DECREASE_LIMIT_SCALE;
                
                require(balance_delta <= max_relative_decrease, "Excessive loss");
            }
        }
        _setApproves(_allowances, true);
        if(!is_emergency_action) {
            accumulated_total_decrease.last_decreased_timestamp = uint40(block.timestamp);
            accumulated_total_decrease.accumulated_decrease = uint40(accumulated_decrease_in_percent);
        }
    }

    // --- Balance-related functions ---

    /// @notice Returns total strategy balance in main token equivalent.
    /// @dev Sums local token balances of the contract and liquidity in whitelisted protocols (Uniswap V3, etc.).
    /// @return total_balance Sum in main token units.
    function getMainTokenTotalBalance() public view returns (int256) {
        (int256 total_mt_balance,,) =
            _getMainTokenTotalBalanceWithTracking(false, new int256[](TOKEN_COUNT * 2), new int256[](TOKEN_COUNT));
        return total_mt_balance;
    }

    /// @notice Returns total strategy balance in main token equivalent with tracking information.
    /// @param _comparing True if balances are calculated and we are comparing them in second run.
    /// @param _balances Initial balances of the contract.
    /// @param _cached_prices Price data cache.
    /// @return total_mt_balance Sum in main token units.
    /// @return increase Increase after operation in main token units.
    /// @dev increase is an uint but can never be negative on return.
    /// @return decrease Decrease after operation in main token units.
    /// @dev decrease is an uint but can never be negative on return.
    function _getMainTokenTotalBalanceWithTracking(
        bool _comparing,
        int256[] memory _balances,
        int256[] memory _cached_prices
    ) internal view returns (int256 total_mt_balance, int256 increase, int256 decrease) {
        // aggregating protocol-held amounts and normalising to token slots
        int256[] memory amounts_temp_array = new int256[](TOKEN_COUNT);
        for (uint8 i; i < PROTOCOL_COUNT; i++) {
            ProtocolConfig memory protocol = getProtocol(i);
            if (!protocol.is_balance_holding_allowed) continue;

            (IERC20Extended[] memory tokens, int256[] memory amounts) = protocol.reader.getRawBalancesArray(address(this));
            uint256 protocol_balances_length = tokens.length;
            for (uint8 j; j < protocol_balances_length; j++) {
                amounts_temp_array[getTokenIndex(tokens[j])] += amounts[j];
            }
        }

        for (uint8 i; i < TOKEN_COUNT; i++) {
            TokenConfig memory token_config = getToken(i);

            if (!token_config.is_balance_holding_allowed) continue;

            int256 token_balance = int256(token_config.token.balanceOf(address(this)));
            require(token_balance >= 0, "ERC20 overflow");
            int256 balance_in_protocols = amounts_temp_array[i];

            total_mt_balance += _convertToMainToken(i, token_balance + balance_in_protocols, token_config, _cached_prices);

            if (_comparing) {
                int256 previous_token_balance = _balances[i];
                if (token_balance > previous_token_balance) {
                    increase += _convertToMainToken(i, token_balance - previous_token_balance, token_config, _cached_prices);
                } else if (token_balance < previous_token_balance) {
                    decrease += _convertToMainToken(i, previous_token_balance - token_balance, token_config, _cached_prices);
                }

                int256 previous_balance_in_protocols = _balances[TOKEN_COUNT + i];
                if (balance_in_protocols > previous_balance_in_protocols) {
                    increase += _convertToMainToken(i, balance_in_protocols - previous_balance_in_protocols,
                        token_config, _cached_prices);
                } else if (balance_in_protocols < previous_balance_in_protocols) {
                    decrease += _convertToMainToken(i, previous_balance_in_protocols - balance_in_protocols,
                        token_config, _cached_prices);
                }
            }

            _balances[i] = token_balance;
            _balances[TOKEN_COUNT + i] = balance_in_protocols;
        }
        return (total_mt_balance, increase, decrease);
    }

    // --- Token conversion ---

    /// @notice Converts token amount into main-token units using cached price feeds.
    /// @param _token_index Index of the token being converted.
    /// @param _token_amount Token amount to convert.
    /// @param _config Token configuration reference.
    /// @param _cached_prices Array used to store fetched prices.
    /// @return Main-token denominated value.
    function _convertToMainToken(uint8 _token_index, int256 _token_amount, 
        TokenConfig memory _config, int256[] memory _cached_prices) internal view returns (int256) 
    {
        // skip converting from MAIN_TOKEN or 0 amount
        if (_token_index == MAIN_TOKEN_INDEX) return _token_amount;
        if (_token_amount == 0) return 0;

        // getting price from cache
        int256 token_price = _getPriceFromCache(_token_index, _config.price_feed, 
                _config.heartbeat_interval_minutes, _cached_prices);
        int256 main_token_price = _getPriceFromCache(MAIN_TOKEN_INDEX, MAIN_TOKEN_PRICE_FEED,
                MAIN_TOKEN_HEARTBEAT_INTERVAL, _cached_prices);

        // calculating converted token amount
        int256 numerator = _token_amount * token_price;
        int256 denominator = main_token_price;

        int256 exponent = MAIN_TOKEN_FEED_DECIMALS - int256(uint256(_config.feed_decimals)) -
                          int256(uint256(_config.token_decimals)) + MAIN_TOKEN_DECIMALS;

        if (_config.is_usd_denominated && !MAIN_TOKEN_FEED_IS_USD_DENOMINATED) {
            numerator *= _getPriceFromCache(WETH_INDEX, WETH_PRICE_FEED, WETH_HEARTBEAT_INTERVAL, _cached_prices); // weth_price
            exponent -= WETH_FEED_DECIMALS;
        }
        if (!_config.is_usd_denominated && MAIN_TOKEN_FEED_IS_USD_DENOMINATED) {
            denominator *= _getPriceFromCache(WETH_INDEX, WETH_PRICE_FEED, WETH_HEARTBEAT_INTERVAL, _cached_prices); // weth_price
            exponent += WETH_FEED_DECIMALS;
        }

        if (exponent >= 0) {
            numerator *= int256(10 ** uint256(exponent));
        } else {
            denominator *= int256(10 ** uint256(-exponent));
        }

        return numerator / denominator;
    }

    /// @notice Retrieves a price from cache or fetches it from a Chainlink feed.
    /// @dev Stores zero prices as max uint to differentiate cached zeros.
    /// @param _token_index Index associated with the cached slot.
    /// @param _price_feed Chainlink aggregator interface.
    /// @param _heartbeat_interval_minutes Maximum staleness allowed in minutes.
    /// @param _price_data_cache Cache array shared across conversions.
    /// @return cached_price Price scaled by feed decimals (or zero if feed reports zero).
    function _getPriceFromCache(
        uint8 _token_index,
        IChainlinkAggregator _price_feed,
        uint16 _heartbeat_interval_minutes,
        int256[] memory _price_data_cache
    ) internal view returns (int256 cached_price) {
        cached_price = _price_data_cache[_token_index];
        // if token is not in cache, fill it out
        if(cached_price == 0) {
            (, int256 price, , uint256 updated_at, ) = _price_feed.latestRoundData();

            require(block.timestamp < updated_at + uint256(_heartbeat_interval_minutes) * 60, "Oracle down");

            _price_data_cache[_token_index] = price == 0 ? type(int256).max : price;

            cached_price = price;
        } else if (cached_price == type(int256).max) { // storing 0 as maxint
            return 0;
        }
    }

    /// @notice Returns current discount factor: how much main token per 1 LP token.
    /// @dev If LP supply = 0, returns 1.0 in `DISCOUNT_FACTOR_SCALE` scale.
    /// @return Discount factor value, scaled by `DISCOUNT_FACTOR_SCALE`.
    function getDiscountFactor() public view returns (uint256) {
        int256 mt_balance = getMainTokenTotalBalance();

        if(mt_balance < 0) return 0; // negative balance => LP token price is 0

        uint256 lp_amount = LP_TOKEN.totalSupply();
        uint256 discount_factor;

        if (lp_amount > 0) {
            discount_factor = (uint256(mt_balance) * DISCOUNT_FACTOR_SCALE) / lp_amount;
        } else {
            discount_factor = DISCOUNT_FACTOR_SCALE;
        }

        return discount_factor;
    }

    // --- Fee operations ---

    /// @notice Internal function for charging performance fee to user.
    /// @dev Updates user's HWM if NAV exceeds HWM, burns LP tokens and returns fee amount.
    /// @param _user_address User address.
    /// @param _lp_withdrawal_amount Amount of LP to redeem in the operation.
    /// @param current_discount_factor Current discount factor for NAV calculation.
    /// @return Amount of LP tokens charged as performance fee.
    function _chargePerformanceFeeAndUpdateHWM(
        address _user_address,
        uint256 _lp_withdrawal_amount,
        uint256 current_discount_factor
    ) internal returns (uint256) {
        if (_user_address == pilot_address || _user_address == platform_address) {
            return 0;
        }

        uint256 user_lp_balance = LP_TOKEN.balanceOf(_user_address);
        uint256 nav = (user_lp_balance * current_discount_factor) / DISCOUNT_FACTOR_SCALE;
        uint256 hwm = hwm_registry[_user_address].highest_water_mark;

        if (nav > hwm) {
            uint256 fee_lp_amount = (nav - hwm) * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE /
                FEE_SCALE / current_discount_factor;

            if (fee_lp_amount > 0) {
                LP_TOKEN.burnFrom(_user_address, fee_lp_amount);
                emit PerformanceFeeCharged(_user_address, fee_lp_amount, nav);
            }

            // lowering HWM by withdrawal amount
            uint256 new_hwm = nav - _lp_withdrawal_amount * current_discount_factor / DISCOUNT_FACTOR_SCALE;
            hwm_registry[_user_address].highest_water_mark = new_hwm;
            emit HighWaterMarkUpdated(_user_address, hwm, new_hwm, block.timestamp);

            return fee_lp_amount;
        }
        return 0;
    }

    /// @notice Batch calculation and distribution of periodic performance fees to users.
    /// @dev Charging is allowed no earlier than REGULAR_HWM_CHARGING_COOLDOWN_SECONDS after the last time.
    /// @param _user_addresses List of user addresses for recalculation.
    function chargeRegularPerformanceFees(address[] calldata _user_addresses) external nonReentrant {
        uint256 total_lp_commission = 0;
        uint256 user_addresses_length = _user_addresses.length;
        uint256 current_discount_factor = type(uint256).max;
        UserHighWaterMark storage hwm;

        for (uint256 i; i < user_addresses_length; i++) {
            hwm = hwm_registry[_user_addresses[i]];
            require(block.timestamp > hwm.last_update_timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS,
                "Already charged"
            );

            // Lazy initializing discount factor to protect from DoS attack
            if (current_discount_factor == type(uint256).max) {
                current_discount_factor = getDiscountFactor();
            }

            total_lp_commission += _chargePerformanceFeeAndUpdateHWM(_user_addresses[i], 0, current_discount_factor);
            hwm.last_update_timestamp = uint40(block.timestamp);
        }

        // Distribute accumulated fees between pilot and platform
        if (total_lp_commission > 0) {
            uint256 pilot_share = (total_lp_commission * FEE_PROPORTION) / FEE_SCALE;
            uint256 platform_share = total_lp_commission - pilot_share;
            LP_TOKEN.mint(pilot_address, pilot_share);
            LP_TOKEN.mint(platform_address, platform_share);
            emit MonthlyPerformanceFeesDistributed(total_lp_commission, pilot_share, platform_share);
        } else {
            emit MonthlyPerformanceFeesDistributed(0, 0, 0);
        }
    }

    // --- Emergency actions ---

    /// @notice Setting data for transaction confirmation in case of oracle failure.
    /// @param _data_hash Keccak hash of protocol indexes and call data that confirm emergency action.
    /// @param _deadline Deadline for confirmation validity.
    function confirmActionWithoutLimits(bytes32 _data_hash, uint40 _deadline) external onlyPilotOrPlatform {
        require(block.timestamp < _deadline, "Deadline passed");
        emergency_action_data.approver = msg.sender;
        emergency_action_data.deadline = _deadline;
        emergency_action_data.data_hash = _data_hash;
        emit EmergencyActionConfirmed(msg.sender, _data_hash, _deadline);
    }

    // --- Pilot or platform address change ---

    /// @notice Proposes updating pilot or platform address.
    /// @param _new_address_keccak256 Hashed new address that will later be approved.
    function proposeAddressChange(bytes32 _new_address_keccak256) external onlyPilotOrPlatform {
        address_change_proposals[_new_address_keccak256] = msg.sender;
    }

    /// @notice Finalises address change after counterpart approval.
    /// @param _new_address New address to set.
    function approveAddressChange(address _new_address) external onlyPilotOrPlatform {
        address proposer = address_change_proposals[keccak256(abi.encode(_new_address))];
        if (proposer == pilot_address && msg.sender == platform_address) {
            emit PilotAddressChanged(pilot_address, _new_address);
            pilot_address = _new_address;
        }
        if (proposer == platform_address && msg.sender == pilot_address) {
            emit PlatformAddressChanged(platform_address, _new_address);
            platform_address = _new_address;
        }
    }

    // --- Helper functions ---

    /// @notice Packs token and protocol metadata for gas-efficient retrieval.
    /// @param tokens Token configuration array padded to 16 elements.
    /// @param protocols Protocol configuration array padded to 16 elements.
    /// @param _index Index to pack data for.
    /// @return b32 Packed bytes32 with settings.
    function _encB32(TokenConfig[] memory tokens, ProtocolConfig[] memory protocols, uint8 _index)
                        pure internal returns (bytes32 b32) {
        bytes memory result = abi.encode(protocols[_index].protocol_address);
        result[0] = bytes1(tokens[_index].token_decimals);
        result[1] = bytes1(tokens[_index].feed_decimals);
        result[2] = bytes1(uint8(tokens[_index].heartbeat_interval_minutes >> 8));
        result[3] = bytes1(uint8(tokens[_index].heartbeat_interval_minutes & 0xff));
        result[4] = bytes1(uint8(tokens[_index].is_usd_denominated ? 1 : 0));
        result[5] = bytes1(uint8(tokens[_index].is_balance_holding_allowed ? 1 : 0));
        result[6] = bytes1(uint8(protocols[_index].is_balance_holding_allowed ? 1 : 0));
        assembly { b32 := mload(add(result, 0x20)) }
        return b32;
    }

    /// @notice Returns token configuration by index.
    /// @param i Token index.
    /// @return Token configuration struct.
    function getToken(uint8 i) view public returns (TokenConfig memory) {
        // Gas-optimized dispatch tree to avoid looping over sparse slots.
        (IERC20Extended token, IChainlinkAggregator feed, bytes32 settings) = 
            i <  8 ?
                    i <  4 ?  i <  2 ?  i == 1 ?  (T1, F1, B1)    : (T0, F0, B0) :
                                        i == 3 ?  (T3, F3, B3)    : (T2, F2, B2) :
                              i <  6 ?  i == 5 ?  (T5, F5, B5)    : (T4, F4, B4) :
                                        i == 7 ?  (T7, F7, B7)    : (T6, F6, B6) :
                    i <  12 ? i <  10 ? i == 9 ?  (T9, F9, B9)    : (T8, F8, B8) :
                                        i == 11 ? (T11, F11, B11) : (T10, F10, B10) :
                              i <  14 ? i == 13 ? (T13, F13, B13) : (T12, F12, B12) :
                                        i == 15 ? (T15, F15, B15) : i == 14 ? (T14, F14, B14) :
            (IERC20Extended(address(0)), IChainlinkAggregator(address(0)), bytes32(0));

        return TokenConfig({token: token, 
            price_feed: feed, 
            token_decimals: uint8(settings[0]), 
            feed_decimals: uint8(settings[1]), 
            heartbeat_interval_minutes: (uint16(uint8(settings[2])) << 8 | uint8(settings[3])),
            is_usd_denominated: (settings[4] != 0),
            is_balance_holding_allowed: (settings[5] != 0)});
    }

    /// @notice Returns protocol configuration by index.
    /// @param i Protocol index.
    /// @return Protocol configuration struct.
    function getProtocol(uint8 i) public view returns (ProtocolConfig memory) {
        // Gas-optimized dispatch tree mirroring token slot layout.
        (IProtocolReader reader, bytes32 settings) =  i <  8 ?
                    i <  4 ?  i <  2 ?  i == 1  ? (R1, B1) : (R0, B0) :
                                        i == 3  ? (R3, B3) : (R2, B2) :
                              i <  6 ?  i == 5  ? (R5, B5) : (R4, B4) :
                                        i == 7  ? (R7, B7) : (R6, B6) :
                    i <  12 ? i <  10 ? i == 9  ? (R9, B9) : (R8, B8) :
                                        i == 11 ? (R11, B11) : (R10, B10) :
                              i <  14 ? i == 13 ? (R13, B13) : (R12, B12) :
                                        i == 15 ? (R15, B15) : i == 14 ? (R14, B14) : 
            (IProtocolReader(address(0)), bytes32(0));

        return ProtocolConfig({reader: reader,
            protocol_address: address(uint160(uint256(settings))),
            is_balance_holding_allowed: (settings[6] != 0)});
    }

    /// @notice Returns token index for a configured token address.
    /// @param a Token address to lookup.
    /// @return index Token index or 255 if not configured.
    function getTokenIndex(IERC20Extended a) public view returns (uint8 index) {
        index = a < T8 ? a < T4 ?  a < T2 ?  a == T1 ?   1 : a == T0  ? 0  : 255 :
                                             a == T3 ?   3 : a == T2  ? 2  : 255 :
                                   a < T6 ?  a == T5 ?   5 : a == T4  ? 4  : 255 :
                                             a == T7 ?   7 : a == T6  ? 6  : 255 :
                         a < T12 ? a < T10 ? a == T9 ?   9 : a == T8  ? 8  : 255 :
                                             a == T11 ? 11 : a == T10 ? 10 : 255 :
                                   a < T14 ? a == T13 ? 13 : a == T12 ? 12 : 255 :
                                             a == T15 ? 15 : a == T14 ? 14 : 255;
    }

    /// @notice Returns list of tokens the strategy is allowed to custody.
    /// @return Array of IERC20Extended token addresses (empty slots are zero address).
    function balanceHoldingTokens() public view returns (IERC20Extended[] memory) {
        IERC20Extended[] memory result = new IERC20Extended[](TOKEN_COUNT);
        TokenConfig memory token_config;
        for (uint8 i = 0; i < TOKEN_COUNT; i++) {
            token_config = getToken(i);
            if (token_config.is_balance_holding_allowed) result[i] = token_config.token;
        }
        return result;
    }
}