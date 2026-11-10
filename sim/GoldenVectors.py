def generate_golden_vectors(n, tap1_idx, tap2_idx, num_cycles, seed, filename):
    estado_atual = seed
    
    print(f"Gerando {filename} ({num_cycles} ciclos)...")
    
    with open(filename, 'w') as f:
        for _ in range(num_cycles):
            # Formata o estado atual como uma string binária com zeros à esquerda
            # Ex: para n=7 e valor 85, gera "1010101"
            estado_bin = f"{estado_atual:0{n}b}"
            
            # Escreve a linha no ficheiro (formato suportado pelo $readmemb do Verilog)
            f.write(f"{estado_bin}\n")
            
            # Extrai os bits correspondentes aos Taps físicos do RTL
            bit_a = (estado_atual >> tap1_idx) & 1
            bit_b = (estado_atual >> tap2_idx) & 1
            
            # Calcula a porta lógica XNOR para a realimentação
            feedback = 1 ^ (bit_a ^ bit_b)
            
            # Lógica sequencial (Shift Right):
            # 1. Desloca todos os bits uma posição para a direita (estado_atual >> 1)
            # 2. Insere o bit de feedback na posição mais significativa (MSB)
            # A máscara garante que os bits descartados não poluam a variável
            estado_atual = (feedback << (n - 1)) | (estado_atual >> 1)
            
    print(f"[{filename}] Concluído com sucesso!\n")


if __name__ == "__main__":
    print("Iniciando geração dos Golden Models (Padrão Xilinx XAPP210)...\n")

    # =========================================================================
    # PRBS-7 | Taps: 7, 6 | Índices Físicos SV: [0], [1]
    # Semente RTL: 7'b1010101 = 0x55 (85 em decimal)
    # Ciclos máximos: 2^7 - 1 = 127
    # =========================================================================
    generate_golden_vectors(n=7, tap1_idx=0, tap2_idx=1, num_cycles=127, 
                            seed=0x55, filename="golden_prbs7.txt")

    # =========================================================================
    # PRBS-15 | Taps: 15, 14 | Índices Físicos SV: [0], [1]
    # Semente RTL: 15'h5555 = 0x5555
    # Ciclos máximos: 2^15 - 1 = 32.767
    # =========================================================================
    generate_golden_vectors(n=15, tap1_idx=0, tap2_idx=1, num_cycles=32767, 
                            seed=0x5555, filename="golden_prbs15.txt")

    # =========================================================================
    # PRBS-23 | Taps: 23, 18 | Índices Físicos SV: [0], [5]
    # Semente RTL: 23'h555555 = 0x555555
    # Ciclos para teste truncado: 10.000
    # =========================================================================
    generate_golden_vectors(n=23, tap1_idx=0, tap2_idx=5, num_cycles=10000, 
                            seed=0x555555, filename="golden_prbs23.txt")

    # =========================================================================
    # PRBS-31 | Taps: 31, 28 | Índices Físicos SV: [0], [3]
    # Semente RTL: 31'h55555555 = 0x55555555
    # Ciclos para teste truncado: 10.000
    # =========================================================================
    generate_golden_vectors(n=31, tap1_idx=0, tap2_idx=3, num_cycles=10000, 
                            seed=0x55555555, filename="golden_prbs31.txt")
                            
    print("Todos os Golden Models foram gerados. Mova os ficheiros .txt para a raiz da simulação no Vivado.")