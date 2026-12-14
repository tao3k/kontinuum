;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme EMMU-Native Multi-Token Speculative Tree Verification &
;;; Q8_0 ARM64 I8MM (SMMLA) GDN Recurrent State Executor (`runtime/emmu-kv/spec-tree-verify.ss`, ADR-0106).
;;;
;;; 100% Model-Agnostic & Parameterized: tree size `K in [1, 16]`, GDN head count,
;;; `dk`/`dv` (multiples of 8 up to 256), and hybrid layer schedules are all runtime
;;; Scheme parameters — zero hardcoded model names or layer counts.
;;; Layer Rank 2 (strictly above `runtime/substrate-bridge` [1] and C Substrate [0]).

(import
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph)

(export +emmu-spec-max-tree-k+
        emmu-spec-tree-topology
        make-emmu-spec-tree-topology
        emmu-spec-tree-topology?
        emmu-spec-tree-topology-k
        emmu-spec-tree-topology-parent
        emmu-spec-tree-topology-ancestor-mask
        emmu-spec-tree-receipt
        make-emmu-spec-tree-receipt
        emmu-spec-tree-receipt?
        emmu-spec-tree-receipt-k
        emmu-spec-tree-receipt-accept-len
        emmu-spec-tree-receipt-bonus-tok
        emmu-spec-tree-receipt-accept-path
        emmu-gdn-q8-spec-plan
        make-emmu-gdn-q8-spec-plan
        emmu-gdn-q8-spec-plan?
        emmu-gdn-q8-spec-plan-n-heads
        emmu-gdn-q8-spec-plan-k
        emmu-gdn-q8-spec-plan-dk
        emmu-gdn-q8-spec-plan-dv
        emmu-gdn-q8-spec-plan-weaver-domain
        emmu-gdn-q8-spec-plan-workers
        make-linear-spec-tree-topology
        make-spec-tree-topology-from-parents
        verify-emmu-spec-tree-prefix!
        quantize-emmu-gdn-q8-state!
        compile-emmu-gdn-q8-spec-plan/caps
        compile-emmu-gdn-q8-spec-plan
        execute-emmu-gdn-q8-spec-tree-fanout!)

(def +emmu-spec-max-tree-k+ 16)

(defstruct emmu-spec-tree-topology
  ((k             : :fixnum)
   (parent        : :u32vector)
   (ancestor-mask : :u16vector))
  final: #t)

(defstruct emmu-spec-tree-receipt
  ((k           : :fixnum)
   (accept-len  : :fixnum)
   (bonus-tok   : :fixnum)
   (accept-path : :u32vector))
  final: #t)

(defstruct emmu-gdn-q8-spec-plan
  ((n-heads       : :fixnum)
   (k             : :fixnum)
   (dk            : :fixnum)
   (dv            : :fixnum)
   (weaver-domain : :fixnum)
   (workers       : :fixnum))
  final: #t)

;; Builds a causal ancestor bitmask table from any strictly topological parent vector
;; (`parent[0] = 0`, `parent[i] < i` for `i >= 1`). Fails closed on cycles/forward parents.
(def (make-spec-tree-topology-from-parents (parent : :u32vector)) => emmu-spec-tree-topology
  (let ((K (u32vector-length parent)))
    (unless (and (fx>= K 1) (fx<= K +emmu-spec-max-tree-k+)
                 (fx= (u32vector-ref parent 0) 0))
      (error "make-spec-tree-topology-from-parents: invalid tree size or root parent" K))
    (let ((masks (make-u16vector K 0)))
      (u16vector-set! masks 0 1)
      (let lp ((i 1 :- :fixnum))
        (when (fx< i K)
          (let ((p (u32vector-ref parent i)))
            (unless (and (fx>= p 0) (fx< p i))
              (error "make-spec-tree-topology-from-parents: non-topological/cyclic parent" i p))
            (u16vector-set! masks i
              (fxior (u16vector-ref masks p) (fxarithmetic-shift-left 1 i))))
          (lp (fx+ i 1))))
      (make-emmu-spec-tree-topology K parent masks))))

(def (make-linear-spec-tree-topology (K : :fixnum)) => emmu-spec-tree-topology
  (unless (and (fx>= K 1) (fx<= K +emmu-spec-max-tree-k+))
    (error "make-linear-spec-tree-topology: invalid K" K))
  (let ((par (make-u32vector K 0)))
    (let lp ((i 1 :- :fixnum))
      (when (fx< i K)
        (u32vector-set! par i (fx- i 1))
        (lp (fx+ i 1))))
    (make-spec-tree-topology-from-parents par)))

(def (verify-emmu-spec-tree-prefix! (topo : emmu-spec-tree-topology)
                                    (draft-toks : :u32vector)
                                    (target-toks : :u32vector)
                                    (weaver-domain : :fixnum)
                                    (expected-domain : :fixnum)) => emmu-spec-tree-receipt
  (using (t topo :- emmu-spec-tree-topology)
    (let* ((K    t.k)
           (path (make-u32vector K 0))
           (res  (make-u32vector 2 0))
           (ok   (emmu-spec-tree-verify-prefix-pure!
                   t.parent t.ancestor-mask draft-toks target-toks
                   K weaver-domain expected-domain path res)))
      (unless (fx= ok 1)
        (error "verify-emmu-spec-tree-prefix!: fail-closed rejection (mask/cycle/tenant)"
               K weaver-domain expected-domain))
      (make-emmu-spec-tree-receipt K (u32vector-ref res 0) (u32vector-ref res 1) path))))

(def (quantize-emmu-gdn-q8-state! (state-f32 : :f32vector)
                                  (n-heads : :fixnum)
                                  (dv : :fixnum)
                                  (dk : :fixnum)
                                  (state-i8-u8 : :u8vector)
                                  (state-scales : :f32vector)) => :void
  (let ((ok (emmu-gdn-q8-quantize-state!
              state-f32 n-heads dv dk state-i8-u8 state-scales)))
    (unless (fx= ok 1)
      (error "quantize-emmu-gdn-q8-state!: C Q8_0 state quantization failed" n-heads dv dk))))

(def (compile-emmu-gdn-q8-spec-plan/caps (caps : substrate-caps)
                                         (n-heads : :fixnum)
                                         (K : :fixnum)
                                         (dk : :fixnum)
                                         (dv : :fixnum)
                                         (weaver-domain : :fixnum)
                                         (desired-workers : :fixnum := 0)) => emmu-gdn-q8-spec-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0)
               (substrate-caps-has-isa? caps +cap-emmu-spec-tree-i8mm-gdn+))
    (error "compile-emmu-gdn-q8-spec-plan/caps: C substrate boundary or CAP_EMMU_SPEC_TREE_I8MM_GDN invalid"))
  (unless (and (fx>= n-heads 1)
               (fx>= K 1) (fx<= K +emmu-spec-max-tree-k+)
               (fx>= dk 8) (fx<= dk 256) (fx= (fxand dk 7) 0)
               (fx>= dv 2) (fx<= dv 256) (fx= (fxand dv 1) 0)
               (fx> weaver-domain 0))
    (error "compile-emmu-gdn-q8-spec-plan/caps: invalid dimensions or zero domain"
           n-heads K dk dv weaver-domain))
  (let* ((hw-w (if (fx> desired-workers 0)
                 desired-workers
                 (fxmax 1 (substrate-caps-pool-threads caps))))
         (w    (fxmin n-heads hw-w)))
    (make-emmu-gdn-q8-spec-plan n-heads K dk dv weaver-domain w)))

