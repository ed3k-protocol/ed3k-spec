// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../LICENSE.
//
// Ledger of the ed3k credit extension (extensions/credit.md §6).
//
// NOT AUDITED. DEPLOYED 2026-11-30 on the public network (credit.md §7.1): chain ID 4662, block 2,
// address 0x7dB47ff66ED4827F340C422dE2C13429DA50dB10; its ED3K at 0xE511f5bA1371Fdac1F82AcaF8aC17dfA6E89704f.
// The contract is immutable and has no owner: a fault cannot be fixed after deployment, only by
// a new ledger. No external audit yet. The audit fixes below (2026-12-09) are staged here for
// operators to vote on and redeploy later after any further fixes:
//   - Block burnForStake during bootstrapPeriod (inBootstrap() → StakeOff), while leaving credit
//     collection, gas grants and maturity unchanged so new peers can collect credits freely.
//   - Expose heldTotal(address) publicly and return `uint256 rewarded` from settle() for relay simulation.
//   - Track Settled.mintedKib for ACTIVE_KIB activity checks (instead of uncapped receipt kib).
//   - Add burnForStake(value, to, minAmount, maxDelay) slippage-protected overload.
//   - Track Account.overdrawnDay; suppress uploaderSharePct and gasReward on receipts dated past
//     overdrawnDay + OVERDRAW_DAYS from an already-overdrawn issuer.
//   - Split Settled.rewarded into rewardedMint and rewardedSpend so a mint receipt cannot strip
//     an uploader's payment-receipt gas reward (and vice versa).
//   - Roll back grant state and emit no GasGranted when the native minter call fails in _grant.
//   - Raise _needGas buffer to 3_000 (covers EIP-2929 cold account access), forbid self-holds, and
//     skip 0-amount _mintCoin calls.
//
// Compiled with solc 0.8.37 and unit-, fuzz- and invariant-tested with Foundry on 2026-10-18
// (tests/contracts). The numbers marked (initial) were not simulated.
// Licenses, conversion cap and gas grant (credit.md §6.6–§6.8) added 2026-11-28, activity per pair and
// day, grant on a mint only and licensed age from activation 2026-11-29, all tested the same way;
// bootstrap period, uploader share and gas reward as operator values 2026-11-29; receipt counters independent
// of each other since the review of 2026-11-29.
// Gas coin for ED3K (credit.md §6.9) added 2026-11-30.
// Creates its stake token (StakeToken.sol, credit.md §6.7) at deployment.
pragma solidity ^0.8.24;

import {StakeToken} from "./StakeToken.sol";

/// Native minter of Subnet-EVM (precompile/contracts/nativeminter).
interface INativeMinter {
    function mintNativeCoin(address addr, uint256 amount) external;
}

/// The operator contract of the chain (credit.md §7.2, Operators.sol).
/// After a vote of two thirds it calls the setters of CreditLedger marked "the operator contract only"
/// (credit.md §6.2, §6.3, §6.6–§6.8).
interface IOperators {
    /// True for the one credit address of each operator.
    function isRoot(address account) external view returns (bool);
}

