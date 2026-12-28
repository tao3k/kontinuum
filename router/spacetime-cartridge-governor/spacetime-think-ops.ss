;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/spacetime-cartridge-governor/spacetime-think-ops
;;; Module:    Router.spacetime-cartridge-governor (`SCG-2` & `SCG-3`)
;;;
;;; Coordinate-Pinned Bellman Continuous Latent Spacetime (`gdnRoMode = 1`),
;;; `exact-lossless` Reasoning Firewall, Ascent/Spin/Stagnation `<think>`
;;; Convergence, Ephemeral `<think>` KV Block Retraction (`0-ULP` Zero Active Bleed +
;;; `100%` Audit-View Recall), and Conformal-Gated Spine-Preserving MoE Sub-Depth
;;; (`< 400 LOC`, zero C/FFI, zero raw OS mutexes, zero `server/` imports).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?
                 shannon-conformal-risk-ledger-admit)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/reasoning/temporal-causality/think-stagnation-and-branch-governor
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.)
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/latent-loop-controller
        :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
        "./types.ss")

(export
  RouterSpacetimeCartridgeGovernorProto.
  default-router-spacetime-cartridge-telemetry-sink
  %rscg-tel!
  %rscg-tel-ref
  router-spacetime-cartridge-governor-metrics
  reset-router-spacetime-cartridge-governor-metrics!
  router-select-asymmetric-kernel-wave-channel
  router-execute-spacetime-thinking-turn!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RouterSpacetimeCartridgeGovernorProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'router-spacetime-thinking-and-cartridge-governor
  implementation-name:         'bellman-gdn-ro-ephemeral-cot-kv-and-e-univ-l0-router
  zero-ulp-exact?:             #t
  core-start-layer:            1
  latent-mix-gain:             0.18
  calm-entropy-cap-mbits:      900
  subdepth-entropy-mbits:      750
  subdepth-margin-milli:       1200
  verify-wave-cost-units:      120
  sram-step-cost-units:        18
  dflash-block-width:          8
  moe-layer-dram-bytes:        4096
  seed-plan-radius-milli:      250
  seed-mounted-blocks:         4
  required-delta-blocks:       2
  total-prefix-blocks:         16
  narrow-wave-batch-cap:       4
  default-confirm-turns:       2
  default-tau-cert-mnats:      105
  default-stage-risk-mnats:    24
  zero-wave-l0-metadata-bytes: 64
  per-layer-dense-wave-bytes:  16384
  proof-full-mask:             #b11111
  proof-spacetime-touch-mask:  #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible?
                  (m (prototype RouterSpacetimeCartridgeGovernorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-confirm-turns) :fixnum) 1)
           (fx>  (:- (.@ m default-tau-cert-mnats) :fixnum) 0)
           (fx>  (:- (.@ m per-layer-dense-wave-bytes) :fixnum)
                 (:- (.@ m zero-wave-l0-metadata-bytes) :fixnum))))
    (.defmethod (engine-capabilities
                  (m (prototype RouterSpacetimeCartridgeGovernorProto.)))
      (qualifier (policy-append))
      '(exact-lossless-firewall-and-coordinate-pinned-bellman-latent-spacetime
        ephemeral-cot-kv-retraction-zero-active-bleed-and-audit-recall
        conformal-risk-gated-spine-preserving-moe-subdepth
        bucket-one-e-univ-zero-wave-cartridge-graduation-and-dred-revocation))))

(force-object RouterSpacetimeCartridgeGovernorProto.)

(def +rscg-tel-slots+
  '((spacetime-think-turns . 0) (lossless-firewall-turns . 1)
    (early-think-convergences . 2) (ephemeral-cot-kv-retracts . 3)
    (spine-subdepth-admissions . 4) (zero-wave-l0-short-circuits . 5)
    (heterogeneous-e-univ-mounts . 6) (dred-cartridge-revocations . 7)))

(def default-router-spacetime-cartridge-telemetry-sink
  (make-still-telemetry-sink
    8
    '(rscg-spacetime-think-turns
      rscg-lossless-firewall-turns
      rscg-early-think-convergences
      rscg-ephemeral-cot-kv-retracts
      rscg-spine-subdepth-admissions
      rscg-zero-wave-l0-short-circuits
      rscg-heterogeneous-e-univ-mounts
      rscg-dred-cartridge-revocations)))

