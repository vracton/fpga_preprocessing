`timescale 1ns/1ps

module image_preprocessor_tb;
	localparam int INPUT_WIDTH   = 1080;
	localparam int INPUT_HEIGHT  = 1080;
	localparam int TARGET_SIZE   = 640;
	localparam int PAD_VALUE     = 8'd114;
	localparam int INPUT_PIXELS  = INPUT_WIDTH * INPUT_HEIGHT;
	localparam int TARGET_PIXELS = TARGET_SIZE * TARGET_SIZE;
	localparam int ADDR_WIDTH    = $clog2(INPUT_PIXELS);

	string frame_file = "./src/hybrid/fpga/tb/data/frame_mem.hex";
	string exp_file   = "./src/hybrid/fpga/tb/data/expected_rgb.hex";

	logic clk;
	logic rst_n;
	logic start;

	logic                         frame_rd_en;
	logic [ADDR_WIDTH-1:0]        frame_rd_addr;
	logic [23:0]                  frame_rd_data;
	logic                         frame_rd_data_valid;
	logic                         out_valid;
	logic [15:0]                  out_r;
	logic [15:0]                  out_g;
	logic [15:0]                  out_b;
	logic                         done;

	logic [23:0] frame_mem [0:INPUT_PIXELS-1];
	logic [47:0] exp_rgb   [0:TARGET_PIXELS-1];

	initial begin
		string arg;
		if ($value$plusargs("FRAME_FILE=%s", arg)) begin
			frame_file = arg;
		end
		if ($value$plusargs("EXP_FILE=%s", arg)) begin
			exp_file = arg;
		end

		$display("[TB] Loading frame data from %s", frame_file);
		$readmemh(frame_file, frame_mem);
		$display("[TB] Loading expected RGB data from %s", exp_file);
		$readmemh(exp_file, exp_rgb);
	end

	initial clk = 1'b0;
	always #5 clk = ~clk;

	initial begin
		rst_n = 1'b0;
		start = 1'b0;
		repeat (10) @(posedge clk);
		rst_n = 1'b1;
		@(posedge clk);
		start = 1'b1;
		@(posedge clk);
		start = 1'b0;
	end

	image_preprocessor #(
		.INPUT_WIDTH (INPUT_WIDTH),
		.INPUT_HEIGHT(INPUT_HEIGHT),
		.TARGET_SIZE (TARGET_SIZE),
		.PAD_VALUE   (PAD_VALUE)
	) dut (
		.clk                (clk),
		.rst_n              (rst_n),
		.start              (start),
		.frame_rd_en        (frame_rd_en),
		.frame_rd_addr      (frame_rd_addr),
		.frame_rd_data      (frame_rd_data),
		.frame_rd_data_valid(frame_rd_data_valid),
		.out_valid          (out_valid),
		.out_r              (out_r),
		.out_g              (out_g),
		.out_b              (out_b),
		.done               (done)
	);

	logic pending_valid;
	logic [ADDR_WIDTH-1:0] pending_addr;

	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			frame_rd_data_valid <= 1'b0;
			frame_rd_data       <= '0;
			pending_valid       <= 1'b0;
			pending_addr        <= '0;
		end else begin
			frame_rd_data_valid <= 1'b0;
			if (pending_valid) begin
				frame_rd_data       <= frame_mem[pending_addr];
				frame_rd_data_valid <= 1'b1;
				pending_valid       <= 1'b0;
			end
			if (frame_rd_en) begin
				assert (frame_rd_addr < INPUT_PIXELS)
					else $fatal(1, "Frame address %0d out of range", frame_rd_addr);
				pending_valid <= 1'b1;
				pending_addr  <= frame_rd_addr;
			end
		end
	end

	int exp_idx;
	logic [47:0] expected_word;
	logic [15:0] exp_r;
	logic [15:0] exp_g;
	logic [15:0] exp_b;
	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			exp_idx <= 0;
		end else if (out_valid) begin
			if (exp_idx >= TARGET_PIXELS) begin
				$fatal(1, "Received more pixels than expected");
			end
			expected_word = exp_rgb[exp_idx];
			exp_r = expected_word[47:32];
			exp_g = expected_word[31:16];
			exp_b = expected_word[15:0];
			assert (out_r == exp_r)
				else $fatal(1, "R mismatch at pixel %0d exp=%0h got=%0h", exp_idx, exp_r, out_r);
			assert (out_g == exp_g)
				else $fatal(1, "G mismatch at pixel %0d exp=%0h got=%0h", exp_idx, exp_g, out_g);
			assert (out_b == exp_b)
				else $fatal(1, "B mismatch at pixel %0d exp=%0h got=%0h", exp_idx, exp_b, out_b);
			exp_idx++;
		end
	end

	always @(posedge clk) begin
		if (done) begin
			if (exp_idx != TARGET_PIXELS) begin
				$fatal(1, "Done before all pixels emitted (%0d/%0d)", exp_idx, TARGET_PIXELS);
			end else begin
				$display("[TB] PASS: verified %0d pixels", TARGET_PIXELS);
				$finish;
			end
		end
	end

	initial begin
		#(5_000_000_000);
		$fatal(1, "Timeout waiting for completion");
	end

endmodule
