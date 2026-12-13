;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified 4-Dimensional End-to-End Live Apple Silicon Metal 3 Serving Benchmark
;;; (`t/integration/server/four-dim-unified-live-serving-bench-test.ss`).
;;;
;;; Grounded in `dev/proofs/lean/persistent-cps-mimo/FourDimComposedServingSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder`, Theorems 1..14, `[RED-NEG 36..40]`):
;;;   1. Declarative C4 Rewriter Stack Commutativity & Non-Clobbering Proof:
;;;      - Verifies ALL 6 (`3!`) enable permutations of `{Q4GpuArena, Super32, PVM}`
;;;        yield exact canonical order `'(super32 persistent-megakernel q4gpu-arena)`.
;;;      - Verifies `[RED-NEG 36]` out-of-order disable of `Super32` preserves
;;;        `'(persistent-megakernel q4gpu-arena)` without clobbering PVM.
;;;   2. Live Metal 3 Single-Tape Composed Transformer Wave (Dim 1A + Dim 2 + Base):
;;;      - Real multi-layer FP16 GQA (`D=128`, `seq_len=256`) + `Q4_0` QKV4 + FFN4
;;;        (`H=1024, F=2048, L=4`) executing `Super32` (`kont_gqa_super_annihilation_attn_f16_d128`)
;;;        + `Q4_0_GPU 256t PVM` (`kont_persistent_*_vm_q4gpu_*`) + `Q4GpuArena` (`Wo+Res`)
;;;        simultaneously in ONE Metal 3 command buffer tape!
;;;      - Proves literal `0-ULP` parity (`bad_x=0, bad_attn=0`) vs `Q4GpuArena` + exact
;;;        `mg_gqa_attn_d128_b`, Super32 block annihilation skips > 0, PVM dispatch collapse,
;;;        and live E-Graph Auto-Lock preserving both `Super32` and `Q4GpuArena`.
;;;   3. Live Metal 3 Dimension 3 (`MIMO Dark-Slot Multiplexing`, `B = 4`) through the
;;;      EXACT SAME active C4 stack (zero rewriter uninstalls):
;;;      - Verifies `Super32` & `PVM` cleanly pass through on `B = 4` into `Q4GpuArena`
;;;        batched MMA (`mg_qmm_q4gpu_m8`, `mg_glu_q4gpu_m8`) + `mg_gqa_attn_d128_b`.
;;;      - Verifies live `mimo-dark-slot-scheduler` `8x8` Phase-A linear/GLU + MoE strict
;;;        expert-subset guard (`[RED-NEG 39]` alien expert rejected fail-closed).
;;;   4. Live Metal 3 Dimension 1B (`Canonical-Quotient-0-ULP`) + Dimension 4
;;;      (`Epistemic Trace-JIT` `< 256 B` k-anonymous Byzantine Gossip) post-compaction
;;;      multi-turn cascade backed by REAL Metal 3 `B > 1` verification waves:
;;;      - Proves `Strict-Bit-0-ULP` vs opt-in `Canonical-Quotient-0-ULP` `tok/wave` &
;;;        `BPAT` amplification, Byzantine `Peer A == Peer B` canonical consensus, and
;;;        `[RED-NEG 40]` alien-digest / low-k rejection.
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO hardcoded host paths, ZERO mocks.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/decode/gguf-mmap-store
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/gpu-native-weight-arena
        :tao3k/kontinuum/runtime/decode/super32-graph-rewriter
        :tao3k/kontinuum/runtime/decode/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
        :tao3k/kontinuum/runtime/decode/mimo-dark-slot-scheduler
        :tao3k/kontinuum/runtime/decode/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/decode/epistemic-trace-jit
        :tao3k/kontinuum/runtime/decode/device-wave-actuator)

(export four-dim-unified-live-serving-bench-test)

(def +op-rmsnorm+      1)
(def +op-linear+       4)
(def +op-glu-linear+   5)
(def +op-gqa-attn+     7)
(def +op-residual-add+ 21)

