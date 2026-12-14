;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Zero-Copy UMA Async Metal GPU Fused GLU/FFN || CPU EMMU Ping-Pong
;;; Dual-Engine Orchestrator (`runtime/emmu-kv/device-async-ffn.ss`, ADR-0107).
;;;
;;; 100% Model-Agnostic & Parameterized: runs ANY parameterized hybrid layer schedule
;;; (`layer-kinds : :u8vector`, `B`, `M`, `K`, `act-kind`) across CPU 8 P-cores (EMMU)
;;; and Metal 19-core GPU (MPSMatrixMultiplication on UMA shared buffers) in true
;;; non-blocking hardware parallelism!
;;; Layer Rank 2 (strictly above `runtime/substrate-bridge` [1] and C/Metal Substrate [0]).

(import
 :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu-kv/merkle-hybrid-graph)

(export +emmu-mtl-act-silu+
        +emmu-mtl-act-geglu+
        emmu-metal-async-ffn-available?
        init-emmu-metal-async-ffn-pool!
        submit-emmu-metal-async-ffn!
        await-emmu-metal-async-ffn!
        execute-emmu-hybrid-metal-uma-pingpong-fanout!)

(def +emmu-mtl-act-silu+  0)
(def +emmu-mtl-act-geglu+ 1)

(def (emmu-metal-async-ffn-available?) => :boolean
  (and (substrate-has-emmu-metal-async-ffn?)
       (fx= (emmu-ffn-is-available) 1)))

(def (init-emmu-metal-async-ffn-pool! (max-B : :fixnum)
                                      (max-M : :fixnum)
                                      (max-K : :fixnum)
                                      (w-gate-f32 : :f32vector)
                                      (w-up-f32 : :f32vector)) => :void
  (let ((ok (emmu-ffn-init-pool! max-B max-M max-K w-gate-f32 w-up-f32)))
    (unless (fx= ok 1)
      (error "init-emmu-metal-async-ffn-pool!: failed to initialize UMA Metal FFN pool"
             max-B max-M max-K))))

(def (submit-emmu-metal-async-ffn! (slot-id : :fixnum)
                                   (x-f32 : :f32vector)
                                   (B : :fixnum)
                                   (M : :fixnum)
                                   (K : :fixnum)
                                   (act-kind : :fixnum)
                                   (weaver-domain : :fixnum)
                                   (expected-domain : :fixnum)) => :void
  (let ((ok (emmu-ffn-submit-async!
              slot-id x-f32 B M K act-kind weaver-domain expected-domain)))
    (unless (fx= ok 1)
      (error "submit-emmu-metal-async-ffn!: fail-closed rejection (FSM/tenant/bounds)"
             slot-id B M K weaver-domain expected-domain))))

(def (await-emmu-metal-async-ffn! (slot-id : :fixnum)
                                  (out-f32 : :f32vector)
                                  (B : :fixnum)
                                  (M : :fixnum)
                                  (expected-domain : :fixnum)) => :void
  (let ((ok (emmu-ffn-await!
              slot-id out-f32 B M expected-domain)))
    (unless (fx= ok 1)
      (error "await-emmu-metal-async-ffn!: fail-closed rejection (FSM/tenant/shape)"
             slot-id B M expected-domain))))

;; True Heterogeneous Hardware Ping-Pong Overlap:
;;   CPU 8 P-cores execute EMMU (`gdn-slice-fn!` / `gqa-slice-fn!`) across ALL 8 cores
;;   concurrently while Apple Silicon's 19-core Metal GPU executes Fused GLU/FFN on
;;   the opposite micro-batch (`slot 0` for MB0, `slot 1` for MB1)!
;;   Guarantees `2*N` balanced submits == `2*N` awaits and `2*N - 1` zero-bubble overlap stages.
(def (execute-emmu-hybrid-metal-uma-pingpong-fanout! (plan : emmu-hybrid-graph-plan)
                                                  (slab-pool : worker-slab-pool)
                                                  (gdn-slice-fn! : :procedure)
                                                  (gqa-slice-fn! : :procedure)
                                                  (x0-f32 : :f32vector)
                                                  (x1-f32 : :f32vector)
                                                  (out0-f32 : :f32vector)
                                                  (out1-f32 : :f32vector)
                                                  (B-mb : :fixnum)
                                                  (M-ffn : :fixnum)
                                                  (K-dim : :fixnum)
                                                  (act-kind : :fixnum)
                                                  (weaver-domain : :fixnum)
                                                  (emmu-slices : :fixnum := 8)) => :fixnum
  (using (p plan :- emmu-hybrid-graph-plan)
    (let* ((nl    p.n-layers)
           (kinds p.layer-kinds)
           (run-emmu-mb!
             (lambda (L mb)
               (let ((is-gdn (fx= (u8vector-ref kinds L) +emmu-layer-kind-gdn-5tier+)))
                 (dynamic-wave-execute-fanout!
                   emmu-slices slab-pool
                   (lambda (_wid _slab sidx)
                     (if is-gdn
                       (gdn-slice-fn! L mb sidx)
                       (gqa-slice-fn! L mb sidx)))
                   emmu-slices 1)))))
      ;; Prologue: CPU runs EMMU(0, MB0) -> non-blocking submit GPU FFN(0, MB0) on slot 0
      (run-emmu-mb! 0 0)
      (submit-emmu-metal-async-ffn! 0 x0-f32 B-mb M-ffn K-dim act-kind weaver-domain weaver-domain)
      ;; Steady-state 2*N - 1 true CPU || GPU hardware overlap stages!
      (let lp ((L 0 :- :fixnum))
        (when (fx< L nl)
          ;; Stage A: GPU executes FFN(L, MB0) on slot 0 || CPU 8 cores execute EMMU(L, MB1)!
          (run-emmu-mb! L 1)
          (await-emmu-metal-async-ffn! 0 out0-f32 B-mb M-ffn weaver-domain)
          (submit-emmu-metal-async-ffn! 1 x1-f32 B-mb M-ffn K-dim act-kind weaver-domain weaver-domain)
          ;; Stage B: GPU executes FFN(L, MB1) on slot 1 || CPU 8 cores execute EMMU(L+1, MB0)!
          (when (fx< (fx+ L 1) nl)
            (run-emmu-mb! (fx+ L 1) 0)
            (await-emmu-metal-async-ffn! 1 out1-f32 B-mb M-ffn weaver-domain)
            (submit-emmu-metal-async-ffn! 0 x0-f32 B-mb M-ffn K-dim act-kind weaver-domain weaver-domain))
          (lp (fx+ L 1))))
      ;; Epilogue: await final GPU FFN(nl - 1, MB1) on slot 1
      (await-emmu-metal-async-ffn! 1 out1-f32 B-mb M-ffn weaver-domain)
      (fx* nl 2))))
