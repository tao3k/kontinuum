;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Dynamic Quantized Wave-Plan & MoE Expert-Coalescing Compiler
;;; (`runtime/framework/wave-plan-compiler.ss`, ADR-0090).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; Strictly honors the Gerbil-Scheme and C Frameworks separation:
;;;   - Gerbil-Scheme Framework owns 100% of dynamic policy & compilation:
;;;       1. Capability-aware precision & microkernel dispatch planning
;;;          (`compile-gemm-dispatch-plan`) preserving exact F32 0-ULP when
;;;          requested and selecting ARM64 I8MM (`SMMLA`) / `SDOT` for B >= 4
;;;          speculative and batched waves.
;;;       2. Canonical CSR MoE expert-coalescing wave compiler
;;;          (`compile-moe-wave-plan`) for `Qwen4-35B-A3B` (`E=256, topK=8`) and
;;;          `Gemma-4-26B-A4B-it` (`E=128, topK=8`) with deterministic LPT
;;;          (Longest-Processing-Time descending bucket size, ascending expert_id)
;;;          ordering so Actor-Fanout Chase-Lev workers steal heavy experts first.
;;;       3. Actor-Fanout Chase-Lev execution (`execute-gemm-plan-fanout!`,
;;;          `execute-moe-wave-plan-fanout!`) reusing `dynamic-wave-execute-fanout!`
;;;          over stateless C microkernels with bit-exact `1W == NW` determinism.
;;; Strictly ZERO `Any`/`:t` types, ZERO `(thread-sleep!)`, ZERO `getenv()`.

(import
 :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export +i8mm-mode-f32-exact+
        +i8mm-mode-scalar+
        +i8mm-mode-sdot+
        +i8mm-mode-smmla+
        gemm-dispatch-plan
        make-gemm-dispatch-plan
        gemm-dispatch-plan?
        gemm-dispatch-plan-dtype
        gemm-dispatch-plan-strategy
        gemm-dispatch-plan-c-mode
        gemm-dispatch-plan-batch
        gemm-dispatch-plan-rows
        gemm-dispatch-plan-cols
        gemm-dispatch-plan-tile-rows
        gemm-dispatch-plan-workers
        compile-gemm-dispatch-plan
        compile-gemm-dispatch-plan/caps
        execute-gemm-plan-fanout!
        moe-wave-plan
        make-moe-wave-plan
        moe-wave-plan?
        moe-wave-plan-batch
        moe-wave-plan-top-k
        moe-wave-plan-n-experts
        moe-wave-plan-active-experts
        moe-wave-plan-c-mode
        moe-wave-plan-workers
        moe-wave-plan-bw-reduction
        moe-wave-plan-expert-ids
        moe-wave-plan-bucket-offsets
        moe-wave-plan-token-indices
        moe-wave-plan-slot-indices
        moe-wave-plan-slot-weights
        compile-moe-wave-plan
        compile-moe-wave-plan/caps
        execute-moe-wave-plan-fanout!)

(def +i8mm-mode-f32-exact+ 0)
(def +i8mm-mode-scalar+    1)
(def +i8mm-mode-sdot+      2)
(def +i8mm-mode-smmla+     3)

;; ============================================================================
;; 1. Dynamic Precision & Microkernel Dispatch Plan Compiler
;; ============================================================================

