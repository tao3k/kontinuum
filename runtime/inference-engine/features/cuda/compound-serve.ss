;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme `(inference-engine +cuda)` Feature Engine & Compound
;;; Multi-Turn Prefix-Reuse x Adaptive Prefill x Hybrid `GDN + OOPP`
;;; Multi-Branch Speculative Tree Orchestrator.
;;;
;;; Consumes every sibling CUDA module strictly via relative `prefix-in`,
;;; inherits `[ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.]`,
;;; enforces `EXPLICIT_GPU_FFI_CAP == 13` / `0` C shackles / `0` replay /
;;; `0-ULP` parity, and provides `1/5` `LeanPoo.Proof.closePending` selective
;;; recertification (`runtime/inference-engine/features/cuda/compound-serve.ss`).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        (prefix-in "./silicon-probe.ss" probe.)
        (prefix-in "./resident-graph.ss" wm.)
        (prefix-in "./spec-prefill.ss" spec.)
        (prefix-in "./spec-drafter.ss" draft.)
        (prefix-in "./hybrid-spec-tree.ss" tree.)
        (prefix-in "./prefix-adaptive-prefill.ss" pfx.)
        (prefix-in "./overvram-streaming.ss" ovram.)
        (prefix-in "./overvram-spec.ss" ovspec.)
        (prefix-in "./paged-emmu-kv.ss" pgkv.)
        (prefix-in "./multisess-batch-serve.ss" msess.)
        (prefix-in "./openai-serve-adapter.ss" oai.)
        (prefix-in "./nvrtc-certify.ss" nvrtc.)
        (prefix-in "./http-gateway.ss" gw.)
        "./types.ss")

(export
  CudaFeatureProto.
  default-cuda-feature-telemetry-sink
  cuda-feature-metrics
  reset-cuda-feature-metrics!
  cuda-probe-silicon
  cuda-plan-overvram-residency
  cuda-plan-host-pinned
  cuda-select-adaptive-prefill-path
  cuda-make-spec-tree-plan
  cuda-select-tree-winner
  cuda-propose-spec-tree
  cuda-propose-overvram-draft
  cuda-recertify-policy!
  cuda-compound-multiturn-tree-serve!
  cuda-overvram-autonomous-generate!
  cuda-load-resident-engine!
  cuda-attach-spec-ctx!
  cuda-attach-tree-ctx!
  cuda-create-prefix-bank!
  cuda-create-drafter
  cuda-drafter-reset!
  cuda-drafter-ingest-list!
  cuda-drafter-ingest-token!
  cuda-multiturn-adaptive-prefill!
  cuda-invalidate-dred!
  cuda-whole-model-step!
  cuda-whole-model-reset-states!
  cuda-single-chain-generate!
  cuda-close-prefix-bank!
  cuda-detach-tree-ctx!
  cuda-detach-spec-ctx!
  cuda-close-resident-engine!
  cuda-load-overvram-engine!
  cuda-create-overvram-drafter
  cuda-overvram-drafter-reset!
  cuda-overvram-drafter-ingest-list!
  cuda-overvram-drafter-ingest-token!
  cuda-reset-overvram-kv!
  cuda-overvram-forward-wave!
  cuda-overvram-spec-verify-and-commit!
  cuda-close-overvram-engine!
  cuda-paged-pool-create!
  cuda-paged-seq-cow-fork!
  cuda-paged-seq-sync-emmu-layout!
  cuda-paged-pool-invalidate-dred!
  cuda-multisess-graph-slot-for-b
  cuda-attach-multisess-ctx!
  cuda-multisess-seal-prefix!
  cuda-multisess-fork-session!
  cuda-multisess-step-wave!
  cuda-multisess-decode-loop!
  cuda-openai-make-req
  cuda-openai-format-sse-chunk
  cuda-openai-format-completion-json
  cuda-openai-serve-batch!
  cuda-detach-multisess-ctx!
  cuda-probe-live-stile-physics
  cuda-certify-and-render-nvrtc-bundle!
  cuda-http-make-gateway-cfg
  cuda-http-make-router
  cuda-http-start-server!
  cuda-http-stop-server!)

