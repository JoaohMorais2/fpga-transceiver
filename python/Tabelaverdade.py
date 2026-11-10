def gerar_tabela_verdade_lfsr7(num_ciclos):
    # estado inicial (seed)
    estado = [1, 0, 1, 0, 1, 0, 1] 
    
    print("Relógio | Reg 1 2 3 4 5 6 7 | Taps XNOR (7,6) | Novo Bit (Reg 1)")
    print("-" * 75)
    
    for relogio in range(num_ciclos):
        # Formatação 
        estado_str = " ".join(str(b) for b in estado)
        
        tap7 = estado[6]
        tap6 = estado[5]
        
        feedback = int(not(estado[6] ^ estado[5]))
        
        # Imprime a linha da tabela correspondente ao ciclo atual
        print(f"  {relogio:03d}   |  {estado_str}  |   ({tap7}, {tap6})    |     {feedback}")
        
        # Desloca o registrador para a direita e insere o novo bit calculado
        estado.insert(0, feedback)
        estado.pop()


gerar_tabela_verdade_lfsr7(15)
