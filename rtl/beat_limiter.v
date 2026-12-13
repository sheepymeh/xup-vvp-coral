`timescale 1ns/1ps
// Token bucket shared by read and write data beats
// `rate` is the token accumulation rate in bits per cycle, 0 to disable
module beat_limiter (
    input wire clk,
    input wire resetn,
    input wire [15:0] rate,
    input wire read_valid,
    input wire write_valid,
    output wire read_grant,
    output wire write_grant,
    // Handshakes after gating
    input wire read_fire,
    input wire write_fire
);
    localparam [17:0] BEAT_COST = 18'd128;

    reg [16:0] tokens;
    // Grant holds until handshake, gated valids never drop early
    reg read_held, write_held;
    reg prefer_write;

    wire limited = rate != 16'd0;  // disable if rate = 0
    wire free = {1'b0, tokens} >= BEAT_COST && !read_held && !write_held;
    assign read_grant = !limited || read_held ||
        (free && read_valid && (!write_valid || !prefer_write));
    assign write_grant = !limited || write_held ||
        (free && write_valid && (!read_valid || prefer_write));

    wire [17:0] earned = {1'b0, tokens} + {2'd0, rate};
    // Beat held across a switch to limited may overdraw
    wire [17:0] left = !(read_fire || write_fire) ? earned
                     : earned > BEAT_COST ? earned - BEAT_COST : 18'd0;
    wire [17:0] cap = BEAT_COST + {2'd0, rate} - 18'd1;

    always @(posedge clk) begin
        if (!resetn) begin
            tokens <= BEAT_COST[16:0];
            read_held <= 1'b0;
            write_held <= 1'b0;
            prefer_write <= 1'b0;
        end
        else begin
            tokens <= !limited ? BEAT_COST[16:0] : left > cap ? cap[16:0] : left[16:0];
            read_held <= read_valid && read_grant && !read_fire;
            write_held <= write_valid && write_grant && !write_fire;
            if (read_fire) prefer_write <= 1'b1;
            if (write_fire) prefer_write <= 1'b0;
        end
    end
endmodule
