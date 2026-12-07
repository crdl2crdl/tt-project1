# Cocotb tests for Race Conditional (tt_um_race_conditional)

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

SEG = {
    0: 0x3F, 1: 0x06, 2: 0x5B, 3: 0x4F, 4: 0x66,
    5: 0x6D, 6: 0x7D, 7: 0x07, 8: 0x7F, 9: 0x6F,
}
SEG_C = 0x39
SEG_E = 0x79
SEG_DASH = 0x40
BARS = {0x08: 1, 0x48: 2, 0x49: 3}  # odds: 1 = 25%, 2 = 50%, 3 = 75%
DOT = 0x80

BLINK_PERIOD = 1024  # 2^TICK_BITS
DEBOUNCE = 64        # 2^DB_BITS


class Game:
    def __init__(self, dut, players=2, entity=False, show_odds=False):
        self.dut = dut
        self.cfg = ((players - 2) << 2) | (int(entity) << 4) | (int(show_odds) << 5)

    def set_sw(self, ask=0, confirm=0, score_view=0, pause=0):
        self.dut.ui_in.value = (self.cfg | ask | (confirm << 1)
                                | (score_view << 6) | (pause << 7))

    def display(self):
        return int(self.dut.uo_out.value)

    async def reset(self):
        self.dut.ena.value = 1
        self.dut.uio_in.value = 0
        self.set_sw()
        self.dut.rst_n.value = 0
        await ClockCycles(self.dut.clk, 10)
        self.dut.rst_n.value = 1

    async def wait_for(self, value, timeout=5000):
        for _ in range(timeout):
            if self.display() == value:
                return
            await ClockCycles(self.dut.clk, 1)
        raise AssertionError(f"timeout waiting for display {value:#04x}, "
                             f"got {self.display():#04x}")

    async def watch(self, cycles):
        """Collect every value the display shows over some clock cycles."""
        seen = set()
        for _ in range(cycles):
            await ClockCycles(self.dut.clk, 1)
            seen.add(self.display())
        return seen

    async def play_round(self, asks):
        """Each player in turn sets ASK, confirms, then clears both switches."""
        for p, a in enumerate(asks):
            await self.wait_for(SEG[p + 1])
            self.set_sw(ask=a)
            await ClockCycles(self.dut.clk, 3)
            self.set_sw(ask=a, confirm=1)
            await ClockCycles(self.dut.clk, 5)
            assert self.display() == SEG_DASH, "should ask for switches to be cleared"
            self.set_sw()
        await ClockCycles(self.dut.clk, DEBOUNCE + 10)
        return await self.watch(BLINK_PERIOD + 10)

    async def read_scores(self, players):
        """Use the score view to read every player's score."""
        self.set_sw(score_view=1)
        values = []
        for _ in range(BLINK_PERIOD * (2 * players + 2)):
            await ClockCycles(self.dut.clk, 1)
            v = self.display()
            if not values or values[-1] != v:
                values.append(v)
        self.set_sw()
        await ClockCycles(self.dut.clk, 5)
        digit = {seg: n for n, seg in SEG.items()}
        scores = {}
        for a, b in zip(values, values[1:]):
            if not (a & DOT) and (b & DOT):
                scores[digit[a]] = digit[b & 0x7F]
        return [scores[p] for p in range(1, players + 1)]

    async def next_round(self):
        self.set_sw(confirm=1)
        await ClockCycles(self.dut.clk, 5)
        self.set_sw()


async def start(dut, **kw):
    cocotb.start_soon(Clock(dut.clk, 1, "ms").start())
    g = Game(dut, **kw)
    await g.reset()
    return g


