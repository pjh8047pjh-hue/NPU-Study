`timescale 1ns / 1ps
/*
 * maxFinder는 NPU_Top에서 image lane별로 1개씩, 총 4개 인스턴스된다.
 *
 * NPU_Top의 OUTPUT_SCAN 상태가 최종 10개 값을 i_data에 packing하고 i_valid를
 * 1 cycle pulse로 넣는다. 이 모듈은 여러 clock에 걸쳐 10개 값을 비교하고,
 * 가장 큰 값의 index를 o_data로 내보낸다.
 */
module maxFinder #(parameter numInput=10,parameter inputWidth=16)(
    input           i_clk,
    input [(numInput*inputWidth)-1:0]   i_data,
    input           i_valid,
    output reg [31:0]o_data,
    output  reg     o_data_valid
);

    reg [inputWidth-1:0] maxValue;
    reg [(numInput*inputWidth)-1:0] inDataBuffer;
    integer counter;

    always @(posedge i_clk)
    begin
        // 완료 valid는 scan 종료 시 1 cycle만 올라간다.
        o_data_valid <= 1'b0;
        if(i_valid)
        begin
            // 새 scan 시작: 0번 값을 초기 max로 잡고 counter는 1번부터 비교하게 둔다.
            maxValue <= i_data[inputWidth-1:0];
            counter <= 1;
            inDataBuffer <= i_data;
            o_data <= 0;
        end
        else if(counter == numInput)
        begin
            // 모든 입력 비교가 끝난 시점.
            counter <= 0;
            o_data_valid <= 1'b1;
        end
        else if(counter != 0)
        begin
            // counter가 가리키는 packed element를 현재 max와 비교한다.
            counter <= counter + 1;
            if(inDataBuffer[counter*inputWidth+:inputWidth] > maxValue)
            begin
                maxValue <= inDataBuffer[counter*inputWidth+:inputWidth];
                o_data <= counter;
            end
        end
    end

endmodule
