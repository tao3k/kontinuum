;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/mesh-residency-governor
;;; Feature: MeshResidencyGovernor (`REQ-DELC-56`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy residency governor
;;; unifying six actor-mesh, speculative-memo, single-flight, off-heap session,
;;; triple-overlap, and lineage-pool planes under a C4-linearized 5-mode lattice:
;;;   `zero-gpu-metadata-bypass > reclaim-and-shed-only >
;;;    fail-closed-breaker-deny > pressure-contracted-mesh >
;;;    adaptive-full-mesh`
;;;
;;; Closes 7 zero-legacy concurrency & static-cliff shackles:
;;;   - `branch-steal-mesh.ss` bare non-atomic `race-epoch` data race,
;;;             static 5000ms steal lease under pressure, and breaker-blind
;;;             thief pulls while keeping cancel/reclaim 100% breaker-immune.
;;;   - `triple-overlap-scheduler.ss` static `p-workers` inflation and
;;;             breaker-blind 3-engine GPU wave dispatch under pressure/OPEN
;;;             while keeping close/free 100% breaker-immune.
;;;   - `spec-memo-tree.ss` static `W<=63` draft graft amplification
;;;             under pressure/OPEN while keeping zero-GPU read-only responder
;;;             serving and 0-ULP verification 100% breaker-immune.
;;;   - `single-flight-forest.ss` breaker-blind new GPU leader election,
;;;             unbounded remote `a.memo` hash growth, and static `max-memo`
;;;             cap while keeping lock-free memo hits & zone retraction 100%
;;;             breaker-immune.
;;;   - `offheap-session.ss` mid-loop off-heap slab leak on
;;;             `shm-ring-copy-from-addr-seal!` failure, pressure-blind multi-lane
;;;             negotiation, and breaker-blind session/slab admission while
;;;             keeping flush/close/stop 100% breaker-immune.
;;;   - `lineage-pool.ss` pressure-blind `W=63/B=4` option expansion and
;;;             trajectory ledger growth under high pressure/OPEN while keeping
;;;             cleanup/clear/metrics 100% breaker-immune.
;;;   - Single-authority `:clan/poo` + tracked CLOS-MOP + SRFI-230
;;;             MeshResidencyGovernor (`RAW_MUTEX_RESIDENCY=0`,
;;;             `RUNTIME_IMPORTS_SERVER=0`, ZERO new C/FFI).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call object-revision)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/lease/slice-residency-governor
                 slice-residency-state))

(export
  +mrg-draft-warn-cap+
  +mrg-draft-hard-cap+
  +mrg-branch-lease-open-cap-ms+
  +mrg-sf-remote-memo-default-cap+
  MeshResidencyBase.
  MeshResidencyPolicy.
  DefaultMeshResidencyPolicy.
  classify-mesh-residency-mode
  mesh-residency-mode-rank
  mesh-residency-state
  mesh-residency-dispatch-admissible?
  mesh-residency-branch-lease-ms
  mesh-residency-branch-steal-admissible?
  mesh-residency-triple-overlap-admissible?
  mesh-residency-effective-p-workers
  mesh-residency-effective-draft-w
  mesh-residency-sf-leader-admissible?
  mesh-residency-effective-memo-cap
  mesh-residency-offheap-admissible?
  mesh-residency-effective-offheap-lanes
  mesh-residency-lineage-publish-admissible?
  mesh-residency-effective-lineage-spec-w
  mesh-residency-effective-lineage-spec-branches
  mesh-residency-select-mode
  mesh-residency-select-mode$clos-generic
  mesh-residency-select-mode/fast
  mesh-residency-policy-capabilities
  mesh-residency-policy-capabilities$clos-generic
  mesh-residency-policy-admissible?
  mesh-residency-policy-admissible?$clos-generic
  mesh-residency-policy-admissible?/fast
  MeshResidencyGovernorProto.
  make-mesh-residency-governor
  default-mesh-residency-governor
  mesh-residency-governor-record-branch-steal-suppression!
  mesh-residency-governor-record-triple-overlap-suppression!
  mesh-residency-governor-record-spec-memo-suppression!
  mesh-residency-governor-record-sf-breaker-denial!
  mesh-residency-governor-record-offheap-suppression!
  mesh-residency-governor-record-lineage-suppression!
  mesh-residency-governor-record-zero-gpu-bypass!
  mesh-residency-governor-telemetry
  mesh-residency-governor-reset!)

