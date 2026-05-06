`timescale 1ns / 1ps
`include "include.v"
/*
 * Weight_Bank는 NPU_Top 내부에서 인스턴스된다.
 *
 * TB_NPU_Top 기준 연결:
 *   TB_NPU_Top -> NPU_Top -> Weight_Bank -> Weight_Memory
 *
 * NPU_Top이 layer_idx, neuron_group, w_addr를 주면, 이 모듈은 해당 layer의
 * 모든 neuron weight ROM을 같은 주소로 읽고 그중 neuron_group에 해당하는
 * 연속 4개 weight를 골라 Systolic_Array의 4개 column으로 보낸다.
 */
module Weight_Bank #(
    parameter dataWidth = 8
)(
    input clk,
    input [31:0] layer_idx,
    input [31:0] neuron_group,
    input [31:0] w_addr,
    
    output reg [4*dataWidth-1:0] w_out_packed
);

    // xsim runtime이 동적 파일명($sformatf)을 불안정하게 처리할 수 있어서,
    // neuron별 weight 파일을 layer별 flat 파일 하나로 합쳐 고정 경로에서 읽는다.
    reg [dataWidth-1:0] mem_l1 [0:`numNeuronLayer1*`numWeightLayer1-1];
    reg [dataWidth-1:0] mem_l2 [0:`numNeuronLayer2*`numWeightLayer2-1];
    reg [dataWidth-1:0] mem_l3 [0:`numNeuronLayer3*`numWeightLayer3-1];
    reg [dataWidth-1:0] w_l1 [`numNeuronLayer1-1:0];
    reg [dataWidth-1:0] w_l2 [`numNeuronLayer2-1:0];
    reg [dataWidth-1:0] w_l3 [`numNeuronLayer3-1:0];

    integer rd_i;

    initial begin
        $readmemb("../data/model/weights/w_l1_flat.mif", mem_l1);
        $readmemb("../data/model/weights/w_l2_flat.mif", mem_l2);
        $readmemb("../data/model/weights/w_l3_flat.mif", mem_l3);
    end

    always @(posedge clk) begin
        for (rd_i=0; rd_i<`numNeuronLayer1; rd_i=rd_i+1) begin
            if (w_addr < `numWeightLayer1) begin
                w_l1[rd_i] <= mem_l1[rd_i*`numWeightLayer1 + w_addr];
            end else begin
                w_l1[rd_i] <= 0;
            end
        end
        for (rd_i=0; rd_i<`numNeuronLayer2; rd_i=rd_i+1) begin
            if (w_addr < `numWeightLayer2) begin
                w_l2[rd_i] <= mem_l2[rd_i*`numWeightLayer2 + w_addr];
            end else begin
                w_l2[rd_i] <= 0;
            end
        end
        for (rd_i=0; rd_i<`numNeuronLayer3; rd_i=rd_i+1) begin
            if (w_addr < `numWeightLayer3) begin
                w_l3[rd_i] <= mem_l3[rd_i*`numWeightLayer3 + w_addr];
            end else begin
                w_l3[rd_i] <= 0;
            end
        end
    end
    
    reg [dataWidth-1:0] sel_w [0:3];
    reg [dataWidth-1:0] raw_w; 

    localparam L1 = 'd1;
    localparam L2 = 'd2;
    localparam L3 = 'd3;

    integer k;
    
    always @(*) begin
    
        // weight 선택
        for (k = 0; k < 4; k = k + 1) begin
            int idx;
            //idx = neuron_group*4 + k;
            idx = (neuron_group << 2) + k;   // multiply by 4 → HW-friendly shift
            raw_w = '0;
            // 위 idx 계산으로 neuron_group의 네 column 중 현재 column weight를 선택한다.
    
            // layer 선택
            // 현재 layer에서 선택된 neuron의 weight를 고른다.
            // neuron 개수를 넘어가는 tail column은 0으로 유지한다.
            case (layer_idx)
                L1: if (idx < `numNeuronLayer1) raw_w = w_l1[idx];
                L2: if (idx < `numNeuronLayer2) raw_w = w_l2[idx];
                L3: if (idx < `numNeuronLayer3) raw_w = w_l3[idx];
                default: raw_w = '0;
            endcase

            sel_w[k] = raw_w;
        end
    
        // weight 4개를 패킹
        // packing 순서는 Systolic_Array의 col_in unpack 순서와 맞춘다.
        // sel_w[0]은 column0, sel_w[3]은 column3으로 들어간다.
        w_out_packed = {sel_w[3], sel_w[2], sel_w[1], sel_w[0]};
    end

endmodule
