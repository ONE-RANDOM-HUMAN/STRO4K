section .text

; rdi - buffer (allows the use of stosd)
; rsi - position
gen_moves:
    push rbx
    push rbp

    ; r9 - occ
    mov r9, qword [rsi + Board.side_occ]
    xor r9, qword [rsi + Board.enemy_occ]

    ; r10 - side
    ; rsi - pieces
    mov r10, qword [rsi + Board.side_occ]

    lea rcx, [move_fns + 8]
    mov ebx, 5
.piece_moves_head:
    mov r12, qword [rsi + 8 * rbx]
.serialise_end:
.gen_piece_head:
    blsi r8, r12
    jz .gen_piece_end
    xor r12, r8

    call rcx

    andn rbp, r10, rax
    tzcnt rdx, r8
.serialise_head:
    tzcnt rax, rbp
    jc .serialise_end
    btr rbp, rax

    bt r9, rax
    jnc .serialise_no_capture

    mov ah, CAPTURE_FLAG >> 2
.serialise_no_capture:
    shl eax, 6
    ; or eax, edx
    add eax, edx
    stosd

    jmp .serialise_head

.gen_piece_end:
    sub rcx, 2
    dec ebx
    jnz .piece_moves_head

    ; rax - pawns
    mov rax, qword [rsi]

    mov rdx, rax
    shl rdx, 8
    andn rdx, r9, rdx
    push rdx

    and edx, 00FF_0000h
    shl rdx, 8
    andn rdx, r9, rdx
    push rdx

    ; pawn attacks
    mov rdx, rax
    shl rdx, 9
    and rdx, qword [NOT_A_FILE]
    push rdx

    mov rdx, rax
    shl rdx, 7
    and rdx, qword [NOT_H_FILE]
    push rdx

    movzx edx, byte [rsi + Board.ep]
    cmp edx, 64
    je .no_ep

    mov rax, qword [rsp]
    bt rax, rdx
    jnc .no_ep_1

    mov eax, edx
    shl eax, 6
    lea eax, [rax + rdx + (EN_PASSANT_FLAG << 12) - 7]
    stosd
.no_ep_1:
    mov rax, qword [rsp + 8]
    bt rax, rdx
    jnc .no_ep_2

    mov eax, edx
    shl eax, 6
    lea eax, [rax + rdx + (EN_PASSANT_FLAG << 12) - 9]
    stosd
.no_ep_2:
.no_ep:

    ; attacks
    mov r8, qword [rsi + Board.enemy_occ]
    and qword [rsp], r8
    and qword [rsp + 8], r8

    mov ebx, 0810_0907h
.pawn_serialise_outer_head:
    pop rbp

.pawn_serialise_inner_head:
    tzcnt rax, rbp ; index
    jc .pawn_serialise_inner_end
    btr rbp, rax

    mov edx, eax
    shl eax, 6
    ; or eax, edx
    add eax, edx
    sub al, bl

    ; capture
    test bl, 1
    jz .pawn_serialise_no_capture

    or ah, CAPTURE_FLAG << 4
.pawn_serialise_no_capture:

    test bl, 10h
    jz .pawn_serialise_no_double_pawn_push
    or ah, DOUBLE_PAWN_PUSH_FLAG << 4
.pawn_serialise_no_double_pawn_push:

    ; promo
    cmp edx, 56
    jnae .pawn_serialise_no_promo
    or ah, (PROMO_FLAG << 4) | 30h

    stosd
    sub ah, 10h
    stosd
    sub ah, 10h
    stosd
    sub ah, 10h
.pawn_serialise_no_promo:
    stosd

    jmp .pawn_serialise_inner_head
.pawn_serialise_inner_end:
    shr ebx, 8
    jnz .pawn_serialise_outer_head

    ; castling
    movzx edx, byte [rsi + Board.castling]

    test r9b, 0b0000_1110
    jnz .no_queenside_castling

    test edx, 1
    jz .no_queenside_castling

    mov eax, (QUEENSIDE_CASTLE_FLAG << 12) | (2 << 6) | 4
    stosd

.no_queenside_castling:
    test r9b, 0b0110_0000
    jnz .no_kingside_castling

    test edx, 2
    jz .no_kingside_castling

    mov eax, (KINGSIDE_CASTLE_FLAG << 12) | (6 << 6) | 4
    stosd

.no_kingside_castling:

    pop rbp
    pop rbx
    ret


; r8 - gen (preserved)
; r9 - preserved
knight_moves:
    vmovdqu ymm7, yword [NOT_A_FILE]
    vpmovzxbq ymm1, dword [KNIGHT_SHIFTS]

%if AVX512 >= AVX512_SKYLAKEX
    vpbroadcastq ymm2, r8

    vpsllvq ymm4, ymm2, ymm1
    vpand ymm5, ymm2, ymm7
    vpsrlvq ymm5, ymm5, ymm1

    vpternlogq ymm5, ymm4, ymm7, 0F8h
%else
    vmovq xmm2, r8
    vpbroadcastq ymm2, xmm2

    vpsllvq ymm3, ymm2, ymm1
    vpand ymm4, ymm2, ymm7
    vpand ymm3, ymm3, ymm7
    vpsrlvq ymm4, ymm4, ymm1

    vpor ymm5, ymm4, ymm3