(def (%rscg-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-router-spacetime-cartridge-telemetry-sink slot delta))
  (void))

(def (%rscg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-router-spacetime-cartridge-telemetry-sink slot)))
    s))

(def (reset-router-spacetime-cartridge-governor-metrics!) => :void
  (telemetry-sink-reset! default-router-spacetime-cartridge-telemetry-sink)
  (void))

(def (router-spacetime-cartridge-governor-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%rscg-tel-ref (cdr kv)))) +rscg-tel-slots+))

;; Asymmetric vector/AMX vs ping-pong matrix/Cube channel law (`SIL-1`).
(def (router-select-asymmetric-kernel-wave-channel
       (effective-batch-m : :fixnum)
       proto: (proto RouterSpacetimeCartridgeGovernorProto.)) => :symbol
  (let ((ncap (:- (.@ proto narrow-wave-batch-cap) :fixnum)))
    (if (fx<= (fxmax 1 effective-batch-m) ncap)
      'asymmetric-vector-or-amx
      'ping-pong-matrix-or-cube)))

(def (%fork-probe-with-layout (seq : emmu-seq) (lay #f)) => emmu-seq
  (let ((pseq (if (seq-edvm-manifold seq)
                (edvm-seq-fork-with-manifold seq)
                (emmu-seq-fork seq))))
    (when (emuu-kv.dual-view-layout? lay)
      (emuu-kv.attach-seq-layout! pseq (emuu-kv.clone-layout lay)))
    pseq))

(def (%probe-answer-fnv64 m (seq : emmu-seq) lay (pos : :fixnum) (ans-tok : :fixnum)) => :integer
  (let ((nl   (model-n-layers m))
        (pseq (%fork-probe-with-layout seq lay)))
    (try
      (let-values (((_wt _lg fnv) (forward-row-step! m pseq pos ans-tok #f #t 0 nl #f)))
        fnv)
      (finally
        (when (emuu-kv.seq-layout pseq)
          (emuu-kv.detach-seq-layout! pseq))
        (emmu-seq-release-all! pseq)))))

(def (%unpack-think-step item)
  (cond
    ((and (list? item) (fx>= (length item) 3))
     (values (:- (car item) :fixnum) (:- (cadr item) :string) (and (caddr item) #t)))
    ((and (list? item) (fx= (length item) 2))
     (values (:- (car item) :fixnum) (:- (cadr item) :string) #f))
    ((pair? item)
     (values (:- (car item) :fixnum)
             (if (string? (cdr item)) (cdr item) "")
             #f))
    ((fixnum? item)
     (values item " step" #f))
    (else
     (values 1 " step" #f))))

(def (router-execute-spacetime-thinking-turn!
       m
       (seq : emmu-seq)
       (base-pos : :fixnum)
       (prompt-tok : :fixnum)
       (think-steps : :list)
       (answer-tok : :fixnum)
       followup-tok:        (followup-tok : :fixnum := 7)
       mode:                (mode : :symbol := 'certified-shortcircuit)
       min-think-budget:    (min-think-budget : :fixnum := 32)
       max-think-budget:    (max-think-budget : :fixnum := 128)
       spin-threshold:      (spin-threshold : :fixnum := 4)
       stagnation-window:   (stagnation-window : :fixnum := 3)
       ascent-spec:         (ascent-spec #f)
       isolate-thinking-kv?: (isolate-kv? : :boolean := #t)
       retract-thinking-kv?: (retract-kv? : :boolean := #t)
       latent-max-steps:    (latent-max-steps : :fixnum := 3)
       subdepth-exit-layer: (subdepth-exit-layer : :fixnum := 1)
       effective-batch-m:   (effective-batch-m : :fixnum := 1)
       tau-cert-mnats:      (tau-opt #f)
       stage-risk-mnats:    (risk-opt #f)
       proto:               (proto RouterSpacetimeCartridgeGovernorProto.))
  => router-spacetime-think-receipt
  (%rscg-tel! 0 1)
  (let* ((nl         (model-n-layers m))
         (hdim       (model-hidden-dim m))
         (lossless?  (eq? mode 'exact-lossless))
         (_ll-tel    (when lossless? (%rscg-tel! 1 1)))
         (min-b      (fxmax +tcg-min-think-budget-floor+ min-think-budget))
         (max-b      (fxmax min-b max-think-budget))
         (tau-mn     (if (fixnum? tau-opt) tau-opt (:- (.@ proto default-tau-cert-mnats) :fixnum)))
         (stg-risk   (if (fixnum? risk-opt) risk-opt (:- (.@ proto default-stage-risk-mnats) :fixnum)))
         (cpol       (if lossless?
                       (make-exact-lossless-convergence-policy max-think-budget: max-b)
                       (make-certified-convergence-policy
                         min-think-budget: min-b max-think-budget: max-b
                         spin-threshold: spin-threshold)))
         (cst        (create-think-convergence-state cpol))
         (spol       (create-think-stagnation-policy
                       exact-lossless?: lossless?
                       min-think-budget: min-b
                       stagnation-window: stagnation-window))
         (sst        (create-think-stagnation-state spol))
         (owns-lay?  (and isolate-kv? (not (emuu-kv.seq-layout seq))))
         (lay        (cond
                       ((emuu-kv.seq-layout seq) => values)
                       (isolate-kv?
                        (let ((l (emuu-kv.create-layout (fx+ base-pos 1) '() audit-view?: #f)))
                          (emuu-kv.attach-seq-layout! seq l)
                          l))
                       (else #f))))
    (try
      ;; 1. Prefill user prompt anchor at `base-pos`.
      (forward-row-step! m seq base-pos prompt-tok #f #f 0 nl #f)
      (let ((think-start (fx+ base-pos 1)))
        (when (emuu-kv.dual-view-layout? lay)
          (emuu-kv.begin-think-span! lay think-start))
        (think-branch-open! sst think-start)
        ;; 2. Execute bounded/governed `<think>` span with dead-branch tombstoning & Ascent closure.
        (let lp ((xs think-steps) (cur-pos think-start) (emitted 0) (facts '()) (rsn 'natural-close) (dead-cnt 0))
          (if (null? xs)
            (let* ((think-end cur-pos)
                   (_close-sp (when (emuu-kv.dual-view-layout? lay)
                                (emuu-kv.close-think-span! lay think-end retract?: #f)))
                   (aud-fnv   (%probe-answer-fnv64 m seq lay think-end answer-tok))
                   (do-ret?   (and (emuu-kv.dual-view-layout? lay) retract-kv? (not lossless?)))
                   (_ret-sp   (when do-ret?
                                (emuu-kv.retract-think-span! lay)
                                (%rscg-tel! 3 1)))
                   (act-fnv   (%probe-answer-fnv64 m seq lay think-end answer-tok))
                   (aud-chk   (if (and do-ret? (emuu-kv.dual-view-layout? lay))
                                (begin
                                  (emuu-kv.set-audit-view! lay #t)
                                  (let ((af (%probe-answer-fnv64 m seq lay think-end answer-tok)))
                                    (emuu-kv.set-audit-view! lay #f)
                                    af))
                                aud-fnv)))
              ;; 3. Coordinate-pinned `gdnRoMode = 1` Bellman latent loop at `think-end`.
              (let-values (((ans-win lat-steps coords-ok? kv-p gdn-p rope-p)
                            (if lossless?
                              (let-values (((wt _lg _fn) (forward-row-step! m seq think-end answer-tok #f #f 0 nl #f)))
                                (let ((np (fx+ think-end 1)))
                                  (values wt 1 #t np np np)))
                              (let* ((lctrl (create-latent-loop-controller
                                              trained-adapter?: #t
                                              max-steps: (fxmax 1 latent-max-steps)
                                              tap-dim: hdim
                                              initial-epoch: think-end))
                                     (lrcpt (edvm-run-neural-latent-loop!
                                              m seq lctrl think-end answer-tok
                                              proto: proto exit-layer: subdepth-exit-layer)))
                                (values (neural-latent-spacetime-receipt-winner-token lrcpt)
                                        (neural-latent-spacetime-receipt-latent-steps lrcpt)
                                        (neural-latent-spacetime-receipt-coordinates-locked? lrcpt)
                                        (neural-latent-spacetime-receipt-kv-pos-after lrcpt)
                                        (neural-latent-spacetime-receipt-gdn-steps-after lrcpt)
                                        (neural-latent-spacetime-receipt-rope-pos-after lrcpt))))))
                ;; 4. Conformal risk ledger gate + Spine-Preserving MoE Sub-Depth at `kv-p`.
                (let-values (((adm-risk rem-budget)
                              (shannon-conformal-risk-ledger-admit
                                tau-mn (if lossless? '() (list stg-risk)))))
                  (let* ((risk-ok?   (and (not lossless?)
                                          (fx<= stg-risk tau-mn)
                                          (fx= adm-risk stg-risk)
                                          (fx>= rem-budget 0)))
                         (sd-rcpt    (edvm-step-spine-preserving-subdepth!
                                       m seq kv-p followup-tok
                                       exit-layer: (fxmin (fxmax 1 subdepth-exit-layer) (fxmax 1 (fx- nl 1)))
                                       exact-lossless?: (not risk-ok?)
                                       proto: proto))
                         (sd-used?   (neural-subdepth-step-receipt-subdepth-used? sd-rcpt))
                         (_sd-tel    (when sd-used? (%rscg-tel! 4 1)))
                         (eff-moe    (neural-subdepth-step-receipt-effective-moe-layers sd-rcpt))
                         (moe-saved  (neural-subdepth-step-receipt-moe-bytes-saved sd-rcpt))
                         (fwin       (neural-subdepth-step-receipt-winner-token sd-rcpt))
                         (kchan      (router-select-asymmetric-kernel-wave-channel
                                       effective-batch-m proto: proto))
                         (unb-work   (fx* (fx+ max-b 2) nl))
                         (act-work   (fxmax 1 (fx+ (fx* (fx+ emitted 1) nl) eff-moe)))
                         (gain       (/ (exact->inexact unb-work) (exact->inexact act-work))))
                    (make-router-spacetime-think-receipt
                      (if lossless? 'exact-lossless 'certified-shortcircuit)
                      lossless? emitted max-b rsn dead-cnt do-ret?
                      act-fnv aud-chk lat-steps
                      (and coords-ok?
                           (neural-subdepth-step-receipt-coordinates-locked? sd-rcpt)
                           (fx= kv-p gdn-p) (fx= kv-p rope-p))
                      (fx+ kv-p 1) (fx+ gdn-p 1) (fx+ rope-p 1)
                      sd-used? eff-moe nl moe-saved kchan ans-win fwin
                      adm-risk tau-mn gain)))))
            (let-values (((tk pc refute?) (%unpack-think-step (car xs))))
              (forward-row-step! m seq cur-pos tk #f #f 0 nl #f)
              (let ((next-dead
                     (if (and refute? (not lossless?))
                       (let-values (((ref? b0 b1) (think-branch-refute-active! sst (fx+ cur-pos 1))))
                         (if (and ref? (emuu-kv.dual-view-layout? lay))
                           (begin
                             (emuu-kv.tombstone-branch-span! lay b0 b1)
                             (fx+ dead-cnt 1))
                           dead-cnt))
                       dead-cnt)))
                (let* ((new-f   (ascent-extract-clause-facts pc))
                       (all-f   (if (pair? new-f) (append facts new-f) facts))
                       (goal-ok?
                        (and (ascent-think-spec? ascent-spec)
                             (eq? (ascent-think-verdict-action
                                    (ascent-deduce-think-state
                                      (:- ascent-spec ascent-think-spec) all-f #f #t #f 0 3))
                                  'short-circuit-think)))
                       (cres    (think-convergence-observe-token!
                                  cst tk pc ascent-goal-certified?: goal-ok? has-close-token?: #t))
                       (sres    (think-stagnation-observe-token!
                                  sst pc cur-pos has-close-token?: #t))
                       (fc?     (or (think-convergence-step-result-force-close? cres)
                                    (think-stagnation-step-result-force-close? sres)))
                       (crsn    (cond
                                  ((think-convergence-step-result-force-close? cres)
                                   (think-convergence-step-result-reason cres))
                                  ((think-stagnation-step-result-force-close? sres)
                                   (think-stagnation-step-result-reason sres))
                                  (else 'natural-close))))
                  (if fc?
                    (begin
                      (%rscg-tel! 2 1)
                      (lp '() (fx+ cur-pos 1) (fx+ emitted 1) all-f crsn next-dead))
                    (lp (cdr xs) (fx+ cur-pos 1) (fx+ emitted 1) all-f rsn next-dead))))))))
      (finally
        (when owns-lay?
          (emuu-kv.detach-seq-layout! seq))))))
