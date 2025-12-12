`timescale 1ns/1ps

module ftdi_fifo_tb();

    // Clock period (12 MHz)
    localparam CLK_PERIOD = 83.33;
    
    // DUT signals
    logic        clk;
    logic        rst_n;
    wire  [7:0]  ftdi_data;
    logic        ftdi_rxf_n;
    logic        ftdi_txe_n;
    logic        ftdi_rd_n;
    logic        ftdi_wr_n;
    logic        ftdi_oe_n;
    logic        ftdi_siwu_n;
    logic [7:0]  rx_data;
    logic        rx_valid;
    logic        rx_ready;
    logic [7:0]  tx_data;
    logic        tx_valid;
    logic        tx_ready;
    
    // Testbench control for bidirectional bus
    logic [7:0]  tb_ftdi_data_out;
    logic        tb_ftdi_data_oe;
    
    // Bidirectional data bus - TB drives when FPGA is reading
    assign ftdi_data = tb_ftdi_data_oe ? tb_ftdi_data_out : 8'bz;
    
    // Capture data written by FPGA
    logic [7:0] captured_tx_data;
    
    // DUT instantiation
    ftdi_fifo dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .ftdi_data  (ftdi_data),
        .ftdi_rxf_n (ftdi_rxf_n),
        .ftdi_txe_n (ftdi_txe_n),
        .ftdi_rd_n  (ftdi_rd_n),
        .ftdi_wr_n  (ftdi_wr_n),
        .ftdi_oe_n  (ftdi_oe_n),
        .ftdi_siwu_n(ftdi_siwu_n),
        .rx_data    (rx_data),
        .rx_valid   (rx_valid),
        .rx_ready   (rx_ready),
        .tx_data    (tx_data),
        .tx_valid   (tx_valid),
        .tx_ready   (tx_ready)
    );
    
    // Clock generation
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end
    
    // Test counters
    int tests_passed = 0;
    int tests_failed = 0;
    
    // Task: Reset DUT
    task automatic reset_dut();
        begin
            rst_n <= 1'b0;
            ftdi_rxf_n <= 1'b1;      // No data available
            ftdi_txe_n <= 1'b1;      // TX buffer full
            tb_ftdi_data_oe <= 1'b0;
            tb_ftdi_data_out <= 8'h00;
            rx_ready <= 1'b0;
            tx_data <= 8'h00;
            tx_valid <= 1'b0;
            repeat(5) @(posedge clk);
            rst_n <= 1'b1;
            repeat(2) @(posedge clk);
        end
    endtask
    
    // Task: Simulate FTDI sending a byte to FPGA (RX path)
    task automatic ftdi_send_byte(input logic [7:0] data);
        begin
            $display("[%0t] FTDI: Sending byte 0x%02X to FPGA", $time, data);
            
            // Make data available
            tb_ftdi_data_out <= data;
            tb_ftdi_data_oe <= 1'b1;
            ftdi_rxf_n <= 1'b0;  // Data available
            rx_ready <= 1'b1;    // FPGA ready to receive
            
            // Wait for OE assertion
            wait(ftdi_oe_n == 1'b0);
            @(posedge clk);
            
            // Wait for RD assertion
            wait(ftdi_rd_n == 1'b0);
            @(posedge clk);
            
            // Data captured, deassert signals
            ftdi_rxf_n <= 1'b1;
            
            // Wait for rx_valid
            wait(rx_valid == 1'b1);
            @(posedge clk);
            
            tb_ftdi_data_oe <= 1'b0;
            rx_ready <= 1'b0;
        end
    endtask
    
    // Task: Simulate FTDI receiving a byte from FPGA (TX path)
    task automatic ftdi_receive_byte(output logic [7:0] data);
        begin
            $display("[%0t] FTDI: Ready to receive byte from FPGA", $time);
            
            // FTDI ready to receive
            ftdi_txe_n <= 1'b0;
            tb_ftdi_data_oe <= 1'b0;  // Release bus
            
            // Wait for WR assertion
            wait(ftdi_wr_n == 1'b0);
            
            // Capture data on WR falling edge
            @(negedge clk);
            data = ftdi_data;
            $display("[%0t] FTDI: Captured byte 0x%02X from FPGA", $time, data);
            
            @(posedge clk);
            
            // Deassert ready
            ftdi_txe_n <= 1'b1;
            
            // Wait for WR deassert
            wait(ftdi_wr_n == 1'b1);
            @(posedge clk);
        end
    endtask
    
    // Main test sequence
    initial begin
        $display("========================================");
        $display("FTDI FIFO Testbench Starting");
        $display("========================================");
        
        // Initialize
        reset_dut();
        
        // ========================================
        // Test 1: Single byte RX
        // ========================================
        $display("\n--- Test 1: Single byte RX ---");
        ftdi_send_byte(8'hA5);
        
        if (rx_data == 8'hA5) begin
            $display("PASS: Received correct byte 0x%02X", rx_data);
            tests_passed++;
        end else begin
            $display("FAIL: Expected 0xA5, got 0x%02X", rx_data);
            tests_failed++;
        end
        
        repeat(5) @(posedge clk);
        
        // ========================================
        // Test 2: Single byte TX
        // ========================================
        $display("\n--- Test 2: Single byte TX ---");
        tx_data <= 8'h5A;
        tx_valid <= 1'b1;
        
        ftdi_receive_byte(captured_tx_data);
        tx_valid <= 1'b0;
        
        if (captured_tx_data == 8'h5A) begin
            $display("PASS: Transmitted correct byte 0x%02X", captured_tx_data);
            tests_passed++;
        end else begin
            $display("FAIL: Expected 0x5A, got 0x%02X", captured_tx_data);
            tests_failed++;
        end
        
        repeat(5) @(posedge clk);
        
        // ========================================
        // Test 3: Multiple bytes RX
        // ========================================
        $display("\n--- Test 3: Multiple bytes RX ---");
        begin
            logic [7:0] test_bytes [4] = '{8'h11, 8'h22, 8'h33, 8'h44};
            logic all_correct = 1;
            
            for (int i = 0; i < 4; i++) begin
                ftdi_send_byte(test_bytes[i]);
                if (rx_data != test_bytes[i]) begin
                    $display("FAIL: Byte %0d - Expected 0x%02X, got 0x%02X", i, test_bytes[i], rx_data);
                    all_correct = 0;
                end
                repeat(2) @(posedge clk);
            end
            
            if (all_correct) begin
                $display("PASS: All 4 bytes received correctly");
                tests_passed++;
            end else begin
                tests_failed++;
            end
        end
        
        repeat(5) @(posedge clk);
        
        // ========================================
        // Test 4: Multiple bytes TX
        // ========================================
        $display("\n--- Test 4: Multiple bytes TX ---");
        begin
            logic [7:0] test_bytes [4] = '{8'hAA, 8'hBB, 8'hCC, 8'hDD};
            logic [7:0] received;
            logic all_correct = 1;
            
            for (int i = 0; i < 4; i++) begin
                tx_data <= test_bytes[i];
                tx_valid <= 1'b1;
                ftdi_receive_byte(received);
                tx_valid <= 1'b0;
                
                if (received != test_bytes[i]) begin
                    $display("FAIL: Byte %0d - Expected 0x%02X, got 0x%02X", i, test_bytes[i], received);
                    all_correct = 0;
                end
                repeat(2) @(posedge clk);
            end
            
            if (all_correct) begin
                $display("PASS: All 4 bytes transmitted correctly");
                tests_passed++;
            end else begin
                tests_failed++;
            end
        end
        
        // ========================================
        // Summary
        // ========================================
        repeat(10) @(posedge clk);
        $display("\n========================================");
        $display("Test Summary: %0d passed, %0d failed", tests_passed, tests_failed);
        $display("========================================");
        
        if (tests_failed == 0)
            $display("ALL TESTS PASSED!");
        else
            $display("SOME TESTS FAILED!");
        
        $finish;
    end
    
    // Waveform dump
    initial begin
        $dumpfile("ftdi_fifo_tb.vcd");
        $dumpvars(0, ftdi_fifo_tb);
    end
    
    // Timeout watchdog
    initial begin
        #100000;
        $display("ERROR: Testbench timeout!");
        $finish;
    end

endmodule