@cocotb.test()
async def test_basic_rounds(dut):
    g = await start(dut, players=2, entity=False)
    assert g.display() == SEG_DASH

    # Player 1 asks alone -> player 1 wins, score 1 flashes
    seen = await g.play_round([1, 0])
    assert seen == {SEG[1], DOT | SEG[1]}, seen
    await g.next_round()

    # Both ask -> collision
    seen = await g.play_round([1, 1])
    assert seen == {SEG_C}, seen
    await g.next_round()

    # Nobody asks -> 0
    seen = await g.play_round([0, 0])
    assert seen == {SEG[0]}, seen
    await g.next_round()

    # Player 2 wins twice
    seen = await g.play_round([0, 1])
    assert seen == {SEG[2], DOT | SEG[1]}, seen
    await g.next_round()
    seen = await g.play_round([0, 1])
    assert seen == {SEG[2], DOT | SEG[2]}, seen

    # Score view: P1 has 1, P2 has 2
    g.set_sw(score_view=1)
    seen = await g.watch(BLINK_PERIOD * 5)
    assert seen == {SEG[1], DOT | SEG[1], SEG[2], DOT | SEG[2]}, seen

    # Leaving score view returns to the result screen
    g.set_sw()
    seen = await g.watch(BLINK_PERIOD + 10)
    assert seen == {SEG[2], DOT | SEG[2]}, seen


@cocotb.test()
async def test_five_players(dut):
    g = await start(dut, players=5, entity=False)
    seen = await g.play_round([0, 0, 0, 0, 1])
    assert seen == {SEG[5], DOT | SEG[1]}, seen
    await g.next_round()
    seen = await g.play_round([0, 1, 0, 1, 0])
    assert seen == {SEG_C}, seen


@cocotb.test()
async def test_entity_passers_score(dut):
    """P1 always asks, P2 always passes. Entity blocks P1 and rewards P2,
    the lone passer, with 1 point: E alternates with P2's number. When the
    entity stays quiet, P1 scores the odds level (1/2/3 points)."""
    g = await start(dut, players=2, entity=True, show_odds=True)
    expected = [0, 0]
    levels = set()
    for r in range(12):
        if max(expected) >= 6:
            break  # +3 more could end the game
        await g.wait_for(SEG[1])
        bars = await g.watch(BLINK_PERIOD + 10) - {SEG[1]}
        level = BARS[next(iter(bars))]
        seen = await g.play_round([1, 0])
        if SEG_E in seen:
            assert seen == {SEG_E, SEG[2]}, seen
            expected[1] += 1
        else:
            expected[0] += level
            levels.add(level)
            assert seen == {SEG[1], DOT | SEG[expected[0]]}, seen
        assert await g.read_scores(2) == expected
        await g.next_round()
        await ClockCycles(dut.clk, 17 * r + 3)  # vary human timing
    dut._log.info(f"scores: {expected}, asker won at levels {levels}")
    assert expected[0] > 0 and expected[1] > 0


@cocotb.test()
async def test_entity_beats_collision(dut):
    """Both ask: result is E when the entity asks (not C), and nobody scores."""
    g = await start(dut, players=2, entity=True)
    results = set()
    for r in range(10):
        seen = await g.play_round([1, 1])
        assert seen in ({SEG_C}, {SEG_E}), seen
        results.add(SEG_E if seen == {SEG_E} else SEG_C)
        await g.next_round()
        await ClockCycles(dut.clk, 13 * r + 5)
    assert results == {SEG_C, SEG_E}
    assert await g.read_scores(2) == [0, 0]


@cocotb.test()
async def test_game_over(dut):
    g = await start(dut, players=2, entity=False)
    for _ in range(8):
        await g.play_round([1, 0])
        await g.next_round()
    seen = await g.play_round([1, 0])
    seen = await g.watch(BLINK_PERIOD * 3)
    assert seen == {DOT | SEG[1], 0x00}, seen  # champion 1 shown, player 2 blank
    await g.next_round()                       # confirm does nothing now
    seen = await g.watch(BLINK_PERIOD * 3)
    assert seen == {DOT | SEG[1], 0x00}, seen


