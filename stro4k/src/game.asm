default rel
section .text

; rdx - move
; carry flag indicates illegality
; Sets rsi to a pointer to the new board
; Preserves eax for null moves
game_make_move:
    ; make copy of board
    mov ecx, Board_size
    mov rsi, qword [rbx] ; rsi old board
    lea rdi, [rsi + rcx]

    rep movsb ; rsi - new board

    mov cl, 64
    test edx, edx
    jz .null_move

    push rbx
    push rdx

    ; ebx - flags
    mov ebx, edx
    shr ebx, 12

    ; eax - origin, ecx - dest
    call board_get_move_pieces

    ; dh - dest, dl - origin
    mov edi, 3F3Fh
    pdep edx, edx, edi

    ; reset 50 move rule
    test al, al ; test for pawn
    jz .fifty_moves_reset
    test bl, CAPTURE_FLAG
    jz .no_fifty_moves_reset
.fifty_moves_reset:
    mov byte [rsi + Board.fifty_moves], -1
.no_fifty_moves_reset:

    ; remove origin
    xor edi, edi
    bts rdi, rdx
    xor qword [rsi + Board.side_pieces + 8 * rax], rdi

    test bl, PROMO_FLAG
    jz .no_promo
    
    ; promo piece
    mov eax, ebx
    and al, 11b
    inc al
.no_promo:
    ; switch origin and dest
    xchg dl, dh

    ; set move index
    mov edi, eax
    shl eax, 6
    add al, dl

    cmp byte [rsi + Board.side_to_move], 0
    je .white_move_index

    xor al, 38h
.white_move_index:
    mov dword [rsi + Board.move_index], eax
    xchg eax, edi

    ; rdi - destination mask
    xor edi, edi
    bts rdi, rdx
    xor qword [rsi + 8 * rax], rdi

    cmp al, 5 ; king can't be promo piece, so al has not changed
    jne .no_king_move

    and byte [rsi + Board.castling], 1100b

    ; rbx - castle rook mask
    mov eax, 00001001b
    mov edi, 00011100b
    cmp ebx, QUEENSIDE_CASTLE_FLAG
    je .castle
    mov eax, 10100000b
    mov edi, 01110000b
    cmp ebx, KINGSIDE_CASTLE_FLAG
    jne .no_castle

.castle:
    xor qword [rsi + 24 + Board.side_pieces], rax
    jmp .king_move
.no_castle:
.no_king_move:
    ; rdi king area
    mov rdi, qword [rsi + 40 + Board.side_pieces]
.king_move:
    test bl, CAPTURE_FLAG
    jz .no_capture

    cmp bl, EN_PASSANT_FLAG
    jne .no_ep
    ; en passant

    ; edx - captured index
    mov eax, 3807h ; rank of origin, file of dest
    pext edx, edx, eax
    xor ecx, ecx ; 0 = pawn
.no_ep:
    ; remove the captured piece
    xor eax, eax
    bts rax, rdx
    xor qword [rsi + 8 * rcx + Board.enemy_pieces], rax
.no_capture:

    xor eax, eax
    mov ecx, 5
.update_colors_head_1:
    or rax, qword [rsi + Board.side_pieces + 8 * rcx]
    dec ecx
    jns .update_colors_head_1
    mov qword [rsi + Board.side_occ], rax

    xor eax, eax
    mov ecx, 5
.update_colors_head_2:
    or rax, qword [rsi + Board.enemy_pieces + 8 * rcx]
    dec ecx
    jns .update_colors_head_2
    mov qword [rsi + Board.enemy_occ], rax

    ; rdi - area
    call board_area_attacked_by
    pop rdx ; restore move
    pop rbx ; restore game

    ; Return with CF=1 for illegal move if edi is not 6
    cmp edi, 6
    jc .end

    ; rdi - origin
    xor edi, edi
    bts rdi, rdx
    
    ; al - origin square
    mov al, dl
    and al, 63
    shr edx, 6

    ; rdi - origin | dest
    bts rdi, rdx
    shr edx, 6

    ; cl - ep target - (origin + dest) / 2
    lea ecx, [rax + 32]

    cmp dl, DOUBLE_PAWN_PUSH_FLAG
    mov al, 64
    cmovne ecx, eax

    ; remove castling rights 
    mov rax, 8100_0000_0000_0081h
    pext rax, rdi, rax
    not al
    and byte [rsi + Board.castling], al

