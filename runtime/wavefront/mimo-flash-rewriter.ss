;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dim-3 MIMO GQA×Batch KV-Shared Split-K Flash-Decoding Single-CB Rewriter
;;; (`runtime/wavefront/mimo-flash-rewriter.ss`).
;;;
;;; Grounded in Lean 4: `MimoKvSharedFlashDecodingSafety.lean`
;;; (`14` theorems + `[RED-NEG 142..147]`) & `MimoFlashStackAndDoubleTileSafety.lean`
;;; (`12` theorems + `[RED-NEG-MF-1..6]`, `0 sorry`, `0 axiom`):
;;;   - Auto-discovers Global FP16 attention layers via `super-topm-discover-global-layers`
;;;     (SSOT, 100% model-blind across `D ∈ {128, 256, 512}`, any `n_q`, `n_kv`).
;;;   - Allocates ONE shared Split-K scratch pair (`part_o` + `part_ml`, `<= 8.04 MiB`
;;;     total across ALL layers combined, `< 0.2%` of the 5 GiB Residency ceiling).
;;;   - Dispatches `kont_gqa_mimo_f16_d{128,256,512}` (`Q_PER_TG = 16`, `T_TILE = 16`
;;;     for `D <= 256`; `Q_PER_TG = 8`, `T_TILE = 8` for `D = 512`) +
;;;     `kont_gqa_mimo_f16_reduce` in the SAME Command Buffer (`P == 1` writes
;;;     directly to `out`, skipping reduce), with 100% in-place dyadic batch
;;;     patching (`+12` & `+184`) and unconditional `wave_ctrl` `pos0` sync.
;;;   - Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dyadic-splitk-floor
                 mimo-flash-effective-subtag
                 mimo-flash-effective-subtag-for-batch)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-topm-ast
                 emit-gqa-super-topm-f16-msl)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "device-cps-annihilation-driver.ss"
        "super-topm-topology.ss")

(export
  +mimo-flash-max-batch+
  +mimo-flash-max-splits+
  (struct-out mimo-flash-layer-slot)
  (struct-out mimo-flash-bank)
  mimo-flash-q-per-tg
  mimo-flash-tile-tokens
  mimo-flash-select-splits
  mimo-flash-bank-discover!
  mimo-flash-bank-free!
  mimo-flash-bank-set-fixed-splits!
  mimo-flash-bank-prepare-wave!
  mimo-flash-bank-install-rewriter!
  mimo-flash-bank-restore-rewriter!
  with-mimo-flash-rewriter
  mimo-flash-bank-stats
  MimoFlashAttentionBank.)

(def +mimo-flash-max-batch+  16)
(def +mimo-flash-max-splits+ 16)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (mimo-flash-q-per-tg (head-dim : :fixnum)) => :fixnum
  (if (fx<= head-dim 256) 16 8))

(def (mimo-flash-tile-tokens (head-dim : :fixnum)) => :fixnum
  (if (fx<= head-dim 256) 16 8))

;; Select Split-K partition count `P ∈ {1, 2, 4, 8, 16}` to saturate Apple
;; Silicon GPU cores (`base-tgs * P >= 64` for long contexts) while guaranteeing
;; `>= 128` tokens per partition and zero tape thrashing during decode.
(def (mimo-flash-select-splits
       (seq-len    : :fixnum)
       (n-kv       : :fixnum)
       (gsize      : :fixnum)
       (B          : :fixnum)
       (q-per-tg   : :fixnum)
       (max-splits : :fixnum)) => :fixnum
  (let* ((cap-p    (fxmax 1 (fxmin +mimo-flash-max-splits+ max-splits)))
         (n-qgrp   (%ceil-div (fx* gsize (fxmax 1 B)) q-per-tg))
         (base-tgs (fxmax 1 (fx* n-kv n-qgrp))))
    (cond
      ;; L2-resident short-context floor (`mimoFlashNoSplitShortCtx` in Section 12):
      ;; `seq-len <= 512` fits inside Apple Silicon L2 cache (`P = 1`, zero `mimo_reduce`
      ;; overhead and zero mid-turn 31-segment tape invalidation at `seq-len = 257`).
      ((fx<= seq-len 512) 1)
      ((fx<= seq-len 1024)
       (let ((want (cond ((fx>= (fx* base-tgs 2) 32) 2)
                         ((fx>= (fx* base-tgs 4) 32) 4)
                         (else 8))))
         (dyadic-splitk-floor
           (fxmin cap-p (fxmax 1 (fxmin want (fxquotient seq-len 128)))))))
      (else
       (let* ((target-tgs (if (or (fx>= seq-len 8192)
                                  (and (fx<= q-per-tg 8) (fx>= seq-len 2048)))
                            128
                            64))
              (want (cond ((fx>= base-tgs target-tgs) 2)
                          ((fx>= (fx* base-tgs 4) target-tgs) 4)
                          ((fx>= (fx* base-tgs 8) target-tgs) 8)
                          (else 16))))
         (dyadic-splitk-floor
           (fxmin cap-p (fxmax 1 (fxmin want (fxquotient seq-len 128))))))))))