(declare (block) (standard-bindings) (extended-bindings))

(def +cf-explicit-gpu-ffi-cap+ 13)
(def +cf-max-tree-nodes-cap+   8)
(def +cf-max-overvram-m-cap+   16)
(def +cf-proof-full-mask+      #b11111)
(def +cf-proof-touch-mask+     #b00010)

(.def (CudaFeatureProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                'inference-engine-cuda
  implementation-name:         'zero-hardcoding-cuda-shannon-acceleration-feature
  zero-ulp-exact?:             #t
  zero-pthread-in-c?:          #t
  zero-host-barriers-in-1cb?:  #t
  zero-gpu-sku-hardcoding?:    #t
  explicit-gpu-ffi-cap:        13
  max-tree-nodes:              8
  max-overvram-batch:          16
  replay-fallback-cap:         0
  proof-full-mask:             #b11111
  proof-cuda-touch:            #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype CudaFeatureProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (eq? (.@ m zero-ulp-exact?) #t)
           (eq? (.@ m zero-pthread-in-c?) #t)
           (eq? (.@ m zero-host-barriers-in-1cb?) #t)
           (eq? (.@ m zero-gpu-sku-hardcoding?) #t)
           (fx<= (:- (.@ m explicit-gpu-ffi-cap) :fixnum) +cf-explicit-gpu-ffi-cap+)
           (fx<= (:- (.@ m max-tree-nodes) :fixnum) +cf-max-tree-nodes-cap+)
           (fx<= (:- (.@ m max-overvram-batch) :fixnum) +cf-max-overvram-m-cap+)
           (fx=  (:- (.@ m replay-fallback-cap) :fixnum) 0)))))

(force-object CudaFeatureProto.)

(def +cf-tel-slots+
  '((compound-turns-served . 0) (prefix-hits . 1) (dred-invalidations . 2)
    (tree-rescues . 3) (overvram-runs . 4) (recerts-ok . 5) (recerts-rejected . 6)))

(def default-cuda-feature-telemetry-sink
  (make-still-telemetry-sink
    7 '(cf-turns cf-pfx-hits cf-dred-inv cf-rescues cf-ovram cf-recert-ok cf-recert-rej)))

(def (%cf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 7) (fx> delta 0))
    (telemetry-sink-record-slot! default-cuda-feature-telemetry-sink slot delta))
  (void))

(def (%cf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-cuda-feature-telemetry-sink slot)))
    s))

(def (reset-cuda-feature-metrics!) => :void
  (telemetry-sink-reset! default-cuda-feature-telemetry-sink) (void))

(def (cuda-feature-metrics) => :list
  (map (lambda (p) (cons (car p) (%cf-tel-ref (cdr p)))) +cf-tel-slots+))

;;; ----------------------------------------------------------------------------
;;; Pure Zero-Hardcoding Planning & Probe Operations (all via `prefix-in`)
;;; ----------------------------------------------------------------------------
(def (cuda-probe-silicon dev)
  (let ((caps (probe.probe-cuda-silicon-caps dev)))
    (values caps (and caps (probe.derive-cuda-physical-shannon-channel-proto caps)))))

(def (cuda-plan-overvram-residency (vram-bytes : :integer) (fixed-bytes : :integer)
                                   (n-layers : :fixnum) (layer-bytes : :integer)
                                   pin-req: (pin-req : :t := 0)
                                   headroom-permille: (hdrm : :fixnum := 800))
  (ovram.cuda-overvram-plan-residency vram-bytes fixed-bytes n-layers layer-bytes
                                      pin-req: pin-req headroom-permille: hdrm))