%endif
    jmp kogge_stone.or

; r8 - gen (preserved)
; r9 - occ (preserved)
queen_moves:
    call rook_moves
    xchg rax, rdx

    call bishop_moves
    or rax, rdx
    ret


move_fns:
move_fn_knight:
    jmp knight_moves
    %if $ - move_fn_knight != 2
    %error "knight jump not short"
    %endif

move_fn_bishop:
    jmp bishop_moves
    %if $ - move_fn_bishop != 2
    %error "bishop jump not short"
    %endif

move_fn_rook:
    jmp rook_moves
    %if $ - move_fn_rook != 2
    %error "rook jump not short"
    %endif

move_fn_queen:
    jmp queen_moves
    %if $ - move_fn_queen != 2
    %error "queen jump not short"
    %endif

move_fn_king:
    ; jmp king_moves
    ; %if $ - move_fn_king != 2
    ; %error "king jump not short"
    ; %endif
; r8 - gen (preserved)
; r9 - preserved
king_moves:
    mov rdx, r8
    shl rdx, 1
    and rdx, qword [NOT_A_FILE]

    mov rax, r8
    shr rax, 1
    and rax, qword [NOT_H_FILE]

    or rax, r8
    or rax, rdx

    mov rdx, rax
    shl rdx, 8
    or rax, rdx

    mov rdx, rax
    shr rdx, 8
    or rax, rdx

    ret

; r8 - gen (preserved)
; r9 - occ (preserved)
rook_moves:
    vmovdqu ymm7, yword [NOT_1ST_RANK]
    vpmovzxbq ymm1, dword [ROOK_SHIFTS]
    jmp kogge_stone

; r8 - gen (preserved)
; r9 - occ (preserved)
bishop_moves:
    vbroadcasti128 ymm7, oword [NOT_1ST_RANK]
    vpermq ymm5, yword [NOT_A_FILE], 50h
    vpand ymm7, ymm5, ymm7
    vpmovzxbq ymm1, dword [BISHOP_SHIFTS]
    
    ; jmp kogge_stone

; r8 - gen (preserved)
; r9 - occ (preserved)
; l_mask - xmm7,
; shifts - xmm1
kogge_stone:
%if AVX512 >= AVX512_SKYLAKEX
    vpbroadcastq ymm2, r8 ; gen
    vpbroadcastq ymm4, r9 ; occ

    vmovdqu ymm3, ymm1

    ; ymm6 - prop
    vpandn ymm6, ymm4, ymm7

    vprolvq ymm5, ymm2, ymm3
    vpternlogq ymm2, ymm6, ymm5, 0F8h

%rep 2
    vprolvq ymm5, ymm6, ymm3
    vpand ymm6, ymm5, ymm6
    vpaddq ymm3, ymm3, ymm3

    vprolvq ymm5, ymm2, ymm3
    vpternlogq ymm2, ymm6, ymm5, 0F8h
%endrep

    vprolvq ymm5, ymm2, ymm1
    vpand ymm5, ymm5, ymm7

%else
    vmovq xmm2, r8 ; gen
    vmovq xmm4, r9, ; occ
    vpbroadcastq ymm2, xmm2 ; gen
    vpbroadcastq ymm4, xmm4 ; occ

    ; ymm6 - prop
    vpandn ymm6, ymm4, ymm7

    ; ymm4 - right rotation
    vpxor xmm3, xmm3, xmm3
    vpsubq ymm4, ymm3, ymm1

    ; mask the shifts
    vpsllq ymm1, ymm1, 64 - 6
    vpsllq ymm4, ymm4, 64 - 6
    vpsrlq ymm1, ymm1, 64 - 6
    vpsrlq ymm4, ymm4, 64 - 6

    vpsllvq ymm3, ymm2, ymm1
    vpsrlvq ymm5, ymm2, ymm4
    vpor ymm5, ymm3, ymm5
    vpand ymm5, ymm6, ymm5
    vpor ymm2, ymm2, ymm5

%rep 2
    vpsllvq ymm3, ymm6, ymm1
    vpsrlvq ymm5, ymm6, ymm4
    vpor ymm5, ymm3, ymm5
    vpand ymm6, ymm5, ymm6
    vpaddq ymm1, ymm1, ymm1
    vpaddq ymm4, ymm4, ymm4


    vpsllvq ymm3, ymm2, ymm1
    vpsrlvq ymm5, ymm2, ymm4
    vpor ymm5, ymm3, ymm5
    vpand ymm5, ymm6, ymm5
    vpor ymm2, ymm2, ymm5
%endrep
    vpsrlq ymm1, ymm1, 2
    vpsrlq ymm4, ymm4, 2
    vpsllvq ymm3, ymm2, ymm1
    vpsrlvq ymm5, ymm2, ymm4
    vpor ymm5, ymm3, ymm5
    vpand ymm5, ymm5, ymm7

%endif
.or:
    vextracti128 xmm6, ymm5, 1
    vpor xmm7, xmm5, xmm6
    vpunpckhqdq xmm1, xmm7, xmm7

    vpor xmm1, xmm7, xmm1
    vmovq rax, xmm1
    ret

