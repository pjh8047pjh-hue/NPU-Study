`timescale 1ns / 1ps
//debug point4
`include "include.v"
/*
 * NPU_Top은 TB_NPU_Top이 직접 인스턴스하는 DUT 최상위 모듈이다.
 *
 * TB_NPU_Top과의 포트 연결:
 *   clk/rst_n/start_inference : FSM 시작과 reset 제어
 *   input_pixels              : {img3,img2,img1,img0} 순서의 4개 이미지 lane 입력
 *   input_valid               : 현재 RTL에서는 포트만 있고 내부 제어에는 사용하지 않음
 *   done_interrupt            : OUTPUT_SCAN 후 완료 알림
 *   result_class_0~3          : 각 이미지 lane별 maxFinder 결과 class index
 *
 * 내부 모듈 연결:
 *   Weight_Bank     : 현재 layer/group/k_cnt에 맞는 4개 weight를 Systolic_Array에 공급
 *   Bias_Bank       : 현재 layer/group에 맞는 4개 bias를 Activation_Unit에 공급
 *   Systolic_Array  : 4개 image lane x 4개 neuron column의 MAC 수행
 *   Activation_Unit : PE 결과 하나와 bias 하나를 받아 activation 적용
 *   Global_Buffer   : 레이어 출력 저장 및 다음 레이어 입력 공급
 *   maxFinder       : 최종 10개 출력을 class index로 변환
 */