(def (cuda-plan-host-pinned (host-ram-bytes : :integer) (streamed-layers : :fixnum)
                            (layer-bytes : :integer)
                            host-pin-req: (req : :t := 0)
                            headroom-permille: (hdrm : :fixnum := 700)) => :fixnum
  (ovram.cuda-overvram-plan-host-pinned host-ram-bytes streamed-layers layer-bytes
                                        host-pin-req: req headroom-permille: hdrm))

(def (cuda-select-adaptive-prefill-path caps (hidden-dim : :fixnum) (chunk-m : :fixnum))
  => :symbol
  (pfx.cuda-select-adaptive-prefill-path caps hidden-dim chunk-m))

(def (cuda-make-spec-tree-plan (tok-ids : :list) (parents : :list))
  (tree.cuda-make-spec-tree-plan tok-ids parents))

(def (cuda-select-tree-winner plan preds)
  (tree.cuda-spec-tree-select-winner plan preds))

(def (cuda-propose-spec-tree drafter (cur-tok : :fixnum)
                             remaining: (rem : :fixnum := 64)
                             max-nodes: (max-n : :fixnum := 8))
  (tree.cuda-tree-drafter-propose-tree drafter cur-tok remaining: rem max-nodes: max-n))

(def (cuda-propose-overvram-draft drafter (cur-tok : :fixnum)
                                  remaining: (rem : :fixnum := 64))
  (ovspec.cuda-overvram-drafter-propose drafter cur-tok remaining: rem))

;;; ----------------------------------------------------------------------------
;;; 1/5 `LeanPoo.Proof.closePending` Selective Policy Recertification
;;; ----------------------------------------------------------------------------
(def (cuda-recertify-policy! obl-handle
                             (new-max-tree-nodes : :fixnum)
                             (new-max-overvram-m : :fixnum)
                             (new-c-ffi-cap : :fixnum)
                             (new-replay-cap : :fixnum)
                             proto: (proto CudaFeatureProto.))
  => cuda-policy-recert-receipt
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-cuda-touch) :fixnum))
         (safe?     (and (fx>= new-max-tree-nodes 1)
                         (fx<= new-max-tree-nodes +cf-max-tree-nodes-cap+)
                         (fx>= new-max-overvram-m 1)
                         (fx<= new-max-overvram-m +cf-max-overvram-m-cap+)
                         (fx>= new-c-ffi-cap 1)
                         (fx<= new-c-ffi-cap +cf-explicit-gpu-ffi-cap+)
                         (fx= new-replay-cap 0))))
    (if (not safe?)
      (begin
        (%cf-tel! 6 1)
        (make-cuda-policy-recert-receipt
          #f 0 0 new-max-tree-nodes new-max-overvram-m new-c-ffi-cap new-replay-cap))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending))))
             (ok?     (fx= closed full-mask)))
        (%cf-tel! (if ok? 5 6) 1)
        (make-cuda-policy-recert-receipt
          ok? pending cached new-max-tree-nodes new-max-overvram-m new-c-ffi-cap new-replay-cap)))))

