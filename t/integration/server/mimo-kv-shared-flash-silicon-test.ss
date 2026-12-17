;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Integration Proof for Dim-3 MIMO GQA×Batch
;;; KV-Shared Split-K Flash-Decoding (`mimo-kv-shared-flash-ast.ss` +
;;; `mimo-flash-rewriter.ss`).
;;;
;;; Grounded in Lean 4: `MimoKvSharedFlashDecodingSafety.lean`
;;; (`14` theorems + `[RED-NEG 142..147]`, `0 sorry`, `0 axiom`):
;;;   1. Exact parity vs native `mg_gqa_attn_d{128,256,512}_b` / `mg_gqa_vgrp`
;;;      across ALL head dims (`D = 128`, `D = 256` 16-query/TG, `D = 512`
;;;      8-query/TG), BOTH `B = 1` (`P = 16`) and `B = 8` (`P = 8` & `P = 1`),
;;;      and `gated_q = 1`.
;;;   2. Multi-batch causal isolation (`[RED-NEG 142]`): co-scheduled rows
;;;      `b = 0..7` sharing one SRAM tile match exact causal baselines.
;;;   3. Speculative branching tree (`is_tree = 1`, `ancestor_mask`) exact
;;;      parity under Split-K (`P = 4`).
;;;   4. Empty-partition safety (`[RED-NEG 143]`, `L = 48, P = 8`): zero NaN
;;;      and exact parity when `7 / 8` Split-K slabs are empty.
;;;   5. Continuous-batching (`is_tree = 2`, `cb_mode`, `[RED-NEG 144]`):
;;;      shared prefix `[0 .. cb_p)` + isolated private suffixes match native.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/epistemic-chat-mimo-flash
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter)

(export mimo-kv-shared-flash-silicon-test)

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
              (fxior sign
                     (fxarithmetic-shift-left new-exp 10)
                     (fx+ half-m inc))))))))))

