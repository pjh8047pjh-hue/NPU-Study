`timescale 1ns / 1ps
/*
 * Weight_Memory는 Weight_Bank가 neuron별로 생성하는 weight 저장 모듈이다.
 *
 * include.v에서 `pretrained가 정의되어 있으므로 현재 설정에서는 각 인스턴스가
 * weightFile을 $readmemb로 읽는 동기식 ROM처럼 동작한다. Weight_Bank는 같은
 * w_addr를 모든 Weight_Memory에 넣고, 그중 현재 neuron group의 4개 출력을 선택한다.
 */
module Weight_Memory #(parameter numWeight = 3, neuronNo=5,layerNo=1,addressWidth=10,dataWidth=16,weightFile="w_1_15.mif") 
    ( 
    input clk,
    input wen,
    input ren,
    input [addressWidth-1:0] wadd,
    input [addressWidth-1:0] radd,
    input [dataWidth-1:0] win,
    output reg [dataWidth-1:0] wout);
    
    reg [dataWidth-1:0] mem [numWeight-1:0];

    `ifdef pretrained
        // run_xsim.sh 기준으로 weightFile은 sim/ 기준 상대경로를 사용한다.
        initial
		begin
	        $readmemb(weightFile, mem);
	    end
	`else
        // `pretrained를 끄면 write 가능한 RAM처럼 사용할 수 있다.
		always @(posedge clk)
		begin
			if (wen)
			begin
				mem[wadd] <= win;
			end
		end 
    `endif
    
    // 동기식 read: ren=1일 때 radd 주소의 값이 다음 clk edge에서 wout으로 나온다.
    always @(posedge clk)
    begin
        if (ren)
        begin
            wout <= mem[radd];
        end
    end 
endmodule