;;; ----------------------------------------------------------------------------
;;; Compound Multi-Turn Prefix-Reuse x Adaptive Prefill x Hybrid `GDN + OOPP`
;;; Multi-Branch Speculative Tree End-to-End Serving (`0%` POO Overhead!)
;;; ----------------------------------------------------------------------------
(def (cuda-compound-multiturn-tree-serve!
       bank tctx drafter (full-prompt : :list) (dred-epoch : :fixnum) (max-new-tokens : :fixnum)
       save-prefix-len: (save-plen : :fixnum := 0)
       oopp-bmask: (bmask-buf : :fixnum := -1)
       oopp-block-size: (bsz : :fixnum := 0)
       force-path: (force-path : :t := #f)
       stop-toks: (stop-toks : :list := '())
       max-nodes: (max-n : :fixnum := 8)
       use-graph-m1?: (ug1? : :boolean := #t))
  (let ((t0 (##current-time-point))
        (inv0 (pfx.cuda-prefix-checkpoint-bank-dred-invalidations bank)))
    (let-values (((first-tok _first-val end-pos status skipped routes)
                  (pfx.cuda-multiturn-adaptive-prefill!
                    bank full-prompt dred-epoch
                    save-prefix-len: save-plen
                    oopp-bmask: bmask-buf
                    oopp-block-size: bsz
                    force-path: force-path)))
      (let* ((t1 (##current-time-point))
             (ttft-ms (* 1000.0 (max 1e-6 (- t1 t0))))
             (hit? (or (eq? status 'prefix-hit-delta) (eq? status 'prefix-hit-zero-delta)))
             (dred-inv (fx- (pfx.cuda-prefix-checkpoint-bank-dred-invalidations bank) inv0)))
        (draft.cuda-autonomous-drafter-reset! drafter)
        (draft.cuda-autonomous-drafter-ingest-list! drafter full-prompt)
        (draft.cuda-autonomous-drafter-ingest-token! drafter first-tok)
        (let-values (((out-toks st)
                      (tree.cuda-hybrid-tree-generate!
                        tctx drafter first-tok end-pos max-new-tokens
                        stop-toks: stop-toks max-nodes: max-n use-graph-m1?: ug1?)))
          (let* ((t2 (##current-time-point))
                 (decode-ms (* 1000.0 (max 1e-6 (- t2 t1))))
                 (total-ms  (* 1000.0 (max 1e-6 (- t2 t0))))
                 (ntok      (tree.cuda-hybrid-tree-gen-stats-tokens-generated st))
                 (rescues   (tree.cuda-hybrid-tree-gen-stats-multi-branch-rescues st))
                 (e2e-tps   (/ (exact->inexact ntok) (max 1e-6 (/ total-ms 1000.0)))))
            (%cf-tel! 0 1)
            (when hit? (%cf-tel! 1 1))
            (when (fx> dred-inv 0) (%cf-tel! 2 dred-inv))
            (when (fx> rescues 0) (%cf-tel! 3 rescues))
            (values out-toks
                    (make-cuda-compound-serve-receipt
                      status hit? skipped routes end-pos ntok
                      (tree.cuda-hybrid-tree-gen-stats-waves-m1 st)
                      (tree.cuda-hybrid-tree-gen-stats-waves-tree st)
                      rescues
                      (tree.cuda-hybrid-tree-gen-stats-zero-replay-commits st)
                      (tree.cuda-hybrid-tree-gen-stats-kv-compactions st)
                      (tree.cuda-hybrid-tree-gen-stats-replay-fallbacks st)
                      (tree.cuda-hybrid-tree-gen-stats-mean-accepted-per-tree-wave st)
                      dred-epoch dred-inv ttft-ms decode-ms total-ms
                      (tree.cuda-hybrid-tree-gen-stats-tok-per-sec st)
                      e2e-tps))))))))

(def (cuda-overvram-autonomous-generate! eng drafter (first-tok : :fixnum) (pos0 : :fixnum)
                                         (max-new-tokens : :fixnum)
                                         stop-toks: (stop-toks : :list := '())
                                         async-stream?: (async? : :boolean := #t)
                                         use-vce?: (vce-opt : :t := 'default))
  (%cf-tel! 4 1)
  (ovspec.cuda-overvram-autonomous-generate!
    eng drafter first-tok pos0 max-new-tokens
    stop-toks: stop-toks async-stream?: async? use-vce?: vce-opt))

;;; ----------------------------------------------------------------------------
;;; Zero-Tax Lifecycle Bindings (Native Keyword Dispatch, Zero Wrapper Overhead)
;;; ----------------------------------------------------------------------------
(def cuda-load-resident-engine!            wm.cuda-whole-model-load-resident!)
(def cuda-attach-spec-ctx!                 spec.cuda-whole-model-spec-attach!)
(def cuda-attach-tree-ctx!                 tree.cuda-hybrid-spec-tree-attach!)
(def cuda-create-prefix-bank!              pfx.cuda-prefix-bank-create!)
(def cuda-create-drafter                   draft.create-cuda-autonomous-drafter)
(def cuda-drafter-reset!                   draft.cuda-autonomous-drafter-reset!)
(def cuda-drafter-ingest-list!             draft.cuda-autonomous-drafter-ingest-list!)
(def cuda-drafter-ingest-token!            draft.cuda-autonomous-drafter-ingest-token!)
(def cuda-multiturn-adaptive-prefill!      pfx.cuda-multiturn-adaptive-prefill!)
(def cuda-invalidate-dred!                 pfx.cuda-prefix-bank-invalidate-dred!)
(def cuda-whole-model-step!                wm.cuda-whole-model-step!)
(def cuda-whole-model-reset-states!        pfx.cuda-whole-model-reset-states!)
(def cuda-single-chain-generate!           draft.cuda-autonomous-generate!)
(def cuda-close-prefix-bank!               pfx.cuda-prefix-bank-close!)
(def cuda-detach-tree-ctx!                 tree.cuda-hybrid-spec-tree-detach!)
(def cuda-detach-spec-ctx!                 spec.cuda-whole-model-spec-detach!)
(def cuda-close-resident-engine!           wm.cuda-whole-model-close!)
(def cuda-load-overvram-engine!            ovram.cuda-overvram-load!)
(def cuda-create-overvram-drafter          ovspec.create-cuda-overvram-spec-drafter)
(def cuda-overvram-drafter-reset!          ovspec.cuda-overvram-drafter-reset!)
(def cuda-overvram-drafter-ingest-list!    ovspec.cuda-overvram-drafter-ingest-list!)
(def cuda-overvram-drafter-ingest-token!   ovspec.cuda-overvram-drafter-ingest-token!)
(def cuda-reset-overvram-kv!               ovram.cuda-overvram-reset-kv!)
(def cuda-overvram-forward-wave!           ovram.cuda-overvram-forward-wave!)
(def cuda-overvram-spec-verify-and-commit! ovram.cuda-overvram-spec-verify-and-commit!)
(def cuda-close-overvram-engine!           ovram.cuda-overvram-close!)
(def cuda-paged-pool-create!               pgkv.cuda-paged-pool-create!)
(def cuda-paged-seq-cow-fork!              pgkv.cuda-paged-seq-cow-fork!)
(def cuda-paged-seq-sync-emmu-layout!      pgkv.cuda-paged-seq-sync-emmu-layout!)
(def cuda-paged-pool-invalidate-dred!      pgkv.cuda-paged-pool-invalidate-dred!)
(def cuda-multisess-graph-slot-for-b       msess.cuda-multisess-graph-slot-for-b)
(def cuda-attach-multisess-ctx!            msess.cuda-multisess-attach!)
(def cuda-multisess-seal-prefix!           msess.cuda-multisess-seal-prefix!)
(def cuda-multisess-fork-session!          msess.cuda-multisess-fork-session!)
(def cuda-multisess-step-wave!             msess.cuda-multisess-step-wave!)
(def cuda-multisess-decode-loop!           msess.cuda-multisess-decode-loop!)
(def cuda-openai-make-req                  oai.make-cuda-openai-req)
(def cuda-openai-format-sse-chunk          oai.cuda-openai-format-sse-chunk)
(def cuda-openai-format-completion-json    oai.cuda-openai-format-completion-json)
(def cuda-openai-serve-batch!              oai.cuda-openai-serve-batch!)
(def cuda-detach-multisess-ctx!            msess.cuda-multisess-detach!)
(def cuda-probe-live-stile-physics         nvrtc.cuda-probe-live-stile-physics)
(def cuda-certify-and-render-nvrtc-bundle! nvrtc.cuda-certify-and-render-nvrtc-bundle!)
(def cuda-http-make-gateway-cfg            gw.make-cuda-http-gateway-cfg)
(def cuda-http-make-router                 gw.cuda-http-make-router)
(def cuda-http-start-server!               gw.cuda-http-start-server!)
(def cuda-http-stop-server!                gw.cuda-http-stop-server!)
