// Gerado por model/fft_filter_ref.py — não editar à mão
localparam int NFFT       = 2048;
localparam int NTAPS      = 257;
localparam int HOP        = 1792;
localparam int SPS        = 4;
localparam int IN_BITS    = 16;
localparam int DATA_BITS  = 18;
localparam int TW_BITS    = 12;
localparam int H_BITS     = 12;
localparam int H_SHIFT    = 8;
localparam int OUT_FRAC   = 15;
localparam logic [10:0] FFT_SCALE  = 11'b00000111111;
localparam logic [10:0] IFFT_SCALE = 11'b00000001111;