(def +mrg-draft-warn-cap+             16)
(def +mrg-draft-hard-cap+              4)
(def +mrg-branch-lease-open-cap-ms+  250)
(def +mrg-sf-remote-memo-default-cap+ 2048)

(def (%clamp-lvl (lvl : :fixnum)) => :fixnum
  (cond ((fx<= lvl 0) 0)
        ((fx>= lvl 3) 3)
        (else lvl)))

;; Single-authority live residency adapter:
;; `(slice-residency-state)` yields `(values admit-gpu? pressure-level mem-admit?)`;
;; normalized to `(values admit-gpu? mem-admit? pressure-level)`.
(def (mesh-residency-state)
  (let-values (((adm? plvl madm?) (slice-residency-state)))
    (values (if adm? #t #f) (if madm? #t #f) (%clamp-lvl plvl))))

;; Pure integer mode classification (matches Lean 4 `classifyMeshMode` 1:1).
;; Precedence:
;;   zero-gpu-metadata-bypass (5) > reclaim-and-shed-only (4) >
;;   fail-closed-breaker-deny (3) > pressure-contracted-mesh (2) >
;;   adaptive-full-mesh (1).
(def (classify-mesh-residency-mode (zero-gpu? : :boolean)
                                   (reclaim? : :boolean)
                                   (admit-gpu? : :boolean)
                                   (mem-admit? : :boolean)
                                   (lvl : :fixnum)) => :symbol
  (let ((cl (%clamp-lvl lvl)))
    (cond
      (zero-gpu? 'zero-gpu-metadata-bypass)
      (reclaim? 'reclaim-and-shed-only)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3))
       'fail-closed-breaker-deny)
      ((fx>= cl 1) 'pressure-contracted-mesh)
      (else 'adaptive-full-mesh))))

(def (mesh-residency-mode-rank (mode : :symbol)) => :fixnum
  (cond
    ((eq? mode 'zero-gpu-metadata-bypass) 5)
    ((eq? mode 'reclaim-and-shed-only)    4)
    ((eq? mode 'fail-closed-breaker-deny) 3)
    ((eq? mode 'pressure-contracted-mesh) 2)
    ((eq? mode 'adaptive-full-mesh)       1)
    (else 0)))

;; Core fail-closed dispatch predicate.
(def (mesh-residency-dispatch-admissible? (admit-gpu? : :boolean)
                                          (mem-admit? : :boolean)
                                          (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 3)))

;; Antitone branch-steal lease contraction (`lms -> lms/2 -> lms/4 -> min(lms, 250)`).
(def (mesh-residency-branch-lease-ms (base-ms : :fixnum)
                                     (admit-gpu? : :boolean)
                                     (mem-admit? : :boolean)
                                     (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((fx<= base-ms 0) 0)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3))
       (fxmin (fxmax 1 (fxmin base-ms (fxquotient base-ms 4))) +mrg-branch-lease-open-cap-ms+))
      ((fx= cl 2) (fxmax 1 (fxmin base-ms (fxquotient base-ms 4))))
      ((fx= cl 1) (fxmax 1 (fxquotient base-ms 2)))
      (else base-ms))))

;; Thief-side inbound branch-steal admission (fail-closed under breaker OPEN;
;; cancel/reclaim bypasses this predicate).
(def (mesh-residency-branch-steal-admissible? (admit-gpu? : :boolean)
                                              (mem-admit? : :boolean)
                                              (lvl : :fixnum)) => :boolean
  (mesh-residency-dispatch-admissible? admit-gpu? mem-admit? lvl))

;; Triple-overlap 3-engine GPU wave admission (fail-closed under breaker OPEN).
(def (mesh-residency-triple-overlap-admissible? (admit-gpu? : :boolean)
                                                (mem-admit? : :boolean)
                                                (lvl : :fixnum)) => :boolean
  (mesh-residency-dispatch-admissible? admit-gpu? mem-admit? lvl))

;; Antitone P-core worker contraction (`pw -> max(1, pw/2) -> 1`).
(def (mesh-residency-effective-p-workers (req-pw : :fixnum)
                                         (admit-gpu? : :boolean)
                                         (mem-admit? : :boolean)
                                         (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (pw (fxmax 1 req-pw)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmax 1 (fxquotient pw 2)))
      (else pw))))

;; Antitone speculative memo draft window contraction (`req-w -> 16 -> 4 -> 0`).
(def (mesh-residency-effective-draft-w (req-w : :fixnum)
                                       (admit-gpu? : :boolean)
                                       (mem-admit? : :boolean)
                                       (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (w  (fxmax 0 (fxmin 63 req-w))))
    (cond
      ((fx<= w 0) 0)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmin w +mrg-draft-hard-cap+))
      ((fx= cl 1) (fxmin w +mrg-draft-warn-cap+))
      (else w))))

;; Single-flight new GPU leader launch admission (fail-closed under breaker OPEN;
;; lock-free memo hits & zone retraction stay 100% breaker-immune).
(def (mesh-residency-sf-leader-admissible? (admit-gpu? : :boolean)
                                           (mem-admit? : :boolean)
                                           (lvl : :fixnum)) => :boolean
  (mesh-residency-dispatch-admissible? admit-gpu? mem-admit? lvl))

;; Antitone single-flight memo table cap (`cap -> cap/2 -> cap/4 -> 0`).
(def (mesh-residency-effective-memo-cap (base-cap : :fixnum)
                                        (admit-gpu? : :boolean)
                                        (mem-admit? : :boolean)
                                        (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((fx<= base-cap 0) 0)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) (fxmax 1 (fxquotient base-cap 4)))
      ((fx= cl 1) (fxmax 1 (fxquotient base-cap 2)))
      (else base-cap))))

;; Off-heap session negotiation & slab stream admission (fail-closed under OPEN;
;; flush/close/stop/recycle stay 100% breaker-immune).
(def (mesh-residency-offheap-admissible? (admit-gpu? : :boolean)
                                         (mem-admit? : :boolean)
                                         (lvl : :fixnum)) => :boolean
  (mesh-residency-dispatch-admissible? admit-gpu? mem-admit? lvl))

;; Antitone off-heap data lane count (`nl -> max(1, nl/2) -> 1`, 0 if OPEN).
(def (mesh-residency-effective-offheap-lanes (want-lanes : :fixnum)
                                             (max-lanes : :fixnum)
                                             (admit-gpu? : :boolean)
                                             (mem-admit? : :boolean)
                                             (lvl : :fixnum)) => :fixnum
  (let* ((cl (%clamp-lvl lvl))
         (nl (fxmax 1 (fxmin want-lanes (fxmax 1 max-lanes)))))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) 1)
      ((fx= cl 1) (fxmax 1 (fxquotient nl 2)))
      (else nl))))

;; Lineage pool new trajectory/chunk/slice/seam write admission:
;; suppressed under `lvl >= 2` or breaker OPEN (cleanup/clear/metrics stay 100% open).
(def (mesh-residency-lineage-publish-admissible? (admit-gpu? : :boolean)
                                                 (mem-admit? : :boolean)
                                                 (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 2)))

;; Antitone lineage speculative width contraction (handles sentinel `-1`/`-2` auto modes).
(def (mesh-residency-effective-lineage-spec-w (raw-w : :fixnum)
                                              (admit-gpu? : :boolean)
                                              (mem-admit? : :boolean)
                                              (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ;; Negative sentinels (`-1` auto, `-2` ridge_cap): clamp to hard cap under lvl=2, keep under lvl<=1.
      ((fx< raw-w 0)
       (if (fx= cl 2) +mrg-draft-hard-cap+ raw-w))
      (else
       (mesh-residency-effective-draft-w raw-w admit-gpu? mem-admit? cl)))))

;; Antitone lineage speculative branches contraction (`b -> min(b, 2) -> 1`).
(def (mesh-residency-effective-lineage-spec-branches (raw-b : :fixnum)
                                                     (admit-gpu? : :boolean)
                                                     (mem-admit? : :boolean)
                                                     (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (b  (fxmax 1 (fxmin 4 raw-b))))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmin b 2))
      (else b))))

;; ============================================================================
;; `:clan/poo` + Tracked CLOS-MOP C4-Linearized Policy Hierarchy
;; ============================================================================

(.def (MeshResidencyBase. self [])
  policy-name: "mesh-residency-base"
  strict-fail-closed?: #t
  zero-gpu-bypass?: #t
  reclaim-always-open?: #t)

(.def (MeshResidencyPolicy. self [MeshResidencyBase.])
  policy-name: "mesh-residency-policy"
  branch-lease-open-cap-ms: +mrg-branch-lease-open-cap-ms+
  draft-warn-cap: +mrg-draft-warn-cap+
  draft-hard-cap: +mrg-draft-hard-cap+
  sf-remote-memo-cap: +mrg-sf-remote-memo-default-cap+)

(.def (DefaultMeshResidencyPolicy. self [MeshResidencyPolicy.])
  policy-name: "default-mesh-residency-policy")

(.defgeneric mesh-residency-select-mode (policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl))
(.defgeneric mesh-residency-policy-capabilities (policy))
(.defgeneric mesh-residency-policy-admissible? (policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (mesh-residency-select-mode
                     (p (prototype MeshResidencyBase.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (mesh-residency-select-mode
                     (p (prototype DefaultMeshResidencyPolicy.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (mesh-residency-policy-capabilities
                     (p (prototype MeshResidencyBase.)))
  '(zero-gpu-metadata-bypass
    reclaim-and-shed-only
    fail-closed-breaker-deny
    pressure-contracted-mesh
    adaptive-full-mesh))

(defmethod/tracked (mesh-residency-policy-capabilities
                     (p (prototype DefaultMeshResidencyPolicy.)))
  '(branch-steal-epoch-and-lease-governor
    triple-overlap-worker-and-wave-governor
    spec-memo-antitone-draft-governor
    single-flight-leader-and-memo-governor
    offheap-session-lane-and-slab-governor
    lineage-pool-spec-and-publish-governor
    zero-gpu-metadata-bypass
    reclaim-and-shed-only))

(defmethod/tracked (mesh-residency-policy-admissible?
                     (p (prototype MeshResidencyBase.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (let ((m (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl)))
    (not (eq? m 'fail-closed-breaker-deny))))

(defmethod/tracked (mesh-residency-policy-admissible?
                     (p (prototype DefaultMeshResidencyPolicy.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (let ((m (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl)))
    (not (eq? m 'fail-closed-breaker-deny))))

;; O(1) `(object-revision gf)` fast-path dispatchers (< 20 ns, 0 B/op;
;; `DualChannelClosCoherenceAndDflashTicketLaw.lean`): instantly fall back to full
;; CLOS dispatch on custom policies or ANY dynamic `.defmethod` / `defmethod/tracked`.
(def %mrg-select-mode-base-rev (:- (object-revision mesh-residency-select-mode$clos-generic) :fixnum))
(def %mrg-admissible-base-rev  (:- (object-revision mesh-residency-policy-admissible?$clos-generic) :fixnum))

(def (mesh-residency-select-mode/fast policy (zero-gpu? : :boolean) (reclaim? : :boolean)
                                      (admit-gpu? : :boolean) (mem-admit? : :boolean)
                                      (lvl : :fixnum)) => :symbol
  (if (and (or (eq? policy DefaultMeshResidencyPolicy.) (eq? policy MeshResidencyBase.))
           (##fx= (object-revision mesh-residency-select-mode$clos-generic) %mrg-select-mode-base-rev))
    (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
    (:- (mesh-residency-select-mode policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl) :symbol)))

(def (mesh-residency-policy-admissible?/fast policy (zero-gpu? : :boolean) (reclaim? : :boolean)
                                             (admit-gpu? : :boolean) (mem-admit? : :boolean)
                                             (lvl : :fixnum)) => :boolean
  (if (and (or (eq? policy DefaultMeshResidencyPolicy.) (eq? policy MeshResidencyBase.))
           (##fx= (object-revision mesh-residency-policy-admissible?$clos-generic) %mrg-admissible-base-rev))
    (not (eq? (classify-mesh-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
              'fail-closed-breaker-deny))
    (and (mesh-residency-policy-admissible? policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl) #t)))

;; ============================================================================
;; Lock-Free SRFI-230 `:std/sync/atomic` Telemetry Prototype (`RAW_MUTEX=0`)
;; ============================================================================

(.def (MeshResidencyGovernorProto. self [])
  feature-name:        'mesh-residency-governor
  policy:              DefaultMeshResidencyPolicy.
  branch-steal-suppressions-b:   #f
  triple-overlap-suppressions-b: #f
  spec-memo-suppressions-b:      #f
  sf-breaker-denials-b:          #f
  offheap-suppressions-b:        #f
  lineage-suppressions-b:        #f
  zero-gpu-bypasses-b:           #f)

(def (make-mesh-residency-governor (pol DefaultMeshResidencyPolicy.))
  (let ((g (.o (:: @ MeshResidencyGovernorProto.)
               policy: pol
               branch-steal-suppressions-b:   (make-atomic-fxbox 0)
               triple-overlap-suppressions-b: (make-atomic-fxbox 0)
               spec-memo-suppressions-b:      (make-atomic-fxbox 0)
               sf-breaker-denials-b:          (make-atomic-fxbox 0)
               offheap-suppressions-b:        (make-atomic-fxbox 0)
               lineage-suppressions-b:        (make-atomic-fxbox 0)
               zero-gpu-bypasses-b:           (make-atomic-fxbox 0))))
    ;; Eagerly materialize POO slots at construction so concurrent multi-thread
    ;; telemetry updates never race on lazy slot caches.
    (.@ g feature-name)
    (.@ g policy)
    (.@ g branch-steal-suppressions-b)
    (.@ g triple-overlap-suppressions-b)
    (.@ g spec-memo-suppressions-b)
    (.@ g sf-breaker-denials-b)
    (.@ g offheap-suppressions-b)
    (.@ g lineage-suppressions-b)
    (.@ g zero-gpu-bypasses-b)
    g))

(def *default-mesh-residency-governor*
  (make-mesh-residency-governor DefaultMeshResidencyPolicy.))

(def (default-mesh-residency-governor)
  *default-mesh-residency-governor*)

(def (mesh-residency-governor-record-branch-steal-suppression!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g branch-steal-suppressions-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-triple-overlap-suppression!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g triple-overlap-suppressions-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-spec-memo-suppression!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g spec-memo-suppressions-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-sf-breaker-denial!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g sf-breaker-denials-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-offheap-suppression!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g offheap-suppressions-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-lineage-suppression!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g lineage-suppressions-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-record-zero-gpu-bypass!
       (g *default-mesh-residency-governor*)) => :fixnum
  (atomic-fxbox-fetch-add! (.@ g zero-gpu-bypasses-b) 1 (memory-order relaxed)))

(def (mesh-residency-governor-telemetry (g *default-mesh-residency-governor*)) => :list
  `((policy . ,(.@ (.@ g policy) policy-name))
    (branch-steal-suppressions   . ,(atomic-fxbox-ref (.@ g branch-steal-suppressions-b) (memory-order acquire)))
    (triple-overlap-suppressions . ,(atomic-fxbox-ref (.@ g triple-overlap-suppressions-b) (memory-order acquire)))
    (spec-memo-suppressions      . ,(atomic-fxbox-ref (.@ g spec-memo-suppressions-b) (memory-order acquire)))
    (sf-breaker-denials          . ,(atomic-fxbox-ref (.@ g sf-breaker-denials-b) (memory-order acquire)))
    (offheap-suppressions        . ,(atomic-fxbox-ref (.@ g offheap-suppressions-b) (memory-order acquire)))
    (lineage-suppressions        . ,(atomic-fxbox-ref (.@ g lineage-suppressions-b) (memory-order acquire)))
    (zero-gpu-bypasses           . ,(atomic-fxbox-ref (.@ g zero-gpu-bypasses-b) (memory-order acquire)))))

(def (mesh-residency-governor-reset! (g *default-mesh-residency-governor*)) => :void
  (atomic-fxbox-set! (.@ g branch-steal-suppressions-b)   0 (memory-order release))
  (atomic-fxbox-set! (.@ g triple-overlap-suppressions-b) 0 (memory-order release))
  (atomic-fxbox-set! (.@ g spec-memo-suppressions-b)      0 (memory-order release))
  (atomic-fxbox-set! (.@ g sf-breaker-denials-b)          0 (memory-order release))
  (atomic-fxbox-set! (.@ g offheap-suppressions-b)        0 (memory-order release))
  (atomic-fxbox-set! (.@ g lineage-suppressions-b)        0 (memory-order release))
  (atomic-fxbox-set! (.@ g zero-gpu-bypasses-b)           0 (memory-order release))
  (void))