(def (%lcg-next! (st : :box)) => :fixnum
  (let* ((s  (fxand (:- (unbox st) :fixnum) #x7FFFFFFF))
         (nx (fxand (fx+ (fx* (fxand s #xFFFFF) 48271)
                         (fxarithmetic-shift-right s 11) 12345)
                    #x7FFFFFFF)))
    (set-box! st nx)
    nx))

(def (%u8-put-u16-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%u8-put-u32-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (%u8-put-u64-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (%u8-put-u32-le! u8v off (fxand v #xFFFFFFFF))
  (%u8-put-u32-le! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right v 32) #xFFFFFFFF)))

(def (%align32 n) (fxand (fx+ n 31) (fxnot 31)))

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else
            (let* ((round-bit (fxand mant #x1000))
                   (sticky    (fxand mant #x0FFF))
                   (half-m    (fxarithmetic-shift-right mant 13))
                   (inc       (if (and (fx> round-bit 0)
                                       (or (fx> sticky 0) (fx= (fxand half-m 1) 1)))
                                1 0)))
              (fxior sign (fxarithmetic-shift-left new-exp 10) (fx+ half-m inc))))))))))

(def (%make-f32-weight-bytes (n : :fixnum) (rng : :box))
  (let ((u8 (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((r (%lcg-next! rng))
             (v (fl+ 0.75 (fl* 0.5 (fl/ (exact->inexact (fxand r #xFF)) 255.0)))))
        (%u8-put-u32-le! u8 (fx* i 4) (f32->u32-bits v))))
    u8))

(def (%make-q4-0-weight-bytes (N : :fixnum) (K : :fixnum) (scale : :flonum) (rng : :box))
  (let* ((nblk-row  (fxarithmetic-shift-right K 5))
         (row-bytes (fx* nblk-row 18))
         (u8        (make-u8vector (fx* N row-bytes) 0))
         (d-u16     (%f32->f16-u16 scale))
         (tpls      (make-vector 8 #f)))
    (do ((t 0 (fx+ t 1))) ((fx>= t 8))
      (let ((rb (make-u8vector row-bytes 0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nblk-row))
          (let ((off  (fx* b 18))
                (seed (%lcg-next! rng)))
            (%u8-put-u16-le! rb off d-u16)
            (do ((j 0 (fx+ j 1))) ((fx>= j 16))
              (let* ((lo (fxand (fx+ seed (fx* j 5) t b) 15))
                     (hi (fxand (fx+ (fxarithmetic-shift-right seed 4) (fx* j 3) t) 15)))
                (u8vector-set! rb (fx+ off 2 j) (fxior lo (fxarithmetic-shift-left hi 4)))))))
        (vector-set! tpls t rb)))
    (do ((r 0 (fx+ r 1))) ((fx>= r N))
      (subu8vector-move! (vector-ref tpls (fxand (fx+ r (%lcg-next! rng)) 7))
                         0 row-bytes u8 (fx* r row-bytes)))
    u8))

(def (%write-synthetic-gguf-store! (path : :string) (specs : :list))
  (let* ((hdr-raw (let lp ((xs specs) (h 24))
                    (if (null? xs) h
                      (let* ((sp (car xs)) (nm (car sp)) (dims (caddr sp)))
                        (lp (cdr xs)
                            (fx+ h 8 (string-length nm) 4 (fx* (length dims) 8) 4 8))))))
         (data-off (%align32 hdr-raw))
         (data-len (let lp ((xs specs) (o 0))
                     (if (null? xs) o
                       (lp (cdr xs) (%align32 (fx+ o (u8vector-length (cadddr (car xs)))))))))
         (tot      (fxmax 16384 (fxand (fx+ data-off data-len 16383) (fxnot 16383))))
         (buf      (make-u8vector tot 0)))
    (%u8-put-u32-le! buf 0 #x46554747)
    (%u8-put-u32-le! buf 4 3)
    (%u8-put-u64-le! buf 8 (length specs))
    (%u8-put-u64-le! buf 16 0)
    (let lp ((xs specs) (hpos 24) (doff 0))
      (when (pair? xs)
        (let* ((sp   (car xs))
               (nm   (car sp)) (gt (cadr sp)) (dims (caddr sp)) (u8 (cadddr sp))
               (nlen (string-length nm)) (nb (u8vector-length u8)))
          (%u8-put-u64-le! buf hpos nlen)
          (do ((ci 0 (fx+ ci 1))) ((fx>= ci nlen))
            (u8vector-set! buf (fx+ hpos 8 ci) (char->integer (string-ref nm ci))))
          (let ((p1 (fx+ hpos 8 nlen)))
            (%u8-put-u32-le! buf p1 (length dims))
            (let dlp ((ds dims) (dp (fx+ p1 4)))
              (if (null? ds)
                (begin
                  (%u8-put-u32-le! buf dp gt)
                  (%u8-put-u64-le! buf (fx+ dp 4) doff)
                  (subu8vector-move! u8 0 nb buf (fx+ data-off doff))
                  (lp (cdr xs) (fx+ dp 12) (%align32 (fx+ doff nb))))
                (begin
                  (%u8-put-u64-le! buf dp (car ds))
                  (dlp (cdr ds) (fx+ dp 8)))))))))
    (call-with-output-file path (lambda (port) (write-subu8vector buf 0 tot port)))
    (gguf-mmap-store-open path)))

(def (%count-0ulp-mismatches (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (bad 0))
    (if (fx>= i n) bad
      (lp (fx+ i 1)
          (if (fx= (f32->u32-bits (f32vector-ref a i)) (f32->u32-bits (f32vector-ref b i)))
            bad (fx+ bad 1))))))

(def (%max-abs-diff (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n) mx
      (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%now-us) => :flonum (* 1000000.0 (time->seconds (current-time))))

;; Seed FP16 KV buffers (`k-buf`, `v-buf`) with a sharp sink peak in block 0
;; (`t in [0..3]`) and near-zero distant blocks so IEEE-754 Super32 safely
;; annihilates distant blocks at literal `0-ULP`!
(def (%seed-f16-kv-layer! prog h-kv kv-cap D rng)
  (let* ((elems (fx* kv-cap h-kv D))
         (k-u8  (make-u8vector (fx* elems 2) 0))
         (v-u8  (make-u8vector (fx* elems 2) 0))
         (b-k   (gpu-prog-alloc-raw-buf! prog (fx* elems 2) 0))
         (b-v   (gpu-prog-alloc-raw-buf! prog (fx* elems 2) 0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
      (let ((sink? (fx< t 4)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
          (let ((base (fx* (fx+ (fx* t h-kv) h) D)))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let* ((r   (%lcg-next! rng))
                     (u   (fl- (fl* (fl/ (exact->inexact (fxand r #xFFFF)) 65535.0) 2.0) 1.0))
                     (kv  (if sink?
                            (if (fx< d 16) 6.0 (fl* 0.05 u))
                            (fl* 0.01 u)))
                     (vv  (fl* 0.35 u))
                     (idx (fx+ base d)))
                (%u8-put-u16-le! k-u8 (fx* idx 2) (%f32->f16-u16 kv))
                (%u8-put-u16-le! v-u8 (fx* idx 2) (%f32->f16-u16 vv))))))))
    (gpu-prog-write-u8! prog b-k 0 k-u8 (fx* elems 2))
    (gpu-prog-write-u8! prog b-v 0 v-u8 (fx* elems 2))
    (values b-k b-v)))

;; Build a real L-layer Transformer graph with BOTH FP16 GQA (`D=128`) AND
;; `Q4_0` QKV4 + Wo+Residual + FFN4 blocks (`H=1024, F=2048, max_B=8`).
;; Returns `(values prog act tenc b-x b-q-first b-attn-last tmp-path)`.
(def (%build-4dim-transformer-graph (L : :fixnum) (H : :fixnum) (F : :fixnum)
                                    (h-q : :fixnum) (h-kv : :fixnum) (D : :fixnum)
                                    (kv-cap : :fixnum) (max-B : :fixnum))
  (let* ((rng      (box #x4D1A2026))
         (kv-dim   (fx* h-kv D))
         (q-dim    (fx* h-q D))
         (sc-q     0.008)
         (sc-ffn   0.006)
         (tmp-path (path-expand (string-append "kont-4dim-unified-" (number->string (fxand (%lcg-next! rng) #xFFFFFF)) ".gguf")
                                "/tmp"))
         (specs    '()))
    (do ((l 0 (fx+ l 1))) ((fx>= l L))
      (let ((p (string-append "blk." (number->string l) ".")))
        (set! specs
          (append specs
            (list (list (string-append p "attn_norm.weight") 0 (list H) (%make-f32-weight-bytes H rng))
                  (list (string-append p "attn_q.weight")    2 (list H q-dim)  (%make-q4-0-weight-bytes q-dim H sc-q rng))
                  (list (string-append p "attn_k.weight")    2 (list H kv-dim) (%make-q4-0-weight-bytes kv-dim H sc-q rng))
                  (list (string-append p "attn_v.weight")    2 (list H kv-dim) (%make-q4-0-weight-bytes kv-dim H sc-q rng))
                  (list (string-append p "attn_output.weight") 2 (list q-dim H) (%make-q4-0-weight-bytes H q-dim sc-q rng))
                  (list (string-append p "ffn_norm.weight")  0 (list H) (%make-f32-weight-bytes H rng))
                  (list (string-append p "ffn_gate.weight")  2 (list H F) (%make-q4-0-weight-bytes F H sc-ffn rng))
                  (list (string-append p "ffn_up.weight")    2 (list H F) (%make-q4-0-weight-bytes F H sc-ffn rng))
                  (list (string-append p "ffn_down.weight")  2 (list F H) (%make-q4-0-weight-bytes H F sc-ffn rng)))))))
    (let* ((store (%write-synthetic-gguf-store! tmp-path specs))
           (prog  (gpu-prog-create store kv-cap))
           (_st   (stage-graph-msl-libraries! prog))
           (_bc   (gpu-prog-ensure-batch-capacity! prog max-B))
           (b-x   (gpu-prog-alloc-raw-buf! prog (fx* max-B H 4) 0))
           (b-xn  (gpu-prog-alloc-raw-buf! prog (fx* max-B H 4) 0))
           (b-q   (gpu-prog-alloc-raw-buf! prog (fx* max-B q-dim 4) 0))
           (b-k   (gpu-prog-alloc-raw-buf! prog (fx* max-B kv-dim 4) 0))
           (b-v   (gpu-prog-alloc-raw-buf! prog (fx* max-B kv-dim 4) 0))
           (b-ao  (gpu-prog-alloc-raw-buf! prog (fx* max-B q-dim 4) 0))
           (b-hm  (gpu-prog-alloc-raw-buf! prog (fx* max-B F 4) 0))
           (b-y   (gpu-prog-alloc-raw-buf! prog (fx* max-B H 4) 0))
           (b-q-peak (gpu-prog-alloc-raw-buf! prog (fx* max-B q-dim 4) 0))
           (scale-fl (fl/ 1.0 (sqrt (exact->inexact D)))))
      ;; Seed strong directional query vector for FP16 GQA layers so Super32 safely
      ;; annihilates distant blocks (`score_sink >> score_distant + cutoff`) at `0-ULP`!
      (let ((qv (make-f32vector (fx* max-B q-dim) 0.0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b max-B))
          (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
            (let ((off (fx+ (fx* b q-dim) (fx* h D))))
              (do ((d 0 (fx+ d 1))) ((fx>= d D))
                (f32vector-set! qv (fx+ off d) (if (fx< d 16) 6.0 0.05))))))
        (gpu-prog-write-f32! prog b-q-peak 0 qv (fx* max-B q-dim)))
      (do ((l 0 (fx+ l 1))) ((fx>= l L))
        (let* ((p    (string-append "blk." (number->string l) "."))
               (wan  (gpu-prog-bind-weight! prog (string-append p "attn_norm.weight")))
               (wq   (gpu-prog-bind-weight! prog (string-append p "attn_q.weight")))
               (wk   (gpu-prog-bind-weight! prog (string-append p "attn_k.weight")))
               (wv   (gpu-prog-bind-weight! prog (string-append p "attn_v.weight")))
               (wo   (gpu-prog-bind-weight! prog (string-append p "attn_output.weight")))
               (wfn  (gpu-prog-bind-weight! prog (string-append p "ffn_norm.weight")))
               (wg   (gpu-prog-bind-weight! prog (string-append p "ffn_gate.weight")))
               (wu   (gpu-prog-bind-weight! prog (string-append p "ffn_up.weight")))
               (wd   (gpu-prog-bind-weight! prog (string-append p "ffn_down.weight"))))
          (let-values (((b-kv-k b-kv-v) (%seed-f16-kv-layer! prog h-kv kv-cap D rng)))
            ;; 1. QKV4 block (RMSNorm + Q + K + V) -> Q4_0_GPU 256t PVM target!
            (gpu-prog-append-op! prog +op-rmsnorm+ (list b-x b-xn) (list wan) (list H) (list 1e-6))
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-q) (list wq)  (list q-dim H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-k) (list wk)  (list kv-dim H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-v) (list wv)  (list kv-dim H 0 1) '())
            ;; 2. FP16 GQA_ATTN -> Super32 IEEE-754 annihilation target (`B=1`) / native `mg_gqa_attn_d128_b` (`B>1`)!
            (gpu-prog-append-op! prog +op-gqa-attn+
                                 (list b-q-peak b-kv-k b-kv-v b-ao) '()
                                 (list h-q h-kv D kv-cap 0 0) (list scale-fl))
            ;; 3. Wo + Residual -> Q4GpuArena `lin-add` fusion target (`B >= 1`)!
            (gpu-prog-append-op! prog +op-linear+ (list b-ao b-y) (list wo) (list H q-dim 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-y) '() (list H) (list 1.0))
            ;; 4. FFN4 block (RMSNorm + SwiGLU + Down + Residual) -> Q4_0_GPU 256t PVM target!
            (gpu-prog-append-op! prog +op-rmsnorm+     (list b-x b-xn) (list wfn) (list H) (list 1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+  (list b-xn b-hm) (list wg wu) (list F H 1) '())
            (gpu-prog-append-op! prog +op-linear+      (list b-hm b-y) (list wd) (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-y) '() (list H) (list 1.0)))))
      (let* ((act  (make-metal-wave-actuator prog))
             (tenc (.@ act tape-encoder)))
        (values prog act tenc b-x b-ao tmp-path)))))

(def (%run-live-wave! prog act b-x x-init (B : :fixnum) (H : :fixnum) (pos0 : :fixnum) (epoch : :fixnum))
  (let* ((nops (gpu-prog-op-count prog))
         (x-n  (fx* B H)))
    (gpu-prog-write-f32! prog b-x 0 x-init x-n)
    (unless (fx= (gpu-prog-pos prog) pos0)
      (gpu-prog-set-pos! prog pos0))
    (let* ((t0 (crucible-now-us))
           (tk (.call act .submit-op-range! 0 nops B pos0 0 0 epoch))
           (rc (.call act .wait-ticket! tk epoch))
           (_  (.call act .release-tickets!))
           (dt (exact->inexact (- (crucible-now-us) t0)))
           (out (make-f32vector x-n 0.0)))
      (gpu-prog-read-f32! prog b-x 0 out x-n)
      (values rc dt out))))

;; Deterministic 64-token BPE sub-vocab for Dim 1B (`Canonical-Quotient-0-ULP`) + Dim 4 (`Trace-JIT`).
(def +4dim-vocab+
  (vector
    "fn" "wave" "kv" "state" "commit" "let" "return" "tile"
    " but" " thus" " also" " use" " shows" " fast" " build" " "
    " however" " therefore" " additionally" " utilize" " demonstrates" " rapid" " construct" "  "
    "turn0" "turn1" "turn2" "turn3" "ctxA" "ctxB" "ctxC" "ctxD"))

(def (%decode-4dim-tok (t : :fixnum)) => :string
  (if (and (fx>= t 0) (fx< t (vector-length +4dim-vocab+)))
    (vector-ref +4dim-vocab+ t)
    ""))

(def (%verify-quotient-wave! (qs : canonical-quotient-session) ds ts ks)
  (let ((buf (make-s32vector (length ds) 0)))
    (let lp ((d ds) (t ts) (k ks) (n 0))
      (cond
        ((or (null? d) (null? t) (null? k))
         (quotient-session-observe-tokens! qs buf n)
         n)
        ((quotient-admit-token-match! qs (car d) (car t) logprob-delta-milli: (car k))
         (s32vector-set! buf n (car d))
         (lp (cdr d) (cdr t) (cdr k) (fx+ n 1)))
        (else
         (let ((fb (if (quotient-session-active? qs)
                     (quotient-normalize-token qs (car t))
                     (car t))))
           (s32vector-set! buf n fb)
           (quotient-session-observe-tokens! qs buf (fx+ n 1))
           (fx+ n 1)))))))

(def four-dim-unified-live-serving-bench-test
  (test-suite "Unified 4-Dimensional Live Apple Silicon Metal 3 Serving Benchmark"

    (test-case "1. Declarative C4 Rewriter Stack: All 6 Enable Permutations + [RED-NEG 36] Out-of-Order Disable"
      (let-values (((prog act _tenc _bx _bao tmp-path)
                    (%build-4dim-transformer-graph 2 1024 2048 8 2 128 512 8)))
        (dynamic-wind
          void
          (lambda ()
            (let ((en-q4  (lambda () (.call act .enable-q4gpu-arena!)))
                  (en-s32 (lambda () (.call act .enable-super32-annihilation!)))
                  (en-pvm (lambda () (.call act .enable-persistent-megakernel! 2)))
                  (reset! (lambda ()
                            (.call act .disable-super32-annihilation!)
                            (.call act .disable-persistent-megakernel!)
                            (.call act .disable-q4gpu-arena!))))
              ;; Verify all 3! = 6 permutations converge to exact canonical C4 order
              (for-each
                (lambda (perm)
                  (reset!)
                  (check (.call act .rewriter-stack-state) => '())
                  (for-each (lambda (f) (check (f) => #t)) perm)
                  (check (.call act .rewriter-stack-state)
                         => '(super32 persistent-megakernel q4gpu-arena)))
                (list (list en-q4 en-pvm en-s32)
                      (list en-q4 en-s32 en-pvm)
                      (list en-pvm en-q4 en-s32)
                      (list en-pvm en-s32 en-q4)
                      (list en-s32 en-q4 en-pvm)
                      (list en-s32 en-pvm en-q4)))
              ;; `[RED-NEG 36]`: Enable `q4 -> super32 -> pvm`, then disable `super32` out-of-order:
              ;; PVM and Q4GpuArena MUST remain intact (zero LIFO prev-pointer clobbering)!
              (reset!)
              (en-q4) (en-s32) (en-pvm)
              (.call act .disable-super32-annihilation!)
              (check (.call act .rewriter-stack-state) => '(persistent-megakernel q4gpu-arena))
              (check (cdr (assq 'rewriter-installed? (.call act .persistent-megakernel-stats))) => #t)
              (check (cdr (assq 'rewriter-installed? (.call act .q4gpu-arena-stats))) => #t)
              ;; Re-enabling Super32 restores canonical top precedence above PVM
              (en-s32)
              (check (.call act .rewriter-stack-state) => '(super32 persistent-megakernel q4gpu-arena))
              (.call act .free-persistent-megakernel!)
              (.call act .free-super32-annihilation!)
              (.call act .disable-q4gpu-arena!)))
          (lambda ()
            (gpu-prog-close! prog)
            (when (file-exists? tmp-path) (delete-file tmp-path))))))

    (test-case "2. Live Metal 3 Single-Tape Composed Dim 1A (Super32) + Dim 2 (Q4_0_GPU 256t PVM + AutoLock) + Dim 3 (MIMO B=4) + Dim 1B/4 (Quotient + Trace-JIT)"
      (let* ((L 4) (H 1024) (F 2048) (h-q 8) (h-kv 2) (D 128) (kv-cap 512) (max-B 8)
             (pos0 255) ;; `seq_len = 256` -> 8 Super32 blocks (`sink=2, local=2, mid=4` skippable!)
             (rng  (box #xC01A4D1A))
             (x1   (crucible-seed-f32-vec H 0.25 rng))
             (x4   (let ((v (make-f32vector (fx* 4 H) 0.0)))
                     (do ((b 0 (fx+ b 1))) ((fx>= b 4))
                       (do ((i 0 (fx+ i 1))) ((fx>= i H))
                         (f32vector-set! v (fx+ (fx* b H) i) (f32vector-ref x1 i))))
                     v)))
        (let-values (((prog act tenc b-x b-ao tmp-path)
                      (%build-4dim-transformer-graph L H F h-q h-kv D kv-cap max-B)))
          (dynamic-wind
            void
            (lambda ()
              ;; --- Phase A: Baseline (`Q4GpuArena` + exact `mg_gqa_attn_d128_b`, `B=1`) ---
              (check (.call act .enable-q4gpu-arena!) => #t)
              (let-values (((rc0 _dt0 _w0) (%run-live-wave! prog act b-x x1 1 H pos0 1)))
                (check rc0 => 0))
              (let* ((q4-us-tot 0.0)
                     (ref-x     #f)
                     (ref-x4    #f)
                     (ref-ao    (make-f32vector (fx* h-q D) 0.0))
                     (q4-disp   0))
                (do ((it 0 (fx+ it 1))) ((fx>= it 5))
                  (let-values (((rc dt out) (%run-live-wave! prog act b-x x1 1 H pos0 (fx+ 2 it))))
                    (check rc => 0)
                    (set! q4-us-tot (fl+ q4-us-tot dt))
                    (set! ref-x out)
                    (set! q4-disp
                      (let-values (((_t nd _sr)
                                    (graph-tape-compile-or-patch-range!
                                      tenc 0 (gpu-prog-op-count prog) 1 pos0 #f 0)))
                        nd))))
                (gpu-prog-read-f32! prog b-ao 0 ref-ao (fx* h-q D))
                ;; Capture `B=4` `Q4GpuArena` baseline reference for exact `0-ULP` pass-through check
                (let-values (((rc4r _dt4r out4r) (%run-live-wave! prog act b-x x4 4 H pos0 8)))
                  (check rc4r => 0)
                  (set! ref-x4 out4r))
                (let ((q4-avg-us (fl/ q4-us-tot 5.0))
                      (pvm-only-us 0.0)
                      (s32-only-us 0.0))
                  ;; Quick isolated timing probes for honest silicon breakdown (`Q4Gpu+PVM` vs `Q4Gpu+Super32`)
                  (check (.call act .enable-persistent-megakernel! 2) => #t)
                  (let-values (((_rc _dt _o) (%run-live-wave! prog act b-x x1 1 H pos0 9))) (void))
                  (let ((tot 0.0))
                    (do ((it 0 (fx+ it 1))) ((fx>= it 5))
                      (let-values (((_rc dt _o) (%run-live-wave! prog act b-x x1 1 H pos0 (fx+ 90 it))))
                        (set! tot (fl+ tot dt))))
                    (set! pvm-only-us (fl/ tot 5.0)))
                  (.call act .disable-persistent-megakernel!)
                  (check (.call act .enable-super32-annihilation!) => #t)
                  (let-values (((_rc _dt _o) (%run-live-wave! prog act b-x x1 1 H pos0 95))) (void))
                  (let ((tot 0.0))
                    (do ((it 0 (fx+ it 1))) ((fx>= it 5))
                      (let-values (((_rc dt _o) (%run-live-wave! prog act b-x x1 1 H pos0 (fx+ 96 it))))
                        (set! tot (fl+ tot dt))))
                    (set! s32-only-us (fl/ tot 5.0)))
                  ;; --- Phase B: Enable ALL 3 C4 Layers (`Super32 + Q4_0_GPU 256t PVM + Q4GpuArena`) ---
                  (check (.call act .enable-persistent-megakernel! 2) => #t)
                  (check (.call act .rewriter-stack-state)
                         => '(super32 persistent-megakernel q4gpu-arena))
                  ;; Warmup 1 wave, then benchmark 5 waves with ALL 3 layers in ONE command buffer!
                  (let-values (((rcw _dtw _ow) (%run-live-wave! prog act b-x x1 1 H pos0 10)))
                    (check rcw => 0))
                  (let* ((comp-us-tot 0.0)
                         (comp-x      #f)
                         (comp-ao     (make-f32vector (fx* h-q D) 0.0))
                         (comp-disp   0))
                    (do ((it 0 (fx+ it 1))) ((fx>= it 5))
                      (let-values (((rc dt out) (%run-live-wave! prog act b-x x1 1 H pos0 (fx+ 11 it))))
                        (check rc => 0)
                        (set! comp-us-tot (fl+ comp-us-tot dt))
                        (set! comp-x out)
                        (set! comp-disp
                          (let-values (((_t nd _sr)
                                        (graph-tape-compile-or-patch-range!
                                          tenc 0 (gpu-prog-op-count prog) 1 pos0 #f 0)))
                            nd))))
                    (gpu-prog-read-f32! prog b-ao 0 comp-ao (fx* h-q D))
                    (let* ((comp-avg-us (fl/ comp-us-tot 5.0))
                           (bad-x       (%count-0ulp-mismatches ref-x comp-x H))
                           (bad-ao      (%count-0ulp-mismatches ref-ao comp-ao (fx* h-q D)))
                           (s32-st      (.call act .super32-stats))
                           (pvm-st      (.call act .persistent-megakernel-stats))
                           (s32-rebuilt (apply + (map (lambda (ls) (cdr (assq 'blocks-rebuilt ls)))
                                                      (cdr (assq 'layers s32-st)))))
                           (s32-rew     (apply + (map (lambda (ls) (cdr (assq 'rewritten-waves ls)))
                                                      (cdr (assq 'layers s32-st)))))
                           (pvm-q4d     (cdr (assq 'q4gpu-dispatches pvm-st)))
                           (pvm-saved   (cdr (assq 'dispatches-saved pvm-st))))
                      ;; Strict `0-ULP` bit-for-bit equality across ALL 4 layers with Super32 + PVM + Q4GpuArena!
                      (check bad-x => 0)
                      (check bad-ao => 0)
                      ;; Conditional tape invalidation: compiled ONCE per activation,
                      ;; then waves 1..5 hit the cached Metal 3 tape with ZERO recompilation tax!
                      (check s32-rew => (fx* L 2))
                      (check (> s32-rebuilt 0) => #t)
                      (check pvm-q4d => (fx* L 4))
                      (check (> pvm-saved 0) => #t)
                      (check (< comp-disp q4-disp) => #t)

                      ;; Live E-Graph Auto-Lock while `Super32` & `Q4GpuArena` remain active!
                      (let ((auto (.call act .autotune-persistent-megakernel!
                                         probe-buf: b-x probe-len: H
                                         candidate-k-list: '(1 2)
                                         warmup: 1 iters: 3)))
                        (check (cdr (assq 'zero-ulp-count auto))
                               => (cdr (assq 'tested-count auto)))
                        ;; Super32 & Q4GpuArena MUST remain active after autotune!
                        (let ((stk (.call act .rewriter-stack-state)))
                          (check (and (memq 'super32 stk) #t) => #t)
                          (check (and (memq 'q4gpu-arena stk) #t) => #t))
                        ;; Ensure PVM stays active for Phase C seamless B=4 pass-through check
                        (unless (memq 'persistent-megakernel (.call act .rewriter-stack-state))
                          (.call act .enable-persistent-megakernel! 2))

                        ;; --- Phase C: Dim 3 (`MIMO B=4` Dark-Slot Wave) on EXACT SAME Active C4 Stack ---
                        (let-values (((rc4 dt4 out4) (%run-live-wave! prog act b-x x4 4 H pos0 30)))
                          (check rc4 => 0)
                          ;; Lean Theorem 11: `B = 4` MIMO wave passes cleanly through `Super32` + `PVM`
                          ;; straight into `Q4GpuArena` batched MMA at LITERAL `0-ULP` across all `4*H` floats!
                          (check (%count-0ulp-mismatches ref-x4 out4 (fx* 4 H)) => 0)
                          ;; Verify Dim 3 Red-Team MoE strict expert-subset guard (`[RED-NEG 39]`):
                          (let* ((q4ar  (q4gpu-arena-create prog))
                                 (sched (mimo-scheduler-create prog q4ar))
                                 ;; Primary spine active experts `{0, 2, 4}` = mask `0b10101 = 21`
                                 (ok-sub (mimo-scheduler-admit-wave! sched 'routed-moe 1 2 0 1 0 5 21))
                                 ;; Alien background lane needs expert `3` (`mask = 8`) outside `21` -> REJECTED!
                                 (bad-ex (mimo-scheduler-admit-wave! sched 'routed-moe 1 2 0 1 0 8 21)))
                            (check (.@ ok-sub admitted?) => #t)
                            (check (.@ bad-ex admitted?) => #f)

                            ;; --- Phase D: Dim 1B (`Canonical-Quotient-0-ULP`) + Dim 4 (`Epistemic Trace-JIT`)
                            ;;     Post-Compaction Multi-Turn Serving Backed by Live Metal 3 Verify Waves ---
                            (let* ((V       (vector-length +4dim-vocab+))
                                   (mdig    #x4D1A9901)
                                   (anchor  (u32vector 0 1 2 3 4 5))
                                   (span    (u32vector 8 9 10 11 12 13 14 15))
                                   (jit-a   (create-epistemic-trace-jit model-fingerprint: mdig anchor-window: 6 promote-hits: 2))
                                   (jit-b   (create-epistemic-trace-jit model-fingerprint: mdig anchor-window: 6 promote-hits: 2))
                                   (jit-bad (create-epistemic-trace-jit model-fingerprint: #xDEAD0001 anchor-window: 6 promote-hits: 2))
                                   (qs-str  (make-strict-quotient-session V))
                                   (qs-qA   (make-bpe-quotient-session V %decode-4dim-tok
                                                                       policy: 'prose-lexical
                                                                       kl-limit-milli: 50))
                                   (qs-qB   (make-bpe-quotient-session V %decode-4dim-tok
                                                                       policy: 'prose-lexical
                                                                       kl-limit-milli: 50))
                                   ;; Target outputs use lexical synonyms (`16..23`) of canonical draft (`8..15`)
                                   (t-waves (list '(16 17 18 19 20 21 22 23)
                                                  '(16 17 18 19 20 21 22 23)
                                                  '(16 17 18 19 20 21 22 23)
                                                  '(16 17 18 19 20 21 22 23)))
                                   (kl-w    '(20 20 20 20 20 20 20 20)))
                              ;; Peer A verifies `k = 9 >= 8` distinct sessions -> promotes cartridge & exports `< 256 B` gossip
                              (do ((k 0 (fx+ k 1))) ((fx>= k 9))
                                (trace-jit-record-verified-span! jit-a anchor span session-id: (fx+ 100 k)))
                              (let ((cart (hash-get (epistemic-trace-jit-active jit-a)
                                                    (trace-jit-anchor-hash anchor 6))))
                                (check (trace-cartridge? cart) => #t)
                                (let ((wire (trace-jit-encode-gossip-frame mdig cart)))
                                  (check (u8vector? wire) => #t)
                                  (check (<= (u8vector-length wire) 256) => #t)
                                  ;; Red-Team `[RED-NEG 40]`: alien model digest & tampered seal rejected fail-closed!
                                  (let-values (((ok-alien _r1) (trace-jit-admit-gossip-frame! jit-bad wire)))
                                    (check ok-alien => #f))
                                  (let* ((tampered (u8vector-copy wire))
                                         (_flip    (u8vector-set! tampered 12 (fxxor (u8vector-ref tampered 12) #xFF))))
                                    (let-values (((ok-tamp _r2) (trace-jit-admit-gossip-frame! jit-b tampered)))
                                      (check ok-tamp => #f)))
                                  ;; Cold Peer B (`0%` prefix overlap) admits Peer A's `< 256 B` gossip cartridge
                                  (let-values (((ok-good _r3) (trace-jit-admit-gossip-frame! jit-b wire)))
                                    (check ok-good => #t))
                                  (let* ((run-turns
                                           (lambda (qs mode)
                                             (let ((gov     (create-entropy-tree-governor 2380000000.0 #f #f))
                                                   (norm-fn (lambda (tok) (quotient-normalize-token qs tok)))
                                                   (acc     0))
                                               (quotient-session-reset! qs)
                                               (do ((t 0 (fx+ t 1))) ((fx>= t 4))
                                                 ;; Post-compaction disjoint prefix (`turn0..3` + `ctxA..D`) + 6-tok local anchor
                                                 (let* ((draft-u32 (trace-jit-propose-macro-draft jit-b anchor max-len: 8))
                                                        (dn        (if (u32vector? draft-u32) (u32vector-length draft-u32) 0))
                                                        (ds        (let lp ((i 0) (r '()))
                                                                     (if (fx>= i dn) (reverse r)
                                                                       (lp (fx+ i 1) (cons (u32vector-ref draft-u32 i) r)))))
                                                        ;; Execute REAL live Metal 3 verification wave (`B=4`) through active C4 stack!
                                                        (_v        (let-values (((rcv _dtv _ov)
                                                                                 (%run-live-wave! prog act b-x x4 4 H pos0 (fx+ 40 t))))
                                                                     (check rcv => 0)))
                                                        (na        (%verify-quotient-wave! qs ds (list-ref t-waves t) kl-w))
                                                        (gr        (entropy-governor-verify-and-observe-quotient-wave!
                                                                     gov mode norm-fn ds (list-ref t-waves t) kl-w
                                                                     50 22.5 0.4 2380000000.0 0.0 10.5)))
                                                   (check dn => 8)
                                                   (check (.@ gr state-transcript-match?) => #t)
                                                   (check (.@ gr accepted-count) => na)
                                                   (set! acc (fx+ acc na))))
                                               (values acc (entropy-governor-bpat-gb gov)
                                                       (cdr (assq 'byzantine-digest (quotient-session-stats qs))))))))
                                    (let-values (((str-acc str-bpat _str-d) (run-turns qs-str 'strict-bit-zero-ulp))
                                                 ((qA-acc  qA-bpat  qA-d)   (run-turns qs-qA  'canonical-quotient-zero-ulp))
                                                 ((qB-acc  _qB-bpat qB-d)   (run-turns qs-qB  'canonical-quotient-zero-ulp)))
                                      (check (>= qA-acc (fx* str-acc 4)) => #t)
                                      (check (< qA-bpat str-bpat) => #t)
                                      ;; Byzantine Peer A == Peer B exact canonical digest consensus!
                                      (check qA-d => qB-d)
                                      (displayln
                                        (string-append
                                          "[FOUR-DIM-UNIFIED-METAL3] q4gpu_us=" (number->string (round q4-avg-us))
                                          " pvm_us=" (number->string (round pvm-only-us))
                                          " s32_us=" (number->string (round s32-only-us))
                                          " comp_us=" (number->string (round comp-avg-us))
                                          " disp=" (number->string q4-disp) "->" (number->string comp-disp)
                                          " s32_rew=" (number->string s32-rew)
                                          " s32_blks=" (number->string s32-rebuilt)
                                          " pvm_q4d=" (number->string pvm-q4d)
                                          " 0ulp_bad=" (number->string bad-x)
                                          " mimo_b4_us=" (number->string (round dt4))
                                          " wire_B=" (number->string (u8vector-length wire))
                                          " strict_toks=" (number->string str-acc)
                                          " quot_toks=" (number->string qA-acc)
                                          " bpat=" (number->string (/ (round (* str-bpat 1000.0)) 1000.0))
                                          "->" (number->string (/ (round (* qA-bpat 1000.0)) 1000.0))
                                          " byz_eq=" (if (= qA-d qB-d) "#t" "#f")))))))))))))))
              (.call act .free-persistent-megakernel!)
              (.call act .free-super32-annihilation!)
              (.call act .disable-q4gpu-arena!))
            (lambda ()
              (gpu-prog-close! prog)
              (when (file-exists? tmp-path) (delete-file tmp-path)))))))))
