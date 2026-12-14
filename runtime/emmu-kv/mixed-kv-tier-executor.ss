;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme EMMU Plane-B Dual-Tier Mixed-Precision KV (`Q8_0` Hot Sink/Local +
;;; Split-8 Nibble `Q4_0` Warm Interior, `1,024x` Compound DRAM Reduction) Executor
;;; (`runtime/emmu-kv/mixed-kv-tier-executor.ss`, ADR-0103).
;;;
;;; Layer Rank 2 (strictly above `runtime/substrate-bridge` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;; Strictly ZERO `:t`/`:Any`, ZERO blocking thread sleeps, ZERO env overrides.

(import
 :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export +emmu-kv-tier-q8-hot+
        +emmu-kv-tier-q4-warm+
        emmu-mixed-kv-2d-plan
        make-emmu-mixed-kv-2d-plan
        emmu-mixed-kv-2d-plan?
        emmu-mixed-kv-2d-plan-batch-size
        emmu-mixed-kv-2d-plan-n-q-heads
        emmu-mixed-kv-2d-plan-n-kv-heads
        emmu-mixed-kv-2d-plan-n-pairs
        emmu-mixed-kv-2d-plan-n-blocks
        emmu-mixed-kv-2d-plan-blk-tokens
        emmu-mixed-kv-2d-plan-head-dim
        emmu-mixed-kv-2d-plan-wave-domain
        emmu-mixed-kv-2d-plan-n-sink
        emmu-mixed-kv-2d-plan-n-local
        emmu-mixed-kv-2d-plan-threshold
        emmu-mixed-kv-2d-plan-workers
        emmu-mixed-kv-2d-plan-hot-blocks
        emmu-mixed-kv-2d-plan-warm-blocks
        emmu-mixed-kv-2d-plan-plane-b-mixed-bytes
        emmu-mixed-kv-2d-plan-plane-b-q8-bytes
        emmu-mixed-kv-2d-plan-plane-b-fp32-bytes
        make-emmu-mixed-kv-tier-table
        compile-emmu-mixed-kv-2d-plan/caps
        compile-emmu-mixed-kv-2d-plan
        quantize-emmu-q4-kv-slab!
        execute-emmu-mixed-kv-2d-fanout!)

(def +emmu-kv-tier-q8-hot+  0)
(def +emmu-kv-tier-q4-warm+ 1)

(defstruct emmu-mixed-kv-2d-plan
  ((batch-size          : :fixnum)
   (n-q-heads           : :fixnum)
   (n-kv-heads          : :fixnum)
   (n-pairs             : :fixnum)
   (n-blocks            : :fixnum)
   (blk-tokens          : :fixnum)
   (head-dim            : :fixnum)
   (wave-domain         : :fixnum)
   (n-sink              : :fixnum)
   (n-local             : :fixnum)
   (threshold           : :flonum)
   (workers             : :fixnum)
   (hot-blocks          : :fixnum)
   (warm-blocks         : :fixnum)
   (plane-b-mixed-bytes : :integer)
   (plane-b-q8-bytes    : :integer)
   (plane-b-fp32-bytes  : :integer))
  final: #t)

(def (make-emmu-mixed-kv-tier-table (n-kv-heads : :fixnum)
                                    (n-blocks : :fixnum)
                                    (n-sink : :fixnum)
                                    (n-local : :fixnum)) => :u8vector
  (let ((tbl (make-u8vector (fx* n-kv-heads n-blocks) +emmu-kv-tier-q4-warm+)))
    (let kh-lp ((kh 0 :- :fixnum))
      (when (fx< kh n-kv-heads)
        (let ((base (fx* kh n-blocks)))
          (let blk-lp ((blk 0 :- :fixnum))
            (when (fx< blk n-blocks)
              (when (or (fx< blk n-sink) (fx>= (fx+ blk n-local) n-blocks))
                (u8vector-set! tbl (fx+ base blk) +emmu-kv-tier-q8-hot+))
              (blk-lp (fx+ blk 1)))))
        (kh-lp (fx+ kh 1))))
    tbl))

(def (compile-emmu-mixed-kv-2d-plan/caps (caps : substrate-caps)
                                         (batch-size : :fixnum)
                                         (n-q-heads : :fixnum)
                                         (n-kv-heads : :fixnum)
                                         (n-blocks : :fixnum)
                                         (blk-tokens : :fixnum)
                                         (head-dim : :fixnum)
                                         (wave-domain : :fixnum)
                                         (req-domains : :u32vector)
                                         (block-tiers : :u8vector)
                                         (n-sink : :fixnum)
                                         (n-local : :fixnum)
                                         (threshold : :flonum)
                                         (desired-workers : :fixnum := 0)) => emmu-mixed-kv-2d-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-mixed-kv-2d-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx>= (u8vector-length block-tiers) (fx* n-kv-heads n-blocks))
               (fx> wave-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (let ((gqa (fxquotient n-q-heads n-kv-heads)))
                 (and (fx>= gqa 2) (fx= (fxand gqa 1) 0)))
               (fx>= n-blocks 1) (fx<= n-blocks 1024)
               (fx>= blk-tokens 1)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0)
               (fx>= n-sink 0) (fx>= n-local 0))
    (error "compile-emmu-mixed-kv-2d-plan/caps: invalid dual-tier KV dims or odd GQA ratio"
           batch-size n-q-heads n-kv-heads n-blocks head-dim wave-domain))
  ;; Fail-closed Weaver tenant check
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-mixed-kv-2d-plan/caps: cross-tenant Weaver violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  ;; Fail-closed Red-Team /tier validation across all (kv_head, block)
  (let ((hot-cnt 0)
        (warm-cnt 0))
    (let kh-lp ((kh 0 :- :fixnum))
      (when (fx< kh n-kv-heads)
        (let ((base (fx* kh n-blocks)))
          (let blk-lp ((blk 0 :- :fixnum))
            (when (fx< blk n-blocks)
              (let ((tr     (u8vector-ref block-tiers (fx+ base blk)))
                    (is-pin (or (fx< blk n-sink) (fx>= (fx+ blk n-local) n-blocks))))
                (when (fx> tr +emmu-kv-tier-q4-warm+)
                  (error "compile-emmu-mixed-kv-2d-plan/caps: unknown KV tier" kh blk tr))
                (when (and is-pin (not (fx= tr +emmu-kv-tier-q8-hot+)))
                  (error "compile-emmu-mixed-kv-2d-plan/caps: sink/local Q4 downgrade forbidden"
                         kh blk tr))
                (if (fx= tr +emmu-kv-tier-q8-hot+)
                  (set! hot-cnt (fx+ hot-cnt 1))
                  (set! warm-cnt (fx+ warm-cnt 1))))
              (blk-lp (fx+ blk 1)))))
        (kh-lp (fx+ kh 1))))
    (let* ((n-pairs (fxarithmetic-shift-right n-q-heads 1))
           (hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
           (workers (fxmin n-pairs
                           (if (fx> desired-workers 0)
                             (fxmin desired-workers hw-thr)
                             hw-thr)))
           (b-mix   (+ (* hot-cnt blk-tokens head-dim)
                       (* warm-cnt blk-tokens (fxarithmetic-shift-right head-dim 1))))
           (b-q8    (* n-kv-heads n-blocks blk-tokens head-dim))
           (b-f32   (* b-q8 4)))
      (make-emmu-mixed-kv-2d-plan
        batch-size n-q-heads n-kv-heads n-pairs n-blocks blk-tokens head-dim
        wave-domain n-sink n-local threshold workers hot-cnt warm-cnt b-mix b-q8 b-f32))))

