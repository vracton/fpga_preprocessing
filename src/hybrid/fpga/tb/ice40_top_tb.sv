`timescale 1ns/1ps

module ice40_top_tb();

    // Clock period (12 MHz)
    localparam CLK_PERIOD = 83.33;
    
    // Image parameters (must match DUT)
    localparam int IMG_WIDTH    = 64;
    localparam int IMG_HEIGHT   = 64;
    localparam int TARGET_SIZE  = 64;
    localparam int TOTAL_PIXELS = IMG_WIDTH * IMG_HEIGHT;
    
    // DUT signals
    logic        clk_12mhz;
    wire  [7:0]  ftdi_data;
    logic        ftdi_rxf_n;
    logic        ftdi_txe_n;
    logic        ftdi_rd_n;
    logic        ftdi_wr_n;
    logic        ftdi_oe_n;
    logic        ftdi_siwu_n;
    logic        led;
    
    // Testbench control for bidirectional bus
    logic [7:0]  tb_ftdi_data_out;
    logic        tb_ftdi_data_oe;
    
    // Bidirectional data bus
    assign ftdi_data = tb_ftdi_data_oe ? tb_ftdi_data_out : 8'bz;
    
    // Test data storage
    logic [7:0] input_frame [0:TOTAL_PIXELS*3-1];   // BGR bytes
    logic [15:0] output_frame [0:TARGET_SIZE*TARGET_SIZE*3-1];  // RGB 16-bit
    
    // DUT instantiation
    ice40_top dut (
        .clk_12mhz  (clk_12mhz),
        .ftdi_data  (ftdi_data),
        .ftdi_rxf_n (ftdi_rxf_n),
        .ftdi_txe_n (ftdi_txe_n),
        .ftdi_rd_n  (ftdi_rd_n),
        .ftdi_wr_n  (ftdi_wr_n),
        .ftdi_oe_n  (ftdi_oe_n),
        .ftdi_siwu_n(ftdi_siwu_n),
        .led        (led)
    );
    
    // Clock generation
    initial begin
        clk_12mhz = 0;
        forever #(CLK_PERIOD/2) clk_12mhz = ~clk_12mhz;
    end
    
    // Task: Send a single byte from FTDI to FPGA
    task automatic ftdi_send_byte(input logic [7:0] data);
        begin
            // Make data available
            tb_ftdi_data_out <= data;
            tb_ftdi_data_oe <= 1'b1;
            ftdi_rxf_n <= 1'b0;  // Data available
            
            // Wait for OE assertion
            wait(ftdi_oe_n == 1'b0);
            @(posedge clk_12mhz);
            
            // Wait for RD assertion
            wait(ftdi_rd_n == 1'b0);
            @(posedge clk_12mhz);
            
            // Data captured
            ftdi_rxf_n <= 1'b1;
            @(posedge clk_12mhz);
            tb_ftdi_data_oe <= 1'b0;
            @(posedge clk_12mhz);
        end
    endtask
    
    // Task: Receive a single byte from FPGA
    task automatic ftdi_receive_byte(output logic [7:0] data);
        begin
            // FTDI ready to receive
            ftdi_txe_n <= 1'b0;
            tb_ftdi_data_oe <= 1'b0;
            
            // Wait for WR assertion (with timeout)
            fork
                begin
                    wait(ftdi_wr_n == 1'b0);
                end
                begin
                    repeat(1000) @(posedge clk_12mhz);
                    $display("[%0t] WARNING: Timeout waiting for TX data", $time);
                end
            join_any
            disable fork;
            
            if (ftdi_wr_n == 1'b0) begin
                // Capture data
                @(negedge clk_12mhz);
                data = ftdi_data;
                @(posedge clk_12mhz);
            end else begin
                data = 8'hXX;
            end
            
            ftdi_txe_n <= 1'b1;
            
            // Wait for WR deassert
            wait(ftdi_wr_n == 1'b1);
            @(posedge clk_12mhz);
        end
    endtask
    
    // Task: Send entire frame
    task automatic send_frame();
        begin
            $display("[%0t] Sending %0d pixels (%0d bytes)...", $time, TOTAL_PIXELS, TOTAL_PIXELS*3);
            
            for (int i = 0; i < TOTAL_PIXELS * 3; i++) begin
                ftdi_send_byte(input_frame[i]);
                
                if (i % 1000 == 0 && i > 0)
                    $display("[%0t] Sent %0d/%0d bytes", $time, i, TOTAL_PIXELS*3);
            end
            
            $display("[%0t] Frame send complete", $time);
        end
    endtask
    
    // Task: Receive entire processed frame
    task automatic receive_frame();
        logic [7:0] byte_lo, byte_hi;
        int byte_idx;
        begin
            $display("[%0t] Receiving processed frame...", $time);
            
            byte_idx = 0;
            for (int i = 0; i < TARGET_SIZE * TARGET_SIZE * 3; i++) begin
                ftdi_receive_byte(byte_lo);
                ftdi_receive_byte(byte_hi);
                output_frame[i] = {byte_hi, byte_lo};
                
                if (i % 1000 == 0 && i > 0)
                    $display("[%0t] Received %0d/%0d values", $time, i, TARGET_SIZE*TARGET_SIZE*3);
            end
            
            $display("[%0t] Frame receive complete", $time);
        end
    endtask
    
    // Task: Generate test pattern
    task automatic generate_test_pattern();
        begin
            $display("Generating test pattern...");
            
            for (int y = 0; y < IMG_HEIGHT; y++) begin
                for (int x = 0; x < IMG_WIDTH; x++) begin
                    int pixel_idx = (y * IMG_WIDTH + x) * 3;
                    
                    // Create gradient pattern (BGR format)
                    input_frame[pixel_idx + 0] = (x * 4) & 8'hFF;        // B
                    input_frame[pixel_idx + 1] = (y * 4) & 8'hFF;        // G  
                    input_frame[pixel_idx + 2] = ((x + y) * 2) & 8'hFF;  // R
                end
            end
            
            $display("Test pattern generated: %0dx%0d gradient", IMG_WIDTH, IMG_HEIGHT);
        end
    endtask
    
    // Task: Verify output
    task automatic verify_output();
        int errors = 0;
        logic [15:0] expected_r, expected_g, expected_b;
        logic [15:0] actual_r, actual_g, actual_b;
        begin
            $display("Verifying output...");
            
            // Check a few sample pixels
            for (int y = 0; y < TARGET_SIZE; y += 16) begin
                for (int x = 0; x < TARGET_SIZE; x += 16) begin
                    int out_idx = (y * TARGET_SIZE + x) * 3;
                    
                    // Get actual values (R, G, B order in output)
                    actual_r = output_frame[out_idx + 0];
                    actual_g = output_frame[out_idx + 1];
                    actual_b = output_frame[out_idx + 2];
                    
                    // For 64x64 -> 64x64 (no scaling), should be direct mapping
                    // Input is BGR, output is RGB normalized
                    int in_idx = (y * IMG_WIDTH + x) * 3;
                    expected_b = input_frame[in_idx + 0] * 257;  // B from input
                    expected_g = input_frame[in_idx + 1] * 257;  // G from input
                    expected_r = input_frame[in_idx + 2] * 257;  // R from input
                    
                    // Check with some tolerance (rounding)
                    if (actual_r != expected_r || actual_g != expected_g || actual_b != expected_b) begin
                        if (errors < 10) begin
                            $display("Mismatch at (%0d,%0d):", x, y);
                            $display("  Expected R=%0d G=%0d B=%0d", expected_r, expected_g, expected_b);
                            $display("  Actual   R=%0d G=%0d B=%0d", actual_r, actual_g, actual_b);
                        end
                        errors++;
                    end
                end
            end
            
            if (errors == 0)
                $display("PASS: All sampled pixels match expected values");
            else
                $display("FAIL: %0d pixel mismatches found", errors);
        end
    endtask
    
    // Main test sequence
    initial begin
        $display("========================================");
        $display("ICE40 Top Module Testbench");
        $display("Image size: %0dx%0d -> %0dx%0d", IMG_WIDTH, IMG_HEIGHT, TARGET_SIZE, TARGET_SIZE);
        $display("========================================");
        
        // Initialize signals
        ftdi_rxf_n <= 1'b1;
        ftdi_txe_n <= 1'b1;
        tb_ftdi_data_oe <= 1'b0;
        tb_ftdi_data_out <= 8'h00;
        
        // Wait for reset to complete
        repeat(20) @(posedge clk_12mhz);
        
        // Generate test pattern
        generate_test_pattern();
        
        // ========================================
        // Test: Full frame processing
        // ========================================
        $display("\n--- Test: Full Frame Processing ---");
        $display("[%0t] Starting frame transfer...", $time);
        
        // Send frame
        send_frame();
        
        // Wait for processing to start (LED should turn on)
        $display("[%0t] Waiting for processing...", $time);
        wait(led == 1'b1);
        $display("[%0t] Processing started (LED on)", $time);
        
        // Receive processed frame
        receive_frame();
        
        // Wait for completion
        wait(led == 1'b0);
        $display("[%0t] Processing complete (LED off)", $time);
        
        // Verify results
        verify_output();
        
        // ========================================
        // Print sample output values
        // ========================================
        $display("\n--- Sample Output Values ---");
        for (int i = 0; i < 5; i++) begin
            int idx = i * 3;
            $display("Pixel %0d: R=%0d (0x%04X), G=%0d (0x%04X), B=%0d (0x%04X)", 
                     i, output_frame[idx], output_frame[idx],
                     output_frame[idx+1], output_frame[idx+1],
                     output_frame[idx+2], output_frame[idx+2]);
        end
        
        // ========================================
        // Summary
        // ========================================
        repeat(100) @(posedge clk_12mhz);
        $display("\n========================================");
        $display("Testbench Complete");
        $display("========================================");
        
        $finish;
    end
    
    // Waveform dump
    initial begin
        $dumpfile("ice40_top_tb.vcd");
        $dumpvars(0, ice40_top_tb);
    end
    
    // Timeout watchdog (longer for full frame)
    initial begin
        #500000000;  // 500ms timeout
        $display("ERROR: Testbench timeout!");
        $finish;
    end
    
    // Progress monitor
    always @(posedge clk_12mhz) begin
        if (led && $time % 10000000 == 0)
            $display("[%0t] Processing in progress...", $time);
    end

endmodule
