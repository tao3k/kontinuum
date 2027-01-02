;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/kernel-superwave/objects
;;; Module:    Router.kernel-superwave (Hardware-Aware Router x Kernel.STileLang Co-Scheduler)
;;;
;;; Bridges Top-Level `Router` (`EndogenousSubstrate`, `WeaveFabric`) with Top-Level
;;; `Kernel.STileLang` & `Runtime.Edvm` Physical Elastic MoE Slabs:
;;;   1. Tri-Silicon `Kernel.STileLang` `MoeRouterTopk0UlpKernel.` CST Lowering +
;;;      `c-tree-validate!` / `c-tree-audit-0ulp-clean?` Certification,
;;;   2. Post-Shannon Asymmetric Vector/AMX vs Interval-Colored Ping-Pong Matrix/Cube
;;;      Phase-Transition Co-Scheduling (`0` inter-stage HBM spill) + Atomic `256B`
;;;      Sealed Indirect Layer Superwave Tape Packing,
;;;   3. Sub-Turn Streaming `<think>` 256-Bit Spectral Drift Detection (CJK/EN Clause
;;;      Cadence) with Local Endogenous Hot-Swap vs Zero-Copy `Split-Merkle` `WEAVE`
;;;      Peer Handoff (< 400 LOC, zero C/FFI, zero raw mutexes, zero hardcoded hints).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 AppleSiliconUnifiedShannonChannelMixin.
                 DiscreteGpuHbmShannonChannelMixin.
                 AsymmetricCubeVectorShannonChannelMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/cjk/objects
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        (only-in :tao3k/kontinuum/compiler/abi/c/audit c-tree-validate! c-tree-audit-0ulp-clean?)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/lowering
                 MetalTileLowering. CudaTileLowering. AscendTileLowering.)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/superwave-mla-moe
                 emit-moe-router-topk-0ulp-ast)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/router/endogenous-substrate/objects
        :tao3k/kontinuum/router/weave-fabric/objects
        "./types.ss")

(export
  (import: "./types.ss")
  RouterKernelSuperwaveProto.
  default-router-kernel-superwave-telemetry-sink
  router-kernel-superwave-metrics
  reset-router-kernel-superwave-metrics!
  router-backend->shannon-and-stile-lowering
  router-certify-stile-router-0ulp?
  router-co-schedule-kernel-superwave!
  router-evaluate-subturn-think-drift-and-handoff!
  router-recertify-kernel-superwave-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterKernelSuperwaveProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                    'router-kernel-stile-superwave-coscheduler
  implementation-name:             'post-shannon-256b-stile-superwave-and-subturn-weave-handoff
  zero-ulp-exact?:                 #t
  default-subturn-drift-pct:       38
  default-min-subturn-tokens:      4
  default-superwave-stages:        3
  default-base-sram-bytes:         32768
  default-stage-sram-bytes:        49152
  default-act-bytes:               16384
  default-expert-reload-bytes:     65536
  proof-full-mask:                 #b11111
  proof-superwave-touch:           #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype RouterKernelSuperwaveProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-subturn-drift-pct) :fixnum) 0)
           (fx< (:- (.@ m default-subturn-drift-pct) :fixnum) 100)
           (fx>= (:- (.@ m default-superwave-stages) :fixnum) 2)
           (fx> (:- (.@ m default-stage-sram-bytes) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype RouterKernelSuperwaveProto.)))
      (qualifier (policy-append))
      '(tri-silicon-stile-router-0ulp-cst-certification
        post-shannon-asymmetric-vector-vs-pingpong-matrix-coscheduling
        atomic-sealed-256b-indirect-superwave-tape-packing
        subturn-think-spectral-drift-and-split-merkle-weave-handoff))))

(force-object RouterKernelSuperwaveProto.)

(def +rks-tel-slots+
  '((superwaves-scheduled . 0) (narrow-vector-waves . 1) (wide-pingpong-superwaves . 2)
    (tape-records-packed . 3) (failclosed-seal-rejects . 4)
    (subturn-local-hotswaps . 5) (subturn-weave-handoffs . 6) (selective-policy-recerts . 7)))

(def default-router-kernel-superwave-telemetry-sink
  (make-still-telemetry-sink
    8 '(rks-superwaves rks-narrow-waves rks-wide-superwaves rks-tape-records
        rks-seal-rejects rks-local-hotswaps rks-weave-handoffs rks-selective-recerts)))

(def (%rks-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-kernel-superwave-telemetry-sink slot delta))
  (void))

(def (%rks-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-router-kernel-superwave-telemetry-sink slot))) s))