module NPU_Top #(
    parameter dataWidth = 8 
)(
    input clk,
    input rst_n,
    
    input start_inference,
    input [4*dataWidth-1:0] input_pixels,
    input input_valid,
    output reg done_interrupt,
    output [31:0] result_class_0,
    output [31:0] result_class_1,
    output [31:0] result_class_2,
    output [31:0] result_class_3
);

    // FSM은 각 레이어마다 MAC 계산(CALC)과 activation 결과 저장(BUFFER_WR)을 반복한다.
    localparam IDLE = 0, CALC_L1 = 1, BUFFER_WR_L1 = 2, 
               CALC_L2 = 3, BUFFER_WR_L2 = 4,
               CALC_L3 = 5, BUFFER_WR_L3 = 6, 
               OUTPUT_SCAN = 7, DONE = 8;
    
    reg [3:0] state;

    // k_cnt: 현재 레이어의 입력/weight 주소.
    // group_cnt: 4개 neuron씩 묶은 group index.
    // write_seq_cnt: 4x4 PE 출력 16개를 하나씩 activation/write하는 순서.
    reg [31:0] k_cnt;
    reg [31:0] group_cnt;
    reg [4:0]  write_seq_cnt; 
    
    // 현재 실행 중인 레이어의 메타 정보. state 전이 때마다 갱신된다.
    reg [31:0] cur_layer_num;
    reg [31:0] cur_input_len;
    reg [31:0] cur_neuron_total;
    reg cur_act_sel; 
    
    // Systolic_Array 제어 및 입력 bus.
    // sys_row_in은 4개 image/input activation, sys_col_in은 4개 weight를 담는다.
    reg pe_rst, pe_en;
    wire [4*4*2*dataWidth-1:0] array_out;
    reg [4*dataWidth-1:0] sys_col_in;
    reg [4*dataWidth-1:0] sys_row_in;
    
    wire [4*dataWidth-1:0] w_bank_out;
    wire [4*2*dataWidth-1:0] b_bank_out; 
    
    // Global_Buffer write/read 연결.
    // 주소 규칙은 모든 레이어에서 image_idx*32 + neuron_idx이다.
    reg buf_wen;
    reg [31:0] buf_w_addr;
    reg [dataWidth-1:0] buf_w_data;
    wire [dataWidth-1:0] buf_r_data [3:0];
    wire [31:0] buf_r_addr [3:0];
    

    wire [2*dataWidth-1:0] au_in_psum;
    wire [2*dataWidth-1:0] au_in_bias;
    wire [dataWidth-1:0] act_out_val;
    
    wire [2*dataWidth-1:0] pe_res_unpacked [3:0][3:0]; 
    wire [2*dataWidth-1:0] bias_unpacked [3:0]; 
    
    wire [2*dataWidth-1:0] debug_mul_00;

    wire [1:0] in_img_idx;
    wire [1:0] in_neu_idx;
    wire [4:0] delayed_seq_cnt;
    wire [1:0] wr_img_idx;
    wire [1:0] wr_neu_idx;
    wire [31:0] wr_global_neuron_idx; 

    // BUFFER_WR 상태에서 write_seq_cnt[3:2]는 image lane, [1:0]은 neuron column이다.
    // Activation_Unit/Sig_ROM 경로 지연을 맞추기 위해 실제 write 주소는 1 cycle delay된 값을 쓴다.
    assign in_img_idx = write_seq_cnt[3:2];
    assign in_neu_idx = write_seq_cnt[1:0];
    assign delayed_seq_cnt = write_seq_cnt - 1;
    assign wr_img_idx = delayed_seq_cnt[3:2];
    assign wr_neu_idx = delayed_seq_cnt[1:0];
    assign wr_global_neuron_idx = group_cnt * 4 + wr_neu_idx;

    // 공유 Activation_Unit에 넣을 PE 결과와 해당 neuron bias를 선택한다.
    assign au_in_psum = pe_res_unpacked[in_img_idx][in_neu_idx];
    assign au_in_bias = bias_unpacked[in_neu_idx];

    // Global_Buffer read 주소. CALC_L2/L3에서는 이전 레이어 출력 주소이고,
    // OUTPUT_SCAN에서는 최종 10개 class 값을 순서대로 읽는 주소이다.
    assign buf_r_addr[0] = (state == OUTPUT_SCAN) ? (0 * 32) + k_cnt : (0 * 32) + k_cnt;
    assign buf_r_addr[1] = (state == OUTPUT_SCAN) ? (1 * 32) + k_cnt : (1 * 32) + k_cnt;
    assign buf_r_addr[2] = (state == OUTPUT_SCAN) ? (2 * 32) + k_cnt : (2 * 32) + k_cnt;
    assign buf_r_addr[3] = (state == OUTPUT_SCAN) ? (3 * 32) + k_cnt : (3 * 32) + k_cnt;

    // --- Modules ---

    // Weight_Bank: 현재 layer/group/k_cnt에 해당하는 4개 weight를 선택한다.
    Weight_Bank #(.dataWidth(dataWidth)) wb (
        .clk(clk), .layer_idx(cur_layer_num), .neuron_group(group_cnt), .w_addr(k_cnt), .w_out_packed(w_bank_out)
    );
    
    // Bias_Bank: 현재 layer/group에 해당하는 4개 bias를 2*dataWidth로 sign-extend해 출력한다.
    Bias_Bank #(.dataWidth(dataWidth)) bb ( 
        .clk(clk), .layer_idx(cur_layer_num), .neuron_group(group_cnt), .b_out_packed(b_bank_out)
    );

    // Systolic_Array: 4개 image lane과 4개 neuron weight column의 모든 조합을 MAC한다.
    Systolic_Array #(.dataWidth(dataWidth)) sa (
        .clk(clk), .rst(pe_rst), .en(pe_en), .row_in(sys_row_in), .col_in(sys_col_in), .array_out(array_out),
        .debug_pe00_mul(debug_mul_00)
    );
    
    // Activation_Unit: 16개 PE 출력 중 하나를 순차 선택해 activation 결과를 만든다.
    Activation_Unit #(.dataWidth(dataWidth)) au (
        .clk(clk), .psum_in(au_in_psum), .bias_in(au_in_bias), .act_sel(cur_act_sel), .out(act_out_val)
    );
    
    // Global_Buffer: L1/L2/L3 출력 저장소이자 다음 레이어 입력 source이다.
    Global_Buffer #(.dataWidth(dataWidth)) gb (
        .clk(clk), .wen(buf_wen), .w_addr(buf_w_addr), .w_data(buf_w_data),
        .r_addr_0(buf_r_addr[0]), .r_addr_1(buf_r_addr[1]), .r_addr_2(buf_r_addr[2]), .r_addr_3(buf_r_addr[3]),
        .r_data_0(buf_r_data[0]), .r_data_1(buf_r_data[1]), .r_data_2(buf_r_data[2]), .r_data_3(buf_r_data[3])
    );
    
    // MaxFinder 입력 buffer. OUTPUT_SCAN에서 image별 10개 값을 packing한 뒤 valid pulse를 준다.
    reg [10*dataWidth-1:0] mf_in_data [3:0]; 
    reg mf_valid_pulse;
    wire [31:0] mf_out [3:0];
    wire [3:0] mf_out_valid;

    genvar img;
    generate
        for(img=0; img<4; img=img+1) begin : MAX_FINDER_GEN
            maxFinder #(.numInput(10), .inputWidth(dataWidth)) mf (
                .i_clk(clk), .i_data(mf_in_data[img]), .i_valid(mf_valid_pulse),
                .o_data(mf_out[img]), .o_data_valid(mf_out_valid[img])
            );
        end
    endgenerate

    assign result_class_0 = mf_out[0];
    assign result_class_1 = mf_out[1];
    assign result_class_2 = mf_out[2];
    assign result_class_3 = mf_out[3];

    // Systolic_Array와 Bias_Bank의 packed 출력을 2차원/1차원 배열처럼 쓰기 위해 unpack한다.
    genvar i, j;
    generate
        for(i=0; i<4; i=i+1) begin : UNPACK_IMG
            for(j=0; j<4; j=j+1) begin : UNPACK_NEURON
                assign pe_res_unpacked[i][j] = array_out[((i*4+j)+1)*2*dataWidth-1 : (i*4+j)*2*dataWidth];
            end
        end
        for(j=0; j<4; j=j+1) begin : UNPACK_BIAS
            assign bias_unpacked[j] = b_bank_out[(j+1)*2*dataWidth-1 : j*2*dataWidth];
        end
    endgenerate

    // --- Control FSM ---
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            k_cnt <= 0;
            group_cnt <= 0;
            write_seq_cnt <= 0;
            pe_rst <= 1;
            pe_en <= 0;
            buf_wen <= 0;
            done_interrupt <= 0;
            mf_valid_pulse <= 0;

            sys_row_in <= 0;
            sys_col_in <= 0;
            
        end else begin
            buf_wen <= 0;
            mf_valid_pulse <= 0;
            
            case(state)
                IDLE: begin
                    if(start_inference) begin
                        // Layer1 시작. 입력은 TB_NPU_Top이 구동하는 input_pixels에서 직접 받는다.
                        state <= CALC_L1;
                        cur_layer_num <= 1;
                        cur_input_len <= `numWeightLayer1; 
                        cur_neuron_total <= `numNeuronLayer1; 
                        cur_act_sel <= 0; 
                        k_cnt <= 0;
                        group_cnt <= 0;
                        pe_rst <= 1; 
                        sys_row_in <= 0;
                        sys_col_in <= 0;
                    end
                end
                
                CALC_L1: begin
                    // Layer1 MAC. k_cnt가 증가할 때마다 input_pixels와 w_bank_out이 PE 배열에 들어간다.
                    // Weight_Memory read가 동기식이라 k_cnt==0에서는 pe_en을 끄고 한 cycle 정렬한다.
                    pe_rst <= 0;
                    if (k_cnt == 0) pe_en <= 0;
                    else if (k_cnt <= cur_input_len) pe_en <= 1;
                    else pe_en <= 0;
                    
                    sys_row_in <= input_pixels;
                    sys_col_in <= w_bank_out;

                    if (k_cnt == cur_input_len + 1) begin
                        pe_en <= 0;
                        state <= BUFFER_WR_L1;
                        write_seq_cnt <= 0;
                    end else begin
                        k_cnt <= k_cnt + 1;
                    end
                end
                
                BUFFER_WR_L1: begin
                    // Layer1의 4x4 PE 결과를 하나씩 Activation_Unit에 통과시켜 Global_Buffer에 저장한다.
                    // neuron 수가 4의 배수가 아니면 wr_global_neuron_idx 검사로 tail column을 버린다.
                    if (write_seq_cnt > 0 && write_seq_cnt <= 16) begin
                        if (wr_global_neuron_idx < cur_neuron_total) begin 
                            // WRITE TO BUFFER 1
                            buf_wen <= 1;
                            buf_w_addr <= (wr_img_idx * 32) + wr_global_neuron_idx;
                            buf_w_data <= act_out_val; 
                        end
                    end

                    if (write_seq_cnt == 16) begin
                        if ((group_cnt + 1) * 4 >= cur_neuron_total) begin
                            // Layer1의 모든 neuron group 처리가 끝나면 Layer2 설정으로 전환한다.
                            state <= CALC_L2;
                            cur_layer_num <= 2;
                            cur_input_len <= `numNeuronLayer1; 
                            cur_neuron_total <= `numNeuronLayer2; 
                            cur_act_sel <= 0; 
                            group_cnt <= 0;
                            k_cnt <= 0;
                            pe_rst <= 1;
                        end else begin
                            state <= CALC_L1;
                            group_cnt <= group_cnt + 1;
                            k_cnt <= 0;
                            pe_rst <= 1;
                        end
                        write_seq_cnt <= 0;
                    end else begin
                        write_seq_cnt <= write_seq_cnt + 1;
                    end
                end
                
                CALC_L2: begin
                    // Layer2 MAC. 입력은 Global_Buffer에 저장된 Layer1 activation이다.
                    // buf_r_data[0:3]은 image lane 0~3의 같은 k_cnt neuron 값을 의미한다.
                    pe_rst <= 0;
                    if (k_cnt == 0) pe_en <= 0;
                    else if (k_cnt <= cur_input_len) pe_en <= 1;
                    else pe_en <= 0;

                    sys_row_in <= {buf_r_data[3], buf_r_data[2], buf_r_data[1], buf_r_data[0]};
                    sys_col_in <= w_bank_out;

                    if (k_cnt == cur_input_len + 1) begin
                         state <= BUFFER_WR_L2;
                         pe_en <= 0;
                         write_seq_cnt <= 0;
                    end else begin
                        k_cnt <= k_cnt + 1;
                    end
                end

                BUFFER_WR_L2: begin
                    // Layer2 activation 결과를 Layer1과 동일한 address layout으로 다시 저장한다.
                    if (write_seq_cnt > 0 && write_seq_cnt <= 16) begin
                        if (wr_global_neuron_idx < cur_neuron_total) begin
                            // WRITE TO BUFFER 2
                            buf_wen <= 1;
                            buf_w_addr <= (wr_img_idx * 32) + wr_global_neuron_idx; 
                            buf_w_data <= act_out_val;
                        end
                    end

                    if (write_seq_cnt == 16) begin
                        if ((group_cnt + 1) * 4 >= cur_neuron_total) begin
                            // Layer2의 모든 group이 끝나면 Layer3 설정으로 전환한다.
                            state <= CALC_L3;
                            cur_layer_num <= 3;
                            cur_input_len <= `numNeuronLayer2; 
                            cur_neuron_total <= `numNeuronLayer3; 
                            cur_act_sel <= 0; 
                            group_cnt <= 0;
                            k_cnt <= 0;
                            pe_rst <= 1;
                        end else begin
                            state <= CALC_L2;
                            group_cnt <= group_cnt + 1;
                            k_cnt <= 0;
                            pe_rst <= 1;
                        end
                        write_seq_cnt <= 0;
                    end else begin
                        write_seq_cnt <= write_seq_cnt + 1;
                    end
                end

                CALC_L3: begin
                    // Layer3 MAC. 입력은 Global_Buffer에 저장된 Layer2 activation이다.
                    pe_rst <= 0;
                    if (k_cnt == 0) pe_en <= 0;
                    else if (k_cnt <= cur_input_len) pe_en <= 1;
                    else pe_en <= 0;

                    sys_row_in <= {buf_r_data[3], buf_r_data[2], buf_r_data[1], buf_r_data[0]};
                    sys_col_in <= w_bank_out;
                    
                    if (k_cnt == cur_input_len + 1) begin
                         state <= BUFFER_WR_L3;
                         pe_en <= 0;
                         write_seq_cnt <= 0;
                    end else begin
                        k_cnt <= k_cnt + 1;
                    end
                end
                
                BUFFER_WR_L3: begin
                    // Layer3 출력 10개를 저장한다. 마지막 group 이후 OUTPUT_SCAN으로 이동한다.
                    if (write_seq_cnt > 0 && write_seq_cnt <= 16) begin
                        if (wr_global_neuron_idx < cur_neuron_total) begin
                            // WRITE TO BUFFER 3
                            buf_wen <= 1;
                            buf_w_addr <= (wr_img_idx * 32) + wr_global_neuron_idx;
                            buf_w_data <= act_out_val;
                        end
                    end
                    
                     if (write_seq_cnt == 16) begin
                         if ((group_cnt + 1) * 4 >= cur_neuron_total) begin
                            state <= OUTPUT_SCAN;
                            k_cnt <= 0;
                            
                        end else begin
                            state <= CALC_L3;
                            group_cnt <= group_cnt + 1;
                            k_cnt <= 0;
                            pe_rst <= 1;
                        end
                        write_seq_cnt <= 0;
                    end else begin
                        write_seq_cnt <= write_seq_cnt + 1;
                    end
                end
                
                OUTPUT_SCAN: begin
                    // image별 최종 10개 출력을 mf_in_data에 packing한다.
                    if (k_cnt < 10) begin
                        mf_in_data[0][k_cnt*dataWidth +: dataWidth] <= buf_r_data[0];
                        mf_in_data[1][k_cnt*dataWidth +: dataWidth] <= buf_r_data[1];
                        mf_in_data[2][k_cnt*dataWidth +: dataWidth] <= buf_r_data[2];
                        mf_in_data[3][k_cnt*dataWidth +: dataWidth] <= buf_r_data[3];
                    end
                    
                    if (k_cnt == 10) begin
                        // maxFinder를 시작한다. maxFinder 내부 scan 완료까지는 몇 cycle 더 필요하다.
                        mf_valid_pulse <= 1; // Start MaxFinder
                        state <= DONE;
                        done_interrupt <= 1;
                    end else begin
                        k_cnt <= k_cnt + 1;
                    end
                end
                
                DONE: begin
                   // Inference Complete
                end
            endcase
        end
    end

    // --- Debug Monitor ---
    `ifdef DEBUG
    integer d_i;
    always @(posedge clk) begin
        // Monitor Layer 1
        if (state == CALC_L1 && pe_en && group_cnt == 0) begin
            $display("[DUT_DEBUG_L1] Time=%0t | k=%d | Input=%d | Weight=%d | Mul=%d | Acc=%d", 
                     $time, k_cnt, 
                     $signed(sys_row_in[dataWidth-1:0]), 
                     $signed(sys_col_in[dataWidth-1:0]), 
                     $signed(debug_mul_00),
                     $signed(pe_res_unpacked[0][0]));
        end
        
        // [Modified] Monitor Layer 2 All Groups
        if (state == CALC_L2 && pe_en) begin
            // Check Groups 0, 1, 2...
            // Only print if global neuron idx is valid.
            // L2 has 20 neurons -> 5 groups (0 to 4).
            if (group_cnt <= 4) begin
                for(d_i=0; d_i<4; d_i=d_i+1) begin
                    $display("[DUT_DEBUG_L2_Grp%0d_N%0d] Time=%0t | k=%d | Input=%d | Weight=%d | Mul=%d | Acc=%d", 
                             group_cnt, 
                             group_cnt * 4 + d_i, // Global Neuron Index
                             $time, k_cnt, 
                             $signed(sys_row_in[dataWidth-1:0]), // Input (Img0)
                             $signed(sys_col_in[(d_i+1)*dataWidth-1 -: dataWidth]), // Weight for this column
                             // Calculate Mul for verification
                             $signed(sys_row_in[dataWidth-1:0]) * $signed(sys_col_in[(d_i+1)*dataWidth-1 -: dataWidth]),
                             $signed(pe_res_unpacked[0][d_i])); // Acc
                end
            end
        end
    end
    `endif

endmodule