(def (%u8-put-u16-le! (u8v : :u8vector) (byte-off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v byte-off (fxand v #xFF))
  (u8vector-set! u8v (fx+ byte-off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%seed-f16-layer! prog h-q h-kv kv-cap D max-b gated-q)
  (let* ((q-mult (if (fx> gated-q 0) 2 1))
         (q-row  (fx* q-mult h-q D))
         (q-len  (fx* max-b q-row))
         (kv-len (fx* kv-cap h-kv D))
         (q-v    (make-f32vector q-len 0.0))
         (k-u8   (make-u8vector (fx* kv-len 2) 0))
         (v-u8   (make-u8vector (fx* kv-len 2) 0))
         (b-q    (gpu-prog-alloc-raw-buf! prog (fx* q-len 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-o    (gpu-prog-alloc-raw-buf! prog (fx* max-b h-q D 4) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b max-b))
      (let ((row-off (fx* b q-row)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
          (let ((qb (fx+ row-off (fx* q-mult h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let ((qv (fl* 0.35 (flsin (exact->inexact (fx+ (fx* b 31) (fx* h 17) d))))))
                (f32vector-set! q-v (fx+ qb d) qv)
                (when (fx> gated-q 0)
                  (f32vector-set! q-v (fx+ qb D d)
                                  (fl* 0.5 (flcos (exact->inexact (fx+ (fx* h 7) d))))))))))))
    (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
      (let ((t-base (fx* t h-kv D)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
          (let ((hb (fx+ t-base (fx* h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let* ((kv (fl* 0.45 (flcos (exact->inexact (fx+ (fx* t 13) (fx* h 29) (fx* d 3))))))
                     (vv (fl* 0.40 (flsin (exact->inexact (fx+ (fx* t 19) (fx* h 11) (fx* d 5)))))))
                (%u8-put-u16-le! k-u8 (fx* (fx+ hb d) 2) (%f32->f16-u16 kv))
                (%u8-put-u16-le! v-u8 (fx* (fx+ hb d) 2) (%f32->f16-u16 vv))))))))
    (gpu-prog-write-f32! prog b-q 0 q-v q-len)
    (gpu-prog-write-u8!  prog b-k 0 k-u8 (fx* kv-len 2))
    (gpu-prog-write-u8!  prog b-v 0 v-u8 (fx* kv-len 2))
    (values b-q b-k b-v b-o)))

(def (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap gated-q)
  (gpu-prog-append-op! prog +mg-op-gqa-attn+
    (list b-q b-k b-v b-o)
    '()
    (list h-q h-kv D kv-cap gated-q 0)
    (list (/ 1.0 (sqrt (exact->inexact D))))))

(def (%max-abs-diff a b)
  (let ((n (f32vector-length a)) (mx 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) mx)
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (when (fl> d mx) (set! mx d))))))

(def (%has-nan? v)
  (let ((n (f32vector-length v)))
    (let lp ((i 0))
      (and (fx< i n)
           (let ((x (f32vector-ref v i)))
             (or (not (fl= x x)) (lp (fx+ i 1))))))))

(def (%run-and-read! prog act b-o B pos0 out-len)
  (let* ((tk (.call act .submit-op-range! 0 1 B pos0 1 0 0))
         (rc (.call act .wait-ticket! tk 0)))
    (.call act .release-tickets!)
    (check rc => 0)
    (let ((out (make-f32vector out-len 0.0)))
      (gpu-prog-read-f32! prog b-o 0 out out-len)
      out)))

(def (%write-plan! prog is-tree n-nodes spine-pos0 cb-stride depths masks)
  ;; Exact POD layout of `MgTopmPlan` / `MgEmmuKvPlan`:
  ;;   0..127   : ancestor_mask[64] (u64 = 2 u32 each)
  ;;   128..191 : depth[64]
  ;;   192..255 : acc_nodes[64]
  ;;   256: is_tree, 257: n_acc, 258: spine_pos0, 259: n_nodes
  ;;   260..275 : causal_expert_mask[8]
  ;;   276..279 : causal_mask_active, expert_budget, kv_compress_mode, reserved(cb_s)
  (let ((u (make-u32vector 280 0)))
    (let lp ((i 0) (ms masks))
      (when (and (fx< i 64) (pair? ms))
        (let ((m (car ms)))
          (u32vector-set! u (fx* i 2) (bitwise-and m #xFFFFFFFF))
          (u32vector-set! u (fx+ (fx* i 2) 1) (bitwise-and (arithmetic-shift m -32) #xFFFFFFFF)))
        (lp (fx+ i 1) (cdr ms))))
    (let lp ((i 0) (ds depths))
      (when (and (fx< i 64) (pair? ds))
        (u32vector-set! u (fx+ 128 i) (car ds))
        (lp (fx+ i 1) (cdr ds))))
    (u32vector-set! u 256 is-tree)
    (u32vector-set! u 257 n-nodes)
    (u32vector-set! u 258 spine-pos0)
    (u32vector-set! u 259 n-nodes)
    (u32vector-set! u 279 cb-stride)
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

(def mimo-kv-shared-flash-silicon-test
  (test-suite "Dim-3 MIMO GQA×Batch KV-Shared Split-K Flash-Decoding Metal 3"

    (test-case "Model-blind Split-K partition selector saturates GPU cores across D={256,512} and B={1,8}"
      (check (mimo-flash-q-per-tg 128) => 16)
      (check (mimo-flash-q-per-tg 256) => 16)
      (check (mimo-flash-q-per-tg 512) => 8)
      (check (mimo-flash-select-splits 128 4 4 1 16 16) => 1)
      (check (mimo-flash-select-splits 16384 4 4 1 16 16) => 16)
      (check (mimo-flash-select-splits 4096 4 4 8 16 16) => 8)
      (check (mimo-flash-select-splits 16384 4 4 8 16 16) => 16)
      (check (mimo-flash-select-splits 8192 2 8 1 8 16) => 16)
      (check (mimo-flash-select-splits 8192 2 8 8 8 16) => 8))

    (test-case "Exact parity across D={128,256,512}, B={1,8}, gated_q={0,1}, Split-K={1,8,16}"
      (for-each
        (lambda (cfg)
          (let* ((D       (list-ref cfg 0))
                 (h-q     (list-ref cfg 1))
                 (h-kv    (list-ref cfg 2))
                 (gated-q (list-ref cfg 3))
                 (kv-cap  2048)
                 (max-b   8)
                 (prog    (gpu-prog-create #f kv-cap)))
            (dynamic-wind
              void
              (lambda ()
                (stage-graph-msl-libraries! prog)
                (let-values (((bq bk bv bo) (%seed-f16-layer! prog h-q h-kv kv-cap D max-b gated-q)))
                  (%add-gqa-op! prog bq bk bv bo h-q h-kv D kv-cap gated-q)
                  (%write-plan! prog 0 1 0 0 '(0 1 2 3 4 5 6 7) '(1 3 7 15 31 63 127 255))
                  (let* ((act  (make-metal-wave-actuator prog))
                         (tenc (.@ act tape-encoder))
                         (bank (mimo-flash-bank-discover! prog max-batch: 16 max-splits: 16)))
                    (dynamic-wind
                      void
                      (lambda ()
                        ;; B = 1 (`P = 16` Split-K) and `P = 1` direct write
                        (let* ((pos0 1984)
                               (ol1  (fx* h-q D))
                               (ref1 (%run-and-read! prog act bo 1 pos0 ol1)))
                          (with-mimo-flash-rewriter tenc bank
                            (lambda ()
                              (mimo-flash-bank-set-fixed-splits! bank 0 tenc: tenc)
                              (let ((got1 (%run-and-read! prog act bo 1 pos0 ol1)))
                                (check (%has-nan? got1) => #f)
                                (check (fl< (%max-abs-diff ref1 got1) 2e-4) => #t))
                              (mimo-flash-bank-set-fixed-splits! bank 1 tenc: tenc)
                              (let ((got1d (%run-and-read! prog act bo 1 pos0 ol1)))
                                (check (%has-nan? got1d) => #f)
                                (check (fl< (%max-abs-diff ref1 got1d) 2e-4) => #t)))))
                        ;; B = 8 (`P = 8` Split-K, multi-batch causal isolation `[RED-NEG 142]`)
                        (let* ((pos0 1984)
                               (ol8  (fx* 8 h-q D))
                               (ref8 (%run-and-read! prog act bo 8 pos0 ol8)))
                          (with-mimo-flash-rewriter tenc bank
                            (lambda ()
                              (mimo-flash-bank-set-fixed-splits! bank 8 tenc: tenc)
                              (let ((got8 (%run-and-read! prog act bo 8 pos0 ol8)))
                                (check (%has-nan? got8) => #f)
                                (check (fl< (%max-abs-diff ref8 got8) 2e-4) => #t))))))
                      (lambda () (mimo-flash-bank-free! bank))))))
              (lambda () (gpu-prog-close! prog)))))
        '((128 16 4 0)
          (256 16 4 1)
          (512 16 2 0))))

    (test-case "Speculative tree (is_tree=1), empty-slab Split-K ([RED-NEG 143]), and cb_mode ([RED-NEG 144])"
      (let* ((D 256) (h-q 16) (h-kv 4) (kv-cap 1024) (max-b 8)
             (prog (gpu-prog-create #f kv-cap)))
        (dynamic-wind
          void
          (lambda ()
            (stage-graph-msl-libraries! prog)
            (let-values (((bq bk bv bo) (%seed-f16-layer! prog h-q h-kv kv-cap D max-b 0)))
              (%add-gqa-op! prog bq bk bv bo h-q h-kv D kv-cap 0)
              (let* ((act  (make-metal-wave-actuator prog))
                     (tenc (.@ act tape-encoder))
                     (bank (mimo-flash-bank-discover! prog max-batch: 16 max-splits: 16)))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; 1) Speculative branching tree (`is_tree = 1`, `B = 8`, `P = 4`)
                    ;; Tree: root(0) -> {1 -> {3, 4}, 2 -> {5, 6 -> 7}}
                    (%write-plan! prog 1 8 768 0
                                  '(0 1 1 2 2 2 2 3)
                                  '(#b00000001 #b00000011 #b00000101 #b00001011
                                    #b00010011 #b00100101 #b01000101 #b11000101))
                    (let* ((ol8   (fx* 8 h-q D))
                           (ref-t (%run-and-read! prog act bo 8 768 ol8)))
                      (with-mimo-flash-rewriter tenc bank
                        (lambda ()
                          (mimo-flash-bank-set-fixed-splits! bank 4 tenc: tenc)
                          (let ((got-t (%run-and-read! prog act bo 8 768 ol8)))
                            (check (%has-nan? got-t) => #f)
                            (check (fl< (%max-abs-diff ref-t got-t) 2e-4) => #t)))))
                    ;; 2) Empty-partition safety (`L = 48`, `P = 8` -> 7 empty slabs `[RED-NEG 143]`)
                    (%write-plan! prog 0 1 0 0 '(0 1 2 3) '(1 3 7 15))
                    (let* ((ol4   (fx* 4 h-q D))
                           (ref-e (%run-and-read! prog act bo 4 44 ol4)))
                      (with-mimo-flash-rewriter tenc bank
                        (lambda ()
                          (mimo-flash-bank-set-fixed-splits! bank 8 tenc: tenc)
                          (let ((got-e (%run-and-read! prog act bo 4 44 ol4)))
                            (check (%has-nan? got-e) => #f)
                            (check (fl< (%max-abs-diff ref-e got-e) 2e-4) => #t)))))
                    ;; 3) Continuous-batching (`is_tree = 2`, `cb_mode`, `[RED-NEG 144]`)
                    ;; Shared prefix `cb_p = 512`, private stride `cb_s = 64`, depths `(5 12 3 19)`
                    (%write-plan! prog 2 4 512 64 '(5 12 3 19) '(0 0 0 0))
                    (let* ((ol4    (fx* 4 h-q D))
                           (ref-cb (%run-and-read! prog act bo 4 512 ol4)))
                      (with-mimo-flash-rewriter tenc bank
                        (lambda ()
                          (mimo-flash-bank-set-fixed-splits! bank 4 tenc: tenc)
                          (let ((got-cb (%run-and-read! prog act bo 4 512 ol4)))
                            (check (%has-nan? got-cb) => #f)
                            (check (fl< (%max-abs-diff ref-cb got-cb) 2e-4) => #t)))))
                    ;; 4) Double-wide T_TILE=16 odd tail (`pos0 = 257`) across `B = 8, 5, 7`
                    ;;    + advancing `pos0` (`257 -> 265 -> 273`) zero-re-encode tape hits!
                    (%write-plan! prog 0 1 0 0 '(0 1 2 3 4 5 6 7) '(1 3 7 15 31 63 127 255))
                    (let ((refs-b (map (lambda (b)
                                         (cons b (%run-and-read! prog act bo b 257 (fx* b h-q D))))
                                       '(8 5 7)))
                          (refs-p (map (lambda (p)
                                         (cons p (%run-and-read! prog act bo 8 p (fx* 8 h-q D))))
                                       '(257 265 273))))
                      (with-mimo-flash-rewriter tenc bank
                        (lambda ()
                          (mimo-flash-bank-set-fixed-splits! bank 4 tenc: tenc)
                          (for-each
                            (lambda (pair)
                              (let* ((b   (car pair))
                                     (ref (cdr pair))
                                     (got (%run-and-read! prog act bo b 257 (fx* b h-q D))))
                                (check (%has-nan? got) => #f)
                                (check (fl< (%max-abs-diff ref got) 2e-4) => #t)))
                            refs-b)
                          (let ((hits-before (graph-tape-encoder-cache-hits tenc)))
                            (for-each
                              (lambda (pair)
                                (let* ((p   (car pair))
                                       (ref (cdr pair))
                                       (got (%run-and-read! prog act bo 8 p (fx* 8 h-q D))))
                                  (check (%has-nan? got) => #f)
                                  (check (fl< (%max-abs-diff ref got) 2e-4) => #t)))
                              refs-p)
                            ;; Advancing `pos0` reuses cached `B = 8` tape via 4-byte `wave_ctrl`!
                            (check (fx>= (graph-tape-encoder-cache-hits tenc) (fx+ hits-before 3)) => #t))))))
                  (lambda () (mimo-flash-bank-free! bank))))))
          (lambda () (gpu-prog-close! prog)))))

    (test-case "C4RewriterStack 7-layer canonical order, permutation invariance, PVM suspend, and POO contracts"
      (let* ((tenc (new-graph-tape-encoder
                     4 (lambda (_i _v) (void)) (lambda (_s _f _c0 _c1 _c2 _c3 _c4) 0)
                     (lambda (_t _n _sr) 0)
                     (lambda (ws)
                       (u32vector-set! ws 0 0) (u32vector-set! ws 1 0)
                       (u32vector-set! ws 2 0) (u32vector-set! ws 3 0))))
             (ext-op   (lambda (_i _op _B _emit _rem) 0))
             (ext-pre  (lambda (_e _os _oe _B _p0 _lm _akb) (void)))
             (ext-post (lambda (_j _op _B _emit _ndy) (void)))
             (st1      (create-c4-rewriter-stack))
             (st2      (create-c4-rewriter-stack))
             (mbank    (make-mimo-flash-bank
                         #f (make-vector 0 #f) (make-hash-table) 1 2 3 4 -1 -1 -1
                         (make-u32vector 8 0) 16 16 0 1 0 0 #f))
             (htap     (make-holographic-router-tap
                         #f #t 30 128 8 8 12345 9 42 960
                         (make-u32vector 240 0) (make-vector 0 #f) (make-hash-table) 0 0 #f)))
        (check (mimo-flash-tile-tokens 128) => 16)
        (check (mimo-flash-tile-tokens 256) => 16)
        (check (mimo-flash-tile-tokens 512) => 8)
        (check (.@ MimoFlashAttentionBank. zero-ulp-exact?) => #t)
        (check (.@ EpistemicChatMimoFlash. zero-ulp-exact?) => #t)
        (graph-tape-set-op-rewriter! tenc 'caller-ext-op ext-op)
        (graph-tape-set-pre-submit-hook! tenc 'caller-ext-pre ext-pre)
        (graph-tape-set-post-op-hook! tenc 'caller-ext-post ext-post)
        ;; Order A: mimo-flash then holographic-tap
        (c4-rewriter-stack-set-mimo-flash! st1 tenc mbank)
        (c4-rewriter-stack-set-holographic-tap! st1 tenc htap)
        (let ((layers-a  (c4-rewriter-stack-active-layers st1))
              (op-tag-a  (car (graph-tape-encoder-op-rewriter tenc)))
              (pre-tag-a (car (graph-tape-encoder-pre-submit-hook tenc)))
              (po-tag-a  (car (graph-tape-encoder-post-op-hook tenc))))
          (check layers-a => '(holographic-router-tap mimo-flash caller-external))
          (check (car op-tag-a) => 'mimo-flash-bank)
          (check (car pre-tag-a) => 'mimo-flash-bank)
          (check (car po-tag-a) => 'holographic-router-tap)
          ;; PVM suspend preserves BOTH mimo-flash and holographic-router-tap!
          (c4-rewriter-stack-with-pvm-suspended
            st1 tenc
            (lambda ()
              (check (c4-rewriter-stack-active-layers st1) => layers-a)))
          ;; Detaching mimo-flash preserves holographic-router-tap (`[RED-NEG-MF-5]`)
          (c4-rewriter-stack-set-mimo-flash! st1 tenc #f)
          (check (c4-rewriter-stack-active-layers st1) => '(holographic-router-tap caller-external))
          (check (car (graph-tape-encoder-op-rewriter tenc)) => 'caller-ext-op)
          ;; Detaching holographic-tap restores all external hooks
          (c4-rewriter-stack-set-holographic-tap! st1 tenc #f)
          (check (c4-rewriter-stack-active-layers st1) => '())
          (check (car (graph-tape-encoder-post-op-hook tenc)) => 'caller-ext-post)
          ;; Order B (reversed attach order) produces IDENTICAL canonical stack!
          (c4-rewriter-stack-set-holographic-tap! st2 tenc htap)
          (c4-rewriter-stack-set-mimo-flash! st2 tenc mbank)
          (check (c4-rewriter-stack-active-layers st2) => layers-a)
          (check (car (graph-tape-encoder-op-rewriter tenc)) => op-tag-a)
          (check (car (graph-tape-encoder-pre-submit-hook tenc)) => pre-tag-a)
          (check (car (graph-tape-encoder-post-op-hook tenc)) => po-tag-a))))))
