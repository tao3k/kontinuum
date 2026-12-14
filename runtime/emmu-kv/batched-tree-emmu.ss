;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme 8-Query SMMLA Shared-KV Speculative Tree GQA & Multi-Request
;;; Batched Q8_0 I8MM 8x2 GDN Executor (`runtime/emmu-kv/batched-tree-emmu.ss`, ADR-0108).
;;;
;;; 100% Model-Agnostic & Parameterized (`B`, `n-q-heads`, `n-kv-heads`, `head-dim`,
;;; `B-req`, `n-gdn-heads`, `K-tree`). Layer Rank 2.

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
        :tao3k/kontinuum/runtime/emmu-kv/spec-tree-verify)

(export +emmu-ext-cap-8q-smmla-tree-gqa+
        +emmu-ext-cap-batched-q8-gdn+
        emmu-has-batched-tree-8q-smmla?
        emmu-batched-tree-gqa-plan
        make-emmu-batched-tree-gqa-plan
        emmu-batched-tree-gqa-plan?
        emmu-batched-tree-gdn-plan
        make-emmu-batched-tree-gdn-plan
        emmu-batched-tree-gdn-plan?
        compile-emmu-batched-tree-gqa-plan
        execute-emmu-batched-tree-8q-gqa-fanout!
        compile-emmu-batched-tree-gdn-plan
        execute-emmu-batched-tree-gdn-fanout!)

(def +emmu-ext-cap-8q-smmla-tree-gqa+ 1)
(def +emmu-ext-cap-batched-q8-gdn+    2)

(def (emmu-has-batched-tree-8q-smmla?) => :boolean
  (let ((caps (active-substrate-caps))
        (ext  (:- (emmu-batched-tree-ext-caps-pure) :fixnum)))
    (and (substrate-caps-valid? caps)
         (fx= (substrate-caps-policy-bits caps) 0)
         (fx= (fxand ext 3) 3))))

(defstruct emmu-batched-tree-gqa-plan
  ((batch-size  : :fixnum)
   (n-q-heads   : :fixnum)
   (n-kv-heads  : :fixnum)
   (n-blocks    : :fixnum)
   (blk-tokens  : :fixnum)
   (head-dim    : :fixnum)
   (wave-domain : :fixnum)
   (n-sink      : :fixnum)
   (n-local     : :fixnum)
   (threshold   : :flonum)
   (inv-sqrt-d  : :flonum)
   (workers     : :fixnum))
  final: #t)

(defstruct emmu-batched-tree-gdn-plan
  ((b-req       : :fixnum)
   (n-heads     : :fixnum)
   (k-tree      : :fixnum)
   (dk          : :fixnum)
   (dv          : :fixnum)
   (wave-domain : :fixnum)
   (workers     : :fixnum))
  final: #t)

(def (compile-emmu-batched-tree-gqa-plan (B : :fixnum)
                                         (n-q-heads : :fixnum)
                                         (n-kv-heads : :fixnum)
                                         (n-blocks : :fixnum)
                                         (blk-tokens : :fixnum)
                                         (head-dim : :fixnum)
                                         (wave-domain : :fixnum)
                                         (n-sink : :fixnum)
                                         (n-local : :fixnum)
                                         (threshold : :flonum)
                                         (desired-workers : :fixnum := 0)) => emmu-batched-tree-gqa-plan
  (unless (emmu-has-batched-tree-8q-smmla?)
    (error "compile-emmu-batched-tree-gqa-plan: batched-tree 8Q SMMLA capability unavailable"))
  (unless (and (fx>= B 1) (fx<= B 64)
               (fx>= n-q-heads 1) (fx>= n-kv-heads 1) (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (fx>= n-blocks 1) (fx<= n-blocks 1024) (fx>= blk-tokens 2) (fx= (fxand blk-tokens 1) 0)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0)
               (fx> wave-domain 0))
    (error "compile-emmu-batched-tree-gqa-plan: invalid dimensions or zero domain"
           B n-q-heads n-kv-heads head-dim wave-domain))
  (let* ((hw (if (fx> desired-workers 0) desired-workers (substrate-caps-pool-threads (active-substrate-caps))))
         (w  (fxmin n-q-heads (fxmax 1 hw))))
    (make-emmu-batched-tree-gqa-plan
      B n-q-heads n-kv-heads n-blocks blk-tokens head-dim wave-domain
      n-sink n-local threshold (fl/ 1.0 (flsqrt (exact->inexact head-dim))) w)))

(def (execute-emmu-batched-tree-8q-gqa-fanout! (plan : emmu-batched-tree-gqa-plan)
                                            (q-batch : :f32vector)
                                            (k-min : :u16vector)
                                            (k-max : :u16vector)
                                            (bdom : :u32vector)
                                            (bseq : :u32vector)
                                            (btier : :u8vector)
                                            (k8 : :u8vector) (k8s : :f32vector)
                                            (v8 : :u8vector) (v8s : :f32vector)
                                            (k4 : :u8vector) (k4s : :f32vector)
                                            (v4 : :u8vector) (v4s : :f32vector)
                                            (req-domains :? :u32vector)
                                            (out-batch : :f32vector)
                                            (kept-out :? :u32vector)
                                            (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-batched-tree-gqa-plan)
    (let* ((nq     p.n-q-heads)
           (w      p.workers)
           (per    (fxquotient (fx+ nq (fx- w 1)) w))
           (slices (fxquotient (fx+ nq (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-s32-8q-mixed-kv-range!
                    q-batch k-min k-max bdom bseq btier
                    k8 k8s v8 v8s k4 k4s v4 v4s
                    p.batch-size nq p.n-kv-heads 0 nq p.n-blocks p.blk-tokens p.head-dim
                    p.wave-domain req-domains p.n-sink p.n-local p.threshold p.inv-sqrt-d
                    out-batch kept-out)))
          (unless (fx= ok 1) (error "execute-emmu-batched-tree-8q-gqa-fanout!: C kernel failed"))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nq (fx+ lo per)))
                     (ok (emmu-s32-8q-mixed-kv-range!
                           q-batch k-min k-max bdom bseq btier
                           k8 k8s v8 v8s k4 k4s v4 v4s
                           p.batch-size nq p.n-kv-heads lo hi p.n-blocks p.blk-tokens p.head-dim
                           p.wave-domain req-domains p.n-sink p.n-local p.threshold p.inv-sqrt-d
                           out-batch kept-out)))
                (unless (fx= ok 1) (error "execute-emmu-batched-tree-8q-gqa-fanout!: C slice failed" lo hi))))
            slices 1)
          slices)))))

