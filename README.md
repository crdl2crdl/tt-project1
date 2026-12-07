![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Race Conditional

*The only winning move is the one nobody else makes.*

A party game for 2 to 5 players on a [Tiny Tapeout](https://tinytapeout.com) chip. It runs entirely on the demo board's DIP switches and 7-segment display.

## How to play

Each round, every player secretly chooses to **ASK** or **PASS**. A random entity may also ask, and it has priority over everyone. Before you choose, you can see its chance of asking this round: 25%, 50% or 75%.

You score only if you are **alone** in your choice:

- **The only one who asks**, and the entity stays quiet: you score 1, 2 or 3 points (more points for beating higher odds).
- **The only one who passes**, and the entity asks: you score 1 point.

If two or more players make the same choice, they collide and nobody scores, just like a race condition in hardware. The first player to reach the winning score wins (9, 6, 4 or 3 points for 2, 3, 4 or 5 players).

See [docs/info.md](docs/info.md) for the full rules, the switch settings and what the display shows.

## Running the tests

```bash
sudo apt install iverilog
python3 -m venv .venv && source .venv/bin/activate
pip install -r test/requirements.txt
cd test && make
```

Add `WAVES=1` to `make` to save a waveform (`test/tb.fst`).

## Files

- [src/project.v](src/project.v): the game (Verilog)
- [test/test.py](test/test.py): cocotb tests
- [docs/info.md](docs/info.md): full documentation
- [info.yaml](info.yaml): Tiny Tapeout project settings
