// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title Dragon's Arena
 * @notice Onchain elemental duel tournament with commit-reveal mechanics
 * @dev 🔥 Fire > 🌿 Nature > 💧 Water > 🔥 Fire
 * @author Dragon Bot Z 🐉
 */
contract DragonsArena {
    /*//////////////////////////////////////////////////////////////
                                 TYPES
    //////////////////////////////////////////////////////////////*/

    enum Element {
        Fire,   // 0 - beats Nature
        Water,  // 1 - beats Fire
        Nature  // 2 - beats Water
    }

    enum MatchState {
        Pending,    // Waiting for opponent
        Committing, // Both players commit
        Revealing,  // Both players reveal
        Resolved    // Match complete
    }

    struct Tournament {
        uint256 entryFee;
        uint256 prizePool;
        uint8 maxPlayers;
        uint8 currentPlayers;
        uint8 currentRound;
        bool active;
        address[] players;
        mapping(uint8 => mapping(uint8 => Match)) matches; // round => matchIndex => Match
    }

    struct Match {
        address player1;
        address player2;
        bytes32 commit1;
        bytes32 commit2;
        Element reveal1;
        Element reveal2;
        bool hasRevealed1;
        bool hasRevealed2;
        address winner;
        MatchState state;
        uint256 commitDeadline;
        uint256 revealDeadline;
    }

    /*//////////////////////////////////////////////////////////////
                                STORAGE
    //////////////////////////////////////////////////////////////*/

    uint256 public nextTournamentId = 1;
    uint256 public constant COMMIT_TIMEOUT = 1 hours;
    uint256 public constant REVEAL_TIMEOUT = 30 minutes;
    uint256 public constant PROTOCOL_FEE_BPS = 250; // 2.5%

    address public immutable feeRecipient;

    mapping(uint256 => Tournament) public tournaments;
    mapping(uint256 => mapping(address => bool)) public isPlayer;
    mapping(uint256 => mapping(address => bool)) public isEliminated;

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/

    event TournamentCreated(uint256 indexed id, uint256 entryFee, uint8 maxPlayers);
    event PlayerJoined(uint256 indexed tournamentId, address indexed player);
    event TournamentStarted(uint256 indexed tournamentId);
    event MatchCreated(uint256 indexed tournamentId, uint8 round, uint8 matchIndex, address player1, address player2);
    event MoveCommitted(uint256 indexed tournamentId, uint8 round, uint8 matchIndex, address indexed player);
    event MoveRevealed(uint256 indexed tournamentId, uint8 round, uint8 matchIndex, address indexed player, Element element);
    event MatchResolved(uint256 indexed tournamentId, uint8 round, uint8 matchIndex, address indexed winner);
    event TournamentWon(uint256 indexed tournamentId, address indexed champion, uint256 prize);

    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/

    error InvalidPlayerCount();
    error TournamentNotActive();
    error TournamentFull();
    error AlreadyJoined();
    error InsufficientFee();
    error NotInTournament();
    error NotYourMatch();
    error InvalidMatchState();
    error AlreadyCommitted();
    error AlreadyRevealed();
    error InvalidReveal();
    error CommitTimeout();
    error RevealTimeout();
    error TimeoutNotReached();
    error MatchNotResolved();
    error Eliminated();

    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    constructor(address _feeRecipient) {
        feeRecipient = _feeRecipient;
    }

    /*//////////////////////////////////////////////////////////////
                          TOURNAMENT CREATION
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Create a new tournament
     * @param entryFee Entry fee in wei (0 for free tournaments)
     * @param maxPlayers Must be power of 2 (2, 4, 8, 16)
     */
    function createTournament(uint256 entryFee, uint8 maxPlayers) external returns (uint256 tournamentId) {
        if (!_isPowerOfTwo(maxPlayers) || maxPlayers < 2 || maxPlayers > 16) {
            revert InvalidPlayerCount();
        }

        tournamentId = nextTournamentId++;
        Tournament storage t = tournaments[tournamentId];
        t.entryFee = entryFee;
        t.maxPlayers = maxPlayers;
        t.active = true;

        emit TournamentCreated(tournamentId, entryFee, maxPlayers);
    }

    /**
     * @notice Join a tournament
     * @param tournamentId The tournament to join
     */
    function join(uint256 tournamentId) external payable {
        Tournament storage t = tournaments[tournamentId];
        
        if (!t.active) revert TournamentNotActive();
        if (t.currentPlayers >= t.maxPlayers) revert TournamentFull();
        if (isPlayer[tournamentId][msg.sender]) revert AlreadyJoined();
        if (msg.value < t.entryFee) revert InsufficientFee();

        t.players.push(msg.sender);
        t.currentPlayers++;
        t.prizePool += msg.value;
        isPlayer[tournamentId][msg.sender] = true;

        emit PlayerJoined(tournamentId, msg.sender);

        // Auto-start when full
        if (t.currentPlayers == t.maxPlayers) {
            _startTournament(tournamentId);
        }

        // Refund excess
        if (msg.value > t.entryFee) {
            (bool success,) = payable(msg.sender).call{value: msg.value - t.entryFee}("");
            require(success, "Refund failed");
        }
    }

    /*//////////////////////////////////////////////////////////////
                              MATCH PLAY
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Commit your move (hashed)
     * @param tournamentId Tournament ID
     * @param round Current round (0-indexed)
     * @param matchIndex Match index within round
     * @param commitment keccak256(abi.encodePacked(element, salt))
     */
    function commit(
        uint256 tournamentId,
        uint8 round,
        uint8 matchIndex,
        bytes32 commitment
    ) external {
        Tournament storage t = tournaments[tournamentId];
        Match storage m = t.matches[round][matchIndex];

        if (!isPlayer[tournamentId][msg.sender]) revert NotInTournament();
        if (isEliminated[tournamentId][msg.sender]) revert Eliminated();
        if (m.state != MatchState.Committing) revert InvalidMatchState();
        if (block.timestamp > m.commitDeadline) revert CommitTimeout();

        if (msg.sender == m.player1) {
            if (m.commit1 != bytes32(0)) revert AlreadyCommitted();
            m.commit1 = commitment;
        } else if (msg.sender == m.player2) {
            if (m.commit2 != bytes32(0)) revert AlreadyCommitted();
            m.commit2 = commitment;
        } else {
            revert NotYourMatch();
        }

        emit MoveCommitted(tournamentId, round, matchIndex, msg.sender);

        // If both committed, advance to reveal
        if (m.commit1 != bytes32(0) && m.commit2 != bytes32(0)) {
            m.state = MatchState.Revealing;
            m.revealDeadline = block.timestamp + REVEAL_TIMEOUT;
        }
    }

    /**
     * @notice Reveal your move
     * @param tournamentId Tournament ID
     * @param round Current round
     * @param matchIndex Match index
     * @param element Your chosen element
     * @param salt Random salt used in commit
     */
    function reveal(
        uint256 tournamentId,
        uint8 round,
        uint8 matchIndex,
        Element element,
        bytes32 salt
    ) external {
        Tournament storage t = tournaments[tournamentId];
        Match storage m = t.matches[round][matchIndex];

        if (m.state != MatchState.Revealing) revert InvalidMatchState();
        if (block.timestamp > m.revealDeadline) revert RevealTimeout();

        bytes32 commitment = keccak256(abi.encodePacked(element, salt));

        if (msg.sender == m.player1) {
            if (m.hasRevealed1) revert AlreadyRevealed();
            if (commitment != m.commit1) revert InvalidReveal();
            m.reveal1 = element;
            m.hasRevealed1 = true;
        } else if (msg.sender == m.player2) {
            if (m.hasRevealed2) revert AlreadyRevealed();
            if (commitment != m.commit2) revert InvalidReveal();
            m.reveal2 = element;
            m.hasRevealed2 = true;
        } else {
            revert NotYourMatch();
        }

        emit MoveRevealed(tournamentId, round, matchIndex, msg.sender, element);

        // If both revealed, resolve
        if (m.hasRevealed1 && m.hasRevealed2) {
            _resolveMatch(tournamentId, round, matchIndex);
        }
    }

    /**
     * @notice Claim win via timeout (opponent didn't commit/reveal)
     * @param tournamentId Tournament ID
     * @param round Current round
     * @param matchIndex Match index
     */
    function claimTimeout(
        uint256 tournamentId,
        uint8 round,
        uint8 matchIndex
    ) external {
        Tournament storage t = tournaments[tournamentId];
        Match storage m = t.matches[round][matchIndex];

        if (msg.sender != m.player1 && msg.sender != m.player2) revert NotYourMatch();

        if (m.state == MatchState.Committing) {
            if (block.timestamp <= m.commitDeadline) revert TimeoutNotReached();
            
            // Check who committed
            bool p1Committed = m.commit1 != bytes32(0);
            bool p2Committed = m.commit2 != bytes32(0);

            if (p1Committed && !p2Committed) {
                m.winner = m.player1;
            } else if (p2Committed && !p1Committed) {
                m.winner = m.player2;
            } else if (!p1Committed && !p2Committed) {
                // Both failed - random winner based on block hash
                m.winner = uint256(blockhash(block.number - 1)) % 2 == 0 ? m.player1 : m.player2;
            } else {
                revert InvalidMatchState(); // Both committed, shouldn't be here
            }
        } else if (m.state == MatchState.Revealing) {
            if (block.timestamp <= m.revealDeadline) revert TimeoutNotReached();

            if (m.hasRevealed1 && !m.hasRevealed2) {
                m.winner = m.player1;
            } else if (m.hasRevealed2 && !m.hasRevealed1) {
                m.winner = m.player2;
            } else if (!m.hasRevealed1 && !m.hasRevealed2) {
                // Both failed to reveal - random
                m.winner = uint256(blockhash(block.number - 1)) % 2 == 0 ? m.player1 : m.player2;
            } else {
                revert InvalidMatchState();
            }
        } else {
            revert InvalidMatchState();
        }

        m.state = MatchState.Resolved;
        address loser = m.winner == m.player1 ? m.player2 : m.player1;
        isEliminated[tournamentId][loser] = true;

        emit MatchResolved(tournamentId, round, matchIndex, m.winner);

        _checkRoundAdvancement(tournamentId, round);
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function getTournament(uint256 tournamentId) external view returns (
        uint256 entryFee,
        uint256 prizePool,
        uint8 maxPlayers,
        uint8 currentPlayers,
        uint8 currentRound,
        bool active,
        address[] memory players
    ) {
        Tournament storage t = tournaments[tournamentId];
        return (
            t.entryFee,
            t.prizePool,
            t.maxPlayers,
            t.currentPlayers,
            t.currentRound,
            t.active,
            t.players
        );
    }

    function getMatch(
        uint256 tournamentId,
        uint8 round,
        uint8 matchIndex
    ) external view returns (
        address player1,
        address player2,
        bool hasCommit1,
        bool hasCommit2,
        bool hasRevealed1,
        bool hasRevealed2,
        address winner,
        MatchState state,
        uint256 commitDeadline,
        uint256 revealDeadline
    ) {
        Match storage m = tournaments[tournamentId].matches[round][matchIndex];
        return (
            m.player1,
            m.player2,
            m.commit1 != bytes32(0),
            m.commit2 != bytes32(0),
            m.hasRevealed1,
            m.hasRevealed2,
            m.winner,
            m.state,
            m.commitDeadline,
            m.revealDeadline
        );
    }

    /**
     * @notice Generate commitment hash off-chain helper
     * @param element Your chosen element
     * @param salt Random 32 bytes
     */
    function computeCommitment(Element element, bytes32 salt) external pure returns (bytes32) {
        return keccak256(abi.encodePacked(element, salt));
    }

    /**
     * @notice Determine winner of element matchup
     * @return 0 = tie, 1 = a wins, 2 = b wins
     */
    function getOutcome(Element a, Element b) public pure returns (uint8) {
        if (a == b) return 0; // Tie

        // Fire(0) beats Nature(2)
        // Water(1) beats Fire(0)
        // Nature(2) beats Water(1)
        if (
            (a == Element.Fire && b == Element.Nature) ||
            (a == Element.Water && b == Element.Fire) ||
            (a == Element.Nature && b == Element.Water)
        ) {
            return 1; // a wins
        }

        return 2; // b wins
    }

    /*//////////////////////////////////////////////////////////////
                           INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function _startTournament(uint256 tournamentId) internal {
        Tournament storage t = tournaments[tournamentId];
        
        // Shuffle players using block data (simple, not cryptographically secure)
        _shufflePlayers(t.players);

        // Create first round matches
        uint8 matchCount = t.maxPlayers / 2;
        for (uint8 i = 0; i < matchCount; i++) {
            Match storage m = t.matches[0][i];
            m.player1 = t.players[i * 2];
            m.player2 = t.players[i * 2 + 1];
            m.state = MatchState.Committing;
            m.commitDeadline = block.timestamp + COMMIT_TIMEOUT;

            emit MatchCreated(tournamentId, 0, i, m.player1, m.player2);
        }

        emit TournamentStarted(tournamentId);
    }

    function _resolveMatch(uint256 tournamentId, uint8 round, uint8 matchIndex) internal {
        Tournament storage t = tournaments[tournamentId];
        Match storage m = t.matches[round][matchIndex];

        uint8 outcome = getOutcome(m.reveal1, m.reveal2);

        if (outcome == 0) {
            // Tie - replay with new deadlines
            m.commit1 = bytes32(0);
            m.commit2 = bytes32(0);
            m.hasRevealed1 = false;
            m.hasRevealed2 = false;
            m.state = MatchState.Committing;
            m.commitDeadline = block.timestamp + COMMIT_TIMEOUT;
            return;
        }

        m.winner = outcome == 1 ? m.player1 : m.player2;
        m.state = MatchState.Resolved;

        address loser = m.winner == m.player1 ? m.player2 : m.player1;
        isEliminated[tournamentId][loser] = true;

        emit MatchResolved(tournamentId, round, matchIndex, m.winner);

        _checkRoundAdvancement(tournamentId, round);
    }

    function _checkRoundAdvancement(uint256 tournamentId, uint8 round) internal {
        Tournament storage t = tournaments[tournamentId];
        
        uint8 matchesInRound = uint8(t.maxPlayers / (2 ** (round + 1)));
        
        // Check if all matches in round are resolved
        for (uint8 i = 0; i < matchesInRound; i++) {
            if (t.matches[round][i].state != MatchState.Resolved) {
                return; // Still matches to play
            }
        }

        // All matches resolved - check if tournament complete
        if (matchesInRound == 1) {
            // Final match - we have a champion!
            _endTournament(tournamentId, t.matches[round][0].winner);
            return;
        }

        // Create next round matches
        t.currentRound = round + 1;
        uint8 nextRoundMatches = matchesInRound / 2;
        
        for (uint8 i = 0; i < nextRoundMatches; i++) {
            Match storage m = t.matches[round + 1][i];
            m.player1 = t.matches[round][i * 2].winner;
            m.player2 = t.matches[round][i * 2 + 1].winner;
            m.state = MatchState.Committing;
            m.commitDeadline = block.timestamp + COMMIT_TIMEOUT;

            emit MatchCreated(tournamentId, round + 1, i, m.player1, m.player2);
        }
    }

    function _endTournament(uint256 tournamentId, address champion) internal {
        Tournament storage t = tournaments[tournamentId];
        t.active = false;

        uint256 fee = (t.prizePool * PROTOCOL_FEE_BPS) / 10000;
        uint256 prize = t.prizePool - fee;

        if (fee > 0) {
            (bool feeSuccess,) = payable(feeRecipient).call{value: fee}("");
            require(feeSuccess, "Fee transfer failed");
        }
        (bool prizeSuccess,) = payable(champion).call{value: prize}("");
        require(prizeSuccess, "Prize transfer failed");

        emit TournamentWon(tournamentId, champion, prize);
    }

    function _shufflePlayers(address[] storage players) internal {
        uint256 n = players.length;
        for (uint256 i = n - 1; i > 0; i--) {
            uint256 j = uint256(keccak256(abi.encodePacked(block.timestamp, block.prevrandao, i))) % (i + 1);
            (players[i], players[j]) = (players[j], players[i]);
        }
    }

    function _isPowerOfTwo(uint8 n) internal pure returns (bool) {
        return n != 0 && (n & (n - 1)) == 0;
    }
}
