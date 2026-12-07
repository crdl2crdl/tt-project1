/*
 * Race Conditional - a sealed-bid collision game for Tiny Tapeout
 *
 * Each round, every player secretly decides to ASK or PASS, and a random
 * entity may ask too. Its chance is re-rolled every round (25/50/75%) and
 * can be announced to the players. The entity has priority over everyone:
 *   - entity asks             -> "E": every asker is blocked, and passers
 *                                collide just like askers do:
 *     - exactly one passes    -> that player scores a point ("E" alternates
 *                                with their number)
 *     - two or more pass      -> nobody scores
 *   - otherwise:
 *     - exactly one asks      -> that player beat the odds and scores 1, 2
 *                                or 3 points (25/50/75%; always 1 with the
 *                                entity off)
 *     - two or more ask       -> collision "C", nobody scores
 *     - nobody asks           -> "0"
 * First player to the winning score wins: 9/6/4/3 points for 2/3/4/5
 * players (scores stop there). Only one player can score per round, so
 * there is always a single champion.
 *
 * Designed for a clock of about 1 kHz (set it in the Tiny Tapeout commander).
 *
 * Inputs (DIP switches)
 *   ui_in[0]   ASK      (on = ask, off = pass)
 *   ui_in[1]   CONFIRM  (flip on to lock in your bid)
 *   ui_in[3:2] number of players: 00=2, 01=3, 10=4, 11=5
 *   ui_in[4]   entity on (off = practice mode, the entity never asks)
 *   ui_in[5]   show the odds (each round the entity's chance is randomly
 *              25%, 50% or 75%; when on, it is shown as 1-3 bars that
 *              alternate with the player number during every turn)
 *   ui_in[6]   score view (cycles through player numbers and scores)
 *   ui_in[7]   pause the score view on the current item
 *
 * Outputs
 *   uo_out[6:0] 7-segment a..g, uo_out[7] decimal point
 */

