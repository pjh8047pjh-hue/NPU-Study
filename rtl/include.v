//reference code 와 동일

/*
 * 공통 compile-time 설정 파일이다.
 *
 * TB_NPU_Top, NPU_Top, Weight_Bank, Bias_Bank, Activation_Unit 등이 이 파일을
 * include해서 layer 크기, activation 종류, sigmoid table 크기, fixed-point 관련
 * 폭 정보를 공유한다.
 */
`define pretrained
// 전체 network shape 및 data 폭.
`define numLayers 4
`define dataWidth 8

// Layer1: 입력 784개, neuron 30개, sigmoid activation.
`define numNeuronLayer1 30
`define numWeightLayer1 784
`define Layer1ActType "sigmoid"

// Layer2: 입력 30개, neuron 20개, sigmoid activation.
`define numNeuronLayer2 20
`define numWeightLayer2 30
`define Layer2ActType "sigmoid"

// Layer3: 입력 20개, neuron 10개, sigmoid activation.
`define numNeuronLayer3 10
`define numWeightLayer3 20
`define Layer3ActType "sigmoid"

// Layer4는 hardmax로 정의되어 있지만, 현재 RTL에서는 별도 weight layer가 아니라
// NPU_Top의 OUTPUT_SCAN + maxFinder가 hardmax 역할을 수행한다.
`define numNeuronLayer4 10
`define numWeightLayer4 10
`define Layer4ActType "hardmax"

// Activation_Unit/Sig_ROM/ReLU에서 쓰는 helper parameter.
`define sigmoidSize 10
`define weightIntWidth 4