@cocotb.test()
async def test_target_by_players(dut):
    """Fewer lone bids with more players, so a lower target: 3 players win
    at 6, and 5 players win at 3."""
    cocotb.start_soon(Clock(dut.clk, 1, "ms").start())
    for players, target in ((3, 6), (5, 3)):
        g = Game(dut, players=players, entity=False)
        await g.reset()
        asks = [0] * players
        asks[-1] = 1  # the last player always asks alone
        for i in range(target - 1):
            seen = await g.play_round(asks)
            assert seen == {SEG[players], DOT | SEG[i + 1]}, seen
            await g.next_round()
        await g.play_round(asks)  # reaches the target
        seen = await g.watch(BLINK_PERIOD * (players + 1))
        assert seen == {DOT | SEG[players], 0x00}, seen  # game over, single champion
        assert await g.read_scores(players) == [0] * (players - 1) + [target]


@cocotb.test()
async def test_score_stops_at_9(dut):
    """Bigger wins never push a score past 9: play until the game ends, then
    every score is at most 9 and exactly one player has 9."""
    g = await start(dut, players=2, entity=True)
    for r in range(60):
        seen = await g.play_round([1, 0])
        if 0x00 in seen:
            break  # game over: champion alternates with a blank
        await g.next_round()
        await ClockCycles(dut.clk, 23 * r + 9)
    else:
        raise AssertionError("game never ended")
    scores = await g.read_scores(2)
    dut._log.info(f"final scores: {scores}")
    assert max(scores) == 9 and scores.count(9) == 1, scores


@cocotb.test()
async def test_passers_collide(dut):
    """Everyone always passes: when the entity asks, the passers collide and
    nobody scores (plain E, no player number)."""
    g = await start(dut, players=3, entity=True)
    results = set()
    for r in range(10):
        seen = await g.play_round([0, 0, 0])
        assert seen in ({SEG[0]}, {SEG_E}), seen
        results.add(SEG_E if seen == {SEG_E} else SEG[0])
        await g.next_round()
        await ClockCycles(dut.clk, 11 * r + 7)
    assert SEG_E in results
    assert await g.read_scores(3) == [0, 0, 0]


@cocotb.test()
async def test_lone_passer(dut):
    """3 players, only P3 passes: an entity ask gives P3 the point; otherwise
    P1 and P2 collide."""
    g = await start(dut, players=3, entity=True)
    expected = [0, 0, 0]
    for r in range(8):
        if expected[2] >= 5:
            break  # 3 players win at 6
        seen = await g.play_round([1, 1, 0])
        if SEG_E in seen:
            assert seen == {SEG_E, SEG[3]}, seen
            expected[2] += 1
        else:
            assert seen == {SEG_C}, seen
        await g.next_round()
        await ClockCycles(dut.clk, 19 * r + 5)
    assert expected[2] > 0
    assert await g.read_scores(3) == expected


@cocotb.test()
async def test_odds_shown(dut):
    """Odds bars alternate with the player number, change between rounds,
    and more bars really means the entity asks more often."""
    g = await start(dut, players=2, entity=True, show_odds=True)
    stats = {1: [0, 0], 2: [0, 0], 3: [0, 0]}  # bars -> [rounds, E results]
    for r in range(60):
        await g.wait_for(SEG[1])
        seen = await g.watch(BLINK_PERIOD + 10)
        bars = seen - {SEG[1]}
        assert len(bars) == 1 and next(iter(bars)) in BARS, seen
        level = BARS[next(iter(bars))]
        # every player's turn shows the same odds
        result = await g.play_round([1, 1])  # both ask: C or E, nobody scores
        stats[level][0] += 1
        if result == {SEG_E}:
            stats[level][1] += 1
        else:
            assert result == {SEG_C}, result
        await g.next_round()
        await ClockCycles(dut.clk, 37 * r + 11)  # vary human timing
    dut._log.info(f"bars -> [rounds, E]: {stats}")
    assert all(stats[k][0] > 0 for k in stats), "all three odds should appear"
    rate = {k: stats[k][1] / stats[k][0] for k in stats}
    assert rate[1] < rate[3], rate


@cocotb.test()
async def test_odds_hidden(dut):
    """With show odds off, the turn display is just the steady player number."""
    g = await start(dut, players=2, entity=True, show_odds=False)
    await g.wait_for(SEG[1])
    seen = await g.watch(BLINK_PERIOD * 2)
    assert seen == {SEG[1]}, seen
