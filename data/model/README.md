# Model Asset Layout

`sim/run_xsim.sh` and the RTL expect pretrained model files under `data/model/`.

Required LUT file:

- `lut/sigContent.mif`

Required weight files:

- `weights/w_1_0.mif` through `weights/w_1_29.mif`
- `weights/w_2_0.mif` through `weights/w_2_19.mif`
- `weights/w_3_0.mif` through `weights/w_3_9.mif`

Required bias files:

- `bias/b_1_0.mif` through `bias/b_1_29.mif`
- `bias/b_2_0.mif` through `bias/b_2_19.mif`
- `bias/b_3_0.mif` through `bias/b_3_9.mif`

Input dataset files live separately under `data/mnist_digits_0_to_9/`.
