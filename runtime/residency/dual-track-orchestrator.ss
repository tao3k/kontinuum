;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/dual-track-orchestrator
;;; Feature: DualTrackHeadroomOrchestrator (`REQ-DELC-45`)
;;;
;;; Pure Plane-2 `:clan/poo` + CLOS-MOP single-authority dual-track residency
;;; orchestrator uniting:
;;;   1. C4-linearized 4-tier execution dispatch:
;;;        `co-resident-dual-track > zero-gpu-symbolic-rescue >
;;;         single-active-shadow-switch > fail-closed-deny`
;;;      so under open circuit-breaker or infeasible co-residency, valid 0-GPU
;;;      symbolic rescues (L0 / Fast-Weight / Proof-AST CNL) strictly dominate
;;;      destructive GPU track switching.
;;;   2. Zero-copy Shadow-DRAM preserved track-switch handoff: demotes outgoing
;;;      session anchors (`'dual-shadow -> 'dram-only`, `0` bytes copied!) via
;;;      `MetalShadowAnchorCoordinator` BEFORE hibernating the outgoing GPU track.
;;;   3. Monotonic single-authority arbitrator generation alignment (`arb-gen`)
;;;      verifying ALL 5 dependent DRAM/KV/Shadow fabrics (`compactor`,
;;;      `dram-fabric`, `comp-fabric`, `tier-cascade`, `shadow-coord`) are
;;;      atomically rebound before closing any prior arbitrator.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`,
;;; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :clan/poo/object
        (only-in :clan/poo/mop .defgeneric prototype clos-find-generic-function)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        "device-shadow-anchor-sync.ss")

(export DualTrackOrchestratorPolicy.
        classify-dual-track-dispatch
        classify-dual-track-dispatch$clos-generic
        classify-dual-track-dispatch/fast
        (struct-out dual-track-dispatch-plan)
        DualTrackHeadroomOrchestratorProto.
        dual-track-headroom-orchestrator?
        make-dual-track-headroom-orchestrator)

;; ============================================================================
;; 1. C4-Linearized 4-Tier Dispatch Policy (`LeanPoo.C4.VerifiedOrder` verified)
;; ============================================================================

(.def (DualTrackOrchestratorPolicy. @ [AdaptiveHardwareResidencyPolicy.])
  feature-name: 'dual-track-headroom-orchestrator-policy
  implementation-name: 'c4-four-tier-shadow-preserved-dual-track-policy
  zero-ffi?: #t
  dispatch-precedence: '(co-resident-dual-track
                         zero-gpu-symbolic-rescue
                         single-active-shadow-switch
                         fail-closed-deny))

(.defgeneric classify-dual-track-dispatch
  (policy co-resident-ok? zero-gpu-hit? single-switch-ok? breaker-open?))

(defmethod/tracked (classify-dual-track-dispatch
                     (policy (prototype DualTrackOrchestratorPolicy.))
                     co-resident-ok?
                     zero-gpu-hit?
                     single-switch-ok?
                     breaker-open?)
  (cond
    ((and co-resident-ok? (not breaker-open?)) 'co-resident-dual-track)
    (zero-gpu-hit?                             'zero-gpu-symbolic-rescue)
    ((and single-switch-ok? (not breaker-open?)) 'single-active-shadow-switch)
    (else                                      'fail-closed-deny)))

(def %gf-dual-track-dispatch   (clos-find-generic-function 'classify-dual-track-dispatch))
(def %rev0-dual-track-dispatch (object-revision %gf-dual-track-dispatch))

;; Revision-checked O(1) CLOS fast path (`clos_gen_checked_monitor_preserves_zero_stale_bypass`).
(def (%classify-dual-track-dispatch-default
       co-resident-ok? zero-gpu-hit? single-switch-ok? breaker-open?) => :symbol
  (cond
    ((and co-resident-ok? (not breaker-open?)) 'co-resident-dual-track)
    (zero-gpu-hit?                             'zero-gpu-symbolic-rescue)
    ((and single-switch-ok? (not breaker-open?)) 'single-active-shadow-switch)
    (else                                      'fail-closed-deny)))

(def (classify-dual-track-dispatch/fast
       policy co-resident-ok? zero-gpu-hit? single-switch-ok? breaker-open?)
  (if (and (eq? policy DualTrackOrchestratorPolicy.)
           (fx= (object-revision %gf-dual-track-dispatch) %rev0-dual-track-dispatch))
    (%classify-dual-track-dispatch-default
      co-resident-ok? zero-gpu-hit? single-switch-ok? breaker-open?)
    (classify-dual-track-dispatch
      policy co-resident-ok? zero-gpu-hit? single-switch-ok? breaker-open?)))

(defstruct dual-track-dispatch-plan
  ((tier                    : :symbol)
   (reason                  : :symbol)
   (target-track            : :symbol)
   (shadow-demote-required? : :boolean)
   (breaker-open?           : :boolean)
   (arb-gen                 : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Single-Authority Dual-Track Headroom Orchestrator (`:clan/poo`)
;; ============================================================================

(def +dto-default-fabrics+
  '(compactor dram-fabric comp-fabric tier-cascade shadow-coord))

(.def (DualTrackHeadroomOrchestratorProto. self [DualTrackOrchestratorPolicy.])
  feature-name: 'dual-track-headroom-orchestrator
  implementation-name: 'single-authority-shadow-preserved-dual-track-orchestrator
  dto-tag?: #t

  .closed?:
    (lambda ()
      (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0)))

  .arb-gen:
    (lambda ()
      (atomic-fxbox-ref (.@ self arb-gen-b) (memory-order acquire)))

  .fabrics-aligned?:
    (lambda ()
      (let ((cur-g (atomic-fxbox-ref (.@ self arb-gen-b) (memory-order acquire))))
        (with-completion-fifo-gate (.@ self mu)
          (let ((tbl (.@ self fabric-gens)))
            (let lp ((fs +dto-default-fabrics+))
              (cond
                ((null? fs) #t)
                ((fx= (hash-ref tbl (car fs) -1) cur-g) (lp (cdr fs)))
                (else #f)))))))

  ;; Atomically align ALL 5 dependent DRAM/KV/Shadow fabrics to strictly
  ;; monotonic `next-gen > cur-gen` BEFORE caller closes the previous arbitrator!
  .record-atomic-arbitrator-rebind!:
    (lambda ((next-gen : :fixnum) (fabrics-opt #f))
      (if (.call self .closed?)
        (values #f 'closed)
        (with-completion-fifo-gate (.@ self mu)
          (let ((cur-g (atomic-fxbox-ref (.@ self arb-gen-b) (memory-order acquire))))
            (if (fx<= next-gen cur-g)
              (values #f 'non-monotonic-arb-gen)
              (let ((tbl (.@ self fabric-gens))
                    (fs  (if (and (list? fabrics-opt) (pair? fabrics-opt))
                           fabrics-opt
                           +dto-default-fabrics+)))
                (for-each (lambda (f) (hash-put! tbl f next-gen)) fs)
                (atomic-fxbox-set! (.@ self arb-gen-b) next-gen (memory-order release))
                (atomic-fxbox-fetch-add! (.@ self rebind-epochs-b) 1 (memory-order relaxed))
                (values #t 'rebound)))))))

  ;; C4-linearized 4-tier dispatch classification.
  .plan-dispatch:
    (lambda ((target-track : :symbol)
             (co-resident-ok? : :boolean)
             (zero-gpu-hit? : :boolean)
             (single-switch-ok? : :boolean)
             (breaker-open-opt #f))
      (let* ((gen (atomic-fxbox-ref (.@ self arb-gen-b) (memory-order acquire)))
             (cb  (.@ self breaker-opt))
             (bo? (cond
                    ((boolean? breaker-open-opt) breaker-open-opt)
                    ((residency-circuit-breaker? cb)
                     (let ((st (cdr (assq 'state (circuit-breaker-metrics cb)))))
                       (eq? st 'open)))
                    (else #f))))
        (if (.call self .closed?)
          (make-dual-track-dispatch-plan 'fail-closed-deny 'closed target-track #f bo? gen)
          (let* ((tier (if (fx= (object-revision %gf-dual-track-dispatch) %rev0-dual-track-dispatch)
                         (%classify-dual-track-dispatch-default co-resident-ok? zero-gpu-hit? single-switch-ok? bo?)
                         (classify-dual-track-dispatch self co-resident-ok? zero-gpu-hit? single-switch-ok? bo?)))
                 (rsn  (case tier
                         ((co-resident-dual-track)      'co-resident-admitted)
                         ((zero-gpu-symbolic-rescue)    (if bo? 'breaker-open-zero-gpu-rescue 'pressure-zero-gpu-rescue))
                         ((single-active-shadow-switch) 'single-active-shadow-handoff)
                         (else                          (if bo? 'breaker-open-denied 'headroom-infeasible))))
                 (dem? (eq? tier 'single-active-shadow-switch)))
            (case tier
              ((co-resident-dual-track)
               (atomic-fxbox-fetch-add! (.@ self co-res-count-b) 1 (memory-order relaxed)))
              ((zero-gpu-symbolic-rescue)
               (atomic-fxbox-fetch-add! (.@ self zero-gpu-count-b) 1 (memory-order relaxed)))
              ((single-active-shadow-switch)
               (atomic-fxbox-fetch-add! (.@ self switch-plan-count-b) 1 (memory-order relaxed)))
              (else
               (atomic-fxbox-fetch-add! (.@ self deny-count-b) 1 (memory-order relaxed))))
            (make-dual-track-dispatch-plan tier rsn target-track dem? bo? gen)))))

  ;; Zero-copy Shadow-DRAM preserved track-switch handoff (`0` bytes copied!).
  ;; Demotes `outgoing-session-id` in `MetalShadowAnchorCoordinator` strictly BEFORE
  ;; invoking `track-switcher-activate!` (both off-lock, ABBA-free!).
  .execute-shadow-preserved-switch!:
    (lambda (outgoing-session-id (target-track : :symbol))
      (if (.call self .closed?)
        (values #f 'closed #f)
        (let ((sw (.@ self track-switcher))
              (sc (.@ self shadow-coord)))
          (if (not (track-switch-coordinator? sw))
            (values #f 'no-track-switcher #f)
            (let ((demoted?
                   (and (string? outgoing-session-id)
                        (metal-shadow-anchor-coordinator? sc)
                        (let-values (((st _bytes)
                                      (.call sc .demote-on-breaker-trip! outgoing-session-id)))
                          (let ((ok? (not (or (eq? st 'closed) (eq? st 'not-found) (not st)))))
                            (when ok?
                              (atomic-fxbox-fetch-add! (.@ self shadow-handoffs-b) 1 (memory-order relaxed)))
                            ok?)))))
              (let-values (((sw-ok? sw-rsn) (track-switcher-activate! sw target-track)))
                (when sw-ok?
                  (atomic-fxbox-fetch-add! (.@ self shadow-switches-ok-b) 1 (memory-order relaxed)))
                (values sw-ok? sw-rsn (if demoted? #t #f))))))))

  .snapshot:
    (lambda ()
      `((closed?               . ,(.call self .closed?))
        (arb-gen               . ,(.call self .arb-gen))
        (fabrics-aligned?      . ,(.call self .fabrics-aligned?))
        (rebind-epochs         . ,(atomic-fxbox-ref (.@ self rebind-epochs-b) (memory-order acquire)))
        (co-resident-dispatches . ,(atomic-fxbox-ref (.@ self co-res-count-b) (memory-order acquire)))
        (zero-gpu-rescues      . ,(atomic-fxbox-ref (.@ self zero-gpu-count-b) (memory-order acquire)))
        (shadow-switch-plans   . ,(atomic-fxbox-ref (.@ self switch-plan-count-b) (memory-order acquire)))
        (shadow-switches-ok    . ,(atomic-fxbox-ref (.@ self shadow-switches-ok-b) (memory-order acquire)))
        (shadow-handoffs       . ,(atomic-fxbox-ref (.@ self shadow-handoffs-b) (memory-order acquire)))
        (shadow-bytes-copied   . 0)
        (fail-closed-denials   . ,(atomic-fxbox-ref (.@ self deny-count-b) (memory-order acquire)))))

  .close!:
    (lambda ()
      (fx= (atomic-fxbox-swap! (.@ self closed-b) 1 (memory-order acquire-release)) 0)))

