`timescale 1ns / 1ps
`include "include.v"

/*
 * TB_NPU_Top은 시뮬레이션 최상위 파일이다.
 *
 * 이 파일을 기준으로 한 연결 관계:
 *   TB_NPU_Top
 *     -> NPU_Top
 *        -> Weight_Bank
 *           -> Weight_Memory
 *        -> Bias_Bank
 *        -> Systolic_Array
 *           -> PE 16개
 *        -> Activation_Unit
 *           -> Sig_ROM
 *           -> ReLU
 *        -> Global_Buffer
 *        -> maxFinder 4개
 *
 * TB는 data/mnist_digits_0_to_9 아래의 digit_0~digit_9 binary 파일을
 * 순차적으로 읽어 DUT에 공급한다. 각 파일의 마지막 785번째 엔트리는 기대 label이며,
 * done 시점의 result_class_0와 비교해 PASS/FAIL을 출력한다.
 */
module TB_NPU_Top();

    localparam IDLE         = 0;
    localparam CALC_L1      = 1;
    localparam BUFFER_WR_L1 = 2;
    localparam CALC_L2      = 3;
    localparam BUFFER_WR_L2 = 4;
    localparam CALC_L3      = 5;
    localparam BUFFER_WR_L3 = 6;
    localparam OUTPUT_SCAN  = 7;
    localparam NUM_TESTS    = 10;

    // DUT 입력을 TB가 직접 구동하고, done/results는 DUT 출력으로 관찰한다.
    reg clk, rst_n;
    reg start_inference;
    reg [4*`dataWidth-1:0] input_pixels;
    reg input_valid;
    wire done;
    wire [31:0] results [3:0];

    // NPU_Top은 4개 이미지 lane을 병렬 처리할 수 있으므로 TB도 4개 메모리를 둔다.
    // 현재 dataset 연결은 lane0만 사용하고, img_mem_1~3은 0으로 유지한다.
    // 0~783은 픽셀, 784번은 기대 label이다.
    reg [`dataWidth-1:0] img_mem_0 [784:0];
    reg [`dataWidth-1:0] img_mem_1 [784:0];
    reg [`dataWidth-1:0] img_mem_2 [784:0];
    reg [`dataWidth-1:0] img_mem_3 [784:0];

    // 레이어별 중간 출력 표시용 TB 로컬 저장소이다.
    // 실제 DUT 포트가 아니라 dut 내부 Global_Buffer write 신호를 관찰해서 채운다.
    reg [`dataWidth-1:0] captured_l1_out [0:29];
    reg [`dataWidth-1:0] captured_l2_out [0:19];
    reg [`dataWidth-1:0] captured_l3_out [0:9];

    integer i;
    integer current_digit;
    integer pass_count;
    integer fail_count;
    integer log_fd;

    reg [3:0] prev_state;

    // 설계 최상위 DUT. 나머지 RTL 파일은 모두 NPU_Top 내부 인스턴스를 통해 연결된다.
    NPU_Top #(.dataWidth(`dataWidth)) dut (
        .clk(clk), .rst_n(rst_n), .start_inference(start_inference),
        .input_pixels(input_pixels), .input_valid(input_valid),
        .done_interrupt(done),
        .result_class_0(results[0]), .result_class_1(results[1]),
        .result_class_2(results[2]), .result_class_3(results[3])
    );

    // 10ns 주기 클록 생성.
    always #5 clk = ~clk;

    task automatic clear_input_memories;
        integer idx;
        begin
            for(idx=0; idx<=784; idx=idx+1) begin
                img_mem_0[idx] = 0;
                img_mem_1[idx] = 0;
                img_mem_2[idx] = 0;
                img_mem_3[idx] = 0;
            end
        end
    endtask

    task automatic clear_captured_outputs;
        integer idx;
        begin
            for(idx=0; idx<30; idx=idx+1) begin
                captured_l1_out[idx] = 0;
            end
            for(idx=0; idx<20; idx=idx+1) begin
                captured_l2_out[idx] = 0;
            end
            for(idx=0; idx<10; idx=idx+1) begin
                captured_l3_out[idx] = 0;
            end
        end
    endtask

    task automatic load_digit_image(input integer digit);
        begin
            clear_input_memories();
            clear_captured_outputs();

            $display("============================================================");
            $display("[TB] Loading digit_%0d", digit);
            if (log_fd != 0) begin
                $fdisplay(log_fd, "============================================================");
                $fdisplay(log_fd, "[TB] Loading digit_%0d", digit);
            end
            case (digit)
                0: $readmemb("../data/mnist_digits_0_to_9/digit_0_binary.txt", img_mem_0);
                1: $readmemb("../data/mnist_digits_0_to_9/digit_1_binary.txt", img_mem_0);
                2: $readmemb("../data/mnist_digits_0_to_9/digit_2_binary.txt", img_mem_0);
                3: $readmemb("../data/mnist_digits_0_to_9/digit_3_binary.txt", img_mem_0);
                4: $readmemb("../data/mnist_digits_0_to_9/digit_4_binary.txt", img_mem_0);
                5: $readmemb("../data/mnist_digits_0_to_9/digit_5_binary.txt", img_mem_0);
                6: $readmemb("../data/mnist_digits_0_to_9/digit_6_binary.txt", img_mem_0);
                7: $readmemb("../data/mnist_digits_0_to_9/digit_7_binary.txt", img_mem_0);
                8: $readmemb("../data/mnist_digits_0_to_9/digit_8_binary.txt", img_mem_0);
                9: $readmemb("../data/mnist_digits_0_to_9/digit_9_binary.txt", img_mem_0);
                default: begin
                    $display("[TB] ERROR: unsupported digit %0d", digit);
                    $finish;
                end
            endcase
            $display("[TB] Expected label in file: %0d", img_mem_0[784]);
            if (log_fd != 0) begin
                $fdisplay(log_fd, "[TB] Expected label in file: %0d", img_mem_0[784]);
            end

            if (img_mem_0[784] != digit) begin
                $display("[TB] WARNING: file label %0d does not match digit_%0d filename", img_mem_0[784], digit);
                if (log_fd != 0) begin
                    $fdisplay(log_fd, "[TB] WARNING: file label %0d does not match digit_%0d filename", img_mem_0[784], digit);
                end
            end
        end
    endtask

    task automatic run_single_digit(input integer digit);
        begin
            current_digit = digit;
            load_digit_image(digit);

            // 새 inference마다 DUT를 reset해서 DONE 상태와 내부 counter를 초기화한다.
            rst_n = 0;
            start_inference = 0;
            input_pixels = 0;
            input_valid = 0;
            prev_state = IDLE;

            repeat(10) @(posedge clk);
            rst_n = 1;
            repeat(2) @(posedge clk);

            start_inference = 1;
            @(posedge clk);
            start_inference = 0;

            wait(done == 1'b1);

            $display("============================================================");
            $display("[TB] Inference DONE for digit_%0d at time %0t", digit, $time);
            if (log_fd != 0) begin
                $fdisplay(log_fd, "[TB] Inference DONE for digit_%0d at time %0t", digit, $time);
            end

            // maxFinder 결과가 안정될 시간을 조금 더 준다.
            repeat(20) @(posedge clk);

            $display("------------------------------------------------------------");
            $display("[TB] [Image 0] Result: %0d | Expected: %0d", results[0], img_mem_0[784]);
            if (log_fd != 0) begin
                $fdisplay(log_fd, "------------------------------------------------------------");
                $fdisplay(log_fd, "[TB] [Image 0] Result: %0d | Expected: %0d", results[0], img_mem_0[784]);
            end
            if (results[0] == img_mem_0[784]) begin
                $display("[TB] >>> PASS <<<");
                if (log_fd != 0) begin
                    $fdisplay(log_fd, "[TB] >>> PASS <<<");
                end
                pass_count = pass_count + 1;
            end else begin
                $display("[TB] >>> FAIL <<<");
                if (log_fd != 0) begin
                    $fdisplay(log_fd, "[TB] >>> FAIL <<<");
                end
                fail_count = fail_count + 1;
            end
            $display("============================================================\n");
            if (log_fd != 0) begin
                $fdisplay(log_fd, "============================================================\n");
            end
        end
    endtask

    initial begin : TB_MAIN
        integer test_idx;

        clk = 0;
        rst_n = 0;
        start_inference = 0;
        input_valid = 0;
        input_pixels = 0;
        prev_state = IDLE;
        current_digit = -1;
        pass_count = 0;
        fail_count = 0;
        log_fd = $fopen("tb_results.log", "w");

        clear_input_memories();
        clear_captured_outputs();

        repeat(2) @(posedge clk);

        for(test_idx=0; test_idx<NUM_TESTS; test_idx=test_idx+1) begin
            run_single_digit(test_idx);
        end

        $display("============================================================");
        $display("[TB] Summary: PASS=%0d | FAIL=%0d", pass_count, fail_count);
        $display("============================================================");
        if (log_fd != 0) begin
            $fdisplay(log_fd, "============================================================");
            $fdisplay(log_fd, "[TB] Summary: PASS=%0d | FAIL=%0d", pass_count, fail_count);
            $fdisplay(log_fd, "============================================================");
            $fclose(log_fd);
        end
        $finish;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            prev_state <= IDLE;
            input_pixels <= 0;
            input_valid <= 0;
        end else begin
            // 이전 state를 저장해 레이어 종료 전이를 감지한다.
            prev_state <= dut.state;

            // Layer1 계산 중에는 dut.k_cnt를 픽셀 주소로 사용한다.
            // packing 순서: {img3, img2, img1, img0}; Systolic_Array lane unpack과 맞춘다.
            if (dut.state == CALC_L1) begin
                if (dut.k_cnt < 784) begin
                    input_pixels <= {img_mem_3[dut.k_cnt], img_mem_2[dut.k_cnt], img_mem_1[dut.k_cnt], img_mem_0[dut.k_cnt]};
                    input_valid <= 1;
                end else begin
                    input_pixels <= 0;
                    input_valid <= 0;
                end
            end else begin
                input_pixels <= 0;
                input_valid <= 0;
            end

            // Capture logic: 계층 참조로 DUT 내부 buffer write를 관찰한다.
            // 현재 dataset 연결은 lane0 중심이므로 image0 주소 영역만 저장한다.
            if (dut.state == BUFFER_WR_L1 && dut.buf_wen && dut.buf_w_addr < 30) begin
                captured_l1_out[dut.buf_w_addr] = dut.buf_w_data;
            end

            if (prev_state == BUFFER_WR_L1 && dut.state == CALC_L2) begin
                $display("\n============================================================");
                $display("[TB] Digit %0d Layer 1 Calculation Complete!", current_digit);
                $write("[ ");
                for(i=0; i<30; i=i+1) begin
                    $write("%d ", $signed(captured_l1_out[i]));
                    if ((i+1)%10 == 0 && i != 29) $write("\n  ");
                end
                $write(" ]\n");
                $display("============================================================\n");
            end

            if (dut.state == BUFFER_WR_L2 && dut.buf_wen && dut.buf_w_addr < 20) begin
                captured_l2_out[dut.buf_w_addr] = dut.buf_w_data;
            end

            if (prev_state == BUFFER_WR_L2 && dut.state == CALC_L3) begin
                $display("\n============================================================");
                $display("[TB] Digit %0d Layer 2 Calculation Complete!", current_digit);
                $write("[ ");
                for(i=0; i<20; i=i+1) begin
                    $write("%d ", $signed(captured_l2_out[i]));
                    if ((i+1)%10 == 0 && i != 19) $write("\n  ");
                end
                $write(" ]\n");
                $display("============================================================\n");
            end

            if (dut.state == BUFFER_WR_L3 && dut.buf_wen && dut.buf_w_addr < 10) begin
                captured_l3_out[dut.buf_w_addr] = dut.buf_w_data;
            end

            if (prev_state == BUFFER_WR_L3 && dut.state == OUTPUT_SCAN) begin
                $display("\n============================================================");
                $display("[TB] Digit %0d Layer 3 Calculation Complete!", current_digit);
                $write("[ ");
                for(i=0; i<10; i=i+1) begin
                    $write("%d ", $signed(captured_l3_out[i]));
                    if ((i+1)%10 == 0 && i != 9) $write("\n  ");
                end
                $write(" ]\n");
                $display("============================================================\n");
            end
        end
    end

endmodule
