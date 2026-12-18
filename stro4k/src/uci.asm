section .text

%ifndef EXPORT_SYSV
global _start

read1:
    push 1
    pop rdx

    ; read

; count - rdx
read:
    xor eax, eax ; read syscall
    push rax ; buf

    xor edi, edi ; stdin

    push rsp
    pop rsi ; pointer

    syscall

    pop rax
    ret

; returns the written string in rax
write8:
    push rdx

    push 1
    pop rax ; syscall 1
    mov edi, eax ; stdout fd

    push 8
    pop rdx

    push rsp
    pop rsi

    syscall

    pop rax
    ret



_start:
    ; wait the 'u' in uci. The 'ci\n' will be read later
.uci_read_loop:
    call read1

    ; write uciok
    mov rdx, `uciok  \n`
    call write8

    mov rsp, THREAD_STACKS + (NUM_THREADS * THREAD_STACK_SIZE) - (MAX_BOARDS * Board_size) - Search_size

    ; set up startpos and pointer to positions
    ; the last bytes are already 0
    lea rdi, [rsp + Search_size]
    mov qword [rsp], rdi
    lea rsi, [STARTPOS]

    push 116
    pop rcx
    rep movsb

.read_until_newline:
    call read1
    cmp al, `\n`
    jne .read_until_newline
.uci_loop_head:

    call read1
    cmp al, 'i'
    ja .not_isready_or_go
    jb .go

    ; isready
    mov rdx, `readyok\n`
    call write8
    ; write8 returns the string in rax, so al = 'r', which is > 'q'
    ; jmp .read_until_newline
.not_isready_or_go:
    cmp al, 'q'
    jb .position
    ja .read_until_newline ; ucinewgame

    ; quit - the 'uit' will be not be read
.exit:
    push EXIT_SYSCALL
    pop rax
    xor edi, edi
    syscall
.go:
    mov eax, CLOCK_GETTIME_SYSCALL
    push CLOCK_MONOTONIC
    pop rdi
    lea rsi, [rsp + Search.start_time]
    syscall

    ; load w/b
    mov bl, 'w',
    mov rsi, qword [rsp]
    cmp byte [rsi + Board.side_to_move], 0
    je .go_white_move
    mov bl, 'b'
.go_white_move:


    ; find 'w/btime', 'w/binc'
    mov bh, 5
.go_find_time_head:
    call read1
    cmp al, bl
    jne .go_find_time_head

    ; rdx = 1 from read1
    mov dl, bh
    call read

    xor ebp, ebp
.go_read_number_loop_head:
    call read1
    cmp al, ' ' ; check for space or new line
    jbe .go_read_number_end

    imul ebp, ebp, 10
    lea ebp, [rbp + rax - '0']
    jmp .go_read_number_loop_head
.go_read_number_end:
    push rbp
    dec bh
    jpo .go_find_time_head

    jmp .go_read_until_newline_start
.go_read_until_newline_head:
    call read1
.go_read_until_newline_start:
    cmp al, `\n`
    jne .go_read_until_newline_head

    mov dword [RUNNING_WORKER_THREADS], 8000_0000h | (NUM_THREADS - 1)
    and qword [SEARCH_RESULT], 0

%if NUM_THREADS > 1
    ; create threads
    ; rbx - search
    mov rbx, THREAD_STACKS + THREAD_STACK_SIZE - MAX_BOARDS * Board_size - Search_size
.create_thread_head:
    ; copy the boards
    lea rsi, [rsp + Search_size + 16]
    mov rcx, qword [rsp + 16]
    sub rcx, rsi

    lea rdi, [rbx + Search_size]
    rep movsb

    mov qword [rbx], rdi
    push 116
    pop rcx
    rep movsb ; copy the current position

    ; clone the thread
    push CLONE_SYSCALL
    pop rax
    
    mov edi, CLONE_VM | CLONE_FS | CLONE_FILES | CLONE_SIGHAND | CLONE_THREAD

    ; new stack
    ; mov rsi, rbx
    push rbx
    pop rsi
    syscall

    test eax, eax
    jnz .no_thread_search

    or qword [rbx + Search.min_search_time], -1
    or qword [rbx + Search.max_search_time], -1

    call root_search

    lock dec dword [rbx + RUNNING_WORKER_THREADS - SEARCH_RESULT]
    jmp .exit