(def (reset-router-kernel-superwave-metrics!) => :void
  (telemetry-sink-reset! default-router-kernel-superwave-telemetry-sink) (void))

(def (router-kernel-superwave-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%rks-tel-ref (cdr kv)))) +rks-tel-slots+))

(def (router-backend->shannon-and-stile-lowering (backend : :symbol))
  (cond
    ((eq? backend 'cuda)
     (values DiscreteGpuHbmShannonChannelMixin. CudaTileLowering. "cuda" 1))
    ((eq? backend 'ascend)
     (values AsymmetricCubeVectorShannonChannelMixin. AscendTileLowering. "ascend" 2))
    (else
     (values AppleSiliconUnifiedShannonChannelMixin. MetalTileLowering. "metal" 0))))

(def +stile-router-0ulp-cert-cache+ (vector 'unset 'unset 'unset))

(def (router-certify-stile-router-0ulp? (backend : :symbol)) => :boolean
  (let-values (((_ch lowering target-str idx) (router-backend->shannon-and-stile-lowering backend)))
    (let ((cached (vector-ref +stile-router-0ulp-cert-cache+ idx)))
      (if (boolean? cached)
        cached
        (let* ((ast    (emit-moe-router-topk-0ulp-ast lowering))
               (ctree  (tile-kernel-ast->c-tree target-str ast))
               (valid? (c-tree-validate! ctree))
               (clean? (and valid? (c-tree-audit-0ulp-clean? ctree))))
          (vector-set! +stile-router-0ulp-cert-cache+ idx clean?)
          clean?)))))

(def (%expert-physical-dispatch-bytes (store : physical-elastic-moe-store)
                                      (bank : intent-moe-bank)
                                      (layer : :fixnum) (eid : :fixnum)
                                      (grammar-constrained? : :boolean)) => :integer
  (using (st store :- physical-elastic-moe-store)
    (let* ((fp32-b (* 3 st.hdim st.moed 4))
           (sl     (physical-elastic-moe-slab-ref store layer eid))
           (bs     (intent-moe-slot-ref bank layer eid))
           (tier   (if bs (intent-moe-slot-tier bs) 'cold-unloaded)))
      (if (or grammar-constrained?
              (intent-moe-bank-exact-lossless? bank)
              (not sl)
              (not (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))))
        fp32-b
        (let ((lb (physical-elastic-moe-slab-live-bytes sl)))
          (if (fx> lb 0) lb fp32-b))))))

(def (router-co-schedule-kernel-superwave!
       (store : physical-elastic-moe-store)
       (bank : intent-moe-bank)
       (layer : :fixnum)
       (chosen-eids : :list)
       (backend : :symbol)
       (tape : :u8vector)
       group-sizes:          (group-sizes #f)
       grammar-constrained?: (grammar-constrained? #f)
       base-rec-idx:         (base-rec-idx 0)
       max-records:          (max-records #f)
       pso-main:             (pso-main 101)
       pso-eora:             (pso-eora 102)
       buf-x:                (buf-x 1)
       buf-out:              (buf-out 2)
       proto:                (proto RouterKernelSuperwaveProto.))
  => router-kernel-superwave-receipt
  (let-values (((ch-proto _lw _tstr _idx) (router-backend->shannon-and-stile-lowering backend)))
    (let* ((k-eff    (length chosen-eids))
           (gs-list  (if (and (list? group-sizes) (fx= (length group-sizes) k-eff))
                       group-sizes
                       (map (lambda (_e) 1) chosen-eids)))
           (m-eff    (let lp ((gs gs-list) (s 0))
                       (if (null? gs) s (lp (cdr gs) (fx+ s (fxmax 0 (car gs)))))))
           (m-max    (let lp ((gs gs-list) (mx 0))
                       (if (null? gs) mx (lp (cdr gs) (fxmax mx (car gs))))))
           (stages   (:- (.@ proto default-superwave-stages) :fixnum))
           (bsram    (:- (.@ proto default-base-sram-bytes) :fixnum))
           (ssram    (:- (.@ proto default-stage-sram-bytes) :fixnum))
           (actb     (:- (.@ proto default-act-bytes) :fixnum))
           (stile-ok (router-certify-stile-router-0ulp? backend))
           (cap-rec  (or max-records (fxquotient (u8vector-length tape) 256))))
      (let-values (((wpath _scost vcost mcost) (.call ch-proto route-post-shannon-compute-path m-eff))
                   ((pp-ok? pp-sram _unc sw-hbm unf-hbm)
                    (.call ch-proto plan-pingpong-superwave-sram stages bsram ssram actb)))
        (let* ((trcpt (physical-elastic-moe-pack-layer-tape-256b!
                        store bank layer chosen-eids backend grammar-constrained?
                        tape base-rec-idx cap-rec pso-main pso-eora
                        (lambda (eid) (fx+ 16 eid)) buf-x buf-out
                        (lambda (eid) (fx+ 128 eid)) (lambda (eid) (fx+ 256 eid))
                        group-sizes: gs-list))
               (adm?  (and stile-ok pp-ok? (elastic-layer-moe-tape-receipt-admitted? trcpt)))
               (nrec  (if adm? (elastic-layer-moe-tape-receipt-records-emitted trcpt) 0))
               (n-ex  (if adm? (elastic-layer-moe-tape-receipt-exact-dispatches trcpt) 0))
               (n-lw  (if adm? (elastic-layer-moe-tape-receipt-lowbit-dispatches trcpt) 0))
               (n-eo  (if adm? (elastic-layer-moe-tape-receipt-eora-epilogues trcpt) 0)))
          (using (st store :- physical-elastic-moe-store)
            (let* ((fp32-exp (* 3 st.hdim st.moed 4))
                   (deg-b    (* (fxmax 1 m-eff) st.n-experts fp32-exp))
                   (shan-b   (let lp ((es chosen-eids) (acc 0))
                               (if (null? es)
                                 (max 64 (+ acc (* nrec 256)))
                                 (lp (cdr es)
                                     (+ acc (%expert-physical-dispatch-bytes
                                              store bank layer (car es) grammar-constrained?))))))
                   (gain     (if (and adm? (> shan-b 0))
                               (fl/ (exact->inexact deg-b) (exact->inexact shan-b))
                               1.0)))
              (if adm?
                (begin
                  (%rks-tel! 0 1)
                  (if (eq? wpath 'asymmetric-vector-or-amx)
                    (%rks-tel! 1 1)
                    (%rks-tel! 2 1))
                  (%rks-tel! 3 nrec))
                (%rks-tel! 4 1))
              (make-router-kernel-superwave-receipt
                adm? backend (.@ ch-proto substrate-id) layer k-eff m-eff m-max
                wpath vcost mcost pp-ok? pp-sram sw-hbm unf-hbm stile-ok
                nrec n-ex n-lw n-eo shan-b deg-b gain))))))))

(def (%clause-boundary-detected? (piece-text : :string) (explicit-boundary? : :boolean))
  (let* ((flags (if (and (string? piece-text) (fx> (string-length piece-text) 0))
                  (cjk-string-flags piece-text) 0))
         (cjk?  (not (fx= (fxand flags (fxior +CJK-FLAG-IDEOGRAPH+ +CJK-FLAG-SENTENCE-END+)) 0)))
         (cend? (not (fx= (fxand flags +CJK-FLAG-SENTENCE-END+) 0)))
         (aend? (and (string? piece-text)
                     (let ((n (string-length piece-text)))
                       (let lp ((i 0))
                         (if (fx>= i n) #f
                           (let ((ch (string-ref piece-text i)))
                             (if (or (char=? ch #\newline) (char=? ch #\.)
                                     (char=? ch #\;) (char=? ch #\!) (char=? ch #\?))
                               #t (lp (fx+ i 1))))))))))
    (values (or explicit-boundary? cend? aend?) cjk?)))

(def (%count-local-cold-experts (bank : intent-moe-bank) (inferred-by-lyr : :vector)) => :fixnum
  (using (b bank :- intent-moe-bank)
    (let ((nl (fxmin b.n-layers (vector-length inferred-by-lyr))))
      (let llp ((l 0) (cold 0))
        (if (fx>= l nl) cold
          (let elp ((es (vector-ref inferred-by-lyr l)) (acc cold))
            (if (null? es)
              (llp (fx+ l 1) acc)
              (let* ((sl (intent-moe-slot-ref bank l (car es)))
                     (hot? (and sl (intent-moe-resident-tier? (intent-moe-slot-tier sl)))))
                (elp (cdr es) (if hot? acc (fx+ acc 1)))))))))))

(def (router-evaluate-subturn-think-drift-and-handoff!
       (rtr : endogenous-substrate-router)
       m
       (current-hidden : :f32vector)
       (anchor-sig256 : :u64vector)
       (subturn-tokens : :fixnum)
       piece-text:            (piece-text "")
       explicit-boundary?:    (explicit-boundary? #f)
       clause-id:             (clause-id 1)
       current-worker-id:     (current-worker-id 'local-worker)
       weave-workers:         (weave-workers '())
       weave-tenant-id:       (weave-tenant-id "")
       weave-domain-u64:      (weave-domain-u64 0)
       source-arch-sort:      (source-arch-sort 'hybrid-ssm-moe)
       model-epoch:           (model-epoch 1)
       split-merkle-blks:     (split-merkle-blks '())
       allow-e-univ-fallback?: (allow-e-univ? #t)
       drift-threshold-pct:   (drift-thr-opt #f)
       proto:                 (proto RouterKernelSuperwaveProto.))
  => router-subturn-drift-verdict
  (let-values (((boundary? cjk?) (%clause-boundary-detected? piece-text explicit-boundary?)))
    (let* ((cur-sig  (router-compute-centered-spectral-sig256 current-hidden))
           (hdist    (router-spectral-sig256-hamming anchor-sig256 cur-sig))
           (dpct     (fxquotient (fx* 100 hdist) 256))
           (min-toks (:- (.@ proto default-min-subturn-tokens) :fixnum))
           (thr-pct  (or drift-thr-opt (:- (.@ proto default-subturn-drift-pct) :fixnum))))
      (if (or (not boundary?) (fx< subturn-tokens min-toks) (fx< dpct thr-pct))
        (make-router-subturn-drift-verdict
          'retain-current-residency boundary? cjk? hdist dpct current-worker-id
          'local-in-place 0 0 (length split-merkle-blks) 0 #t anchor-sig256)
        (using (r rtr :- endogenous-substrate-router)
          (let-values (((inferred-vec sig256 _hit? _bd)
                        (router-infer-endogenous-experts rtr m current-hidden)))
            (let* ((exp-rb   (let ((eb (intent-moe-bank-expert-bytes r.moe-bank)))
                               (if (fx> eb 0) eb (:- (.@ proto default-expert-reload-bytes) :fixnum))))
                   (n-cold   (%count-local-cold-experts r.moe-bank inferred-vec))
                   (local-cb (* n-cold exp-rb))
                   (wdec     (and (pair? weave-workers)
                                  (fx> (string-length weave-tenant-id) 0)
                                  (weave-route-cluster-request!
                                    (make-weave-routing-request
                                      "subturn-think-handoff" weave-tenant-id weave-domain-u64
                                      source-arch-sort model-epoch split-merkle-blks
                                      sig256 inferred-vec allow-e-univ?)
                                    weave-workers))))
              (if (and (weave-route-decision? wdec)
                       (weave-route-decision-admitted? wdec)
                       (weave-route-decision-tenant-isolated? wdec)
                       (not (eq? (weave-route-decision-selected-worker-id wdec) current-worker-id))
                       (< (weave-route-decision-weave-shannon-cost-bytes wdec) local-cb))
                (begin
                  (%rks-tel! 6 1)
                  (make-router-subturn-drift-verdict
                    'handoff-to-weave-peer boundary? cjk? hdist dpct
                    (weave-route-decision-selected-worker-id wdec)
                    (weave-route-decision-transport-sort wdec)
                    local-cb (weave-route-decision-weave-shannon-cost-bytes wdec)
                    (weave-route-decision-reused-split-merkle-blocks wdec)
                    (weave-route-decision-delta-split-merkle-blocks wdec)
                    #t sig256))
                (let ((nl (vector-length inferred-vec)))
                  (intent-moe-enter-reasoning-phase!
                    r.moe-bank clause-id 'subturn-think-hotswap inferred-vec)
                  (let llp ((l 0))
                    (when (fx< l nl)
                      (let ((es (vector-ref inferred-vec l)))
                        (when (pair? es)
                          (router-record-deep-coactivation! rtr sig256 l es cjk?)))
                      (llp (fx+ l 1))))
                  (%rks-tel! 5 1)
                  (make-router-subturn-drift-verdict
                    'local-endogenous-hotswap boundary? cjk? hdist dpct
                    current-worker-id 'local-in-place local-cb local-cb
                    (length split-merkle-blks) 0 #t sig256))))))))))

(def (router-recertify-kernel-superwave-policy!
       obl-table (new-drift-pct : :fixnum)
       proto: (proto RouterKernelSuperwaveProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-superwave-touch) :fixnum))
         (admit?  (and (fx>= new-drift-pct 15) (fx<= new-drift-pct 80)))
         (pend    (formal-proof-kernel-pending-mask obl-table touch-m))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend (if admit? pend 0)))
         (ok?     (and admit? (fx= pend touch-m) (fx= cert full-m))))
    (when ok? (%rks-tel! 7 1))
    (values ok? pend cert)))
