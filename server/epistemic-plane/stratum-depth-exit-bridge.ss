;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/stratum-depth-exit-bridge
;;; Feature:   Still-Slab `mcde-store`-Backed & Frontier-Fenced Margin-Certified
;;;            Stratum Depth-Adaptive Early-Exit Bridge (`Server.epistemic-plane`),
;;;            providing strict signed/finite Lipschitz margin certification,
;;;            recurrent sync barrier enforcement, live Still-Slab saved-layer /
;;;            saved-byte / saved-us accounting, optional `frontier-governance`
;;;            shutdown & motif fencing, and `StratumMarginExitStage.`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/decode/post-bandwidth-orchestrator
        "frontier-governance.ss"
        "vsync-wave-guard.ss")

(export
  default-stratum-mcde-store
  stratum-margin-certified-early-exit?
  stratum-certify-depth-exit-slab!
  stratum-early-exit-telemetry
  reset-stratum-early-exit-telemetry!
  MarginCertifiedStratumExitBridge.
  CeilingNineStratumExitBridge.
  StratumMarginExitStage.)

(def %stratum-exit-probes       (make-atomic-fxbox 0))
(def %stratum-exit-certified    (make-atomic-fxbox 0))
(def %stratum-exit-rec-block    (make-atomic-fxbox 0))
(def %stratum-exit-saved-layers (make-atomic-fxbox 0))
(def %default-stratum-mcde      (mcde-store-create))

(def (default-stratum-mcde-store) => mcde-store %default-stratum-mcde)

(def (reset-stratum-early-exit-telemetry!) => :void
  (atomic-fxbox-set! %stratum-exit-probes 0 (memory-order release))
  (atomic-fxbox-set! %stratum-exit-certified 0 (memory-order release))
  (atomic-fxbox-set! %stratum-exit-rec-block 0 (memory-order release))
  (atomic-fxbox-set! %stratum-exit-saved-layers 0 (memory-order release))
  (void))