(def (compile-emmu-batched-tree-gdn-plan (b-req : :fixnum)
                                         (n-heads : :fixnum)
                                         (k-tree : :fixnum)
                                         (dk : :fixnum)
                                         (dv : :fixnum)
                                         (wave-domain : :fixnum)
                                         (desired-workers : :fixnum := 0)) => emmu-batched-tree-gdn-plan
  (unless (emmu-has-batched-tree-8q-smmla?)
    (error "compile-emmu-batched-tree-gdn-plan: batched Q8 GDN capability unavailable"))
  (unless (and (fx>= b-req 1) (fx<= b-req 64)
               (fx>= n-heads 1) (fx>= k-tree 1) (fx<= k-tree 16)
               (fx>= dk 8) (fx<= dk 256) (fx= (fxand dk 7) 0)
               (fx>= dv 2) (fx<= dv 256) (fx= (fxand dv 1) 0)
               (fx> wave-domain 0))
    (error "compile-emmu-batched-tree-gdn-plan: invalid dimensions or zero domain"
           b-req n-heads k-tree dk dv wave-domain))
  (let* ((total (fx* b-req n-heads))
         (hw    (if (fx> desired-workers 0) desired-workers (substrate-caps-pool-threads (active-substrate-caps))))
         (w     (fxmin total (fxmax 1 hw))))
    (make-emmu-batched-tree-gdn-plan b-req n-heads k-tree dk dv wave-domain w)))

(def (execute-emmu-batched-tree-gdn-fanout! (plan : emmu-batched-tree-gdn-plan)
                                         (topo : emmu-spec-tree-topology)
                                         (state-i8-all : :u8vector)
                                         (state-scales-all : :f32vector)
                                         (q-all : :f32vector)
                                         (k-all : :f32vector)
                                         (v-all : :f32vector)
                                         (alpha-all : :f32vector)
                                         (beta-all : :f32vector)
                                         (req-domains : :u32vector)
                                         (out-all : :f32vector)
                                         (slab-pool : worker-slab-pool)) => :fixnum
  (using ((p plan :- emmu-batched-tree-gdn-plan)
          (t topo :- emmu-spec-tree-topology))
    (let* ((total  (fx* p.b-req p.n-heads))
           (w      p.workers)
           (per    (fxquotient (fx+ total (fx- w 1)) w))
           (slices (fxquotient (fx+ total (fx- per 1)) per)))
      (unless (fx= t.k p.k-tree)
        (error "execute-emmu-batched-tree-gdn-fanout!: topology K mismatch" t.k p.k-tree))
      (if (fx= slices 1)
        (let ((ok (emmu-gdn-q8-batched-req-range!
                    state-i8-all state-scales-all q-all k-all v-all alpha-all beta-all
                    t.parent t.ancestor-mask p.b-req p.n-heads 0 total p.k-tree p.dk p.dv
                    p.wave-domain req-domains out-all)))
          (unless (fx= ok 1) (error "execute-emmu-batched-tree-gdn-fanout!: C kernel failed"))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin total (fx+ lo per)))
                     (ok (emmu-gdn-q8-batched-req-range!
                           state-i8-all state-scales-all q-all k-all v-all alpha-all beta-all
                           t.parent t.ancestor-mask p.b-req p.n-heads lo hi p.k-tree p.dk p.dv
                           p.wave-domain req-domains out-all)))
                (unless (fx= ok 1) (error "execute-emmu-batched-tree-gdn-fanout!: C slice failed" lo hi))))
            slices 1)
          slices)))))