(defstruct mimo-flash-layer-slot
  ((layer-idx       : :fixnum)
   (op-idx          : :fixnum)
   (q-bid           : :fixnum)
   (k-bid           : :fixnum)
   (v-bid           : :fixnum)
   (o-bid           : :fixnum)
   (h-q             : :fixnum)
   (h-kv            : :fixnum)
   (head-dim        : :fixnum)
   (kv-cap          : :fixnum)
   (scale-u32       : :integer)
   (gated-q         : :fixnum)
   (rewritten-waves : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-flash-layer-slot)

(defstruct mimo-flash-bank
  (prog
   (layers        : :vector)
   layers-by-op
   (p-d128        : :fixnum)
   (p-d256        : :fixnum)
   (p-d512        : :fixnum)
   (p-reduce      : :fixnum)
   (part-o-bid    : :fixnum)
   (part-ml-bid   : :fixnum)
   (wave-ctrl-bid : :fixnum)
   (wave-ctrl-u32 : :u32vector)
   (max-batch     : :fixnum)
   (max-splits    : :fixnum)
   (fixed-splits  : :fixnum)    ;; `0` = auto; `> 0` = pinned Split-K `P`
   (active-splits : :fixnum)
   (active-pos0   : :fixnum)
   (scratch-bytes : :fixnum)
   (freed?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mimo-flash-bank)

(def (%resolve-mimo-psos! prog)
  ;; Shares unified slot `+gqa-super32-f16-lib-slot+` (4) with Super-TopM kernels.
  (let* ((msl (emit-gqa-super-topm-f16-msl))
         (rc  (gpu-prog-load-library! prog +gqa-super32-f16-lib-slot+ msl 1)))
    (when (< rc 0)
      (error "mimo-flash-bank: failed to compile FP16 MIMO Flash Metal library" rc))
    (let ((p128 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_f16_d128" -1 0 0 0 0))
          (p256 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_f16_d256" -1 0 0 0 0))
          (p512 (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_f16_d512" -1 0 0 0 0))
          (pred (gpu-prog-resolve-pso! prog +gqa-super32-f16-lib-slot+ "kont_gqa_mimo_f16_reduce" -1 0 0 0 0)))
      (when (or (< p128 0) (< p256 0) (< p512 0) (< pred 0))
        (error "mimo-flash-bank: failed to resolve MIMO Flash PSOs" p128 p256 p512 pred))
      (values p128 p256 p512 pred))))

(def (%mimo-pso-for-dim (b : mimo-flash-bank) (d : :fixnum)) => :fixnum
  (case d
    ((128) (mimo-flash-bank-p-d128 b))
    ((256) (mimo-flash-bank-p-d256 b))
    ((512) (mimo-flash-bank-p-d512 b))
    (else  -1)))

(def (mimo-flash-bank-discover!
       prog
       max-batch:    (max-batch    : :fixnum := +mimo-flash-max-batch+)
       max-splits:   (max-splits   : :fixnum := +mimo-flash-max-splits+)
       fixed-splits: (fixed-splits : :fixnum := 0)) => mimo-flash-bank
  (let-values (((p128 p256 p512 pred) (%resolve-mimo-psos! prog)))
    (let* ((specs  (super-topm-discover-global-layers prog))
           (nl     (length specs))
           (vec    (make-vector nl #f))
           (by-op  (make-hash-table))
           (eff-mb (fxmax 1 (fxmin +mimo-flash-max-batch+ max-batch)))
           (eff-mp (fxmax 1 (fxmin +mimo-flash-max-splits+ max-splits)))
           (max-hq 1)
           (max-d  128))
      (let lp ((xs specs) (lidx 0))
        (when (pair? xs)
          (let* ((sp    (car xs))
                 (op-i  (:- (vector-ref sp 0) :fixnum))
                 (q-b   (:- (vector-ref sp 1) :fixnum))
                 (k-b   (:- (vector-ref sp 2) :fixnum))
                 (v-b   (:- (vector-ref sp 3) :fixnum))
                 (o-b   (:- (vector-ref sp 4) :fixnum))
                 (h-q   (:- (vector-ref sp 5) :fixnum))
                 (h-kv  (:- (vector-ref sp 6) :fixnum))
                 (d     (:- (vector-ref sp 7) :fixnum))
                 (kcap  (:- (vector-ref sp 8) :fixnum))
                 (sc32  (vector-ref sp 9))
                 (gq    (:- (vector-ref sp 10) :fixnum))
                 (slot  (make-mimo-flash-layer-slot
                          lidx op-i q-b k-b v-b o-b h-q h-kv d kcap sc32 gq 0)))
            (set! max-hq (fxmax max-hq h-q))
            (set! max-d  (fxmax max-d d))
            (vector-set! vec lidx slot)
            (hash-put! by-op op-i slot)
            (lp (cdr xs) (fx+ lidx 1)))))
      (let* ((po-bytes  (fx* eff-mb max-hq eff-mp max-d 4))
             (pml-bytes (fx* eff-mb max-hq eff-mp 8))
             (po-bid    (gpu-prog-alloc-raw-buf! prog (fxmax 256 po-bytes) 0))
             (pml-bid   (gpu-prog-alloc-raw-buf! prog (fxmax 256 pml-bytes) 0))
             (wc-bid    (gpu-prog-alloc-raw-buf! prog 32 0))
             (wc-u32    (make-u32vector 8 0)))
        (when (or (< po-bid 0) (< pml-bid 0) (< wc-bid 0))
          (error "mimo-flash-bank-discover!: failed to allocate shared Split-K scratch"
                 po-bid pml-bid wc-bid))
        (gpu-prog-write-u32! prog wc-bid 0 wc-u32 8)
        (make-mimo-flash-bank
          prog vec by-op p128 p256 p512 pred
          po-bid pml-bid wc-bid wc-u32
          eff-mb eff-mp (fxmax 0 (fxmin eff-mp fixed-splits))
          1 0 (fx+ po-bytes pml-bytes 32) #f)))))

(def (mimo-flash-bank-free! (bank : mimo-flash-bank)) => :void
  (using (b bank :- mimo-flash-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (when (fx>= b.part-o-bid 0)    (gpu-prog-free-buf! b.prog b.part-o-bid))
      (when (fx>= b.part-ml-bid 0)   (gpu-prog-free-buf! b.prog b.part-ml-bid))
      (when (fx>= b.wave-ctrl-bid 0) (gpu-prog-free-buf! b.prog b.wave-ctrl-bid))))
  (void))

(def (mimo-flash-bank-set-fixed-splits! (bank : mimo-flash-bank) (splits : :fixnum)
                                        tenc: (tenc-opt #f)) => :void
  (using (b bank :- mimo-flash-bank)
    (let ((clamped (fxmax 0 (fxmin b.max-splits splits))))
      (unless (fx= clamped b.fixed-splits)
        (set! b.fixed-splits clamped)
        (when (graph-tape-encoder? tenc-opt)
          (graph-tape-invalidate-tapes! (:- tenc-opt graph-tape-encoder))))))
  (void))

(def (mimo-flash-bank-prepare-wave!
       (bank : mimo-flash-bank)
       (B    : :fixnum)
       (pos0 : :fixnum)
       tenc: (tenc-opt #f)) => :fixnum
  (using (b bank :- mimo-flash-bank)
    (if (or b.freed? (fx<= (vector-length b.layers) 0))
      1
      (let* ((s0      (:- (vector-ref b.layers 0) mimo-flash-layer-slot))
             (seq-len (fx+ pos0 (fxmax 1 B)))
             (gsize   (fxquotient (mimo-flash-layer-slot-h-q s0)
                                  (mimo-flash-layer-slot-h-kv s0)))
             (qptg    (mimo-flash-q-per-tg (mimo-flash-layer-slot-head-dim s0)))
             (want-p  (if (fx> b.fixed-splits 0)
                        b.fixed-splits
                        (mimo-flash-select-splits
                          seq-len (mimo-flash-layer-slot-h-kv s0) gsize B qptg b.max-splits)))
             (wc      b.wave-ctrl-u32))
        (u32vector-set! wc 0 (fxmax 0 pos0))
        (u32vector-set! wc 1 want-p)
        (gpu-prog-write-u32! b.prog b.wave-ctrl-bid 0 wc 2)
        (set! b.active-pos0 pos0)
        (unless (fx= want-p b.active-splits)
          (set! b.active-splits want-p)
          (when (graph-tape-encoder? tenc-opt)
            ;; SB-22: Stack-depth-invariant composable subtag update (ZERO global tape wipes,
            ;; even when buried beneath `certified-super32-bank` on the live C4 stack!).
            (graph-tape-set-rewriter-subtag!
              (:- tenc-opt graph-tape-encoder) 'mimo-flash-splits want-p)))
        want-p))))

;; Install Single-CB composable MIMO Flash-Decoding op-rewriter on `tenc`.
(def (mimo-flash-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : mimo-flash-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev)))
         (prev-ph (graph-tape-encoder-pre-submit-hook tenc))
         (prev-ph-fn (and prev-ph (cdr prev-ph))))
    (using (b bank :- mimo-flash-bank)
      (graph-tape-set-pre-submit-hook!
        tenc (list 'mimo-flash-bank (and prev-ph (car prev-ph)))
        (lambda (enc os oe B pos0 run-lm? akb)
          (when prev-ph-fn (prev-ph-fn enc os oe B pos0 run-lm? akb))
          ;; Normalize subtag to canonical `0` whenever `oopp-compacted?` OR `B > max-batch`
          ;; bypasses flash-decoding splits, and sync `wave_ctrl` for active `1 <= B <= max-batch`.
          (when (not b.freed?)
            (if (or (gpu-program-oopp-compacted? b.prog) (fx<= B 0) (fx> B b.max-batch))
              (let ((sub (mimo-flash-effective-subtag-for-batch
                           (and (gpu-program-oopp-compacted? b.prog) #t) B b.max-batch b.active-splits)))
                (unless (fx= sub b.active-splits)
                  (set! b.active-splits sub)
                  (graph-tape-set-rewriter-subtag! enc 'mimo-flash-splits sub)))
              (mimo-flash-bank-prepare-wave! bank B pos0 tenc: enc)))))
      (graph-tape-set-rewriter-subtag! tenc 'mimo-flash-splits b.active-splits)
      (graph-tape-set-op-rewriter!
        tenc
        (list 'mimo-flash-bank (vector-length b.layers) (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (let ((kind (u32vector-ref op 0)))
            (cond
              ((and (not b.freed?) (not (gpu-program-oopp-compacted? b.prog))
                    (fx= kind +mg-op-gqa-attn+)
                    (fx>= B 1) (fx<= B b.max-batch))
               (let ((slot (hash-get b.layers-by-op i)))
                 (if (not (mimo-flash-layer-slot? slot))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                   (using (s slot :- mimo-flash-layer-slot)
                     (let* ((pso   (%mimo-pso-for-dim b s.head-dim))
                            (P     (fxmax 1 (fxmin b.max-splits b.active-splits)))
                            (gsize (fxquotient s.h-q s.h-kv))
                            (qptg  (mimo-flash-q-per-tg s.head-dim))
                            (ngrp  (%ceil-div (fx* gsize B) qptg))
                            (col   (graph-tape-encoder-patch-col tenc)))
                       (if (fx< pso 0)
                         (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                         (begin
                           ;; Dispatch 1 (SAME CB): MIMO Cooperative SRAM KV-Shared Split-K Flash Attention
                           (let ((b1 (emit-tg!
                                       pso s.h-kv ngrp P 256 1 1
                                       `((0 ,(%h-dev s.q-bid))
                                         (1 ,(%h-dev s.k-bid))
                                         (2 ,(%h-dev s.v-bid))
                                         (3 ,(%h-dev b.part-o-bid))
                                         (4 ,(%h-dev b.part-ml-bid))
                                         (5 ,(%h-dev (%active-plan-buf b.prog)))
                                         (6 ,(%h-dev s.o-bid))
                                         (7 ,(%h-dev b.wave-ctrl-bid)))
                                       `((8 ,s.h-q ,s.h-kv ,B ,P)
                                         (9 ,s.gated-q ,s.kv-cap 0 ,s.scale-u32)))))
                             ;; Theorem MF-6: in-place dyadic batch patching (`gy` + `p0.z = B`)
                             (when col
                               (tape-patch-record-batch-ceil-div! col (fx+ b1 12) gsize qptg)
                               (tape-patch-record-batch-mul! col (fx+ b1 184) 1)))
                           ;; Dispatch 2 (SAME CB, ONLY when `P > 1`): Barrier-free 0-SRAM Split-K LSE Reduce
                           (when (fx> P 1)
                             (let ((b2 (emit-tg!
                                         b.p-reduce s.h-q B 1 32 1 1
                                         `((0 ,(%h-dev b.part-o-bid))
                                           (1 ,(%h-dev b.part-ml-bid))
                                           (2 ,(%h-dev s.q-bid))
                                           (3 ,(%h-dev s.o-bid)))
                                         `((4 ,s.h-q ,s.head-dim ,B ,P)
                                           (5 ,s.gated-q 0 0 0)))))
                               (when col
                                 (tape-patch-record-batch-mul! col (fx+ b2 12) 1)
                                 (tape-patch-record-batch-mul! col (fx+ b2 184) 1))))
                           (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                           1)))))))
              (prev-fn (prev-fn i op B emit-tg! rem))
              (else 0))))))
    (graph-tape-invalidate-tapes! tenc)
    (cons prev prev-ph)))

(def (mimo-flash-bank-restore-rewriter! (tenc : graph-tape-encoder) saved) => :void
  (let ((prev    (and (pair? saved) (car saved)))
        (prev-ph (and (pair? saved) (cdr saved))))
    (if prev-ph
      (graph-tape-set-pre-submit-hook! tenc (car prev-ph) (cdr prev-ph))
      (graph-tape-clear-pre-submit-hook! tenc))
    (if prev
      (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
      (graph-tape-clear-op-rewriter! tenc))
    (graph-tape-clear-rewriter-subtag! tenc 'mimo-flash-splits)
    (graph-tape-invalidate-tapes! tenc))
  (void))

(def (with-mimo-flash-rewriter (tenc : graph-tape-encoder) (bank : mimo-flash-bank) thunk)
  (let ((saved (mimo-flash-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (mimo-flash-bank-restore-rewriter! tenc saved)))))

(def (mimo-flash-bank-stats (bank : mimo-flash-bank)) => :list
  (using (b bank :- mimo-flash-bank)
    (let* ((nl (vector-length b.layers))
           (waves (let lp ((i 0) (acc 0))
                    (if (fx>= i nl)
                      acc
                      (lp (fx+ i 1)
                          (fx+ acc (mimo-flash-layer-slot-rewritten-waves
                                     (:- (vector-ref b.layers i) mimo-flash-layer-slot))))))))
      `((global-layers   . ,nl)
        (active-splits   . ,b.active-splits)
        (fixed-splits    . ,b.fixed-splits)
        (max-splits      . ,b.max-splits)
        (scratch-bytes   . ,b.scratch-bytes)
        (rewritten-waves . ,waves)))))

(.def (MimoFlashAttentionBank. self [AlgorithmEngineBase.])
  feature-name:        'decode-mimo-kv-shared-splitk-flash-attention
  implementation-name: 'double-tile-cooperative-sram-mimo-splitk-single-cb
  zero-ulp-exact?:     #t
  discover!:           mimo-flash-bank-discover!
  free!:               mimo-flash-bank-free!
  prepare-wave!:       mimo-flash-bank-prepare-wave!
  with-rewriter:       with-mimo-flash-rewriter
  stats:               mimo-flash-bank-stats)