.null_move:
    ; set ep
    mov byte [rsi + Board.ep], cl

    ; update 50 move rule
    inc byte [rsi + Board.fifty_moves]

    ; flip board
    mov ecx, 5
.flip_board_head:
    mov rdi, qword [rsi + 8 * rcx]
    mov rdx, qword [rsi + 8 * rcx + Board.enemy_pieces]
    movbe qword [rsi + 8 * rcx], rdx
    movbe qword [rsi + 8 * rcx + Board.enemy_pieces], rdi

    dec ecx
    jns .flip_board_head

    mov rdi, qword [rsi + Board.side_occ]
    mov rdx, qword [rsi + Board.enemy_occ]
    movbe qword [rsi + Board.side_occ], rdx
    movbe qword [rsi + Board.enemy_occ], rdi

    ; swap castling
    imul edx, dword [rsi + Board.castling], 44h
    shr dl, 4
    mov byte [rsi + Board.castling], dl

    ; update side to move, clear CF
    xor byte [rsi + Board.side_to_move], 1

    ; update Game
    mov qword [rbx], rsi
.end:
    ret

; pieces - rsi
; move - rdx
; returns origin in eax, dest in ecx
; clobbers rax, rcx, rdi
board_get_move_pieces:
    mov ecx, 5
.loop_head_1:
    mov rdi, qword [rsi + 8 * rcx]
    bt rdi, rdx
    jc .end_1
    dec ecx
    jns .loop_head_1
.end_1:
    xor rsi, 48
    ror edx, 6
    xchg eax, ecx

    mov ecx, 5
.loop_head_2:
    mov rdi, qword [rsi + 8 * rcx]
    bt rdi, rdx
    jc .end_2
    dec ecx
    jns .loop_head_2
.end_2:
    xor rsi, 48
    rol edx, 6
    ret
    

; rsi - board
; returns value in NZ flag and al
board_is_check:
    mov rdi, qword [rsi + 40 + Board.side_pieces] ; king

; board - rsi
; area - rdi
; Returns attacker piece in edi and attacker squares in rax
; indicates that there is no attacker by edi = 6 and ZF=1
; interprets the occupied squares as white ^ black
; sets r10 to enemy pieces
board_area_attacked_by:
    ; cl - rotation
    mov cl, 7

    ; r10 - enemy pieces
    lea r10, [rsi + Board.enemy_pieces]

.custom_consts:
    ; r8 - area
    mov r8, rdi
    mov rax, rdi


    ; Using rotations instead of shifts here is safe because pawns are never
    ; on the 1st/8th ranks
    rol rdi, cl
    add ecx, 2
    rol rax, cl

    ; r9 - occ
    ; Usually, white and black pieces are disjoint and xor is equivalent to or,
    ; however using xor here allows a simpler SEE implementation
    mov r9, qword [rsi + Board.side_occ]
    xor r9, qword [rsi + Board.enemy_occ]

    and rax, qword [NOT_A_FILE]
    and rdi, qword [NOT_H_FILE]
    or rax, rdi

    lea rcx, [move_fns - 2]

    ; pawn attacks
    xor edi, edi
    jmp .piece_moves_start

.piece_moves_head:
    add rcx, 2
    inc edi
    cmp edi, 6
    je .end ; je = jz

    call rcx
.piece_moves_start:
    and rax, qword [r10 + 8 * rdi]
    jz .piece_moves_head
.end:
    ret