.no_thread_search:
    
    add rbx, THREAD_STACK_SIZE
    cmp rbx, rsp
    jb .create_thread_head
%endif
    ; Calculate time
    pop rdx
    pop rsi

    mov rbx, rsp

    imul rcx, rsi, 89136
    imul rax, rdx, 574008
    add rcx, rax
    mov qword [rbx + Search.max_search_time], rcx

    imul rcx, rsi, 34882
    imul rax, rdx, 10483
    add rcx, rax
    mov qword [rbx + Search.min_search_time], rcx

    call root_search

.go_wait_for_threads:
    lock and dword [rbx + RUNNING_WORKER_THREADS - SEARCH_RESULT], 7FFF_FFFFh
    jnz .go_wait_for_threads

    mov rdx, "bestmove"
    call write8

    mov ecx, dword [rbx + 4]
    xor ecx, dword [rbx + MOVE_FLIP - SEARCH_RESULT]

    mov eax, 07070707h
    pdep eax, ecx, eax
    add eax, "a1a1"

    shl rax, 8
    mov al, ' '
    push rax
    test ch, PROMO_FLAG << 4

    jz .print_move_no_promo
    mov eax, "nbrq"
    shr ecx, 9

    and cl, 11000b
    shr eax, cl
.print_move_no_promo:
    mov byte [rsp + 5], al
    mov word [rsp + 6], ` \n`
    pop rdx
    call write8
    jmp .uci_loop_head

.position:
    ; read 16 bytes
    ; 'osition startpos'
    mov dl, 8 ; dl is 1 from read1
    times 2 call read
    ; times 16 call read1

    ; rbx - game
    push rsp
    pop rbx

    ; reset game to startpos
    lea rsi, [rsp + Search_size]
    mov qword [rbx], rsi

    and dword [MOVE_FLIP], 0

    ; check if there ane any moves
    call read1
    cmp al, `\n`
    je .uci_loop_head

    ; read 'moves '
    mov dl, 6 ; edx is 1 from read1
    call read
    ; times 6 call read1

    sub rsp, 1024 + 128 ; allocate memory for moves
.position_make_moves:
    mov dl, 4 ; edx is 6 from read or 1 from read1
    call read

    sub eax, 'a1a1' ; little endian, so the 'a' of the origin comes first

    ; ebp - squares of move
    mov ebp, 07070707h
    pext ebp, eax, ebp

    xor ebp, dword [MOVE_FLIP]
    xor dword [MOVE_FLIP], 7070o

    mov rsi, qword [rbx]
    mov rdi, rsp
    call gen_moves

.position_find_move_head:
    sub rdi, 4
    movzx edx, word [rdi]
    mov ecx, edx
    and ch, 00001111b
    cmp ecx, ebp
    ; if we go past the end, then the move was illegal
    ; or there was a bug and it's just too bad
    jne .position_find_move_head

    test dh, PROMO_FLAG << 4
    jz .position_promo_end

    ; dx must contain a knight promo because it is the last to be generated
    push rdx
    call read1
    pop rdx

    cmp al, 'n'
    je .position_knight_promo
    jb .position_bishop_promo
    or dh, 0010_0000b
    cmp al, 'q'
    jne .position_promo_end
.position_bishop_promo:
    or dh, 0001_0000b
.position_knight_promo:
.position_promo_end:
    call game_make_move

    call read1
    cmp al, `\n`
    jne .position_make_moves
.position_end:
    add rsp, 1024 + 128
    jmp .uci_loop_head

%endif
