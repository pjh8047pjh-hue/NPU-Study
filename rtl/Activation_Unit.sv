`timescale 1ns / 1ps
//debug point2
`include "include.v"
/*
 * Activation_Unit은 NPU_Top 내부에서 1개만 인스턴스되어 16개 PE 출력을 순차 처리한다.
 *
 * NPU_Top이 BUFFER_WR 상태에서 PE partial sum 하나와 그 neuron의 bias 하나를 선택한다.
 * 이 모듈은 psum+bias를 만든 뒤 sigmoid 경로(Sig_ROM)와 ReLU 경로를 동시에 계산하고,
 * act_sel 값으로 최종 out을 선택한다.
 */
module Activation_Unit #(
    parameter dataWidth = 8
)(
    input clk,
    input [2*dataWidth-1:0] psum_in, 
    input [2*dataWidth-1:0] bias_in, 
    input act_sel, 
    output reg [dataWidth-1:0] out
);

    wire [2*dataWidth:0] bias_add_res;
    reg [2*dataWidth-1:0] sum_saturated;
    
    // Bias_Bank가 accumulator scale로 left-shift padding한 bias를 주므로 signed add를 사용한다.
    assign bias_add_res = $signed(psum_in) + $signed(bias_in);
    
    always @(*) begin
        begin
            // 현재 이름은 saturated이지만 실제 saturation 없이 하위 2*dataWidth bit를 유지한다.
            sum_saturated = bias_add_res[2*dataWidth-1:0];
        end
    end

    wire [dataWidth-1:0] sig_out;
    wire [dataWidth-1:0] relu_out;

    // sigmoid lookup table. 입력으로 sum의 상위 sigmoidSize bit를 사용한다.
    Sig_ROM #(
        .inWidth(`sigmoidSize), 
        .dataWidth(dataWidth)
    ) sig_inst (
        .clk(clk),
        .x(sum_saturated[2*dataWidth-1 -: `sigmoidSize]), 
        .out(sig_out)
    );

    // ReLU 경로도 병렬로 계산해 두고, 아래 mux에서 선택한다.
    ReLU #(
        .dataWidth(dataWidth),
        .weightIntWidth(`weightIntWidth)
    ) relu_inst (
        .clk(clk),
        .x(sum_saturated),
        .out(relu_out)
    );

    always @(*) begin
        // NPU_Top은 현재 구현된 L1/L2/L3에서 cur_act_sel=0으로 설정해 sigmoid를 고른다.
        if (act_sel == 1'b0) 
            out = sig_out;
        else 
            out = relu_out;
    end

endmodule