(defstruct gemm-dispatch-plan
  ((dtype     : :symbol)
   (strategy  : :symbol)
   (c-mode    : :fixnum)
   (batch     : :fixnum)
   (rows      : :fixnum)
   (cols      : :fixnum)
   (tile-rows : :fixnum)
   (workers   : :fixnum))
  final: #t)

(def (compile-gemm-dispatch-plan/caps (caps : substrate-caps)
                                      (dtype : :symbol)
                                      (batch : :fixnum)
                                      (rows : :fixnum)
                                      (cols : :fixnum)
                                      (require-f32-0ulp? : :boolean := #f)
                                      (desired-workers : :fixnum := 0)) => gemm-dispatch-plan
  (unless (or (eq? dtype 'q4_0) (eq? dtype 'q8_0))
    (error "compile-gemm-dispatch-plan: unsupported dtype (expected 'q4_0 or 'q8_0)" dtype))
  (unless (and (fx> batch 0) (fx> rows 0) (fx> cols 0) (fx= (fxand cols 31) 0))
    (error "compile-gemm-dispatch-plan: invalid matrix dimensions (K must be multiple of 32)"
           batch rows cols))
  (let* ((valid?    (substrate-caps-valid? caps))
         (_         (unless valid?
                      (error "compile-gemm-dispatch-plan: substrate capability manifest invalid")))
         (has-i8mm? (substrate-caps-has-isa? caps +cap-arm-i8mm+))
         (has-sdot? (substrate-caps-has-isa? caps +cap-arm-sdot+))
         (hw-thr    (fxmax 1 (substrate-caps-pool-threads caps)))
         (c-mode    (cond
                     ((or require-f32-0ulp? (fx< batch 4)) +i8mm-mode-f32-exact+)
                     (has-i8mm? +i8mm-mode-smmla+)
                     (has-sdot? +i8mm-mode-sdot+)
                     (else      +i8mm-mode-scalar+)))
         (strategy  (cond
                     ((fx= c-mode +i8mm-mode-f32-exact+) 'f32-k-tiled)
                     ((fx= c-mode +i8mm-mode-smmla+)     'i8mm-smmla)
                     ((fx= c-mode +i8mm-mode-sdot+)      'sdot)
                     (else                               'scalar-q8)))
         ;; Align tile rows to 8 (SMMLA 8-row tile height) with ~4 tiles/worker for Chase-Lev stealing
         (target-tiles (fxmax 1 (fx* hw-thr 4)))
         (raw-tile     (fxmax 8 (fxquotient (fx+ rows (fx- target-tiles 1)) target-tiles)))
         (tile-rows    (fx* (fxquotient (fx+ raw-tile 7) 8) 8))
         (n-tiles      (fxquotient (fx+ rows (fx- tile-rows 1)) tile-rows))
         (workers      (if (fx> desired-workers 0)
                         (fxmin (fxmin (fxmax 1 desired-workers) n-tiles) hw-thr)
                         (fxmin n-tiles hw-thr))))
    (make-gemm-dispatch-plan dtype strategy c-mode batch rows cols tile-rows workers)))

(def (compile-gemm-dispatch-plan (dtype : :symbol)
                                 (batch : :fixnum)
                                 (rows : :fixnum)
                                 (cols : :fixnum)
                                 (require-f32-0ulp? : :boolean := #f)
                                 (desired-workers : :fixnum := 0)) => gemm-dispatch-plan
  (compile-gemm-dispatch-plan/caps (active-substrate-caps) dtype batch rows cols
                                   require-f32-0ulp? desired-workers))

;; Execute a Scheme-compiled quantized GEMM plan across Actor-Fanout Chase-Lev workers.
;; Quantizes and packs activations ONCE before dispatching disjoint `[rlo, rhi)` tiles.
(def (execute-gemm-plan-fanout! (plan : gemm-dispatch-plan)
                             (x-f32 : :f32vector)
                             (w-u8 : :u8vector)
                             (qs-off : :integer)
                             (out-f32 : :f32vector)
                             (slab-pool : worker-slab-pool)
                             (override-mode : :fixnum := 0)) => :fixnum
  (using (p plan :- gemm-dispatch-plan)
    (let* ((dtype     p.dtype)
           (B         p.batch)
           (M         p.rows)
           (K         p.cols)
           (trows     p.tile-rows)
           (mode      (if (fx> override-mode 0) override-mode p.c-mode))
           (workers   p.workers)
           (is-q4?    (eq? dtype 'q4_0)))
      (when (fx= mode +i8mm-mode-f32-exact+)
        (error "execute-gemm-plan-fanout!: plan requires exact F32 K-tiled path, not Q8 activation kernel"
               dtype B))
      (let* ((need-bytes (:- (simd-q8-prepack-bytes B K) :fixnum))
             (prepack-u8 (make-u8vector need-bytes 0))
             (pack-ok    (simd-q8-prepack-acts! x-f32 B K (if is-q4? 1 0) prepack-u8)))
        (unless (fx= pack-ok 1)
          (error "execute-gemm-plan-fanout!: Q8 activation prepack failed" B K need-bytes))
        (let ((n-tiles (fxquotient (fx+ M (fx- trows 1)) trows)))
          (dynamic-wave-execute-fanout!
            n-tiles slab-pool
            (lambda (_wid _slab tidx)
              (let* ((rlo (fx* tidx trows))
                     (rhi (fxmin M (fx+ rlo trows)))
                     (ok  (if is-q4?
                            (simd-gemm-q4-prepacked-range!
                              prepack-u8 B w-u8 qs-off M K rlo rhi mode out-f32)
                            (simd-gemm-q8-prepacked-range!
                              prepack-u8 B w-u8 M K rlo rhi mode out-f32))))
                (unless (fx= ok 1)
                  (error "execute-gemm-plan-fanout!: C substrate range microkernel rejected arguments"
                         dtype rlo rhi mode))))
            workers 1)
          n-tiles)))))

;; ============================================================================
;; 2. Dynamic MoE Expert-Coalescing CSR Wave Compiler (Qwen4 / Gemma-4)
;; ============================================================================

(defstruct moe-wave-plan
  ((batch          : :fixnum)
   (top-k          : :fixnum)
   (n-experts      : :fixnum)
   (active-experts : :fixnum)
   (c-mode         : :fixnum)
   (workers        : :fixnum)
   (bw-reduction   : :flonum)
   (expert-ids     : :s32vector)
   (bucket-offsets : :s32vector)
   (token-indices  : :s32vector)
   (slot-indices   : :s32vector)
   (slot-weights   : :f32vector))
  final: #t)

;; Deterministic insertion sort on active experts by LPT order:
;;   primary: bucket count descending (steal fattest experts first)
;;   tie-break: expert_id ascending (canonical total order)
(def (%sort-active-experts-lpt! (active-eids : :s32vector) (counts : :s32vector) (n : :fixnum)) => :void
  (let lp ((i 1 :- :fixnum))
    (when (fx< i n)
      (let* ((eid (s32vector-ref active-eids i))
             (cnt (s32vector-ref counts eid)))
        (let shift ((j (fx- i 1) :- :fixnum))
          (if (and (fx>= j 0)
                   (let* ((peid (s32vector-ref active-eids j))
                          (pcnt (s32vector-ref counts peid)))
                     (or (fx> cnt pcnt)
                         (and (fx= cnt pcnt) (fx< eid peid)))))
            (begin
              (s32vector-set! active-eids (fx+ j 1) (s32vector-ref active-eids j))
              (shift (fx- j 1)))
            (s32vector-set! active-eids (fx+ j 1) eid))))
      (lp (fx+ i 1)))))

(def (compile-moe-wave-plan/caps (caps : substrate-caps)
                                 (batch : :fixnum)
                                 (top-k : :fixnum)
                                 (n-experts : :fixnum)
                                 (router-eids : :s32vector)
                                 (router-weights : :f32vector)
                                 (desired-workers : :fixnum := 0)) => moe-wave-plan
  (unless (and (fx> batch 0) (fx> top-k 0) (fx> n-experts 0))
    (error "compile-moe-wave-plan: invalid batch/top-k/n-experts" batch top-k n-experts))
  (let ((total (fx* batch top-k)))
    (unless (and (fx>= (s32vector-length router-eids) total)
                 (fx>= (f32vector-length router-weights) total))
      (error "compile-moe-wave-plan: router buffers too small" total))
    (let* ((has-i8mm? (substrate-caps-has-isa? caps +cap-arm-i8mm+))
           (has-sdot? (substrate-caps-has-isa? caps +cap-arm-sdot+))
           (hw-thr    (fxmax 1 (substrate-caps-pool-threads caps)))
           (c-mode    (cond
                       (has-i8mm? +i8mm-mode-smmla+)
                       (has-sdot? +i8mm-mode-sdot+)
                       (else      +i8mm-mode-scalar+)))
           (counts    (make-s32vector n-experts 0)))
      ;; Pass 1: count token assignments per expert (fail-closed range validation)
      (let lp ((i 0 :- :fixnum))
        (when (fx< i total)
          (let ((eid (s32vector-ref router-eids i)))
            (unless (and (fx>= eid 0) (fx< eid n-experts))
              (error "compile-moe-wave-plan: expert_id out of bounds" eid n-experts))
            (s32vector-set! counts eid (fx+ (s32vector-ref counts eid) 1)))
          (lp (fx+ i 1))))
      ;; Pass 2: collect active experts and sort deterministically by LPT order
      (let* ((n-active (let lp ((e 0 :- :fixnum) (acc 0 :- :fixnum)) => :fixnum
                         (if (fx>= e n-experts)
                           acc
                           (lp (fx+ e 1) (if (fx> (s32vector-ref counts e) 0) (fx+ acc 1) acc)))))
             (active-eids (make-s32vector n-active 0)))
        (let lp ((e 0 :- :fixnum) (p 0 :- :fixnum))
          (when (fx< e n-experts)
            (if (fx> (s32vector-ref counts e) 0)
              (begin (s32vector-set! active-eids p e) (lp (fx+ e 1) (fx+ p 1)))
              (lp (fx+ e 1) p))))
        (%sort-active-experts-lpt! active-eids counts n-active)
        ;; Pass 3: build CSR bucket offsets + expert_id -> bucket lookup
        (let* ((offsets     (make-s32vector (fx+ n-active 1) 0))
               (eid->bucket (make-s32vector n-experts -1))
               (cursors     (make-s32vector n-active 0))
               (tok-idx     (make-s32vector total 0))
               (slot-idx    (make-s32vector total 0))
               (slot-wt     (make-f32vector total 0.0)))
          (let lp ((bi 0 :- :fixnum) (acc 0 :- :fixnum))
            (when (fx< bi n-active)
              (let ((eid (s32vector-ref active-eids bi)))
                (s32vector-set! eid->bucket eid bi)
                (s32vector-set! offsets bi acc)
                (s32vector-set! cursors bi acc)
                (lp (fx+ bi 1) (fx+ acc (s32vector-ref counts eid))))))
          (s32vector-set! offsets n-active total)
          ;; Pass 4: scatter (token, topk_slot, weight) into canonical CSR buckets
          (let lp-b ((b 0 :- :fixnum))
            (when (fx< b batch)
              (let lp-s ((s 0 :- :fixnum))
                (when (fx< s top-k)
                  (let* ((idx (fx+ (fx* b top-k) s))
                         (eid (s32vector-ref router-eids idx))
                         (bi  (s32vector-ref eid->bucket eid))
                         (pos (s32vector-ref cursors bi)))
                    (s32vector-set! tok-idx  pos b)
                    (s32vector-set! slot-idx pos idx)
                    (f32vector-set! slot-wt  pos (f32vector-ref router-weights idx))
                    (s32vector-set! cursors  bi (fx+ pos 1)))
                  (lp-s (fx+ s 1))))
              (lp-b (fx+ b 1))))
          (let* ((bw-red  (if (fx> n-active 0)
                            (fl/ (exact->inexact total) (exact->inexact n-active))
                            1.0))
                 (workers (if (fx> desired-workers 0)
                            (fxmin (fxmin (fxmax 1 desired-workers) n-active) hw-thr)
                            (fxmin n-active hw-thr))))
            (make-moe-wave-plan batch top-k n-experts n-active c-mode workers bw-red
                                active-eids offsets tok-idx slot-idx slot-wt)))))))

(def (compile-moe-wave-plan (batch : :fixnum)
                            (top-k : :fixnum)
                            (n-experts : :fixnum)
                            (router-eids : :s32vector)
                            (router-weights : :f32vector)
                            (desired-workers : :fixnum := 0)) => moe-wave-plan
  (compile-moe-wave-plan/caps (active-substrate-caps) batch top-k n-experts
                              router-eids router-weights desired-workers))

;; Execute all active LPT-sorted MoE expert buckets via Actor-Fanout Chase-Lev work-stealing,
;; then perform deterministic canonical top-K slot reduction (`1W == NW` bit-exact 0-ULP).
(def (execute-moe-wave-plan-fanout! (plan : moe-wave-plan)
                                 (x-f32 : :f32vector)
                                 (experts-w-u8 : :u8vector)
                                 (expert-byte-stride : :integer)
                                 (qs-off : :integer)
                                 (M : :fixnum)
                                 (K : :fixnum)
                                 (out-y-f32 : :f32vector)
                                 (slab-pool : worker-slab-pool)
                                 (override-mode : :fixnum := 0)) => :fixnum
  (using (p plan :- moe-wave-plan)
    (let* ((B       p.batch)
           (top-k   p.top-k)
           (n-act   p.active-experts)
           (total   (fx* B top-k))
           (mode    (if (fx> override-mode 0) override-mode p.c-mode))
           (workers p.workers)
           (eids    p.expert-ids)
           (offs    p.bucket-offsets)
           (tidx    p.token-indices)
           (sidx    p.slot-indices)
           (swt     p.slot-weights)
           ;; Disjoint per-bucket output arena: bucket bi owns [offs[bi]*M .. offs[bi+1]*M)
           (b-out   (make-f32vector (fx* total M) 0.0))
           ;; Inverse map slot_idx -> bucket_pos for canonical slot-order reduction
           (slot->pos (make-s32vector total 0)))
      (let lp ((pos 0 :- :fixnum))
        (when (fx< pos total)
          (s32vector-set! slot->pos (s32vector-ref sidx pos) pos)
          (lp (fx+ pos 1))))
      ;; Stage 1: Parallel Chase-Lev LPT bucket execution across stateless C microkernel
      (dynamic-wave-execute-fanout!
        n-act slab-pool
        (lambda (_wid _slab bi)
          (let* ((eid   (s32vector-ref eids bi))
                 (tlo   (s32vector-ref offs bi))
                 (thi   (s32vector-ref offs (fx+ bi 1)))
                 (w-off (* eid expert-byte-stride))
                 (o-off (fx* tlo M))
                 (ok    (simd-moe-bucket-q4!
                          x-f32 B tidx tlo thi experts-w-u8 w-off qs-off M K mode b-out o-off)))
            (unless (fx= ok 1)
              (error "execute-moe-wave-plan-fanout!: C MoE bucket microkernel failed"
                     eid tlo thi mode))))
        workers 1)
      ;; Stage 2: Canonical per-token reduction in deterministic slot order 0 .. topK-1
      (let lp-b ((b 0 :- :fixnum))
        (when (fx< b B)
          (let ((y-base (fx* b M)))
            (let lp-m ((m 0 :- :fixnum))
              (when (fx< m M)
                (let lp-s ((s 0 :- :fixnum) (acc 0.0 :- :flonum))
                  (if (fx>= s top-k)
                    (f32vector-set! out-y-f32 (fx+ y-base m) acc)
                    (let* ((slot (fx+ (fx* b top-k) s))
                           (pos  (s32vector-ref slot->pos slot))
                           (w    (f32vector-ref swt pos))
                           (v    (f32vector-ref b-out (fx+ (fx* pos M) m))))
                      (lp-s (fx+ s 1) (fl+ acc (fl* w v))))))
                (lp-m (fx+ m 1)))))
          (lp-b (fx+ b 1))))
      n-act)))