contract CreditLedger {
    // ───────────────────────────── constants ─────────────────────────────

    string public constant name = "ed3k credit";
    string public constant symbol = "E3C";
    uint8 public constant decimals = 6;

    uint256 public constant UNIT = 1e6; // 1 credit = 1 MiB, in µ
    uint256 public constant FLOOR = 10 * UNIT; // earned credits stop decaying below this
    uint256 public constant GRACE = 3 days;
    uint256 public constant STEP = 1 days; // × 0.9 per step

    uint256 public constant MATURE_AGE = 30 days; // (initial)
    uint64 public constant MATURE_KIB = 1 << 20; // 1 GiB (initial)
    uint16 public constant MATURE_ISSUERS = 3; // (initial)
    uint64 public constant WEEK_CAP_KIB = 100 << 20; // 100 GiB per issuer and 7 days (initial)
    uint64 public constant PAIR_CAP_KIB = 10 << 20; // 10 GiB per issuer, holder and 7 days (initial)
    uint64 public constant MAX_RECEIPT_KIB = 50 << 20; // 50 GiB in a day (initial)
    uint64 public constant ACTIVE_KIB = 64 << 10; // 64 MiB of one pair and day (initial): activity, credit.md §6.2
    uint32 public constant WINDOW_DAYS = 7; // (initial)
    uint256 public constant HOLD_TIME = 6 hours; // (initial): a bid's hold, credit.md §6.5; below STEP, so one decay step at most
    uint256 public constant HOLD_PCT = 90; // (initial): holds fit this share of the balance after decay
    uint256 public constant OVERDRAW_DAYS = 1; // (initial): a receipt older than this takes without the flag
    uint256 public constant TRANSFER_BURN_PCT = 10; // (initial)
    uint256 public constant MAX_UPLOADER_SHARE_PCT = 100 - TRANSFER_BURN_PCT; // paying oneself is never cheaper than a transfer
    uint256 public constant MAX_BOOTSTRAP = 3650 days; // bound on bootstrapPeriod (credit.md §6.3)
    uint256 public constant CALLER_REWARD_PCT = 60;
    // bounds on what the operators can set (credit.md §6.7), the delay of licensed addresses (§6.8) included
    uint256 public constant MIN_STAKE_DELAY = 7 days;
    uint256 public constant MAX_STAKE_DELAY = 365 days;
    uint256 public constant MAX_STAKE_RATE = 10e18; // 10 ED3K for 1 credit
    uint256 public constant MAX_LIC_GRACE = 30 days; // bound on licGrace (credit.md §6.8)
    uint256 public constant LIC_MIN_AGE = 7 days; // floors of the licensed maturity (credit.md §6.8)
    uint64 public constant LIC_MIN_KIB = 256 << 10;
    uint16 public constant LIC_MIN_ISSUERS = 2;
    uint256 public constant MAX_GAS_GRANT = 1e18; // bound on gasGrant and gasReward, wei (credit.md §6.6)
    uint256 public constant MAX_GAS_RATE = 1e18; // bound on gasRate and gasSaleDaily, wei (credit.md §6.9)

    INativeMinter public constant MINTER = INativeMinter(0x0200000000000000000000000000000000000001);
    /// Gas for one mintNativeCoin: an error of a precompile burns all gas it is given.
    uint256 private constant MINT_GAS = 60_000;
    /// Gas for one isRoot read.
    uint256 private constant ROOT_GAS = 30_000;

    bytes32 public constant RECEIPT_TYPEHASH =
        keccak256("Receipt(address issuer,address holder,uint32 day,uint64 kib,uint64 spent)");
    bytes32 public constant PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");
    bytes32 public constant HOLD_TYPEHASH =
        keccak256("Hold(address payer,address payee,uint256 amount,uint256 nonce,uint256 deadline)");
    bytes32 public constant LICENSE_TYPEHASH = keccak256("License(address account,uint64 until,uint64 serial)");
    bytes32 public constant GASBUY_TYPEHASH = keccak256(
        "GasBuy(address owner,uint256 value,address to,uint256 minCoin,uint256 fee,uint256 nonce,uint256 deadline)"
    );
    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    // secp256k1 order / 2; signatures with a higher s are refused
    uint256 private constant HALF_N = 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    // ───────────────────────── deployment parameters ─────────────────────

    IOperators public immutable operators;
    /// Minted for burned credits (credit.md §6.7). Created by this contract, which is its only minter.
    StakeToken public immutable stakeToken;

    /// Start of the bootstrap period (credit.md §6.3).
    uint64 public immutable deployedAt;

    uint256 private immutable _chainId;
    bytes32 private immutable _domainSeparator;

    // ─────────────────────────────── state ───────────────────────────────

    struct Account {
        uint128 earned; // µ, from receipts
        uint128 received; // µ, from transfers and uploader shares
        uint32 lastActive; // day of the newest settlement that counted as activity
        uint64 decayedUntil; // decay is applied up to this time
        uint64 registeredAt; // first appearance
        uint64 inflow; // KiB credited for, from mature issuers
        uint16 issuers; // distinct mature issuers among them
        bool overdrawn;
        bool granted; // gas grant paid (credit.md §6.6); before graceEnd to fill the second slot
        // third slot: read only past the free grace, for licenses and for burns
        uint64 graceEnd; // end of grace, fixed when lastActive is set, never moved back (credit.md §6.5)
        uint32 burnDay; // day of the newest burn (credit.md §6.7)
        uint64 burnedToday; // µ burned on burnDay
        uint64 licenseUntil; // credit.md §6.8; 0 = none
        bool revoked; // activation refused while set
        // fourth slot: read only while licensed or overdrawn
        uint64 licensedAt; // first activation (credit.md §6.8), kept for good; 0 = never
        uint32 overdrawnDay; // day the account was first flagged overdrawn (credit.md §6.4); 0 = not overdrawn
    }

    struct AccountView {
        uint256 earned;
        uint256 received;
        uint32 lastActive;
        uint64 registeredAt;
        uint64 inflow;
        uint16 issuers;
        bool overdrawn;
        bool mature;
    }

    struct Receipt {
        address issuer;
        address holder;
        uint32 day;
        uint64 kib;
        uint64 spent;
    }

    struct Settled {
        uint64 kib; // KiB of this pair and day that minted, or were lost to a limit
        uint64 spent; // µ of this pair and day already taken
        uint64 mintedKib; // KiB of this pair and day that actually minted (credit.md §6.2)
        bool rewardedMint; // the mint gas reward of this pair and day was paid (credit.md §6.6)
        bool rewardedSpend; // the spend gas reward of this pair and day was paid (credit.md §6.6)
    }

    mapping(address => Account) private _accounts;
    /// issuer → holder → day
    mapping(address => mapping(address => mapping(uint32 => Settled))) public settled;
    /// issuer → week (day / 7) → KiB minted from this issuer
    mapping(address => mapping(uint32 => uint64)) public issuedKib;
    /// issuer → holder → week (day / 7) → KiB minted from this issuer to this holder
    mapping(address => mapping(address => mapping(uint32 => uint64))) public pairKib;
    /// holder → issuer → counted in Account.issuers
    mapping(address => mapping(address => bool)) private _countedIssuer;

    /// Supply as last written. An upper bound: decay not yet written back is still in it.
    uint256 public totalSupply;
    mapping(address => mapping(address => uint256)) public allowance;
    mapping(address => uint256) public nonces;

    // ─────────────────────────────── events ──────────────────────────────

    /// A bid's hold: `amount` of the payer's balance locked for `payee` until `until` (credit.md §6.5).
    struct Hold {
        uint128 amount;
        uint64 until;
    }

    /// payer → payee → hold
    mapping(address => mapping(address => Hold)) private _holds;
    /// payer → sum of its holds; a hold that ran out counts until it is released, swept or replaced
    mapping(address => uint256) public heldTotal;
    /// payer → payee → highest nonce used in holdFor
    mapping(address => mapping(address => uint256)) public holdNonces;

    /// Stake token base units per whole credit (UNIT µ); 0 = burning is off. Set by the operators, at most MAX_STAKE_RATE.
    uint128 public stakeRate;
    /// Time from a burn to its claim. Set by the operators, MIN_STAKE_DELAY .. MAX_STAKE_DELAY.
    uint64 public stakeDelay;

    /// A burn waiting for its delay. Rate and delay are fixed at the burn.
    struct StakeClaim {
        address to;
        uint64 readyAt;
        uint256 amount; // stake token base units
    }

    mapping(uint256 => StakeClaim) public stakeClaims;
    /// Id of the next burn; starts at 1, so 0 is never a claim.
    uint256 public nextClaimId = 1;

    /// µ one address may burn for stake per day (credit.md §6.7); 0 = no burns. Set by the operators.
    uint64 public convCap;
    /// Seconds from deployment in which every issuer is mature (credit.md §6.3); 0 = none. Set by the operators.
    uint64 public bootstrapPeriod;
    /// Per cent of spent credits that go to the uploader, the rest is burned (credit.md §6.2). Set by the operators.
    uint8 public uploaderSharePct;

    /// Native coin minted per (issuer, holder, day) for the first receipt that did useful work (credit.md §6.6).
    /// 0 = none. Set by the operators.
    uint256 public gasReward;

    /// Values of a licensed address (credit.md §6.8). Set by the operators.
    struct LicensedParams {
        uint64 matureAge; // seconds, LIC_MIN_AGE .. MATURE_AGE
        uint64 matureKib; // LIC_MIN_KIB .. MATURE_KIB
        uint16 matureIssuers; // LIC_MIN_ISSUERS .. MATURE_ISSUERS
        uint64 stakeDelay; // licStakeDelay, MIN_STAKE_DELAY .. stakeDelay
        uint64 convCap; // licConvCap µ per day, at least convCap
        uint64 grace; // licGrace, whole days, GRACE .. MAX_LIC_GRACE
        uint32 daily; // licenseDaily: activations per day over the chain; 0 = none
    }

    LicensedParams private _licensed;
    /// Key of the selling site (credit.md §6.8); 0 = no license can be activated. Set by the operators.
    address public licenseSigner;
    mapping(uint64 => bool) public serialUsed;
    uint32 private _licDay;
    uint32 private _licToday;

    /// Gas grant (credit.md §6.6): amount, grants per day over the chain, per source and day.
    uint128 private _grantAmount; // one slot with the four below: read once per transaction
    uint32 private _grantDaily;
    uint32 private _grantPerSource;
    uint32 private _grantDay;
    uint32 private _grantsToday;

    struct DayCount {
        uint32 day;
        uint32 n;
    }

    /// issuer of the receipts → grants it caused on `day`
    mapping(address => DayCount) private _grantSrc;

    /// Gas coin for ED3K (credit.md §6.9): wei per whole ED3K; 0 = no sale. Starts at 0, set by the operators.
    uint128 public gasRate;
    /// Wei sold per day over the chain. Set by the operators.
    uint128 public gasSaleDaily;
    uint128 private _soldToday; // wei
    uint32 private _soldDay;

    /// A signed purchase; `minCoin` is what `to` gets at least, `fee` goes to the sender.
    struct GasBuy {
        address owner;
        uint256 value;
        address to;
        uint256 minCoin;
        uint256 fee;
        uint256 deadline;
    }

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event Registered(address indexed account);
    event Settle(address indexed issuer, address indexed holder, uint32 day, uint256 minted, uint256 taken);
    event Overdrawn(address indexed account, uint256 missing);
    event Held(address indexed payer, address indexed payee, uint256 amount, uint64 until);
    event StakeBurned(
        uint256 indexed id, address indexed from, address indexed to, uint256 credits, uint256 amount, uint64 readyAt
    );
    event StakeClaimed(uint256 indexed id, address indexed to, uint256 amount);
    event StakeParams(uint256 rate, uint256 delay);
    event ConvCap(uint256 cap);
    event BootstrapPeriod(uint256 period);
    event UploaderShare(uint256 pct);
    event LicensedParamsSet(LicensedParams p);
    event LicenseSigner(address indexed signer);
    event Licensed(address indexed account, uint64 until, uint64 indexed serial);
    event LicenseRevoked(address indexed account);
    event RevokeCleared(address indexed account);
    event GasReward(uint256 amount);
    event GasGrantParams(uint256 amount, uint256 daily, uint256 perSource);
    event GasGranted(address indexed account, uint256 amount);
    event GasSale(uint256 rate, uint256 daily);
    event GasBought(address indexed owner, address indexed to, uint256 value, uint256 coin, uint256 fee);

    error AmountTooLarge();
    error OutOfGas();
    error BadDeadline();
    error BadNonce();
    error BadSignature();
    error HoldLocked();
    error IsOverdrawn();
    error InsufficientBalance();
    error InsufficientAllowance();
    error LengthMismatch();
    error ZeroAddress();
    error ZeroAmount();
    error NotOperators();
    error StakeOff();
    error NotReady();
    error NoClaim();
    error BadParam();
    error ConvCapReached();
    error SerialUsed();
    error Expired();
    error NotLater();
    error Revoked();
    error DailyLimit();
    error SaleOff();
    error TooLittle();
    error MintFailed();

    // ───────────────────────────── construction ──────────────────────────

    /// Every value the operators can change later starts as a constructor argument (credit.md §6.6–§6.8).
    /// Initial values of the spec: stake 1e18, 30 days, 10,000 credits; licensed 15 days, 512 MiB, 2,
    /// 15 days, 20,000 credits, 14 days, 1,000 a day; grant ~28 settlements' gas, 10,000 and 4 a day;
    /// bootstrap 180 days, uploader share 50 %.
    /// No license signer yet: the operators set one by vote.
    constructor(
        IOperators operators_,
        uint256 gasReward_,
        uint256 stakeRate_,
        uint256 stakeDelay_,
        uint256 convCap_,
        LicensedParams memory licensed_,
        uint256 grantAmount_,
        uint32 grantDaily_,
        uint32 grantPerSource_,
        uint256 bootstrapPeriod_,
        uint256 uploaderSharePct_
    ) {
        operators = operators_;
        deployedAt = uint64(block.timestamp);
        _chainId = block.chainid;
        _domainSeparator = _buildDomainSeparator();
        stakeToken = new StakeToken();
        // set both first: each checks its bounds against the other
        _licensed.stakeDelay = licensed_.stakeDelay;
        _licensed.convCap = licensed_.convCap;
        _setStakeParams(stakeRate_, stakeDelay_);
        _setConvCap(convCap_);
        _setLicensedParams(licensed_);
        _setGasReward(gasReward_);
        _setGasGrant(grantAmount_, grantDaily_, grantPerSource_);
        _setBootstrapPeriod(bootstrapPeriod_);
        _setUploaderShare(uploaderSharePct_);
    }

    // ────────────────────────────── settlement ───────────────────────────

    /// Anyone may call. A receipt that fails a check is skipped, not reverted,
    /// so one bad receipt does not cost the caller the batch.
    /// Returns the number of receipts in this call that earned a gas reward (credit.md §4.3).
    function settle(Receipt[] calldata receipts, bytes[] calldata sigs) external returns (uint256 rewarded) {
        if (receipts.length != sigs.length) revert LengthMismatch();
        uint32 today = uint32(block.timestamp / 1 days);
        for (uint256 i = 0; i < receipts.length; ++i) {
            (bool mints, bool reward) = _settleOne(receipts[i], sigs[i], today);
            // one mint reward and one spend reward per (issuer, holder, day) (credit.md §6.6)
            if (reward) {
                ++rewarded;
                _reward(msg.sender, receipts[i].holder);
            }
            // only a mint grants, so the source of both grants, the issuer, is mature (credit.md §6.6)
            if (!mints) continue;
            _grant(receipts[i].issuer, receipts[i].issuer, today);
            _grant(receipts[i].holder, receipts[i].issuer, today);
        }
    }

    /// Writes the decay of an account back and emits the burn.
    function poke(address account) external {
        _touch(_accounts[account], account);
    }

    // ──────────────────────────────── views ──────────────────────────────

    function balanceOf(address account) external view returns (uint256) {
        (uint256 e, uint256 r,) = _decayed(_accounts[account], heldTotal[account] != 0);
        return e + r;
    }

    /// The account with decay applied as of now.
    function accountOf(address account) external view returns (AccountView memory v) {
        Account storage a = _accounts[account];
        (v.earned, v.received,) = _decayed(a, heldTotal[account] != 0);
        v.lastActive = a.lastActive;
        v.registeredAt = a.registeredAt;
        v.inflow = a.inflow;
        v.issuers = a.issuers;
        v.overdrawn = a.overdrawn;
        v.mature = isMature(account);
    }

    function isOverdrawn(address account) external view returns (bool) {
        return _accounts[account].overdrawn;
    }

    /// Whether receipts signed by `account` mint (credit.md §6.3).
    function isMature(address account) public view returns (bool) {
        // bootstrap: everybody (credit.md §6.3)
        if (inBootstrap()) return true;
        Account storage a = _accounts[account];
        uint256 reg = a.registeredAt;
        if (reg != 0) {
            if (block.timestamp >= reg + MATURE_AGE && a.inflow >= MATURE_KIB && a.issuers >= MATURE_ISSUERS) {
                return true;
            }
            // licensed: the licensed values (credit.md §6.8), read at settlement
            if (a.licenseUntil > block.timestamp) {
                LicensedParams storage p = _licensed;
                // age from the activation, so a pre-aged address still waits (credit.md §6.8)
                uint256 since = a.licensedAt;
                if (since < reg) since = reg;
                if (block.timestamp >= since + p.matureAge && a.inflow >= p.matureKib && a.issuers >= p.matureIssuers) {
                    return true;
                }
            }
        }
        return _isRoot(account);
    }

    /// Whether the bootstrap period runs (credit.md §6.3).
    function inBootstrap() public view returns (bool) {
        return block.timestamp < uint256(deployedAt) + bootstrapPeriod;
    }

    /// License of `account`: licensed while `until` is after now (credit.md §6.8).
    function licenseOf(address account) external view returns (uint64 until, bool revoked) {
        Account storage a = _accounts[account];
        return (a.licenseUntil, a.revoked);
    }

    function licensedParams() external view returns (LicensedParams memory) {
        return _licensed;
    }

    /// µ burned by `account` today (credit.md §6.7).
    function burnedToday(address account) external view returns (uint64) {
        Account storage a = _accounts[account];
        return a.burnDay == uint32(block.timestamp / 1 days) ? a.burnedToday : 0;
    }

    /// credit.md §6.6
    function gasGrant() external view returns (uint256 amount, uint32 daily, uint32 perSource) {
        return (_grantAmount, _grantDaily, _grantPerSource);
    }

    function granted(address account) external view returns (bool) {
        return _accounts[account].granted;
    }

    function DOMAIN_SEPARATOR() public view returns (bytes32) {
        return block.chainid == _chainId ? _domainSeparator : _buildDomainSeparator();
    }

    function receiptDigest(Receipt calldata r) public view returns (bytes32) {
        return _digest(keccak256(abi.encode(RECEIPT_TYPEHASH, r.issuer, r.holder, r.day, r.kib, r.spent)));
    }

    // ─────────────────────────────── ERC-20 ──────────────────────────────
    // Differs from a plain ERC-20: balances fall with time without an event,
    // and a transfer delivers less than was sent (TRANSFER_BURN_PCT).

    function transfer(address to, uint256 value) external returns (bool) {
        _transfer(msg.sender, to, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < value) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - value;
        }
        _transfer(from, to, value);
        return true;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        allowance[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    /// EIP-2612.
    function permit(address owner, address spender, uint256 value, uint256 deadline, uint8 v, bytes32 r, bytes32 s)
        external
    {
        if (block.timestamp > deadline) revert BadDeadline();
        bytes32 digest =
            _digest(keccak256(abi.encode(PERMIT_TYPEHASH, owner, spender, value, nonces[owner]++, deadline)));
        if (owner == address(0) || _recover(digest, v, r, s) != owner) revert BadSignature();
        allowance[owner][spender] = value;
        emit Approval(owner, spender, value);
    }

    /// Locks `amount` µ of the caller's balance for `payee` for HOLD_TIME (credit.md §6.5).
    /// While a hold runs it can only be raised or extended. Once it ran out it can be
    /// lowered, and 0 releases it.
    function hold(address payee, uint256 amount) external {
        _hold(msg.sender, payee, amount);
    }

    /// `hold` for a payer that sends no transaction: anyone may hand in its signature.
    /// `nonce` must be above every nonce used by this payer for this payee. `sig` is 65 bytes, r ‖ s ‖ v.
    function holdFor(address payer, address payee, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata sig)
        external
    {
        if (block.timestamp > deadline) revert BadDeadline();
        if (nonce <= holdNonces[payer][payee]) revert BadNonce();
        bytes32 digest = _digest(keccak256(abi.encode(HOLD_TYPEHASH, payer, payee, amount, nonce, deadline)));
        if (payer == address(0) || _recoverSig(digest, sig) != payer) revert BadSignature();
        holdNonces[payer][payee] = nonce;
        _hold(payer, payee, amount);
    }

    /// The payee gives up the hold of `payer`, at any time.
    function release(address payer) external {
        _dropHold(payer, msg.sender);
    }

    /// Anyone may remove a hold that ran out, so that it no longer counts against transfers.
    function sweep(address payer, address payee) external {
        if (block.timestamp < _holds[payer][payee].until) revert HoldLocked();
        _dropHold(payer, payee);
    }

    /// The hold of `payer` for `payee` as stored. It protects nothing once `until` has passed.
    function holdOf(address payer, address payee) external view returns (uint256 amount, uint64 until) {
        Hold storage h = _holds[payer][payee];
        return (h.amount, h.until);
    }

    // ───────────────────────────── stake token ───────────────────────────

    /// Burns `value` µ of the caller's credits for stake tokens, which `to` can claim after
    /// `stakeDelay` (credit.md §6.7). Rate and delay are fixed now. Never dips into holds;
    /// not activity, no maturity. Disabled during bootstrapPeriod.
    function burnForStake(uint256 value, address to) external returns (uint256 id) {
        return _burnForStake(value, to, 0, type(uint256).max);
    }

    /// Slippage-bounded overload of `burnForStake`: reverts if minted stake tokens would be
    /// below `minAmount` or claim delay would exceed `maxDelay` (credit.md §6.7).
    function burnForStake(uint256 value, address to, uint256 minAmount, uint256 maxDelay)
        external
        returns (uint256 id)
    {
        return _burnForStake(value, to, minAmount, maxDelay);
    }

    function _burnForStake(uint256 value, address to, uint256 minAmount, uint256 maxDelay)
        private
        returns (uint256 id)
    {
        if (to == address(0)) revert ZeroAddress();
        if (inBootstrap()) revert StakeOff();
        uint256 rate = stakeRate;
        if (rate == 0) revert StakeOff();
        uint256 amount = value * rate / UNIT;
        if (amount == 0) revert ZeroAmount();
        if (amount < minAmount) revert TooLittle();
        Account storage a = _accounts[msg.sender];
        if (a.overdrawn) revert IsOverdrawn();
        // conversion cap per address and day, licensed values at the burn (credit.md §6.7, §6.8)
        (uint256 cap, uint256 delay) = _convValues(a);
        if (delay > maxDelay) revert BadParam();
        {
            uint32 day = uint32(block.timestamp / 1 days);
            uint256 used = a.burnDay == day ? a.burnedToday : 0;
            if (value > cap || used > cap - value) revert ConvCapReached();
            a.burnDay = day;
            a.burnedToday = uint64(used + value);
        }
        _touch(a, msg.sender);
        // as a transfer: what is held for bids stays, decay margin included (credit.md §6.5)
        if (uint256(a.earned) + a.received < value + _reserve(heldTotal[msg.sender])) revert InsufficientBalance();
        if (_take(a, value) != value) revert InsufficientBalance();
        totalSupply -= value;
        emit Transfer(msg.sender, address(0), value);

        id = nextClaimId++;
        uint64 readyAt = uint64(block.timestamp + delay);
        stakeClaims[id] = StakeClaim({to: to, readyAt: readyAt, amount: amount});
        emit StakeBurned(id, msg.sender, to, value, amount, readyAt);
    }

    /// Mints the stake tokens of burn `id` to its `to`. Anyone may call, once the delay has passed.
    function claimStake(uint256 id) external {
        StakeClaim memory c = stakeClaims[id];
        if (c.to == address(0)) revert NoClaim();
        if (block.timestamp < c.readyAt) revert NotReady();
        delete stakeClaims[id];
        stakeToken.mint(c.to, c.amount);
        emit StakeClaimed(id, c.to, c.amount);
    }

    /// Only the operator contract, after its vote. Applies to later burns only (credit.md §6.7).
    function setStakeParams(uint256 rate, uint256 delay) external {
        _onlyOperators();
        _setStakeParams(rate, delay);
    }

    /// Only the operator contract: µ per address and day (credit.md §6.7).
    function setConvCap(uint256 cap) external {
        _onlyOperators();
        _setConvCap(cap);
    }

    // ─────────────────────────── gas coin for ED3K ───────────────────────

    /// Burns `value` ED3K units of the caller for gas coin, minted to `to` (credit.md §6.9).
    /// Refused when that is less than `minCoin` wei: the rate may have changed.
    function buyGas(uint256 value, address to, uint256 minCoin) external returns (uint256 coin) {
        return _buyGas(msg.sender, value, to, minCoin, 0);
    }

    /// `buyGas` for an owner without gas coin: anyone may hand in its signature and gets `fee` wei of the coin.
    /// `nonce` is `nonces(owner)`, shared with `permit`. `sig` is 65 bytes, r ‖ s ‖ v.
    function buyGasFor(GasBuy calldata b, bytes calldata sig) external returns (uint256 coin) {
        if (block.timestamp > b.deadline) revert BadDeadline();
        bytes32 digest = _digest(
            keccak256(
                abi.encode(GASBUY_TYPEHASH, b.owner, b.value, b.to, b.minCoin, b.fee, nonces[b.owner]++, b.deadline)
            )
        );
        if (b.owner == address(0) || _recoverSig(digest, sig) != b.owner) revert BadSignature();
        return _buyGas(b.owner, b.value, b.to, b.minCoin, b.fee);
    }

    /// Only the operator contract: wei per whole ED3K, wei sold per day over the chain; 0 turns the sale off.
    function setGasSale(uint256 rate, uint256 daily) external {
        _onlyOperators();
        if (rate > MAX_GAS_RATE || daily > MAX_GAS_RATE) revert BadParam();
        gasRate = uint128(rate);
        gasSaleDaily = uint128(daily);
        emit GasSale(rate, daily);
    }

    /// Wei still sold today (credit.md §6.9).
    function gasSaleLeft() public view returns (uint256) {
        uint256 sold = _soldDay == uint32(block.timestamp / 1 days) ? _soldToday : 0;
        uint256 daily = gasSaleDaily;
        return sold < daily ? daily - sold : 0;
    }

    // ────────────────────────────── licenses ─────────────────────────────

    /// Activates a license signed by `licenseSigner` (credit.md §6.8). Anyone may send it.
    /// Registers a new account. The licensed maturity age runs from the first activation.
    function activateLicense(address account, uint64 until, uint64 serial, bytes calldata sig) external {
        if (account == address(0)) revert ZeroAddress();
        if (until <= block.timestamp) revert Expired();
        Account storage a = _accounts[account];
        if (a.revoked) revert Revoked();
        if (until <= a.licenseUntil) revert NotLater();
        if (serialUsed[serial]) revert SerialUsed();
        address signer = licenseSigner;
        bytes32 digest = _digest(keccak256(abi.encode(LICENSE_TYPEHASH, account, until, serial)));
        if (signer == address(0) || _recoverSig(digest, sig) != signer) revert BadSignature();
        uint32 today = uint32(block.timestamp / 1 days);
        uint32 n = _licDay == today ? _licToday : 0;
        if (n >= _licensed.daily) revert DailyLimit();
        _licDay = today;
        _licToday = n + 1;
        serialUsed[serial] = true;
        a.licenseUntil = until;
        if (a.licensedAt == 0) a.licensedAt = uint64(block.timestamp);
        _register(a, account);
        emit Licensed(account, until, serial);
    }

    /// Only the operator contract: ends a license now and refuses activations (chargeback, fraud).
    function revokeLicense(address account) external {
        _onlyOperators();
        Account storage a = _accounts[account];
        a.licenseUntil = 0;
        a.revoked = true;
        emit LicenseRevoked(account);
    }

    /// Only the operator contract.
    function clearRevoke(address account) external {
        _onlyOperators();
        _accounts[account].revoked = false;
        emit RevokeCleared(account);
    }

    /// Only the operator contract. Licenses signed by an earlier key and not yet activated are refused.
    function setLicenseSigner(address signer) external {
        _onlyOperators();
        licenseSigner = signer;
        emit LicenseSigner(signer);
    }

    /// Only the operator contract.
    function setLicensedParams(LicensedParams calldata p) external {
        _onlyOperators();
        _setLicensedParams(p);
    }

    /// Only the operator contract (credit.md §6.6); any value 0 turns the grant off.
    function setGasGrant(uint256 amount, uint32 daily, uint32 perSource) external {
        _onlyOperators();
        _setGasGrant(amount, daily, perSource);
    }

    /// Only the operator contract (credit.md §6.6); 0 turns the reward off.
    function setGasReward(uint256 amount) external {
        _onlyOperators();
        _setGasReward(amount);
    }

    /// Only the operator contract (credit.md §6.3). Counted from deployment, so it can end or extend a
    /// running period and start an ended one again.
    function setBootstrapPeriod(uint256 period) external {
        _onlyOperators();
        _setBootstrapPeriod(period);
    }

    /// Only the operator contract (credit.md §6.2). For payments settled from now on.
    function setUploaderShare(uint256 pct) external {
        _onlyOperators();
        _setUploaderShare(pct);
    }

    // ────────────────────────────── internals ────────────────────────────

    function _onlyOperators() private view {
        if (msg.sender != address(operators)) revert NotOperators();
    }

    /// Refused when the licensed values would no longer be the better ones (credit.md §6.8).
    function _setLicensedParams(LicensedParams memory p) private {
        if (
            p.matureAge < LIC_MIN_AGE || p.matureAge > MATURE_AGE || p.matureKib < LIC_MIN_KIB
                || p.matureKib > MATURE_KIB || p.matureIssuers < LIC_MIN_ISSUERS || p.matureIssuers > MATURE_ISSUERS
                || p.stakeDelay < MIN_STAKE_DELAY || p.stakeDelay > stakeDelay || p.convCap < convCap
                || p.grace < GRACE || p.grace > MAX_LIC_GRACE || p.grace % 1 days != 0
        ) revert BadParam();
        _licensed = p;
        emit LicensedParamsSet(p);
    }

    function _setGasReward(uint256 amount) private {
        if (amount > MAX_GAS_GRANT) revert BadParam();
        gasReward = amount;
        emit GasReward(amount);
    }

    function _setGasGrant(uint256 amount, uint32 daily, uint32 perSource) private {
        if (amount > MAX_GAS_GRANT) revert BadParam();
        _grantAmount = uint128(amount);
        _grantDaily = daily;
        _grantPerSource = perSource;
        emit GasGrantParams(amount, daily, perSource);
    }

    /// Conversion cap and stake delay of an account now. convCap 0 refuses licensed burns too.
    function _convValues(Account storage a) private view returns (uint256 cap, uint256 delay) {
        cap = convCap;
        delay = stakeDelay;
        if (a.licenseUntil > block.timestamp) {
            LicensedParams storage p = _licensed;
            if (cap != 0) cap = p.convCap;
            delay = p.stakeDelay;
        }
    }

    /// The gas grant of a new address, once ever, within the numbers per day over the chain and
    /// per source (credit.md §6.6). Past them the address gets it at its next qualifying event.
    function _grant(address who, address source, uint32 today) private {
        uint256 amount = _grantAmount;
        if (amount == 0) return;
        Account storage a = _accounts[who];
        if (a.granted) return;
        uint32 n = _grantDay == today ? _grantsToday : 0;
        if (n >= _grantDaily) return;
        DayCount storage src = _grantSrc[source];
        uint32 m = src.day == today ? src.n : 0;
        if (m >= _grantPerSource) return;
        uint32 prevGrantDay = _grantDay;
        uint32 prevSrcDay = src.day;
        _grantDay = today;
        _grantsToday = n + 1;
        src.day = today;
        src.n = m + 1;
        a.granted = true;
        if (!_mintCoin(who, amount)) {
            a.granted = false;
            _grantDay = prevGrantDay;
            _grantsToday = n;
            src.day = prevSrcDay;
            src.n = m;
            return;
        }
        emit GasGranted(who, amount);
    }

    /// Rules of `buyGas` and `buyGasFor`. The ED3K are gone only if the coin is minted: unlike a reward,
    /// a failing minter reverts.
    function _buyGas(address owner, uint256 value, address to, uint256 minCoin, uint256 fee)
        private
        returns (uint256 coin)
    {
        if (to == address(0)) revert ZeroAddress();
        uint256 rate = gasRate;
        if (rate == 0) revert SaleOff();
        uint256 total = value * rate / 1e18;
        if (total == 0) revert ZeroAmount();
        uint256 left = gasSaleLeft();
        if (total > left) revert DailyLimit();
        if (total < fee || total - fee < minCoin) revert TooLittle();
        _soldDay = uint32(block.timestamp / 1 days);
        _soldToday = uint128(uint256(gasSaleDaily) - left + total);
        stakeToken.burn(owner, value);
        coin = total - fee;
        if (coin != 0) _mintCoinStrict(to, coin);
        if (fee != 0) _mintCoinStrict(msg.sender, fee);
        emit GasBought(owner, to, value, coin, fee);
    }

    function _mintCoinStrict(address to, uint256 amount) private {
        // without code there, a call would succeed and mint nothing
        if (address(MINTER).code.length == 0) revert MintFailed();
        _needGas(MINT_GAS);
        (bool ok,) = address(MINTER).call{gas: MINT_GAS}(abi.encodeCall(INativeMinter.mintNativeCoin, (to, amount)));
        if (!ok) revert MintFailed();
    }

    /// Refused past the bounds, or when the licensed delay would no longer be the shorter one (credit.md §6.7).
    function _setStakeParams(uint256 rate, uint256 delay) private {
        // a licensed delay is never below MIN_STAKE_DELAY, so neither is the free one
        if (rate > MAX_STAKE_RATE || delay > MAX_STAKE_DELAY || delay < _licensed.stakeDelay) revert BadParam();
        stakeRate = uint128(rate);
        stakeDelay = uint64(delay);
        emit StakeParams(rate, delay);
    }

    function _setBootstrapPeriod(uint256 period) private {
        if (period > MAX_BOOTSTRAP) revert BadParam();
        bootstrapPeriod = uint64(period);
        emit BootstrapPeriod(period);
    }

    function _setUploaderShare(uint256 pct) private {
        if (pct > MAX_UPLOADER_SHARE_PCT) revert BadParam();
        uploaderSharePct = uint8(pct);
        emit UploaderShare(pct);
    }

    /// Refused above the licensed cap (credit.md §6.7).
    function _setConvCap(uint256 cap) private {
        if (cap > type(uint64).max || cap > _licensed.convCap) revert BadParam();
        convCap = uint64(cap);
        emit ConvCap(cap);
    }

    /// Returns whether the receipt minted at least 1 credit (`mints`, for the gas grant), and whether
    /// it earns the gas reward: minted or took at least 1, and no earlier receipt of its pair and day did.
    function _settleOne(Receipt calldata r, bytes calldata sig, uint32 today)
        private
        returns (bool mints, bool reward)
    {
        if (r.issuer == r.holder || r.issuer == address(0) || r.holder == address(0)) return (false, false);
        if (r.day > today || uint256(r.day) + WINDOW_DAYS < today) return (false, false);
        if (r.kib > MAX_RECEIPT_KIB) return (false, false);
        if (_recoverSig(receiptDigest(r), sig) != r.issuer) return (false, false);

        // each counter on its own: a receipt with more kib and no spent must not void one that pays
        Settled storage st = settled[r.issuer][r.holder][r.day];

        Account storage issuer = _accounts[r.issuer];
        Account storage holder = _accounts[r.holder];
        _register(issuer, r.issuer);
        _register(holder, r.holder);

        // 1. take what was spent
        uint256 taken;
        bool spendRewardable;
        if (r.spent > st.spent) {
            (taken, spendRewardable) =
                _spend(issuer, holder, r.issuer, r.holder, uint256(r.spent) - st.spent, r.day, today);
            st.spent = r.spent;
        }

        // 2. mint what was delivered, 3. activity
        uint256 minted;
        if (r.kib > st.kib && !issuer.overdrawn && isMature(r.issuer)) {
            minted = _mint(holder, r, st, today);
        }

        if (minted != 0 || taken != 0) emit Settle(r.issuer, r.holder, r.day, minted, taken);

        // 4. gas reward: separate once-per-pair-day flags for mint and spend
        mints = minted >= UNIT;
        bool earnMint = mints && !st.rewardedMint;
        bool earnSpend = spendRewardable && !st.rewardedSpend;
        if (earnMint) st.rewardedMint = true;
        if (earnSpend) st.rewardedSpend = true;
        reward = earnMint || earnSpend;
    }

    function _register(Account storage a, address who) private {
        if (a.registeredAt == 0) {
            a.registeredAt = uint64(block.timestamp);
            emit Registered(who);
        }
    }

    /// Takes `amount` from the issuer, as far as it has it. Returns what was taken and whether
    /// this spend may earn a gas reward. A shortfall sets `overdrawn` only for a receipt at most
    /// OVERDRAW_DAYS old. Receipts dated past `overdrawnDay + OVERDRAW_DAYS` from an already-overdrawn
    /// issuer burn 100 % (no uploader share, no gas reward) so overdrawn balances cannot be evacuated.
    function _spend(
        Account storage issuer,
        Account storage holder,
        address issuerAddr,
        address holderAddr,
        uint256 amount,
        uint32 rDay,
        uint32 today
    ) private returns (uint256 taken, bool rewardable) {
        bool alreadyOverdrawn = issuer.overdrawn;
        _touch(issuer, issuerAddr);
        uint256 free = _freeFor(issuer, issuerAddr, holderAddr);
        taken = _take(issuer, amount < free ? amount : free);
        // rDay is not after today: the caller refused a day in the future
        if (taken < amount && today - rDay <= OVERDRAW_DAYS) {
            if (!issuer.overdrawn) {
                issuer.overdrawn = true;
                issuer.overdrawnDay = today;
            }
            emit Overdrawn(issuerAddr, amount - taken);
        }
        if (taken == 0) return (0, false);
        _useHold(issuerAddr, holderAddr, taken);

        bool suppress = alreadyOverdrawn && uint256(rDay) > uint256(issuer.overdrawnDay) + OVERDRAW_DAYS;
        uint256 share = suppress ? 0 : taken * uploaderSharePct / 100;
        if (share != 0) {
            _touch(holder, holderAddr);
            holder.received += uint128(share);
            emit Transfer(issuerAddr, holderAddr, share);
        }
        uint256 burned = taken - share;
        if (burned != 0) {
            totalSupply -= burned;
            emit Transfer(issuerAddr, address(0), burned);
        }
        rewardable = !suppress && taken >= UNIT;
    }

    /// What `holder` may take: its own hold, as far as the balance less the other holds covers
    /// it, and beyond its hold only what is left above the other holds with their decay margin.
    /// A hold that ran out counts until it is swept.
    function _freeFor(Account storage issuer, address issuerAddr, address holderAddr) private view returns (uint256) {
        uint256 total = heldTotal[issuerAddr];
        uint256 own = _holds[issuerAddr][holderAddr].amount;
        uint256 others = total > own ? total - own : 0;
        uint256 balance = uint256(issuer.earned) + issuer.received;
        uint256 avail = balance > others ? balance - others : 0;
        uint256 fromHold = own < avail ? own : avail;
        uint256 kept = own + _reserve(others);
        uint256 beyond = balance > kept ? balance - kept : 0;
        uint256 free = fromHold + beyond;
        return free < avail ? free : avail;
    }

    /// Balance that keeps `held` covered through one step of decay: held / HOLD_PCT, rounded up.
    function _reserve(uint256 held) private pure returns (uint256) {
        return (held * 100 + HOLD_PCT - 1) / HOLD_PCT;
    }

    /// A payment uses up the hold it was placed for. No event: `Settle` carries what was taken.
    function _useHold(address payer, address payee, uint256 taken) private {
        Hold storage h = _holds[payer][payee];
        uint256 held = h.amount;
        if (held == 0) return;
        uint256 used = taken < held ? taken : held;
        h.amount = uint128(held - used);
        uint256 total = heldTotal[payer];
        heldTotal[payer] = total > used ? total - used : 0;
    }

    /// Rules of `hold` and `holdFor`. A hold that ran out counts as none: it can be lowered,
    /// and placing it again is a new hold.
    function _hold(address payer, address payee, uint256 amount) private {
        if (payee == address(0)) revert ZeroAddress();
        if (payer == payee) revert BadParam();
        if (amount > type(uint128).max) revert AmountTooLarge();
        Hold storage h = _holds[payer][payee];
        uint256 old = h.amount;
        bool live = block.timestamp < h.until;
        if (live && amount < old) revert HoldLocked();
        uint256 held = heldTotal[payer];
        uint256 total = (held > old ? held - old : 0) + amount;
        if (amount != 0) {
            Account storage a = _accounts[payer];
            if (a.overdrawn) revert IsOverdrawn();
            // Every call that holds something is checked, renewals too: the sum of the holds
            // fits HOLD_PCT of the balance after decay, so one step of decay within HOLD_TIME
            // leaves every hold covered. A release (amount 0) is not checked and never fails.
            _touch(a, payer);
            if ((uint256(a.earned) + a.received) * HOLD_PCT < total * 100) revert InsufficientBalance();
        }
        heldTotal[payer] = total;
        h.amount = uint128(amount);
        h.until = amount == 0 ? 0 : uint64(block.timestamp + HOLD_TIME);
        emit Held(payer, payee, amount, h.until);
    }

    function _dropHold(address payer, address payee) private {
        Hold storage h = _holds[payer][payee];
        uint256 old = h.amount;
        if (old == 0 && h.until == 0) return;
        uint256 total = heldTotal[payer];
        heldTotal[payer] = total > old ? total - old : 0;
        h.amount = 0;
        h.until = 0;
        emit Held(payer, payee, 0, 0);
    }

    /// Whether `account` is an operator's root. A missing or reverting operator contract reads as false,
    /// so that it cannot revert a batch.
    function _isRoot(address account) private view returns (bool root) {
        address ops = address(operators);
        if (ops.code.length == 0) return false;
        _needGas(ROOT_GAS);
        bytes memory data = abi.encodeCall(IOperators.isRoot, (account));
        assembly ("memory-safe") {
            let ok := staticcall(ROOT_GAS, ops, add(data, 32), mload(data), 0, 32)
            root := and(ok, and(gt(returndatasize(), 31), eq(mload(0), 1)))
        }
    }

    /// The caller has checked that the issuer is mature.
    function _mint(Account storage holder, Receipt calldata r, Settled storage st, uint32 today)
        private
        returns (uint256 minted)
    {
        uint32 week = r.day / 7;
        uint64 used = issuedKib[r.issuer][week];
        uint64 room = used < WEEK_CAP_KIB ? WEEK_CAP_KIB - used : 0;
        uint64 pairUsed = pairKib[r.issuer][r.holder][week];
        uint64 pairRoom = pairUsed < PAIR_CAP_KIB ? PAIR_CAP_KIB - pairUsed : 0;
        if (pairRoom < room) room = pairRoom;
        uint64 delta = r.kib - st.kib;
        uint64 grant = delta < room ? delta : room;

        // The value is computed on the cumulative count so that rounding does not add up.
        minted = _value(uint256(st.kib) + grant) - _value(st.kib);
        st.kib = r.kib; // what exceeds the limits is lost
        if (grant == 0) return 0;
        uint64 mintedKib = st.mintedKib + grant;
        st.mintedKib = mintedKib;
        issuedKib[r.issuer][week] = used + grant;
        pairKib[r.issuer][r.holder][week] = pairUsed + grant;

        // Decay up to now is written first. Then the activity counts from today, the day
        // of settlement, so the grace runs from it (credit.md §6.2).
        _touch(holder, r.holder);
        if (minted >= UNIT && mintedKib >= ACTIVE_KIB && holder.lastActive != today) {
            // counted per pair and day, so settlements inside a turn add up;
            // set once a day: a later one the same day keeps the grace fixed then
            holder.lastActive = today;
            // grace by the license state now, fixed for this idle period; never moved back, so activity
            // after a license cannot end a licensed grace early (credit.md §6.5)
            uint64 end =
                uint64(uint256(today) * 1 days + (holder.licenseUntil > block.timestamp ? _licensed.grace : GRACE));
            if (end > holder.graceEnd) holder.graceEnd = end;
        }

        holder.earned += uint128(minted);
        totalSupply += minted;
        emit Transfer(address(0), r.holder, minted);

        // contribution of the holder, for its own maturity
        unchecked {
            uint64 inflow = holder.inflow + grant;
            holder.inflow = inflow < holder.inflow ? type(uint64).max : inflow;
        }
        if (!_countedIssuer[r.holder][r.issuer]) {
            _countedIssuer[r.holder][r.issuer] = true;
            if (holder.issuers != type(uint16).max) ++holder.issuers;
        }
    }

    function _reward(address caller, address holder) private {
        uint256 amount = gasReward;
        if (amount == 0) return;
        if (caller == holder) {
            _mintCoin(holder, amount);
        } else {
            uint256 toCaller = amount * CALLER_REWARD_PCT / 100;
            if (toCaller != 0) _mintCoin(caller, toCaller);
            if (amount > toCaller) _mintCoin(holder, amount - toCaller);
        }
    }

    function _mintCoin(address to, uint256 amount) private returns (bool ok) {
        // Low-level, result returned: a chain without the precompile, or one where
        // this contract is not allowed to mint, settles all the same.
        if (amount == 0 || address(MINTER).code.length == 0) return false;
        _needGas(MINT_GAS);
        (ok,) = address(MINTER).call{gas: MINT_GAS}(abi.encodeCall(INativeMinter.mintNativeCoin, (to, amount)));
    }

    /// A capped call gets less than its cap when the caller sent too little gas (EIP-150), and its
    /// failure is ignored. Refused instead, so a caller cannot starve it on purpose.
    function _needGas(uint256 cap) private view {
        if (gasleft() < cap * 64 / 63 + 3_000) revert OutOfGas();
    }

    function _transfer(address from, address to, uint256 value) private {
        if (to == address(0)) revert ZeroAddress();
        Account storage src = _accounts[from];
        if (src.overdrawn) revert IsOverdrawn();
        _touch(src, from);
        // a transfer never dips into what the account holds for its bids, decay margin included (credit.md §6.5)
        if (uint256(src.earned) + src.received < value + _reserve(heldTotal[from])) revert InsufficientBalance();
        if (_take(src, value) != value) revert InsufficientBalance();

        uint256 burned = value * TRANSFER_BURN_PCT / 100;
        uint256 delivered = value - burned;
        Account storage dst = _accounts[to];
        _touch(dst, to);
        dst.received += uint128(delivered);

        totalSupply -= burned;
        emit Transfer(from, to, delivered);
        if (burned != 0) emit Transfer(from, address(0), burned);
    }

    /// Takes up to `amount`, from `received` first. Returns what was taken.
    function _take(Account storage a, uint256 amount) private returns (uint256 taken) {
        uint256 r = a.received;
        uint256 e = a.earned;
        uint256 fromReceived = amount < r ? amount : r;
        uint256 rest = amount - fromReceived;
        uint256 fromEarned = rest < e ? rest : e;
        a.received = uint128(r - fromReceived);
        a.earned = uint128(e - fromEarned);
        return fromReceived + fromEarned;
    }

    /// Writes decay back, up to now.
    function _touch(Account storage a, address who) private {
        (uint256 e, uint256 r, uint64 until) = _decayed(a, heldTotal[who] != 0);
        uint256 lost = uint256(a.earned) + a.received - e - r;
        a.decayedUntil = until;
        if (lost != 0) {
            a.earned = uint128(e);
            a.received = uint128(r);
            totalSupply -= lost;
            emit Transfer(who, address(0), lost);
        }
    }

    /// Balances after decay, and the time up to which decay is then applied.
    /// A partial day is kept for later, so no day is lost or counted twice.
    /// While the account holds something, `received` below UNIT is not cut to 0: holds stay covered.
    /// Grace ends at `graceEnd`, fixed with `lastActive` (credit.md §6.5); never before the free
    /// grace, so its slot is read only past that.
    function _decayed(Account storage a, bool held) private view returns (uint256 e, uint256 r, uint64 until) {
        uint256 now_ = block.timestamp;
        e = a.earned;
        r = a.received;
        until = a.decayedUntil;
        uint256 start = uint256(a.lastActive) * 1 days + GRACE;
        if (now_ > start) {
            uint256 g = a.graceEnd;
            if (g > start) start = g;
        }
        uint256 from = until > start ? until : start;
        if (now_ <= from) return (e, r, until);

        uint256 steps = (now_ - from) / STEP;
        until = uint64(from + steps * STEP);
        // × 0.9 rounded up, so that 90 % of a balance is still there after a step (holds).
        // Ends when both amounts have stopped (r below 10 no longer moves while held).
        while (steps != 0 && (e >= FLOOR || (r != 0 && (r >= 10 || !held)))) {
            if (e >= FLOOR) e -= e / 10;
            if (r != 0) {
                r -= r / 10;
                if (r < UNIT && !held) r = 0;
            }
            --steps;
        }
    }

    /// µ for a cumulative count of KiB: 1 credit per MiB.
    function _value(uint256 kib) private pure returns (uint256) {
        return kib * 15625 / 16;
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(
            abi.encode(DOMAIN_TYPEHASH, keccak256(bytes(name)), keccak256("1"), block.chainid, address(this))
        );
    }

    function _digest(bytes32 structHash) private view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR(), structHash));
    }

    /// 65 bytes, r ‖ s ‖ v. Returns address(0) for a signature that is not valid.
    function _recoverSig(bytes32 digest, bytes calldata sig) private pure returns (address) {
        if (sig.length != 65) return address(0);
        bytes32 r = bytes32(sig[0:32]);
        bytes32 s = bytes32(sig[32:64]);
        uint8 v = uint8(sig[64]);
        return _recover(digest, v, r, s);
    }

    function _recover(bytes32 digest, uint8 v, bytes32 r, bytes32 s) private pure returns (address) {
        if (uint256(s) > HALF_N || (v != 27 && v != 28)) return address(0);
        return ecrecover(digest, v, r, s);
    }
}