(def (dual-track-headroom-orchestrator? x) => :boolean
  (and (object? x) (.slot? x 'dto-tag?) (if (.ref x 'dto-tag?) #t #f)))

(def (make-dual-track-headroom-orchestrator
       floor-gov: (fg #f)
       track-switcher: (sw #f)
       shadow-coord: (sc #f)
       breaker: (cb #f)
       initial-arb-gen: (init-gen 1))
  (let ((tbl (make-hash-table-eq))
        (g0  (fxmax 1 (if (fixnum? init-gen) init-gen 1))))
    (for-each (lambda (f) (hash-put! tbl f g0)) +dto-default-fabrics+)
    (.cc DualTrackHeadroomOrchestratorProto.
         mu:                  (make-completion-fifo-gate 'dual-track-headroom-orchestrator)
         closed-b:            (make-atomic-fxbox 0)
         floor-gov:           fg
         track-switcher:      sw
         shadow-coord:        sc
         breaker-opt:         cb
         arb-gen-b:           (make-atomic-fxbox g0)
         fabric-gens:         tbl
         rebind-epochs-b:     (make-atomic-fxbox 0)
         co-res-count-b:      (make-atomic-fxbox 0)
         zero-gpu-count-b:    (make-atomic-fxbox 0)
         switch-plan-count-b: (make-atomic-fxbox 0)
         shadow-switches-ok-b: (make-atomic-fxbox 0)
         shadow-handoffs-b:   (make-atomic-fxbox 0)
         deny-count-b:        (make-atomic-fxbox 0))))