(def (compile-emmu-gdn-q8-spec-plan (n-heads : :fixnum)
                                    (K : :fixnum)
                                    (dk : :fixnum)
                                    (dv : :fixnum)
                                    (weaver-domain : :fixnum)
                                    (desired-workers : :fixnum := 0)) => emmu-gdn-q8-spec-plan
  (compile-emmu-gdn-q8-spec-plan/caps
    (active-substrate-caps) n-heads K dk dv weaver-domain desired-workers))

(def (execute-emmu-gdn-q8-spec-tree-fanout! (plan : emmu-gdn-q8-spec-plan)
                                         (topo : emmu-spec-tree-topology)
                                         (state-i8-u8 : :u8vector)
                                         (state-scales : :f32vector)
                                         (q-tree : :f32vector)
                                         (k-tree : :f32vector)
                                         (v-tree : :f32vector)
                                         (alpha-tree : :f32vector)
                                         (beta-tree : :f32vector)
                                         (accept-path :? :u32vector)
                                         (commit-len : :fixnum)
                                         (expected-domain : :fixnum)
                                         (out-tree : :f32vector)
                                         (slab-pool : worker-slab-pool)) => :fixnum
  (using ((p plan :- emmu-gdn-q8-spec-plan)
          (t topo :- emmu-spec-tree-topology))
    (let* ((nh      p.n-heads)
           (K       p.k)
           (dk      p.dk)
           (dv      p.dv)
           (wdom    p.weaver-domain)
           (workers p.workers)
           (per     (fxquotient (fx+ nh (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nh (fx- per 1)) per)))
      (unless (and (fx= t.k K) (fx>= commit-len 0) (fx<= commit-len K))
        (error "execute-emmu-gdn-q8-spec-tree-fanout!: K/commit-len mismatch" K t.k commit-len))
      (if (fx= slices 1)
        (let ((ok (emmu-gdn-q8-spec-tree-range!
                    state-i8-u8 state-scales q-tree k-tree v-tree alpha-tree beta-tree
                    t.parent t.ancestor-mask accept-path
                    nh 0 nh K commit-len dk dv wdom expected-domain out-tree)))
          (unless (fx= ok 1)
            (error "execute-emmu-gdn-q8-spec-tree-fanout!: C Q8_0 I8MM spec-tree kernel failed"))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nh (fx+ lo per)))
                     (ok (emmu-gdn-q8-spec-tree-range!
                           state-i8-u8 state-scales q-tree k-tree v-tree alpha-tree beta-tree
                           t.parent t.ancestor-mask accept-path
                           nh lo hi K commit-len dk dv wdom expected-domain out-tree)))
                (unless (fx= ok 1)
                  (error "execute-emmu-gdn-q8-spec-tree-fanout!: C slice failed" lo hi K))))
            slices 1)
          slices)))))