;; Strict margin-certified stratum depth-adaptive early-exit gate.
;; Rejects negative `check-overhead-us`, non-positive or >1500 us `slice-us`,
;; negative/non-finite perturbation bounds or logits, recurrent barrier
;; violations, and (when `frontier` is supplied) closed or motif-refuted state.
(def (stratum-margin-certified-early-exit? (layer : :fixnum)
                                           (total-layers : :fixnum)
                                           (top1-logit : :flonum)
                                           (top2-logit : :flonum)
                                           (rem-lipschitz-bound : :flonum)
                                           (recurrent? : :boolean)
                                           (recurrent-sync-layer : :fixnum)
                                           (check-overhead-us : :fixnum := 15)
                                           (slice-us : :fixnum := 1200)
                                           (frontier #f)
                                           (motif-key : :fixnum := -1)) => :boolean
  (atomic-fxbox-fetch-add! %stratum-exit-probes 1 (memory-order relaxed))
  (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 3 1)
  (when (and recurrent? (fx< layer recurrent-sync-layer))
    (atomic-fxbox-fetch-add! %stratum-exit-rec-block 1 (memory-order relaxed))
    (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 5 1))
  (let* ((frontier-blocked?
           (and (frontier-governance-coord? frontier)
                (or (frontier-governance-closed? frontier)
                    (not (frontier-governance-all-engines-safe? frontier))
                    (and (fx>= motif-key 0)
                         (frontier-motif-refuted? frontier motif-key)))))
         (tail-rec-delta (if (and recurrent? (fx< layer recurrent-sync-layer))
                           (fx- recurrent-sync-layer layer)
                           0))
         (ok? (and (not frontier-blocked?)
                   (margin-certified-depth-exit-admissible?
                     layer total-layers top1-logit top2-logit rem-lipschitz-bound
                     recurrent? recurrent-sync-layer tail-rec-delta
                     check-overhead-us slice-us))))
    (when ok?
      (atomic-fxbox-fetch-add! %stratum-exit-certified 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %stratum-exit-saved-layers
                               (fxmax 0 (fx- total-layers layer))
                               (memory-order relaxed))
      (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 4 1))
    ok?))

;; Direct Still-Slab `mcde-store` certification path (zero-box per-layer suffix
;; Lipschitz table + optional `frontier-governance-coord` shutdown/motif fence).
;; Returns `(values ok? status saved-layers saved-bytes)`.
(def (stratum-certify-depth-exit-slab! (layer : :fixnum)
                                       (z-top : :fixnum)
                                       (z-second : :fixnum)
                                       (check-us : :fixnum := 15)
                                       (slice-us : :fixnum := 1200)
                                       (frontier #f)
                                       (motif-key : :fixnum := -1))
  (atomic-fxbox-fetch-add! %stratum-exit-probes 1 (memory-order relaxed))
  (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 3 1)
  (let-values (((ok? status saved-l saved-b)
                (if (frontier-governance-coord? frontier)
                  (frontier-certify-depth-exit-slab!
                    frontier layer z-top z-second check-us slice-us motif-key)
                  (if (or (fx< check-us 0) (fx<= slice-us 0) (fx> slice-us +MCDE-VSYNC-MAX-US+))
                    (values #f 'rejected-vsync-budget 0 0)
                    (mcde-certify-and-record!
                      %default-stratum-mcde layer z-top z-second check-us slice-us)))))
    (when (eq? status 'rejected-recurrent-barrier)
      (atomic-fxbox-fetch-add! %stratum-exit-rec-block 1 (memory-order relaxed))
      (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 5 1))
    (when ok?
      (atomic-fxbox-fetch-add! %stratum-exit-certified 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! %stratum-exit-saved-layers saved-l (memory-order relaxed))
      (telemetry-sink-record-slot! default-post-bandwidth-telemetry-sink 4 1))
    (values ok? status saved-l saved-b)))

(def (stratum-early-exit-telemetry (frontier #f)) => :list
  (let ((mcde (if (frontier-governance-coord? frontier)
                (frontier-governance-coord-mcde-engine frontier)
                %default-stratum-mcde)))
    (list (cons 'probes                  (atomic-fxbox-ref %stratum-exit-probes (memory-order acquire)))
          (cons 'certified-exits         (atomic-fxbox-ref %stratum-exit-certified (memory-order acquire)))
          (cons 'recurrent-barrier-blocks (atomic-fxbox-ref %stratum-exit-rec-block (memory-order acquire)))
          (cons 'saved-layers            (atomic-fxbox-ref %stratum-exit-saved-layers (memory-order acquire)))
          (cons 'mcde-early-exits        (mcde-early-exits-fast mcde))
          (cons 'mcde-saved-layers       (mcde-saved-layers-total-fast mcde))
          (cons 'mcde-saved-bytes        (mcde-saved-bytes-total-fast mcde))
          (cons 'mcde-saved-us           (mcde-saved-us-total-fast mcde))
          (cons 'mcde-safe?              (mcde-safe? mcde)))))

(.def (MarginCertifiedStratumExitBridge. self [AlgorithmEngineBase.])
  feature-name:        'margin-certified-stratum-depth-exit
  implementation-name: 'still-slab-lipschitz-margin-recurrent-barrier-stratum-exit-gate
  zero-ulp-exact?:     #t
  admissible?:         stratum-margin-certified-early-exit?
  certify-slab!:       stratum-certify-depth-exit-slab!
  telemetry:           stratum-early-exit-telemetry)

;; Backward-compatible prototype alias for existing serving-plane callers.
(def CeilingNineStratumExitBridge. MarginCertifiedStratumExitBridge.)

(.defmethod (engine-capabilities (e (prototype MarginCertifiedStratumExitBridge.)))
  (qualifier policy-append)
  '(lipschitz-margin-early-exit still-slab-mcde-backed fail-closed-recurrent-barrier))

(.defmethod (engine-contract-admissible? (e (prototype MarginCertifiedStratumExitBridge.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((rec? (let ((p (assq 'recurrent? ctx))) (and p (cdr p))))
          (lyr  (let ((p (assq 'layer ctx))) (if p (cdr p) 0)))
          (sync (let ((p (assq 'recurrent-sync-layer ctx))) (if p (cdr p) 0)))
          (fgp  (assq 'frontier ctx)))
      (and (or (not rec?) (fx>= lyr sync))
           (or (not fgp)
               (not (frontier-governance-coord? (cdr fgp)))
               (frontier-governance-all-engines-safe? (cdr fgp)))))))

(.defmethod (engine-specialize (e (prototype MarginCertifiedStratumExitBridge.))
                               (r (prototype RecurrentBarrierServingRegime.)))
  '((engine . margin-certified-stratum-depth-exit)
    (regime . recurrent-barrier)
    (strategy . still-slab-strict-recurrent-sync-layer-floor)))

(define-pipeline-stage StratumMarginExitStage. (ObservabilityStageMixin.)
  (feature: 'stratum-margin-exit-pipeline-stage)
  (implementation: 'still-slab-lipschitz-margin-recurrent-safe-stage)
  (stage-name: 'stratum-margin-exit)
  (step: (ctx _escape!)
    (let* ((lyr  (or (and (list? ctx) (let ((p (assq 'layer ctx))) (and p (cdr p)))) 24))
           (tot  (or (and (list? ctx) (let ((p (assq 'total-layers ctx))) (and p (cdr p)))) 40))
           (t1   (or (and (list? ctx) (let ((p (assq 'top1-logit ctx))) (and p (cdr p)))) 12.0))
           (t2   (or (and (list? ctx) (let ((p (assq 'top2-logit ctx))) (and p (cdr p)))) 2.0))
           (rem  (or (and (list? ctx) (let ((p (assq 'rem-bound ctx))) (and p (cdr p)))) 1.5))
           (rec? (and (list? ctx) (let ((p (assq 'recurrent? ctx))) (and p (cdr p))) #t))
           (sync (or (and (list? ctx) (let ((p (assq 'recurrent-sync-layer ctx))) (and p (cdr p)))) 24))
           (cu   (or (and (list? ctx) (let ((p (assq 'check-overhead-us ctx))) (and p (cdr p)))) 15))
           (su   (or (and (list? ctx) (let ((p (assq 'slice-us ctx))) (and p (cdr p)))) 1200))
           (fg   (and (list? ctx) (let ((p (assq 'frontier ctx))) (and p (cdr p)))))
           (mk   (or (and (list? ctx) (let ((p (assq 'motif-key ctx))) (and p (cdr p)))) -1))
           (ok?  (stratum-margin-certified-early-exit? lyr tot t1 t2 rem rec? sync cu su fg mk)))
      (cons (cons 'stratum-early-exit? ok?) (if (list? ctx) ctx '())))))