`default_nettype none

module tt_um_race_conditional #(
    parameter TICK_BITS = 10,  // 2^10 clocks = ~1 s at 1 kHz (score view / blinking)
    parameter DB_BITS   = 6    // 2^6 clocks = ~64 ms "switches off" debounce
) (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // Not using the bidirectional pins
    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;
    wire _unused = &{ena, uio_in, 1'b0};

    // ---------------------------------------------------------------
    // Input synchronisers (2 flip-flops each) for the gameplay switches
    // ---------------------------------------------------------------
    reg [1:0] ask_sync, conf_sync;
    always @(posedge clk) begin
        ask_sync  <= {ask_sync[0],  ui_in[0]};
        conf_sync <= {conf_sync[0], ui_in[1]};
    end
    wire ask     = ask_sync[1];
    wire confirm = conf_sync[1];

    wire       score_view = ui_in[6];
    wire       sv_pause   = ui_in[7];
    wire       entity_on  = ui_in[4];
    wire       show_odds  = ui_in[5];

    // ---------------------------------------------------------------
    // Slow tick / blink generator
    // ---------------------------------------------------------------
    reg [TICK_BITS-1:0] div;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) div <= 0;
        else        div <= div + 1'b1;
    end
    wire tick  = &div;              // one pulse every 2^TICK_BITS clocks
    wire blink = div[TICK_BITS-1];  // square wave, half on / half off

    // ---------------------------------------------------------------
    // Random entity: 8-bit LFSR, runs every clock.
    // It is only read when the last player clears their switches, and
    // human timing makes that moment unpredictable.
    // ---------------------------------------------------------------
    reg [7:0] lfsr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) lfsr <= 8'h01;
        else        lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
    end
    // This round's odds: 1 = 25%, 2 = 50%, 3 = 75% (picked at round start)
    reg  [1:0] odds;
    wire [1:0] new_odds = (lfsr[7:4] < 4'd5)  ? 2'd1 :
                          (lfsr[7:4] < 4'd10) ? 2'd2 :
                          (lfsr[7:4] < 4'd15) ? 2'd3 : 2'd2;
    wire entity_asks = entity_on && (lfsr[1:0] < odds);

    // ---------------------------------------------------------------
    // Game state
    // ---------------------------------------------------------------
    localparam S_CLEAR  = 2'd0;  // "-": waiting for ASK and CONFIRM to be off
    localparam S_TURN   = 2'd1;  // shows the current player number
    localparam S_RESULT = 2'd2;  // shows the round result
    localparam S_OVER   = 2'd3;  // someone reached the target: show the champion(s)

    localparam R_NONE = 2'd0, R_WIN = 2'd1, R_COLL = 2'd2, R_ENT = 2'd3;

    reg [1:0]  state;
    reg [2:0]  player;       // current player, 0-based
    reg [2:0]  num_players;  // 2..5
    reg        resolve;      // last player has bid: resolve after clearing
    reg [4:0]  bids;         // one bid bit per player
    reg [19:0] scores;       // 5 players x 4 bits
    reg [1:0]  res_kind;
    reg [2:0]  res_player;
    reg        res_scored;   // entity round: a lone passer scored
    reg [DB_BITS-1:0] db_cnt;

    // How many bits of a 5-bit player mask are set
    function [2:0] count5;
        input [4:0] m;
        count5 = {2'b0, m[0]} + {2'b0, m[1]} + {2'b0, m[2]}
               + {2'b0, m[3]} + {2'b0, m[4]};
    endfunction

    // The lowest set bit of a 5-bit player mask (the lone one, if count is 1)
    function [2:0] first5;
        input [4:0] m;
        casez (m)
            5'b????1: first5 = 3'd0;
            5'b???10: first5 = 3'd1;
            5'b??100: first5 = 3'd2;
            5'b?1000: first5 = 3'd3;
            default:  first5 = 3'd4;
        endcase
    endfunction

    // Players taking part this game
    wire [4:0] active = (num_players == 3'd2) ? 5'b00011 :
                        (num_players == 3'd3) ? 5'b00111 :
                        (num_players == 3'd4) ? 5'b01111 : 5'b11111;

    // Askers and passers: each side only scores if it has exactly one player
    wire [4:0] passes    = active & ~bids;
    wire [2:0] n_bids    = count5(bids);
    wire [2:0] lone      = first5(bids);
    wire [2:0] n_pass    = count5(passes);
    wire [2:0] lone_pass = first5(passes);

    // Read one player's score (constant-index mux keeps the logic small)
    function [3:0] score_of;
        input [19:0] all;
        input [2:0]  idx;
        case (idx)
            3'd0:    score_of = all[3:0];
            3'd1:    score_of = all[7:4];
            3'd2:    score_of = all[11:8];
            3'd3:    score_of = all[15:12];
            default: score_of = all[19:16];
        endcase
    endfunction

    // Winning score: fewer players means more lone bids, so a longer race.
    // 9/6/4/3 for 2/3/4/5 players keeps every game around 20-30 rounds.
    wire [3:0] target = (num_players == 3'd2) ? 4'd9 :
                        (num_players == 3'd3) ? 4'd6 :
                        (num_players == 3'd4) ? 4'd4 : 4'd3;

    // Add points to a score, stopping at the winning score
    function [3:0] add_sat;
        input [3:0] s;
        input [3:0] p;
        input [3:0] t;
        add_sat = ({1'b0, s} + {1'b0, p} > {1'b0, t}) ? t : s + p;
    endfunction

    // A lone asker scores the odds level: 1/2/3 points at 25/50/75%.
    // In practice mode (no entity) there is no risk, so it is always 1.
    wire [3:0] ask_pts = entity_on ? {2'b0, odds} : 4'd1;

    integer k;

    // Has any player reached the winning score?
    wire any_won = (scores[3:0]   >= target) || (scores[7:4]   >= target) ||
                   (scores[11:8]  >= target) || (scores[15:12] >= target) ||
                   (scores[19:16] >= target);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= S_CLEAR;
            player      <= 3'd0;
            num_players <= 3'd2;
            resolve     <= 1'b0;
            bids        <= 5'b0;
            scores      <= 20'b0;
            res_kind    <= R_NONE;
            res_player  <= 3'd0;
            res_scored  <= 1'b0;
            db_cnt      <= 0;
            odds        <= 2'd2;
        end else if (!score_view) begin  // game is frozen while viewing scores
            case (state)
                S_CLEAR: begin
                    if (ask || confirm) begin
                        db_cnt <= 0;
                    end else if (db_cnt != {DB_BITS{1'b1}}) begin
                        db_cnt <= db_cnt + 1'b1;
                    end else begin
                        db_cnt <= 0;
                        if (!resolve) begin
                            state <= S_TURN;
                            if (player == 3'd0)
                                odds <= new_odds;  // new round: roll the odds
                        end else begin
                            resolve    <= 1'b0;
                            res_player <= lone;
                            res_scored <= 1'b0;
                            state      <= S_RESULT;
                            if (entity_asks) begin
                                // Entity has priority: askers are blocked.
                                // Passers collide just like askers: only a
                                // lone passer scores.
                                res_kind   <= R_ENT;
                                res_player <= lone_pass;
                                if (n_pass == 3'd1) begin
                                    res_scored <= 1'b1;
                                    for (k = 0; k < 5; k = k + 1)
                                        if (lone_pass == k[2:0])
                                            scores[k*4 +: 4] <= add_sat(scores[k*4 +: 4], 4'd1, target);
                                end
                            end else if (n_bids == 3'd0) begin
                                res_kind <= R_NONE;
                            end else if (n_bids >= 3'd2) begin
                                res_kind <= R_COLL;
                            end else begin
                                // Beating higher odds pays more (1/2/3 points)
                                res_kind <= R_WIN;
                                for (k = 0; k < 5; k = k + 1)
                                    if (lone == k[2:0])
                                        scores[k*4 +: 4] <= add_sat(scores[k*4 +: 4], ask_pts, target);
                            end
                        end
                    end
                end

                S_TURN: begin
                    // Player count is read during player 1's turn
                    if (player == 3'd0)
                        num_players <= {1'b0, ui_in[3:2]} + 3'd2;
                    if (confirm) begin
                        bids[player] <= ask;
                        db_cnt       <= 0;
                        state        <= S_CLEAR;
                        if (player == num_players - 3'd1)
                            resolve <= 1'b1;
                        else
                            player <= player + 3'd1;
                    end
                end

                S_RESULT: begin
                    if (any_won) begin
                        state <= S_OVER;
                    end else if (confirm) begin  // start the next round
                        bids   <= 5'b0;
                        player <= 3'd0;
                        db_cnt <= 0;
                        state  <= S_CLEAR;
                    end
                end

                default: ;  // S_OVER: stay until reset
            endcase
        end
    end

    // Game over: step through the players, showing the champion
    reg [2:0] over_player;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            over_player <= 3'd0;
        else if (state == S_OVER && tick)
            over_player <= (over_player == num_players - 3'd1) ? 3'd0 : over_player + 3'd1;
    end

    // ---------------------------------------------------------------
    // Score view: cycles "player number" then "score." for each player
    // ---------------------------------------------------------------
    reg [2:0] sv_player;
    reg       sv_phase;  // 0 = player number, 1 = score
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sv_player <= 3'd0;
            sv_phase  <= 1'b0;
        end else if (!score_view) begin
            sv_player <= 3'd0;
            sv_phase  <= 1'b0;
        end else if (tick && !sv_pause) begin
            sv_phase <= ~sv_phase;
            if (sv_phase)
                sv_player <= (sv_player == num_players - 3'd1) ? 3'd0 : sv_player + 3'd1;
        end
    end

    // ---------------------------------------------------------------
    // 7-segment display
    // ---------------------------------------------------------------
    // Pick ONE symbol to show, then decode it once
    localparam SYM_C = 5'd10, SYM_E = 5'd11, SYM_DASH = 5'd12, SYM_BLANK = 5'd13;
    localparam SYM_BARS = 5'd16;  // 17, 18, 19 = 1, 2, 3 bars

    function [6:0] seg7;  // bits are {g,f,e,d,c,b,a}
        input [4:0] v;
        case (v)
            5'd0:    seg7 = 7'b0111111;
            5'd1:    seg7 = 7'b0000110;
            5'd2:    seg7 = 7'b1011011;
            5'd3:    seg7 = 7'b1001111;
            5'd4:    seg7 = 7'b1100110;
            5'd5:    seg7 = 7'b1101101;
            5'd6:    seg7 = 7'b1111101;
            5'd7:    seg7 = 7'b0000111;
            5'd8:    seg7 = 7'b1111111;
            5'd9:    seg7 = 7'b1101111;
            SYM_C:   seg7 = 7'b0111001;
            SYM_E:   seg7 = 7'b1111001;
            SYM_DASH: seg7 = 7'b1000000;
            5'd17:   seg7 = 7'b0001000;  // 1 bar  (d)
            5'd18:   seg7 = 7'b1001000;  // 2 bars (d, g)
            5'd19:   seg7 = 7'b1001001;  // 3 bars (d, g, a)
            default: seg7 = 7'b0000000;  // blank
        endcase
    endfunction

    wire [3:0] sv_score  = score_of(scores, sv_player);
    wire [3:0] win_score  = score_of(scores, res_player);
    wire       over_champ = (score_of(scores, over_player) >= target);

    reg [4:0] sym;
    reg       dp;
    always @(*) begin
        sym = SYM_BLANK;
        dp  = 1'b0;
        if (score_view) begin
            if (!sv_phase) begin
                sym = {2'b0, sv_player} + 5'd1;
            end else begin
                sym = {1'b0, sv_score};
                dp  = 1'b1;
            end
        end else begin
            case (state)
                S_CLEAR: sym = SYM_DASH;
                S_TURN: begin
                    if (entity_on && show_odds && blink)
                        sym = SYM_BARS + {3'b0, odds};  // this round's odds
                    else
                        sym = {2'b0, player} + 5'd1;
                end
                S_RESULT: begin
                    if (res_kind == R_WIN && blink) begin
                        sym = {1'b0, win_score};  // winner's new score, with dot
                        dp  = 1'b1;
                    end else if (res_kind == R_ENT && res_scored && blink) begin
                        sym = {2'b0, res_player} + 5'd1;  // the lone passer
                    end else begin
                        case (res_kind)
                            R_NONE:  sym = 5'd0;
                            R_WIN:   sym = {2'b0, res_player} + 5'd1;
                            R_COLL:  sym = SYM_C;
                            default: sym = SYM_E;
                        endcase
                    end
                end
                default: begin  // S_OVER: champion number(s), with the dot
                    if (over_champ) begin
                        sym = {2'b0, over_player} + 5'd1;
                        dp  = 1'b1;
                    end
                end
            endcase
        end
    end

    wire [6:0] seg = seg7(sym);

    assign uo_out = {dp, seg};

endmodule
