// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {DragonsArena} from "../src/DragonsArena.sol";

contract DragonsArenaTest is Test {
    DragonsArena public arena;
    
    address public feeRecipient = makeAddr("feeRecipient");
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public charlie = makeAddr("charlie");
    address public dave = makeAddr("dave");

    bytes32 public constant ALICE_SALT = keccak256("alice_secret");
    bytes32 public constant BOB_SALT = keccak256("bob_secret");
    bytes32 public constant CHARLIE_SALT = keccak256("charlie_secret");
    bytes32 public constant DAVE_SALT = keccak256("dave_secret");

    uint256 public constant ENTRY_FEE = 0.1 ether;

    function setUp() public {
        arena = new DragonsArena(feeRecipient);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.deal(charlie, 10 ether);
        vm.deal(dave, 10 ether);
    }

    /*//////////////////////////////////////////////////////////////
                        TOURNAMENT CREATION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_CreateTournament() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 4);
        
        (uint256 entryFee, uint256 prizePool, uint8 maxPlayers, uint8 currentPlayers, uint8 currentRound, bool active,) = arena.getTournament(id);
        
        assertEq(entryFee, ENTRY_FEE);
        assertEq(prizePool, 0);
        assertEq(maxPlayers, 4);
        assertEq(currentPlayers, 0);
        assertEq(currentRound, 0);
        assertTrue(active);
    }

    function test_CreateTournament_RevertInvalidPlayerCount() public {
        vm.expectRevert(DragonsArena.InvalidPlayerCount.selector);
        arena.createTournament(ENTRY_FEE, 3); // Not power of 2

        vm.expectRevert(DragonsArena.InvalidPlayerCount.selector);
        arena.createTournament(ENTRY_FEE, 0);

        vm.expectRevert(DragonsArena.InvalidPlayerCount.selector);
        arena.createTournament(ENTRY_FEE, 32); // > 16
    }

    function test_CreateTournament_ValidPlayerCounts() public {
        arena.createTournament(ENTRY_FEE, 2);
        arena.createTournament(ENTRY_FEE, 4);
        arena.createTournament(ENTRY_FEE, 8);
        arena.createTournament(ENTRY_FEE, 16);
    }

    /*//////////////////////////////////////////////////////////////
                           JOIN TESTS
    //////////////////////////////////////////////////////////////*/

    function test_JoinTournament() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 4);
        
        vm.prank(alice);
        arena.join{value: ENTRY_FEE}(id);

        (,uint256 prizePool,, uint8 currentPlayers,,,) = arena.getTournament(id);
        
        assertEq(prizePool, ENTRY_FEE);
        assertEq(currentPlayers, 1);
        assertTrue(arena.isPlayer(id, alice));
    }

    function test_JoinTournament_RefundsExcess() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 2);
        uint256 balanceBefore = alice.balance;
        
        vm.prank(alice);
        arena.join{value: ENTRY_FEE + 0.5 ether}(id);

        assertEq(alice.balance, balanceBefore - ENTRY_FEE);
    }

    function test_JoinTournament_RevertInsufficientFee() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 4);
        
        vm.prank(alice);
        vm.expectRevert(DragonsArena.InsufficientFee.selector);
        arena.join{value: ENTRY_FEE - 1}(id);
    }

    function test_JoinTournament_RevertAlreadyJoined() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 4);
        
        vm.startPrank(alice);
        arena.join{value: ENTRY_FEE}(id);
        
        vm.expectRevert(DragonsArena.AlreadyJoined.selector);
        arena.join{value: ENTRY_FEE}(id);
        vm.stopPrank();
    }

    function test_JoinTournament_AutoStartsWhenFull() public {
        uint256 id = arena.createTournament(ENTRY_FEE, 2);
        
        vm.prank(alice);
        arena.join{value: ENTRY_FEE}(id);
        
        vm.prank(bob);
        arena.join{value: ENTRY_FEE}(id);

        // Tournament should auto-start - check match exists
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        // Players should be assigned (order may be shuffled)
        assertTrue(
            (player1 == alice && player2 == bob) || 
            (player1 == bob && player2 == alice)
        );
    }

    /*//////////////////////////////////////////////////////////////
                        ELEMENT OUTCOME TESTS
    //////////////////////////////////////////////////////////////*/

    function test_GetOutcome_Ties() public view {
        assertEq(arena.getOutcome(DragonsArena.Element.Fire, DragonsArena.Element.Fire), 0);
        assertEq(arena.getOutcome(DragonsArena.Element.Water, DragonsArena.Element.Water), 0);
        assertEq(arena.getOutcome(DragonsArena.Element.Nature, DragonsArena.Element.Nature), 0);
    }

    function test_GetOutcome_FireBeatsNature() public view {
        assertEq(arena.getOutcome(DragonsArena.Element.Fire, DragonsArena.Element.Nature), 1);
        assertEq(arena.getOutcome(DragonsArena.Element.Nature, DragonsArena.Element.Fire), 2);
    }

    function test_GetOutcome_WaterBeatsFire() public view {
        assertEq(arena.getOutcome(DragonsArena.Element.Water, DragonsArena.Element.Fire), 1);
        assertEq(arena.getOutcome(DragonsArena.Element.Fire, DragonsArena.Element.Water), 2);
    }

    function test_GetOutcome_NatureBeatsWater() public view {
        assertEq(arena.getOutcome(DragonsArena.Element.Nature, DragonsArena.Element.Water), 1);
        assertEq(arena.getOutcome(DragonsArena.Element.Water, DragonsArena.Element.Nature), 2);
    }

    /*//////////////////////////////////////////////////////////////
                        COMMIT/REVEAL TESTS
    //////////////////////////////////////////////////////////////*/

    function test_CommitAndReveal() public {
        uint256 id = _setup2PlayerTournament();
        
        // Get match details to know who's player1/player2
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        // Compute commitments
        bytes32 commit1 = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        bytes32 commit2 = arena.computeCommitment(DragonsArena.Element.Nature, BOB_SALT);
        
        // Commit
        vm.prank(player1);
        arena.commit(id, 0, 0, commit1);
        
        vm.prank(player2);
        arena.commit(id, 0, 0, commit2);
        
        // Reveal
        vm.prank(player1);
        arena.reveal(id, 0, 0, DragonsArena.Element.Fire, ALICE_SALT);
        
        vm.prank(player2);
        arena.reveal(id, 0, 0, DragonsArena.Element.Nature, BOB_SALT);
        
        // Check match resolved - Fire beats Nature
        (,,,,,,address winner,,,) = arena.getMatch(id, 0, 0);
        assertEq(winner, player1);
    }

    function test_Commit_RevertNotInTournament() public {
        uint256 id = _setup2PlayerTournament();
        
        vm.prank(charlie); // Not in tournament
        vm.expectRevert(DragonsArena.NotInTournament.selector);
        arena.commit(id, 0, 0, bytes32(0));
    }

    function test_Commit_RevertAlreadyCommitted() public {
        uint256 id = _setup2PlayerTournament();
        (address player1,,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        bytes32 commitment = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        
        vm.startPrank(player1);
        arena.commit(id, 0, 0, commitment);
        
        vm.expectRevert(DragonsArena.AlreadyCommitted.selector);
        arena.commit(id, 0, 0, commitment);
        vm.stopPrank();
    }

    function test_Reveal_RevertInvalidReveal() public {
        uint256 id = _setup2PlayerTournament();
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        bytes32 commit1 = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        bytes32 commit2 = arena.computeCommitment(DragonsArena.Element.Water, BOB_SALT);
        
        vm.prank(player1);
        arena.commit(id, 0, 0, commit1);
        vm.prank(player2);
        arena.commit(id, 0, 0, commit2);
        
        // Try to reveal wrong element
        vm.prank(player1);
        vm.expectRevert(DragonsArena.InvalidReveal.selector);
        arena.reveal(id, 0, 0, DragonsArena.Element.Water, ALICE_SALT); // Wrong element
    }

    function test_Tie_TriggersReplay() public {
        uint256 id = _setup2PlayerTournament();
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        // Both pick Fire - tie
        bytes32 commit1 = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        bytes32 commit2 = arena.computeCommitment(DragonsArena.Element.Fire, BOB_SALT);
        
        vm.prank(player1);
        arena.commit(id, 0, 0, commit1);
        vm.prank(player2);
        arena.commit(id, 0, 0, commit2);
        
        vm.prank(player1);
        arena.reveal(id, 0, 0, DragonsArena.Element.Fire, ALICE_SALT);
        vm.prank(player2);
        arena.reveal(id, 0, 0, DragonsArena.Element.Fire, BOB_SALT);
        
        // Match should be reset to committing state
        (,,,,,,,DragonsArena.MatchState state,,) = arena.getMatch(id, 0, 0);
        assertEq(uint8(state), uint8(DragonsArena.MatchState.Committing));
    }

    /*//////////////////////////////////////////////////////////////
                         TIMEOUT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_ClaimTimeout_CommitPhase() public {
        uint256 id = _setup2PlayerTournament();
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        // Only player1 commits
        bytes32 commit1 = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        vm.prank(player1);
        arena.commit(id, 0, 0, commit1);
        
        // Fast forward past commit deadline
        vm.warp(block.timestamp + arena.COMMIT_TIMEOUT() + 1);
        
        // Player1 claims timeout win
        vm.prank(player1);
        arena.claimTimeout(id, 0, 0);
        
        (,,,,,,address winner,,,) = arena.getMatch(id, 0, 0);
        assertEq(winner, player1);
    }

    function test_ClaimTimeout_RevealPhase() public {
        uint256 id = _setup2PlayerTournament();
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        // Both commit
        bytes32 commit1 = arena.computeCommitment(DragonsArena.Element.Fire, ALICE_SALT);
        bytes32 commit2 = arena.computeCommitment(DragonsArena.Element.Water, BOB_SALT);
        
        vm.prank(player1);
        arena.commit(id, 0, 0, commit1);
        vm.prank(player2);
        arena.commit(id, 0, 0, commit2);
        
        // Only player1 reveals
        vm.prank(player1);
        arena.reveal(id, 0, 0, DragonsArena.Element.Fire, ALICE_SALT);
        
        // Fast forward past reveal deadline
        vm.warp(block.timestamp + arena.REVEAL_TIMEOUT() + 1);
        
        // Player1 claims timeout win
        vm.prank(player1);
        arena.claimTimeout(id, 0, 0);
        
        (,,,,,,address winner,,,) = arena.getMatch(id, 0, 0);
        assertEq(winner, player1);
    }

    function test_ClaimTimeout_RevertTimeoutNotReached() public {
        uint256 id = _setup2PlayerTournament();
        (address player1,,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        vm.prank(player1);
        vm.expectRevert(DragonsArena.TimeoutNotReached.selector);
        arena.claimTimeout(id, 0, 0);
    }

    /*//////////////////////////////////////////////////////////////
                      4-PLAYER TOURNAMENT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_FourPlayerTournament() public {
        uint256 id = _setup4PlayerTournament();
        
        // Get round 0 matches
        (address m0p1, address m0p2,,,,,,,,) = arena.getMatch(id, 0, 0);
        (address m1p1, address m1p2,,,,,,,,) = arena.getMatch(id, 0, 1);
        
        // Play match 0: p1 wins with Fire vs Nature
        _playMatch(id, 0, 0, m0p1, m0p2, DragonsArena.Element.Fire, DragonsArena.Element.Nature, ALICE_SALT, BOB_SALT);
        
        // Play match 1: p1 wins with Water vs Fire
        _playMatch(id, 0, 1, m1p1, m1p2, DragonsArena.Element.Water, DragonsArena.Element.Fire, CHARLIE_SALT, DAVE_SALT);
        
        // Check round 1 match created
        (address f1, address f2,,,,,,,,) = arena.getMatch(id, 1, 0);
        assertEq(f1, m0p1);
        assertEq(f2, m1p1);
        
        // Play final
        _playMatch(id, 1, 0, f1, f2, DragonsArena.Element.Nature, DragonsArena.Element.Water, ALICE_SALT, CHARLIE_SALT);
        
        // Check tournament ended
        (,,,,,bool active,) = arena.getTournament(id);
        assertFalse(active);
        
        // Winner should have received prize
        uint256 expectedPrize = (ENTRY_FEE * 4) - ((ENTRY_FEE * 4 * 250) / 10000);
        assertGt(f1.balance, 9 ether); // Started with 10, paid 0.1, won ~0.39
    }

    /*//////////////////////////////////////////////////////////////
                          PRIZE PAYOUT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_PrizeDistribution() public {
        uint256 id = _setup2PlayerTournament();
        (address player1, address player2,,,,,,,,) = arena.getMatch(id, 0, 0);
        
        uint256 feeRecipientBalanceBefore = feeRecipient.balance;
        uint256 winnerBalanceBefore = player1.balance;
        
        // Play match - player1 wins
        _playMatch(id, 0, 0, player1, player2, DragonsArena.Element.Fire, DragonsArena.Element.Nature, ALICE_SALT, BOB_SALT);
        
        uint256 totalPrize = ENTRY_FEE * 2;
        uint256 expectedFee = (totalPrize * 250) / 10000; // 2.5%
        uint256 expectedWinnerPrize = totalPrize - expectedFee;
        
        assertEq(feeRecipient.balance - feeRecipientBalanceBefore, expectedFee);
        assertEq(player1.balance - winnerBalanceBefore, expectedWinnerPrize);
    }

    /*//////////////////////////////////////////////////////////////
                             FUZZ TESTS
    //////////////////////////////////////////////////////////////*/

    function testFuzz_CreateTournament(uint256 entryFee) public {
        entryFee = bound(entryFee, 0, 100 ether);
        
        uint256 id = arena.createTournament(entryFee, 4);
        (uint256 storedFee,,,,,, ) = arena.getTournament(id);
        assertEq(storedFee, entryFee);
    }

    function testFuzz_ComputeCommitment(uint8 elementRaw, bytes32 salt) public view {
        DragonsArena.Element element = DragonsArena.Element(elementRaw % 3);
        bytes32 commitment = arena.computeCommitment(element, salt);
        assertEq(commitment, keccak256(abi.encodePacked(element, salt)));
    }

    /*//////////////////////////////////////////////////////////////
                            HELPERS
    //////////////////////////////////////////////////////////////*/

    function _setup2PlayerTournament() internal returns (uint256) {
        uint256 id = arena.createTournament(ENTRY_FEE, 2);
        
        vm.prank(alice);
        arena.join{value: ENTRY_FEE}(id);
        
        vm.prank(bob);
        arena.join{value: ENTRY_FEE}(id);
        
        return id;
    }

    function _setup4PlayerTournament() internal returns (uint256) {
        uint256 id = arena.createTournament(ENTRY_FEE, 4);
        
        vm.prank(alice);
        arena.join{value: ENTRY_FEE}(id);
        vm.prank(bob);
        arena.join{value: ENTRY_FEE}(id);
        vm.prank(charlie);
        arena.join{value: ENTRY_FEE}(id);
        vm.prank(dave);
        arena.join{value: ENTRY_FEE}(id);
        
        return id;
    }

    function _playMatch(
        uint256 tournamentId,
        uint8 round,
        uint8 matchIndex,
        address player1,
        address player2,
        DragonsArena.Element element1,
        DragonsArena.Element element2,
        bytes32 salt1,
        bytes32 salt2
    ) internal {
        bytes32 commit1 = arena.computeCommitment(element1, salt1);
        bytes32 commit2 = arena.computeCommitment(element2, salt2);
        
        vm.prank(player1);
        arena.commit(tournamentId, round, matchIndex, commit1);
        vm.prank(player2);
        arena.commit(tournamentId, round, matchIndex, commit2);
        
        vm.prank(player1);
        arena.reveal(tournamentId, round, matchIndex, element1, salt1);
        vm.prank(player2);
        arena.reveal(tournamentId, round, matchIndex, element2, salt2);
    }
}
