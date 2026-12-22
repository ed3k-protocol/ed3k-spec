// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../LICENSE.
//
// The part of the ledger's storage a successor takes over, and the code that does it
// (extensions/credit.md §6.10). NOT AUDITED, NOT DEPLOYED: the live ledger has no import.
pragma solidity ^0.8.24;

import {StakeToken} from "./StakeToken.sol";

/// First slots of CreditLedger. Same order as in the ledger deployed 2026-11-30; add only at the end of a struct.
abstract contract LedgerState {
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

    struct Settled {
        uint64 kib; // KiB of this pair and day that minted, or were lost to a limit
        uint64 spent; // µ of this pair and day already taken
        uint64 mintedKib; // KiB of this pair and day that actually minted (credit.md §6.2)
        bool rewardedMint; // the mint gas reward of this pair and day was paid (credit.md §6.6)
        bool rewardedSpend; // the spend gas reward of this pair and day was paid (credit.md §6.6)
    }

    mapping(address => Account) internal _accounts;
    /// issuer → holder → day
    mapping(address => mapping(address => mapping(uint32 => Settled))) public settled;
    /// issuer → week (day / 7) → KiB minted from this issuer
    mapping(address => mapping(uint32 => uint64)) public issuedKib;
    /// issuer → holder → week (day / 7) → KiB minted from this issuer to this holder
    mapping(address => mapping(address => mapping(uint32 => uint64))) public pairKib;
    /// holder → issuer → counted in Account.issuers
    mapping(address => mapping(address => bool)) internal _countedIssuer;

    /// Supply as last written. An upper bound: decay not yet written back is still in it.
    uint256 public totalSupply;
    mapping(address => mapping(address => uint256)) public allowance;
    mapping(address => uint256) public nonces;

    /// A bid's hold: `amount` of the payer's balance locked for `payee` until `until` (credit.md §6.5).
    struct Hold {
        uint128 amount;
        uint64 until;
    }

    /// payer → payee → hold
    mapping(address => mapping(address => Hold)) internal _holds;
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

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Registered(address indexed account);
}

/// Made by the ledger's constructor and only delegatecalled by it: called directly, it writes its own storage.
contract LedgerImport is LedgerState {
    StakeToken private immutable _stakeToken;

    constructor(StakeToken stakeToken_) {
        _stakeToken = stakeToken_;
    }

    /// `next`: hash of the batch after this one, 0 = the last. `accounts`: address and the four slots of its
    /// Account. `counted`: holder, issuer counted in its `issuers`. `stakes`: address, ED3K.
    /// `claims`: id, `to` | `readyAt` << 160, ED3K; the ids stay.
    function importState(
        bytes32, /* next */
        uint256[5][] calldata accounts,
        uint256[2][] calldata counted,
        uint256[2][] calldata stakes,
        uint256[3][] calldata claims
    ) external {
        // hashed by the ledger, so the values need no checks
        unchecked {
            for (uint256 i; i < accounts.length; ++i) {
                uint256[5] calldata w = accounts[i];
                address who = address(uint160(w[0]));
                Account storage a = _accounts[who];
                assembly ("memory-safe") {
                    for { let k := 0 } lt(k, 4) { k := add(k, 1) } {
                        sstore(add(a.slot, k), calldataload(add(w, mul(add(k, 1), 32))))
                    }
                }
                uint256 balance = uint256(uint128(w[1])) + (w[1] >> 128);
                totalSupply += balance;
                emit Registered(who);
                emit Transfer(address(0), who, balance);
            }
            for (uint256 i; i < counted.length; ++i) {
                _countedIssuer[address(uint160(counted[i][0]))][address(uint160(counted[i][1]))] = true;
            }
            for (uint256 i; i < stakes.length; ++i) {
                _stakeToken.mint(address(uint160(stakes[i][0])), stakes[i][1]);
            }
            for (uint256 i; i < claims.length; ++i) {
                uint256 id = claims[i][0];
                uint256 w = claims[i][1];
                stakeClaims[id] = StakeClaim(address(uint160(w)), uint64(w >> 160), claims[i][2]);
                nextClaimId = id + 1; // in rising order
            }
        }
    }
}
