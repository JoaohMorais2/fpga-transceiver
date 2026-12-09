# Modelo de referência: RRC por overlap-save com FFT

- Fonte: réplica do TX da FPGA — PRBS15, 16-QAM, N_SYM=8, níveis normalizados Q2.14; 8192 símbolos
- Filtro: RRC, roll-off 0.1, 257 coeficientes (64 símbolos), SpS = 4, coeficientes via `rrcFilterTaps` (eixo exato)

## 1. Qualidade do par RRC (ponto flutuante, OptiCommPy)

| Coeficientes gerados por | Fase ótima de amostragem | EVM após RRC casado |
|---|---|---|
| `rrcFilterTaps`, eixo t = (n − (K−1)/2)/SpS | 0 | -59.6 dB |
| `pulseShape` | 1 | -37.6 dB |

> O `pulseShape` monta o eixo de tempo com `linspace(-K // 2, K // 2, K)`. Em Python, `-257 // 2 = -129`, então o eixo vai de -129 a 128: o pulso fica deslocado e o passo vira 1.00391/SpS em vez de 1/SpS. Isso desalinha o par transmissor/receptor (fase ótima ≠ 0) e aumenta a EVM.

## 2. Custo por amostra de saída

| Método | Mult. reais/amostra | Amostras novas por bloco | Memória de bloco (palavras) |
|---|---|---|---|
| FIR direto (sobre os zeros) | 514.0 | - | - |
| FIR polifásico | 130.0 | - | - |
| Overlap-save NFFT=512 | 80.0 | 256 | 1024 |
|   + replicação de espectro (FFT de 128) | 51.0 | 256 | - |
| Overlap-save NFFT=1024 | 58.7 | 768 | 2048 |
|   + replicação de espectro (FFT de 256) | 37.3 | 768 | - |
| Overlap-save NFFT=2048 | 54.9 | 1792 | 4096 |
|   + replicação de espectro (FFT de 512) | 34.9 | 1792 | - |
| Overlap-save NFFT=4096 | 55.5 | 3840 | 8192 |
|   + replicação de espectro (FFT de 1024) | 35.2 | 3840 | - |
| Overlap-save NFFT=8192 | 57.8 | 7936 | 16384 |
|   + replicação de espectro (FFT de 2048) | 36.6 | 7936 | - |

**NFFT: 2048** (menor custo por amostra). NFFTs maiores reduzem pouco o custo e aumentam memória e latência (≈ NFFT amostras).

## 3. Conferência do algoritmo (ponto flutuante)

- `blockwiseFFTConv` (overlap-save, NFFT=2048) × `firFilter` (direto): diferença máx. 2.5e-15
- Replicação de espectro: FFT_2048(zeros intercalados) = FFT_512(símbolos) repetida 4×, diferença relativa 2.4e-16

## 4. Larguras de bits e escalonamento (11 estágios na FFT e 11 na IFFT)

Para cada largura de dados, busca o escalonamento (÷2 nos primeiros estágios) e os bits extras de saída `g` com maior SNR e nenhum overflow. Twiddles e H[k] em 18 bits.

| Dados (bits) | ÷2 na FFT | ÷2 na IFFT | Bits extras na saída | SNR vs. OptiCommPy |
|---|---|---|---|---|
| 16 | – | – | – | overflow em todos |
| 18 | 6 | 4 | 1 | 66.8 dB |
| 20 | 4 | 4 | 3 | 73.9 dB |
| 22 | 2 | 4 | 5 | 81.6 dB |
| 24 | 0 | 4 | 7 | 92.9 dB |

### Twiddles e H[k] (dados em 18 bits, escalonamento acima)

| Twiddle / H[k] (bits) | SNR |
|---|---|
| 10 | 51.1 dB |
| 12 | 61.1 dB |
| 14 | 65.9 dB |
| 16 | 66.7 dB |
| 18 | 66.8 dB |

## 5. Configuração recomendada (SNR-alvo 60 dB)

| Parâmetro | Valor |
|---|---|
| NFFT | 2048 (11 estágios) |
| Amostras novas por bloco (hop) | 1792 |
| Sobreposição descartada | 256 |
| Dados internos | 18 bits |
| Twiddles | 12 bits, Q1.11 |
| H[k] | 12 bits, H = H_q · 2^-8 |
| Escalonamento FFT (bit s = estágio s) | 11'b00000111111 |
| Escalonamento IFFT | 11'b00000001111 |
| Formato da saída | Q3.15 (18 bits) |
| Pico da saída | 2.006 (o formato comporta até 4) |
| SNR do ponto fixo vs. OptiCommPy | 61.1 dB |
| EVM após RRC casado | ponto flutuante -59.6 dB · ponto fixo -58.1 dB |
| Overflows | 0 |

Cada produto complexo = 4 multiplicações reais de 18 × 12 bits; cada uma cabe em 1 DSP48E2 (27×18).

## 6. Arquivos gerados

- `tw_fft_2048.mem`, `tw_ifft_2048.mem`: twiddles {im, re} (12 + 12 bits)
- `h_freq_bitrev_2048.mem`: H[k] em ordem bit-reversa {im, re} (12 + 12 bits)
- `fft_filter_params.svh`: parâmetros para o RTL
- `vec_in.mem` / `vec_out.mem`: 14336 amostras de entrada (16 bits) e saída esperada (18 bits)
- `fft_filter_ref.png`: pulso, espectro e sinal