(def (compile-emmu-mixed-kv-2d-plan (batch-size : :fixnum)
                                    (n-q-heads : :fixnum)
                                    (n-kv-heads : :fixnum)
                                    (n-blocks : :fixnum)
                                    (blk-tokens : :fixnum)
                                    (head-dim : :fixnum)
                                    (wave-domain : :fixnum)
                                    (req-domains : :u32vector)
                                    (block-tiers : :u8vector)
                                    (n-sink : :fixnum)
                                    (n-local : :fixnum)
                                    (threshold : :flonum)
                                    (desired-workers : :fixnum := 0)) => emmu-mixed-kv-2d-plan
  (compile-emmu-mixed-kv-2d-plan/caps (active-substrate-caps)
                                      batch-size n-q-heads n-kv-heads n-blocks
                                      blk-tokens head-dim wave-domain req-domains block-tiers
                                      n-sink n-local threshold desired-workers))

(def (quantize-emmu-q4-kv-slab! (src-f32 : :f32vector)
                                (n-vecs : :fixnum)
                                (head-dim : :fixnum)
                                (dst-u8 : :u8vector)
                                (dst-scales : :f32vector)) => :boolean
  (let ((ok (emmu-q4-quantize-slab! src-f32 n-vecs head-dim dst-u8 dst-scales)))
    (unless (fx= ok 1)
      (error "quantize-emmu-q4-kv-slab!: C Split-8 Q4_0 quantization rejected" n-vecs head-dim))
    #t))

(def (execute-emmu-mixed-kv-2d-fanout! (plan : emmu-mixed-kv-2d-plan)
                                    (q-batch-f32 : :f32vector)
                                    (k-min-u16 : :u16vector)
                                    (k-max-u16 : :u16vector)
                                    (blk-dom-u32 : :u32vector)
                                    (blk-seq-u32 : :u32vector)
                                    (blk-tier-u8 : :u8vector)
                                    (k8-u8 : :u8vector)
                                    (k8-scales : :f32vector)
                                    (v8-u8 : :u8vector)
                                    (v8-scales : :f32vector)
                                    (k4-u8 : :u8vector)
                                    (k4-scales : :f32vector)
                                    (v4-u8 : :u8vector)
                                    (v4-scales : :f32vector)
                                    (req-domains : :u32vector)
                                    (out-batch-f32 : :f32vector)
                                    (kept-out-u32 : :u32vector)
                                    (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-mixed-kv-2d-plan)
    (let* ((B       p.batch-size)
           (nq      p.n-q-heads)
           (nkv     p.n-kv-heads)
           (npairs  p.n-pairs)
           (nb      p.n-blocks)
           (bt      p.blk-tokens)
           (hd      p.head-dim)
           (wdom    p.wave-domain)
           (nsink   p.n-sink)
           (nloc    p.n-local)
           (thresh  p.threshold)
           (inv-sd  (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (workers p.workers)
           (per     (fxquotient (fx+ npairs (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ npairs (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-s32-mixed-kv-2d-range!
                    q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32 blk-tier-u8
                    k8-u8 k8-scales v8-u8 v8-scales k4-u8 k4-scales v4-u8 v4-scales
                    B nq nkv 0 npairs nb bt hd wdom
                    req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
          (unless (fx= ok 1)
            (error "execute-emmu-mixed-kv-2d-fanout!: C dual-tier mixed KV failed" B nq nb wdom))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin npairs (fx+ lo per)))
                     (ok (emmu-s32-mixed-kv-2d-range!
                           q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32 blk-tier-u8
                           k8-u8 k8-scales v8-u8 v8-scales k4-u8 k4-scales v4-u8 v4-scales
                           B nq nkv lo hi nb bt hd wdom
                           req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-mixed-kv-2d-fanout!: C dual-tier mixed KV slice failed" lo hi B wdom))))
            slices 1)
          slices)))))
