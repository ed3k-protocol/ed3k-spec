// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../../../LICENSE.
pragma solidity ^0.8.24;

import {Base} from "./Base.sol";
import {CreditLedger} from "ledger/CreditLedger.sol";
import {StakeToken} from "ledger/StakeToken.sol";

contract RefusingMinter {
    fallback() external {
        revert();
    }
}

/// Gas coin for ED3K (credit.md §6.9).
contract GasSaleTest is Base {
    uint256 constant RATE = 1e6; // wei per ED3K
    uint256 constant DAILY = 1e9;
    StakeToken T;
    address relay = address(0xBEEF);

    function setUp() public override {
        super.setUp();
        T = L.stakeToken();
        _ed3k(alice, 1000); // before the sale: the whole way from an upload
    }

    function _set(uint256 rate, uint256 daily) internal {
        vm.prank(address(ops));
        L.setGasSale(rate, daily);
    }

    /// upload → credits → burn → claim
    function _ed3k(address who, uint256 credits) internal {
        fund(who, credits);
        vm.prank(who);
        uint256 id = L.burnForStake(credits * UNIT, who);
        vm.warp(block.timestamp + STAKE_DELAY);
        L.claimStake(id);
        assertEq(T.balanceOf(who), credits * 1e18);
    }

    function _sig(uint256 pk, uint256 value, address to, uint256 min, uint256 fee, uint256 nonce, uint256 deadline)
        internal
        view
        returns (bytes memory)
    {
        bytes32 sh = keccak256(abi.encode(L.GASBUY_TYPEHASH(), vm.addr(pk), value, to, min, fee, nonce, deadline));
        bytes32 d = keccak256(abi.encodePacked("\x19\x01", L.DOMAIN_SEPARATOR(), sh));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, d);
        return abi.encodePacked(r, s, v);
    }

    function _last() internal view returns (address to, uint256 amount) {
        uint256 n = minter.count() - 1;
        return (minter.tos(n), minter.amounts(n));
    }

    function test_offAtDeployment() public {
        assertEq(L.gasRate(), 0);
        assertEq(L.gasSaleDaily(), 0);
        vm.expectRevert(CreditLedger.SaleOff.selector);
        vm.prank(alice);
        L.buyGas(1e18, alice, 0);
    }

    function test_settersAndBounds() public {
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setGasSale(1, 1);
        vm.startPrank(address(ops));
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setGasSale(1e18 + 1, 1);
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setGasSale(1, 1e18 + 1);
        L.setGasSale(1e18, 1e18);
        vm.stopPrank();
    }

    function test_buy() public {
        _set(RATE, DAILY);
        uint256 supply = T.totalSupply();
        vm.prank(alice);
        uint256 coin = L.buyGas(10e18, bob, 10e6);
        assertEq(coin, 10e6);
        (address to, uint256 amount) = _last();
        assertEq(to, bob);
        assertEq(amount, 10e6);
        assertEq(T.balanceOf(alice), 990e18);
        assertEq(T.totalSupply(), supply - 10e18);
        assertEq(L.gasSaleLeft(), DAILY - 10e6);
        assertEq(L.balanceOf(alice), 0); // no credit comes back
    }

    function test_refusals() public {
        _set(RATE, DAILY);
        vm.startPrank(alice);
        vm.expectRevert(CreditLedger.TooLittle.selector);
        L.buyGas(10e18, alice, 10e6 + 1);
        vm.expectRevert(CreditLedger.ZeroAmount.selector);
        L.buyGas(1e11, alice, 0);
        vm.expectRevert(CreditLedger.ZeroAddress.selector);
        L.buyGas(1e18, address(0), 0);
        vm.stopPrank();
        vm.expectRevert(StakeToken.InsufficientBalance.selector);
        vm.prank(bob);
        L.buyGas(1e18, bob, 0);
        vm.expectRevert();
        vm.prank(alice);
        L.buyGas(type(uint256).max, alice, 0);
    }

    function test_dailyLimit() public {
        _set(RATE, 10e6);
        vm.startPrank(alice);
        L.buyGas(6e18, alice, 0);
        vm.expectRevert(CreditLedger.DailyLimit.selector);
        L.buyGas(5e18, alice, 0);
        L.buyGas(4e18, alice, 0);
        assertEq(L.gasSaleLeft(), 0);
        vm.warp(block.timestamp + 1 days);
        L.buyGas(10e18, alice, 0);
        vm.stopPrank();
        // lowered below what is sold: nothing left, no underflow
        _set(RATE, 5e6);
        assertEq(L.gasSaleLeft(), 0);
        vm.warp(block.timestamp + 1 days);
        assertEq(L.gasSaleLeft(), 5e6);
    }

    function test_raisedWithinADayKeepsWhatIsSold() public {
        _set(RATE, 10e6);
        vm.prank(alice);
        L.buyGas(10e18, alice, 0);
        _set(RATE, 4e6);
        _set(RATE, 12e6);
        assertEq(L.gasSaleLeft(), 2e6);
    }

    function test_minterFailureKeepsTheTokens() public {
        _set(RATE, DAILY);
        vm.etch(MINTER_ADDR, address(new RefusingMinter()).code);
        vm.expectRevert(CreditLedger.MintFailed.selector);
        vm.prank(alice);
        L.buyGas(1e18, alice, 0);
        vm.etch(MINTER_ADDR, "");
        vm.expectRevert(CreditLedger.MintFailed.selector);
        vm.prank(alice);
        L.buyGas(1e18, alice, 0);
        assertEq(T.balanceOf(alice), 1000e18);
        assertEq(L.gasSaleLeft(), DAILY);
    }

    /// With any gas limit: burned and minted, or neither.
    function test_noGasLimitLosesTokens() public {
        _set(RATE, DAILY);
        uint256 done;
        for (uint256 g = 30_000; g < 260_000; g += 1_000) {
            uint256 had = T.balanceOf(alice);
            uint256 n = minter.count();
            vm.prank(alice);
            (bool ok,) = address(L).call{gas: g}(abi.encodeCall(L.buyGas, (1e18, alice, 0)));
            assertEq(had - T.balanceOf(alice), ok ? 1e18 : 0);
            assertEq(minter.count() - n, ok ? 1 : 0);
            if (ok) ++done;
        }
        assertGt(done, 0);
        assertLt(done, 230);
    }

    function test_buyFor() public {
        _set(RATE, DAILY);
        bytes memory s = _sig(alicePk, 10e18, alice, 9e6, 1e6, 0, block.timestamp);
        vm.prank(relay);
        assertEq(L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, alice, 9e6, 1e6, block.timestamp), s), 9e6);
        uint256 n = minter.count();
        assertEq(minter.tos(n - 2), alice);
        assertEq(minter.amounts(n - 2), 9e6);
        assertEq(minter.tos(n - 1), relay);
        assertEq(minter.amounts(n - 1), 1e6);
        assertEq(L.nonces(alice), 1);
        vm.expectRevert(CreditLedger.BadSignature.selector); // replay
        vm.prank(relay);
        L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, alice, 9e6, 1e6, block.timestamp), s);
    }

    function test_buyForRefusals() public {
        _set(RATE, DAILY);
        uint256 dl = block.timestamp + 100;
        bytes memory s = _sig(alicePk, 10e18, alice, 9e6, 1e6, 0, dl);
        vm.expectRevert(CreditLedger.BadSignature.selector); // a higher fee
        L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, alice, 9e6, 2e6, dl), s);
        vm.expectRevert(CreditLedger.BadSignature.selector); // another receiver
        L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, bob, 9e6, 1e6, dl), s);
        vm.expectRevert(CreditLedger.BadSignature.selector); // another owner
        L.buyGasFor(CreditLedger.GasBuy(bob, 10e18, alice, 9e6, 1e6, dl), s);
        vm.expectRevert(CreditLedger.BadSignature.selector);
        L.buyGasFor(CreditLedger.GasBuy(address(0), 10e18, alice, 9e6, 1e6, dl), s);
        bytes memory m = _malleate(s);
        vm.expectRevert(CreditLedger.BadSignature.selector);
        L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, alice, 9e6, 1e6, dl), m);
        bytes memory f = _sig(alicePk, 1e18, alice, 0, 1e6 + 1, 0, dl);
        vm.expectRevert(CreditLedger.TooLittle.selector); // fee above the coin
        L.buyGasFor(CreditLedger.GasBuy(alice, 1e18, alice, 0, 1e6 + 1, dl), f);
        vm.warp(dl + 1);
        vm.expectRevert(CreditLedger.BadDeadline.selector);
        L.buyGasFor(CreditLedger.GasBuy(alice, 10e18, alice, 9e6, 1e6, dl), s);
    }

    function test_onlyLedgerBurns() public {
        vm.expectRevert(StakeToken.NotMinter.selector);
        vm.prank(alice);
        T.burn(alice, 1);
    }

    function test_freeCoinOffSaleStillWorks() public {
        _set(RATE, DAILY);
        vm.startPrank(address(ops));
        L.setGasReward(0);
        L.setGasGrant(0, 0, 0);
        vm.stopPrank();
        uint256 n = minter.count();
        fund(bob, 5); // settles, mints credits, no coin
        assertEq(minter.count(), n);
        vm.prank(alice);
        L.buyGas(1e18, alice, 0);
        assertEq(minter.count(), n + 1);
    }

    /// Never more coin than the rate gives, whatever the parts.
    function testFuzz_splittingGainsNothing(uint256 a, uint256 b, uint256 rate) public {
        a = bound(a, 1, 500e18);
        b = bound(b, 1, 500e18);
        rate = bound(rate, 1, 1e12);
        _set(rate, 1e18);
        uint256 left = L.gasSaleLeft();
        vm.startPrank(alice);
        (bool x,) = address(L).call(abi.encodeCall(L.buyGas, (a, alice, 0)));
        (bool y,) = address(L).call(abi.encodeCall(L.buyGas, (b, alice, 0)));
        vm.stopPrank();
        x;
        y;
        assertLe(left - L.gasSaleLeft(), (a + b) * rate / 1e18);
    }
}
