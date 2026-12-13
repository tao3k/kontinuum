;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live `device-program` Drivers for:
;;;   1) Chunked F-Streaming Persistent Multi-Layer `Q4_0` CPS FFN Megakernel
;;;      with automatic safe fallback to the bit-identical `3*L` reference tape.
;;;   2) GQA Super32 Directed-Affine IEEE-754 Machine-Epsilon Annihilation with
;;;      strict `kv-write-epoch` freshness gating (zero stale-bounds false skip).
;;;
;;; Namespace: :tao3k/kontinuum/runtime/decode/device-cps-annihilation-driver
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/PersistentCpsMimoAnnihilationSafety.lean` (Sections 8 & 9)
;;;   - Quint:  `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt`
;;;
;;; Strictly ZERO C/FFI imports, ZERO hardcoded hardware core counts, ZERO raw
;;; OS mutexes, ZERO new CLI flags or environment variables.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cps-persistent-ffn-ast
                 emit-chunked-cps-ffn-megakernel-msl)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-annihilation-ast
                 emit-gqa-super-affine-annihilation-msl)
        "device-program.ss")

(export
  +cps-ffn-lib-slot+
  +gqa-super32-lib-slot+
  +default-super32-cutoff-f32+
  device-cps-sram-bytes
  device-cps-ffn-admit?
  (struct-out device-cps-ffn-driver)
  device-cps-ffn-create!
  device-cps-ffn-exec!
  device-cps-ffn-stats
  device-gqa-super32-admit?
  (struct-out device-gqa-super32-driver)
  device-gqa-super32-create!
  device-gqa-super32-rebuild-envelopes!
  device-gqa-super32-exec!
  device-gqa-super32-stats)

(def +cps-ffn-lib-slot+          5)
(def +gqa-super32-lib-slot+      6)
(def +default-super32-cutoff-f32+ 18.0)

(def (%active-gpu-cores) => :fixnum
  (let ((c (:- (.@ (active-accelerator-profile) compute-units) :fixnum)))
    (if (fx> c 0) c 1)))

(def (%active-sram-budget) => :fixnum
  (let ((b (:- (.@ (active-accelerator-profile) core-sram-bytes) :fixnum)))
    (if (fx> b 0) b 32768)))

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%u32-le (n : :integer)) => :u8vector
  (u32s->u8v-le (list (bitwise-and n #xFFFFFFFF))))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-and-wait! prog tape cnt) => :boolean
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (if (< tk 0)
      #f
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (gpu-prog-release-tickets! prog)
        (= rc 0)))))

;; ============================================================================
;; 1. Chunked F-Streaming Persistent Multi-Layer Q4_0 CPS FFN Driver
;; ============================================================================

;; Exact per-TG SRAM footprint of `kont_cps_chunked_ffn_megakernel`:
;;   `(tg_x[H] + tg_xn[H] + tg_h_chunk[chunkF] + tg_d_acc[H] + tg_red[4]) * 4 B`
(def (device-cps-sram-bytes (h-cap : :fixnum) (chunk-f : :fixnum)) => :fixnum
  (fx* (fx+ (fx* 3 h-cap) chunk-f 4) 4))

;; Hardware-parametric admission predicate matching Lean 4 `deviceCpsFfnAdmitted`.
(def (device-cps-ffn-admit?
       (batch : :fixnum)
       (hidden-dim : :fixnum)
       (ffn-dim : :fixnum)
       (chunk-f : :fixnum)
       (layers : :fixnum)
       h-cap: (h-cap : :fixnum := hidden-dim)
       gpu-cores: (gpu-cores : :fixnum := (%active-gpu-cores))
       k-res: (k-res : :fixnum := 2)
       sram-budget: (sram-budget : :fixnum := (%active-sram-budget))) => :boolean
  (and (fx>= batch 1)
       (fx>= gpu-cores 1)
       (fx>= k-res 1)
       (fx<= batch (fx* gpu-cores k-res))
       (fx>= hidden-dim 32)
       (fx= (fxmodulo hidden-dim 32) 0)
       (fx<= hidden-dim h-cap)
       (fx>= chunk-f 1024)
       (fx= (fxmodulo chunk-f 1024) 0)
       (fx>= ffn-dim chunk-f)
       (fx= (fxmodulo ffn-dim chunk-f) 0)
       (fx>= layers 1)
       (fx<= (device-cps-sram-bytes h-cap chunk-f) sram-budget)))

(defstruct device-cps-ffn-driver
  (prog
   (n-warps       : :fixnum)
   (h-cap         : :fixnum)
   (chunk-f       : :fixnum)
   (gpu-cores     : :fixnum)
   (k-res         : :fixnum)
   (sram-budget   : :fixnum)
   (p-cps         : :fixnum)
   (p-ref-rms     : :fixnum)
   (p-ref-gu      : :fixnum)
   (p-ref-down    : :fixnum)
   (ctrl-buf-id   : :fixnum)
   (cps-dispatches      : :fixnum)
   (fallback-dispatches : :fixnum)
   (saved-dispatches    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#device-cps-ffn-driver)

(def (device-cps-ffn-create!
       prog
       n-warps:     (n-warps : :fixnum := 8)
       h-cap:       (h-cap : :fixnum := 2048)
       chunk-f:     (chunk-f : :fixnum := 1024)
       k-res:       (k-res : :fixnum := 2)
       gpu-cores:   (gpu-cores : :fixnum := (%active-gpu-cores))
       sram-budget: (sram-budget : :fixnum := (%active-sram-budget)))
  => device-cps-ffn-driver
  (let* ((msl (emit-chunked-cps-ffn-megakernel-msl
                n-warps h-cap: h-cap chunk-f: chunk-f sram-budget: sram-budget))
         (rc  (gpu-prog-load-library! prog +cps-ffn-lib-slot+ msl 0)))
    (when (< rc 0)
      (error "device-cps-ffn-create!: failed to compile chunked CPS FFN library" rc))
    (let ((p-cps  (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_cps_chunked_ffn_megakernel" -1 0 0 0 0))
          (p-rms  (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_rmsnorm" -1 0 0 0 0))
          (p-gu   (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_gate_up_swiglu" -1 0 0 0 0))
          (p-down (gpu-prog-resolve-pso! prog +cps-ffn-lib-slot+ "kont_chunk_ref_down_residual" -1 0 0 0 0))
          (ctrl   (gpu-prog-alloc-raw-buf! prog 64 0)))
      (when (or (< p-cps 0) (< p-rms 0) (< p-gu 0) (< p-down 0) (< ctrl 0))
        (error "device-cps-ffn-create!: failed to resolve chunked CPS FFN PSOs"
               p-cps p-rms p-gu p-down ctrl))
      (make-device-cps-ffn-driver
        prog n-warps h-cap chunk-f gpu-cores k-res sram-budget
        p-cps p-rms p-gu p-down ctrl 0 0 0))))

;; Execute `layers` stacked `Q4_0` FFN blocks directly on `prog`.
;; Returns `(values mode dispatches ok?)` where `mode` is `'cps-megakernel`
;; (1 dispatch) when `device-cps-ffn-admit?` passes and `force-reference?` is `#f`,
;; or `'sequential-reference` (`3 * layers` dispatches) on fail-closed fallback.
(def (device-cps-ffn-exec!
       (drv : device-cps-ffn-driver)
       (x-a-bid : :fixnum) (x-b-bid : :fixnum)
       (x-norm-bid : :fixnum) (h-buf-bid : :fixnum)
       (w-norm-bid : :fixnum) (w-gate-bid : :fixnum)
       (w-up-bid : :fixnum) (w-down-bid : :fixnum)
       (batch : :fixnum) (hidden-dim : :fixnum)
       (ffn-dim : :fixnum) (layers : :fixnum)
       eps: (eps : :flonum := 1e-6)
       force-reference?: (force-ref? : :boolean := #f))
  (using (d drv :- device-cps-ffn-driver)
    (let* ((admitted? (and (not force-ref?)
                           (device-cps-ffn-admit?
                             batch hidden-dim ffn-dim d.chunk-f layers
                             h-cap: d.h-cap
                             gpu-cores: d.gpu-cores
                             k-res: d.k-res
                             sram-budget: d.sram-budget)))
           (eps-u32 (f32->u32-bits eps))
           (bufs    `((0 ,(%h-dev x-a-bid))
                      (1 ,(%h-dev x-b-bid))
                      (2 ,(%h-dev x-norm-bid))
                      (3 ,(%h-dev h-buf-bid))
                      (4 ,(%h-dev w-norm-bid))
                      (5 ,(%h-dev w-gate-bid))
                      (6 ,(%h-dev w-up-bid))
                      (7 ,(%h-dev w-down-bid))
                      (8 ,(%h-dev d.ctrl-buf-id)))))
      (if admitted?
        (let* ((tape (make-u8vector +dev-disp-bytes+ 0))
               (imms `((9  ,(%u32-le batch))
                       (10 ,(%u32-le hidden-dim))
                       (11 ,(%u32-le ffn-dim))
                       (12 ,(%u32-le layers))
                       (13 ,(%u32-le eps-u32))
                       (14 ,(%u32-le batch))
                       (15 ,(%u32-le 0)))))
          (%pack-tg! tape 0 d.p-cps batch 1 (fx* d.n-warps 32) bufs imms)
          (let ((ok? (%submit-and-wait! d.prog tape 1)))
            (when ok?
              (set! d.cps-dispatches (fx+ d.cps-dispatches 1))
              (set! d.saved-dispatches (fx+ d.saved-dispatches (fx- (fx* 3 layers) 1))))
            (values 'cps-megakernel 1 ok?)))
        (let* ((nd   (fx* 3 layers))
               (tape (make-u8vector (fx* nd +dev-disp-bytes+) 0))
               (fg   (fx* batch (fxarithmetic-shift-right ffn-dim 2)))
               (dg   (fx* batch (fxarithmetic-shift-right hidden-dim 2))))
          (let lp ((l 0))
            (when (fx< l layers)
              (let ((imms `((9  ,(%u32-le batch))
                            (10 ,(%u32-le hidden-dim))
                            (11 ,(%u32-le ffn-dim))
                            (12 ,(%u32-le layers))
                            (13 ,(%u32-le eps-u32))
                            (14 ,(%u32-le batch))
                            (15 ,(%u32-le l)))))
                (%pack-tg! tape (fx* l 3)          d.p-ref-rms  batch 1 128 bufs imms)
                (%pack-tg! tape (fx+ (fx* l 3) 1)  d.p-ref-gu   fg    1 128 bufs imms)
                (%pack-tg! tape (fx+ (fx* l 3) 2)  d.p-ref-down dg    1 128 bufs imms))
              (lp (fx+ l 1))))
          (let ((ok? (%submit-and-wait! d.prog tape nd)))
            (when ok?
              (set! d.fallback-dispatches (fx+ d.fallback-dispatches 1)))
            (values 'sequential-reference nd ok?)))))))

(def (device-cps-ffn-stats (drv : device-cps-ffn-driver)) => :list
  (using (d drv :- device-cps-ffn-driver)
    `((gpu-cores           . ,d.gpu-cores)
      (k-res               . ,d.k-res)
      (max-active-tgs      . ,(fx* d.gpu-cores d.k-res))
      (sram-budget-bytes   . ,d.sram-budget)
      (req-sram-bytes      . ,(device-cps-sram-bytes d.h-cap d.chunk-f))
      (cps-dispatches      . ,d.cps-dispatches)
      (fallback-dispatches . ,d.fallback-dispatches)
      (saved-dispatches    . ,d.saved-dispatches))))

;; ============================================================================
;; 2. GQA Super32 Directed-Affine IEEE-754 Machine-Epsilon Annihilation Driver
;; ============================================================================

;; Epoch-freshness and shape guard matching Lean 4 `super32AnnihilationAdmitted`.
(def (device-gqa-super32-admit?
       (kv-write-epoch : :fixnum)
       (bounds-epoch : :fixnum)
       (h-q : :fixnum)
       (h-kv : :fixnum)
       (head-dim : :fixnum)
       (n-blocks : :fixnum)) => :boolean
  (and (fx= bounds-epoch kv-write-epoch)
       (fx>= h-kv 1)
       (fx>= h-q h-kv)
       (fx= (fxmodulo h-q h-kv) 0)
       (fx>= head-dim 1)
       (fx<= head-dim 128)
       (fx>= n-blocks 1)))

(defstruct device-gqa-super32-driver
  (prog
   (p-env-build  : :fixnum)
   (p-ref-attn   : :fixnum)
   (p-ann-attn   : :fixnum)
   (stats-buf-id : :fixnum)
   (stats-u32    : :u32vector)
   (zero-u32     : :u32vector)
   (bounds-epoch : :fixnum)
   (annihilated-waves   : :fixnum)
   (stale-fallback-waves : :fixnum)
   (total-blocks-skipped : :fixnum)
   (total-blocks-eval    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#device-gqa-super32-driver)

(def (device-gqa-super32-create! prog) => device-gqa-super32-driver
  (let* ((msl (emit-gqa-super-affine-annihilation-msl))
         (rc  (gpu-prog-load-library! prog +gqa-super32-lib-slot+ msl 0)))
    (when (< rc 0)
      (error "device-gqa-super32-create!: failed to compile GQA Super32 library" rc))
    (let ((p-env (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_envelope_build" -1 0 0 0 0))
          (p-ref (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_ref_full_attn" -1 0 0 0 0))
          (p-ann (gpu-prog-resolve-pso! prog +gqa-super32-lib-slot+ "kont_gqa_super_annihilation_attn" -1 0 0 0 0))
          (st-b  (gpu-prog-alloc-raw-buf! prog 16 0)))
      (when (or (< p-env 0) (< p-ref 0) (< p-ann 0) (< st-b 0))
        (error "device-gqa-super32-create!: failed to resolve GQA Super32 PSOs"
               p-env p-ref p-ann st-b))
      (make-device-gqa-super32-driver
        prog p-env p-ref p-ann st-b
        (make-u32vector 4 0) (make-u32vector 4 0)
        0 0 0 0 0))))

(def (%gqa-super32-pack-imms h-q h-kv n-kv head-dim n-blocks scale-u32 cutoff-u32 sink-blks local-blks)
  (let ((pack (fxior (fxarithmetic-shift-left (fxand sink-blks #xFFFF) 16)
                     (fxand local-blks #xFFFF))))
    `((7  ,(%u32-le h-q))
      (8  ,(%u32-le h-kv))
      (9  ,(%u32-le n-kv))
      (10 ,(%u32-le head-dim))
      (11 ,(%u32-le n-blocks))
      (12 ,(%u32-le scale-u32))
      (13 ,(%u32-le cutoff-u32))
      (14 ,(%u32-le pack)))))

;; Rebuild Super32 `[K_min, K_max]` envelopes on GPU and stamp `bounds-epoch = kv-write-epoch`.
(def (device-gqa-super32-rebuild-envelopes!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => :boolean
  (using (d drv :- device-gqa-super32-driver)
    (let* ((n-blocks (fxquotient (fx+ n-kv 31) 32))
           (cur-ep   (gpu-prog-kv-write-epoch d.prog))
           (tape     (make-u8vector +dev-disp-bytes+ 0))
           (bufs     `((0 ,(%h-dev q-bid))
                       (1 ,(%h-dev k-bid))
                       (2 ,(%h-dev v-bid))
                       (3 ,(%h-dev kmin-bid))
                       (4 ,(%h-dev kmax-bid))
                       (5 ,(%h-dev o-bid))
                       (6 ,(%h-dev d.stats-buf-id))))
           (imms     (%gqa-super32-pack-imms
                       h-q h-kv n-kv head-dim n-blocks
                       (f32->u32-bits scale) (f32->u32-bits cutoff)
                       sink-blks local-blks)))
      (if (or (fx<= n-blocks 0) (fx<= h-kv 0) (fx<= head-dim 0) (fx> head-dim 128))
        #f
        (begin
          (%pack-tg! tape 0 d.p-env-build n-blocks h-kv 128 bufs imms)
          (let ((ok? (%submit-and-wait! d.prog tape 1)))
            (when ok? (set! d.bounds-epoch cur-ep))
            ok?))))))

;; Execute GQA attention with strict `kv-write-epoch` freshness enforcement.
;; Returns `(values mode skipped-blocks eval-blocks ok?)` where `mode` is
;; `'super32-annihilation` iff bounds are fresh (or rebuilt via `auto-rebuild?: #t`),
;; otherwise `'full-reference-fallback` (zero stale-bounds false annihilation!).
(def (device-gqa-super32-exec!
       (drv : device-gqa-super32-driver)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (o-bid : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (n-kv : :fixnum) (head-dim : :fixnum)
       scale: (scale : :flonum := (/ 1.0 (sqrt (exact->inexact head-dim))))
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)
       auto-rebuild?: (auto-rebuild? : :boolean := #f)
       force-reference?: (force-ref? : :boolean := #f))
  (using (d drv :- device-gqa-super32-driver)
    (let* ((n-blocks (fxquotient (fx+ n-kv 31) 32))
           (cur-ep   (gpu-prog-kv-write-epoch d.prog)))
      (when (and auto-rebuild? (not force-ref?) (not (fx= d.bounds-epoch cur-ep)))
        (device-gqa-super32-rebuild-envelopes!
          drv q-bid k-bid v-bid kmin-bid kmax-bid o-bid
          h-q h-kv n-kv head-dim
          scale: scale cutoff: cutoff
          sink-blocks: sink-blks local-blocks: local-blks))
      (let* ((use-ann? (and (not force-ref?)
                            (device-gqa-super32-admit?
                              cur-ep d.bounds-epoch h-q h-kv head-dim n-blocks)))
             (pso      (if use-ann? d.p-ann-attn d.p-ref-attn))
             (tape     (make-u8vector +dev-disp-bytes+ 0))
             (bufs     `((0 ,(%h-dev q-bid))
                         (1 ,(%h-dev k-bid))
                         (2 ,(%h-dev v-bid))
                         (3 ,(%h-dev kmin-bid))
                         (4 ,(%h-dev kmax-bid))
                         (5 ,(%h-dev o-bid))
                         (6 ,(%h-dev d.stats-buf-id))))
             (imms     (%gqa-super32-pack-imms
                         h-q h-kv n-kv head-dim n-blocks
                         (f32->u32-bits scale) (f32->u32-bits cutoff)
                         sink-blks local-blks)))
        (gpu-prog-write-u32! d.prog d.stats-buf-id 0 d.zero-u32 4)
        (%pack-tg! tape 0 pso h-q 1 128 bufs imms)
        (let ((ok? (%submit-and-wait! d.prog tape 1)))
          (if (not ok?)
            (values (if use-ann? 'super32-annihilation 'full-reference-fallback) 0 0 #f)
            (begin
              (gpu-prog-read-u32! d.prog d.stats-buf-id 0 d.stats-u32 2)
              (let ((sk (u32vector-ref d.stats-u32 0))
                    (ev (u32vector-ref d.stats-u32 1)))
                (if use-ann?
                  (set! d.annihilated-waves (fx+ d.annihilated-waves 1))
                  (set! d.stale-fallback-waves (fx+ d.stale-fallback-waves 1)))
                (set! d.total-blocks-skipped (fx+ d.total-blocks-skipped sk))
                (set! d.total-blocks-eval (fx+ d.total-blocks-eval ev))
                (values (if use-ann? 'super32-annihilation 'full-reference-fallback)
                        sk ev #t)))))))))

(def (device-gqa-super32-stats (drv : device-gqa-super32-driver)) => :list
  (using (d drv :- device-gqa-super32-driver)
    `((kv-write-epoch       . ,(gpu-prog-kv-write-epoch d.prog))
      (bounds-epoch         . ,d.bounds-epoch)
      (bounds-fresh?        . ,(fx= d.bounds-epoch (gpu-prog-kv-write-epoch d.prog)))
      (annihilated-waves    . ,d.annihilated-waves)
      (stale-fallback-waves . ,d.stale-fallback-waves)
      (total-blocks-skipped . ,d.total-blocks-skipped)
      (total-blocks-eval    . ,d.total-blocks-eval))))
