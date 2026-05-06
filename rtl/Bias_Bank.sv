`timescale 1ns / 1ps
//debug point3
`include "include.v"
/*
 * Bias_Bank는 NPU_Top 내부에서 인스턴스된다.
 *
 * TB_NPU_Top 기준 연결:
 *   TB_NPU_Top -> NPU_Top -> Bias_Bank
 *
 * 각 layer/neuron bias는 b_<layer>_<neuron>.mif에서 1개 값으로 읽힌다.
 * NPU_Top이 layer_idx와 neuron_group을 주면, 이 모듈은 연속 4개 bias를
 * 선택하고 2*dataWidth로 sign-extend해서 Activation_Unit으로 전달한다.
 */
module Bias_Bank #(
    parameter dataWidth = 8
)(
    input clk,
    input [31:0] layer_idx,     
    input [31:0] neuron_group,  
    output reg [4*2*dataWidth-1:0] b_out_packed 
);

    // layer별 bias도 xsim 호환성을 위해 고정 경로의 flat 파일에서 읽는다.
    reg [dataWidth-1:0] w_b_l1 [`numNeuronLayer1-1:0];
    reg [dataWidth-1:0] w_b_l2 [`numNeuronLayer2-1:0];
    reg [dataWidth-1:0] w_b_l3 [`numNeuronLayer3-1:0];

    initial begin
        $readmemb("../data/model/bias/b_l1_flat.mif", w_b_l1);
        $readmemb("../data/model/bias/b_l2_flat.mif", w_b_l2);
        $readmemb("../data/model/bias/b_l3_flat.mif", w_b_l3);
    end

    reg [dataWidth-1:0] sel_b [3:0];
    integer k;

    always @(*) begin
        // neuron 개수가 4의 배수가 아닐 때 남는 column은 0 bias가 되도록 기본값을 둔다.
        sel_b[0] = 0; sel_b[1] = 0; sel_b[2] = 0; sel_b[3] = 0;
        
        // neuron_group*4+k가 실제 neuron index이다.
        case(layer_idx)
            1: begin
                for(k=0; k<4; k=k+1) begin
                    if ((neuron_group*4 + k) < `numNeuronLayer1) sel_b[k] = w_b_l1[neuron_group*4 + k];
                end
            end
            2: begin
                for(k=0; k<4; k=k+1) begin
                    if ((neuron_group*4 + k) < `numNeuronLayer2) sel_b[k] = w_b_l2[neuron_group*4 + k];
                end
            end
            3: begin
                for(k=0; k<4; k=k+1) begin
                    if ((neuron_group*4 + k) < `numNeuronLayer3) sel_b[k] = w_b_l3[neuron_group*4 + k];
                end
            end
        endcase
    end
    
    always @(posedge clk) begin
        // 선택된 4개 bias를 sign-extend한 뒤 packed bus로 등록한다.
        // NPU_Top의 bias_unpacked[j] slicing 순서와 맞춘다.
        b_out_packed <= { 
            {dataWidth{sel_b[3][dataWidth-1]}}, sel_b[3],
            {dataWidth{sel_b[2][dataWidth-1]}}, sel_b[2],
            {dataWidth{sel_b[1][dataWidth-1]}}, sel_b[1],
            {dataWidth{sel_b[0][dataWidth-1]}}, sel_b[0]
        };
    end

endmodule
