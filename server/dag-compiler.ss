;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0039: Live Server Scheme Execution-DAG Compiler & Atomic Hot-Swap Driver.
;;;
;;; Connects `:tao3k/kontinuum/compiler/graph-ir/dag-lower` and calibrated
;;; hardware wave curves (`:tao3k/kontinuum/server/hw-calibration`) directly to
;;; the C11 refcounted execution-plan registry (`c-kont-engine-hotswap-compiled-plan`).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/graph-ir/dag-lower
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/hw-calibration)

(export install-compiled-dag-policy!
        compile-and-install-server-dag!
        current-installed-dag-policy
        dag-compiler-epoch)

(def *dag-compiler-epoch* (make-atomic-fxbox 0))
(def *last-installed-dag-policy* #f)

(def (dag-compiler-epoch)
  => :fixnum
  (atomic-fxbox-ref *dag-compiler-epoch* (memory-order acquire)))

(def (current-installed-dag-policy)
  *last-installed-dag-policy*)

;;; Atomically hot-swap a Scheme-compiled `compiled-dag-policy` onto `engine`
;;; via refcounted `kont_engine_hotswap_compiled_plan` (~10 ns `c-lambda`).
(def (install-compiled-dag-policy! engine (pol : compiled-dag-policy))
  => :boolean
  (let ((norm (normalize-compiled-dag-policy pol)))
    (using (p norm :- compiled-dag-policy)
      (let ((rc (c-kont-engine-hotswap-compiled-plan
                  engine
                  p.regime
                  (if p.require-0ulp? 1 0)
                  p.fusion-flags
                  p.graph-bucket-mask
                  p.moe-4sg-min-b
                  p.moe-4sg-min-n
                  p.moe-fused-rms-min-b
                  p.fused-qkv-max-b
                  p.cpu-parallel-min-work
                  p.policy-epoch
                  p.dag-ir-digest)))
        (if (fx= rc 1)
          (begin
            (set! *last-installed-dag-policy* norm)
            #t)
          #f)))))

;;; Compile the active model's Frontier Graph-IR DAG + Tile Schedule + calibrated
;;; hardware `b-ridge` + custody mode into a `compiled-dag-policy` and install
;;; it atomically onto `st.engine`.
(def (compile-and-install-server-dag! (st : server-state)
                                      (regime : :fixnum := +regime-mixed+))
  => compiled-dag-policy
  (using (s st :- server-state)
    (let* ((epoch       (fx+ (atomic-fxbox-fetch-add! *dag-compiler-epoch* 1 (memory-order acquire-release)) 1))
           (attn-kind   (c-kont-model-spec-attn-kind s.model))
           (ffn-kind    (c-kont-model-spec-ffn-kind s.model))
           (n-layers    (c-kont-model-n-layers s.model))
           (hidden-dim  (c-kont-model-hidden-dim s.model))
           (w-dtype     (c-kont-model-weight-dtype s.model))
           (backend     (c-kont-engine-backend-name s.engine))
           (require-0?  (fx= s.deterministic-gemm 1))
           (ridge       (hw-b-ridge))
           (pol         (compile-dag-policy-from-env
                          attn-kind ffn-kind n-layers hidden-dim w-dtype
                          backend require-0? ridge regime epoch)))
      (unless (install-compiled-dag-policy! s.engine pol)
        (error "Failed to hot-swap Scheme-compiled execution DAG onto engine"
               backend regime require-0?))
      pol)))
