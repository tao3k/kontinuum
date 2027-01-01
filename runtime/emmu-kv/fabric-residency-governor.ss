;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
;;; Feature: FabricResidencyGovernor (`REQ-DELC-55`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy residency governor
;;; unifying six serving fabric planes under a C4-linearized 5-mode hierarchy:
;;;   `zero-gpu-metadata-bypass > reclaim-and-shed-only >
;;;    fail-closed-breaker-deny > pressure-contracted-fabric >
;;;    adaptive-full-fabric`
;;;
;;; Closes 7 zero-legacy concurrency & static-cliff shackles:
;;;   - Rollback engine pressure-blind radix-TTL HBM session/spine pins,
;;;             stale `r.ckpt-cut-policy` recording after `'keep -> 'replay`
;;;             demotion, and unguarded rollback prefix replay under breaker OPEN.
;;;   - Subblock prompt prefix cache static `120000 ms` TTL, unguarded
;;;             `emmu-seq-fork` pinning under breaker OPEN / high pressure, and
;;;             bare mutable `%sb-saved-sink` data race.
;;;   - MoE strata cache hardcoded decode `pressure = 0` masking live
;;;             breaker state + blind speculative/async lookahead prefetch under
;;;             high pressure / breaker OPEN while keeping shed/evict open.
;;;   - Compute-plane `worker-executor.ss` & `batch-prep.ss` pressure-blind
;;;             8x fan-out fanout storms, unguarded IO prefetch submissions, and
;;;             non-unwind-safe off-heap C `emmu-bitset-create` allocation leaks.
;;;   - Structural cone oracle static `cap = 64` bank growth and
;;;             pressure-blind tokenization under breaker OPEN while keeping
;;;             zero-GPU cached cone hits 100% breaker-immune.
;;;   - Engine actor unbounded `actor-fanout-branches!` nursery storms
;;;             and unguarded `live-generate` / `portable-checkpoint` GPU dispatch
;;;             under breaker OPEN while keeping `'descriptor-hash` breaker-immune.
;;;   - Single-authority `:clan/poo` + tracked CLOS-MOP + SRFI-230
;;;             FabricResidencyGovernor (`RAW_MUTEX_RESIDENCY=0`,
;;;             `RUNTIME_IMPORTS_SERVER=0`, ZERO new C/FFI).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call object-revision)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/lease/slice-residency-governor
                 slice-residency-state)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
                 actor-exec-register-residency-policy!))

(export
  +frg-subblock-ttl-normal-ms+
  +frg-subblock-ttl-warn-ms+
  +frg-subblock-ttl-hard-ms+
  +frg-cone-min-cap+
  +frg-actor-max-fanout-normal+
  +frg-actor-max-fanout-warn+
  FabricResidencyBase.
  FabricResidencyPolicy.
  DefaultFabricResidencyPolicy.
  classify-fabric-residency-mode
  fabric-residency-mode-rank
  fabric-residency-state
  fabric-residency-gpu-dispatch-admissible?
  fabric-residency-current-gpu-dispatch-admissible?
  fabric-residency-effective-ttl-ms
  fabric-residency-pin-admissible?
  fabric-residency-subblock-cap
  fabric-residency-subblock-ttl-ms
  fabric-residency-subblock-store-admissible?
  fabric-residency-moe-effective-pressure
  fabric-residency-moe-lookahead-width
  fabric-residency-moe-prefetch-admissible?
  fabric-residency-effective-workers
  fabric-residency-io-submit-admissible?
  fabric-residency-effective-cone-cap
  fabric-residency-cone-insert-admissible?
  fabric-residency-effective-actor-fanout
  fabric-residency-pd-dispatch-admissible?
  fabric-residency-select-mode
  fabric-residency-select-mode$clos-generic
  fabric-residency-select-mode/fast
  fabric-residency-policy-capabilities
  fabric-residency-policy-capabilities$clos-generic
  fabric-residency-policy-admissible?
  fabric-residency-policy-admissible?$clos-generic
  fabric-residency-policy-admissible?/fast
  FabricResidencyGovernorProto.
  make-fabric-residency-governor
  default-fabric-residency-governor
  fabric-residency-governor-record-rollback-pin-suppression!
  fabric-residency-governor-record-rollback-replay-denial!
  fabric-residency-governor-record-subblock-suppression!
  fabric-residency-governor-record-moe-prefetch-suppression!
  fabric-residency-governor-record-worker-throttle!
  fabric-residency-governor-record-cone-suppression!
  fabric-residency-governor-record-actor-serialization!
  fabric-residency-governor-record-actor-breaker-denial!
  fabric-residency-governor-record-zero-gpu-bypass!
  fabric-residency-governor-telemetry
  fabric-residency-governor-reset!)

(def +frg-subblock-ttl-normal-ms+ 120000)
(def +frg-subblock-ttl-warn-ms+    30000)
(def +frg-subblock-ttl-hard-ms+     5000)
(def +frg-cone-min-cap+                4)
(def +frg-actor-max-fanout-normal+    16)
(def +frg-actor-max-fanout-warn+       4)

(def (%clamp-lvl (lvl : :fixnum)) => :fixnum
  (cond ((fx<= lvl 0) 0)
        ((fx>= lvl 3) 3)
        (else lvl)))

;; Single-authority live residency state adapter:
;; `(slice-residency-state)` returns `(values admit-gpu? pressure-level mem-admit?)`;
;; normalize here to `(values admit-gpu? mem-admit? pressure-level)`.
(def (fabric-residency-state)
  (let-values (((adm? plvl madm?) (slice-residency-state)))
    (values (if adm? #t #f) (if madm? #t #f) (%clamp-lvl plvl))))

;; Pure integer mode classification (matches Lean 4 `classifyFabricMode` 1:1).
;; Precedence:
;;   zero-gpu-metadata-bypass (0) > reclaim-and-shed-only (1) >
;;   fail-closed-breaker-deny (2) > pressure-contracted-fabric (3) >
;;   adaptive-full-fabric (4).
(def (classify-fabric-residency-mode (zero-gpu? : :boolean)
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
      ((fx>= cl 1) 'pressure-contracted-fabric)
      (else 'adaptive-full-fabric))))

(def (fabric-residency-mode-rank (mode : :symbol)) => :fixnum
  (cond
    ((eq? mode 'zero-gpu-metadata-bypass)  5)
    ((eq? mode 'reclaim-and-shed-only)     4)
    ((eq? mode 'fail-closed-breaker-deny)  3)
    ((eq? mode 'pressure-contracted-fabric) 2)
    ((eq? mode 'adaptive-full-fabric)      1)
    (else 0)))

;; Fail-closed GPU/allocation dispatch gate.
(def (fabric-residency-gpu-dispatch-admissible? (admit-gpu? : :boolean)
                                                (mem-admit? : :boolean)
                                                (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl lvl) 3)))

(def (fabric-residency-current-gpu-dispatch-admissible?) => :boolean
  (let-values (((adm? madm? plvl) (fabric-residency-state)))
    (fabric-residency-gpu-dispatch-admissible? adm? madm? plvl)))

;; Antitone radix/session TTL contraction (`ttl -> ttl/3 -> 0` on `lvl >= 2` or OPEN).
(def (fabric-residency-effective-ttl-ms (req-ttl-ms : :fixnum)
                                        (admit-gpu? : :boolean)
                                        (mem-admit? : :boolean)
                                        (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((or (fx<= req-ttl-ms 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 0)
      ((fx= cl 1) (fxmax 1000 (fxquotient req-ttl-ms 3)))
      (else req-ttl-ms))))

;; HBM pin admission (radix session fork + global spine pin).
(def (fabric-residency-pin-admissible? (admit-gpu? : :boolean)
                                       (mem-admit? : :boolean)
                                       (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx<= (%clamp-lvl lvl) 1)))

;; Antitone subblock prompt-prefix cache capacity & TTL.
(def (fabric-residency-subblock-cap (base-cap : :fixnum)
                                    (admit-gpu? : :boolean)
                                    (mem-admit? : :boolean)
                                    (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((or (fx<= base-cap 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 0)
      ((fx= cl 1) (fxmin base-cap 1))
      (else base-cap))))

(def (fabric-residency-subblock-ttl-ms (admit-gpu? : :boolean)
                                       (mem-admit? : :boolean)
                                       (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3)) 0)
      ((fx= cl 2) +frg-subblock-ttl-hard-ms+)
      ((fx= cl 1) +frg-subblock-ttl-warn-ms+)
      (else +frg-subblock-ttl-normal-ms+))))

(def (fabric-residency-subblock-store-admissible? (admit-gpu? : :boolean)
                                                  (mem-admit? : :boolean)
                                                  (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx<= (%clamp-lvl lvl) 1)))

;; Live MoE effective pressure (never masks breaker OPEN behind decode=0!)
;; + antitone lookahead width + prefetch suppression while reclaim/shed stays open.
(def (fabric-residency-moe-effective-pressure (phase : :symbol)
                                              (admit-gpu? : :boolean)
                                              (mem-admit? : :boolean)
                                              (lvl : :fixnum)) => :fixnum
  (let ((base-p (if (eq? phase 'decode) 0 1))
        (live-p (if (and admit-gpu? mem-admit?) (%clamp-lvl lvl) 3)))
    (fxmax base-p live-p)))

(def (fabric-residency-moe-lookahead-width (req-k : :fixnum)
                                           (admit-gpu? : :boolean)
                                           (mem-admit? : :boolean)
                                           (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((or (fx<= req-k 0) (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 0)
      ((fx= cl 1) (fxmax 1 (fxquotient req-k 2)))
      (else req-k))))

(def (fabric-residency-moe-prefetch-admissible? (admit-gpu? : :boolean)
                                                (mem-admit? : :boolean)
                                                (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx<= (%clamp-lvl lvl) 1)))

;; Compute-plane antitone fan-out worker fanout (`req -> req/2 -> 1` inline serial
;; on `lvl >= 2` or breaker OPEN — eliminates 8x concurrent scratch allocation bursts)
;; + IO prefetch tag suppression (while keeping reclaim/evict/offload tags ALWAYS open!).
(def (fabric-residency-effective-workers (req-w : :fixnum)
                                         (admit-gpu? : :boolean)
                                         (mem-admit? : :boolean)
                                         (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl))
        (rw (fxmax 1 req-w)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmax 1 (fxquotient rw 2)))
      (else rw))))

(def (%io-prefetch-tag? (tag : :symbol)) => :boolean
  (and (memq tag '(prefetch hydrate warm preload spec-prefetch kv-prefetch)) #t))

(def (fabric-residency-io-submit-admissible? (tag : :symbol)
                                             (admit-gpu? : :boolean)
                                             (mem-admit? : :boolean)
                                             (lvl : :fixnum)) => :boolean
  (if (%io-prefetch-tag? tag)
    (and admit-gpu? mem-admit? (fx<= (%clamp-lvl lvl) 1))
    ;; Non-prefetch tags (offload, evict, shed, persist, cleanup) stay ALWAYS open!
    #t))

;; Structural cone bank antitone capacity (`cap -> cap/2 -> cap/4 -> min-cap`)
;; & miss-insert gate (read-only cached hits stay 100% breaker-immune!).
(def (fabric-residency-effective-cone-cap (base-cap : :fixnum)
                                          (admit-gpu? : :boolean)
                                          (mem-admit? : :boolean)
                                          (lvl : :fixnum)) => :fixnum
  (let* ((cl   (%clamp-lvl lvl))
         (bcap (fxmax +frg-cone-min-cap+ base-cap)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 3))
       +frg-cone-min-cap+)
      ((fx= cl 2) (fxmax +frg-cone-min-cap+ (fxquotient bcap 4)))
      ((fx= cl 1) (fxmax +frg-cone-min-cap+ (fxquotient bcap 2)))
      (else bcap))))

(def (fabric-residency-cone-insert-admissible? (admit-gpu? : :boolean)
                                               (mem-admit? : :boolean)
                                               (lvl : :fixnum)) => :boolean
  (and admit-gpu? mem-admit? (fx<= (%clamp-lvl lvl) 2)))

;; Engine-actor antitone nursery branch fanout (`<= 16 -> <= 4 -> 1` serial
;; on `lvl >= 2` or breaker OPEN) + P/D descriptor dispatch gate keeping
;; `'descriptor-hash` 100% breaker-immune!
(def (fabric-residency-effective-actor-fanout (n-items : :fixnum)
                                              (admit-gpu? : :boolean)
                                              (mem-admit? : :boolean)
                                              (lvl : :fixnum)) => :fixnum
  (let ((cl (%clamp-lvl lvl)))
    (cond
      ((fx<= n-items 0) 0)
      ((or (not admit-gpu?) (not mem-admit?) (fx>= cl 2)) 1)
      ((fx= cl 1) (fxmin n-items +frg-actor-max-fanout-warn+))
      (else (fxmin n-items +frg-actor-max-fanout-normal+)))))

(def (fabric-residency-pd-dispatch-admissible? (exec-mode : :symbol)
                                               (admit-gpu? : :boolean)
                                               (mem-admit? : :boolean)
                                               (lvl : :fixnum)) => :boolean
  (if (eq? exec-mode 'descriptor-hash)
    ;; Zero-GPU metadata path is 100% breaker-immune!
    #t
    (fabric-residency-gpu-dispatch-admissible? admit-gpu? mem-admit? lvl)))

;;; ============================================================================
;;; Tracked CLOS-MOP & `:clan/poo` C4-Linearized Policy Hierarchy
;;; ============================================================================

(.def (FabricResidencyBase. self [])
  feature-name:        'fabric-residency-governance
  implementation-name: 'fabric-residency-base
  precedence-order:    '(zero-gpu-metadata-bypass
                         reclaim-and-shed-only
                         fail-closed-breaker-deny
                         pressure-contracted-fabric
                         adaptive-full-fabric))

(.def (FabricResidencyPolicy. self [FabricResidencyBase.])
  implementation-name: 'fabric-residency-policy
  zero-gpu-immune?:    #t
  reclaim-always-open?: #t
  fail-closed?:        #t)

(.def (DefaultFabricResidencyPolicy. self [FabricResidencyPolicy.])
  implementation-name: 'default-fabric-residency-policy
  subblock-ttl-normal: +frg-subblock-ttl-normal-ms+
  subblock-ttl-warn:   +frg-subblock-ttl-warn-ms+
  subblock-ttl-hard:   +frg-subblock-ttl-hard-ms+
  cone-min-cap:        +frg-cone-min-cap+
  actor-max-normal:    +frg-actor-max-fanout-normal+
  actor-max-warn:      +frg-actor-max-fanout-warn+)

(.defgeneric fabric-residency-select-mode (policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl))
(.defgeneric fabric-residency-policy-capabilities (policy))
(.defgeneric fabric-residency-policy-admissible? (policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (fabric-residency-select-mode
                     (p (prototype FabricResidencyBase.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (classify-fabric-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (fabric-residency-select-mode
                     (p (prototype DefaultFabricResidencyPolicy.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (classify-fabric-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl))

(defmethod/tracked (fabric-residency-policy-capabilities
                     (p (prototype FabricResidencyBase.)))
  '(zero-gpu-metadata-bypass
    reclaim-and-shed-only
    fail-closed-breaker-deny))

(defmethod/tracked (fabric-residency-policy-capabilities
                     (p (prototype DefaultFabricResidencyPolicy.)))
  '(zero-gpu-metadata-bypass
    reclaim-and-shed-only
    fail-closed-breaker-deny
    antitone-radix-subblock-ttl
    live-moe-pressure-and-prefetch-gate
    antitone-fanout-worker-and-actor-fanout
    bounded-cone-bank-and-pd-firewall))

(defmethod/tracked (fabric-residency-policy-admissible?
                     (p (prototype FabricResidencyBase.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (or zero-gpu? reclaim?
      (fabric-residency-gpu-dispatch-admissible? admit-gpu? mem-admit? lvl)))

(defmethod/tracked (fabric-residency-policy-admissible?
                     (p (prototype DefaultFabricResidencyPolicy.))
                     zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
  (or zero-gpu? reclaim?
      (fabric-residency-gpu-dispatch-admissible? admit-gpu? mem-admit? lvl)))

;; O(1) `(object-revision gf)` fast-path dispatchers (< 20 ns, 0 B/op;
;; `DualChannelClosCoherenceAndDflashTicketLaw.lean`).
(def %frg-select-mode-base-rev (:- (object-revision fabric-residency-select-mode$clos-generic) :fixnum))
(def %frg-admissible-base-rev  (:- (object-revision fabric-residency-policy-admissible?$clos-generic) :fixnum))

(def (fabric-residency-select-mode/fast policy (zero-gpu? : :boolean) (reclaim? : :boolean)
                                        (admit-gpu? : :boolean) (mem-admit? : :boolean)
                                        (lvl : :fixnum)) => :symbol
  (if (and (or (eq? policy DefaultFabricResidencyPolicy.) (eq? policy FabricResidencyBase.))
           (##fx= (object-revision fabric-residency-select-mode$clos-generic) %frg-select-mode-base-rev))
    (classify-fabric-residency-mode zero-gpu? reclaim? admit-gpu? mem-admit? lvl)
    (:- (fabric-residency-select-mode policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl) :symbol)))

(def (fabric-residency-policy-admissible?/fast policy (zero-gpu? : :boolean) (reclaim? : :boolean)
                                               (admit-gpu? : :boolean) (mem-admit? : :boolean)
                                               (lvl : :fixnum)) => :boolean
  (if (and (or (eq? policy DefaultFabricResidencyPolicy.) (eq? policy FabricResidencyBase.))
           (##fx= (object-revision fabric-residency-policy-admissible?$clos-generic) %frg-admissible-base-rev))
    (or zero-gpu? reclaim?
        (fabric-residency-gpu-dispatch-admissible? admit-gpu? mem-admit? lvl))
    (and (fabric-residency-policy-admissible? policy zero-gpu? reclaim? admit-gpu? mem-admit? lvl) #t)))

;;; ============================================================================
;;; Lock-Free SRFI-230 `:clan/poo` Governor Prototype & Telemetry (`RAW_MUTEX=0`)
;;; ============================================================================

(.def (FabricResidencyGovernorProto. self [])
  feature-name:        'fabric-residency-governor
  implementation-name: 'direct-fabric-residency-governor
  policy:              DefaultFabricResidencyPolicy.
  rb-pin-suppressions-b:   #f
  rb-replay-denials-b:     #f
  sb-suppressions-b:       #f
  moe-prefetch-suppr-b:    #f
  worker-throttles-b:      #f
  cone-suppressions-b:     #f
  actor-serializations-b:  #f
  actor-breaker-denials-b: #f
  zero-gpu-bypasses-b:     #f)

;; NOTE: Parameter named `pol` (never `policy`) to avoid `:clan/poo` CyclicSlot!
(def (make-fabric-residency-governor (pol DefaultFabricResidencyPolicy.))
  (.o (:: @ FabricResidencyGovernorProto.)
      policy:                  pol
      rb-pin-suppressions-b:   (make-atomic-fxbox 0)
      rb-replay-denials-b:     (make-atomic-fxbox 0)
      sb-suppressions-b:       (make-atomic-fxbox 0)
      moe-prefetch-suppr-b:    (make-atomic-fxbox 0)
      worker-throttles-b:      (make-atomic-fxbox 0)
      cone-suppressions-b:     (make-atomic-fxbox 0)
      actor-serializations-b:  (make-atomic-fxbox 0)
      actor-breaker-denials-b: (make-atomic-fxbox 0)
      zero-gpu-bypasses-b:     (make-atomic-fxbox 0)))

(def default-fabric-residency-governor (make-fabric-residency-governor))

(def (%bump-box! b) => :void
  (when (atomic-fxbox? b)
    (atomic-fxbox-fetch-add! b 1 (memory-order relaxed)))
  (void))

(def (%read-box b) => :fixnum
  (if (atomic-fxbox? b)
    (atomic-fxbox-ref b (memory-order acquire))
    0))

(def (%zero-box! b) => :void
  (when (atomic-fxbox? b)
    (atomic-fxbox-set! b 0 (memory-order release)))
  (void))

(def (fabric-residency-governor-record-rollback-pin-suppression!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov rb-pin-suppressions-b)))

(def (fabric-residency-governor-record-rollback-replay-denial!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov rb-replay-denials-b)))

(def (fabric-residency-governor-record-subblock-suppression!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov sb-suppressions-b)))

(def (fabric-residency-governor-record-moe-prefetch-suppression!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov moe-prefetch-suppr-b)))

(def (fabric-residency-governor-record-worker-throttle!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov worker-throttles-b)))

(def (fabric-residency-governor-record-cone-suppression!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov cone-suppressions-b)))

(def (fabric-residency-governor-record-actor-serialization!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov actor-serializations-b)))

(def (fabric-residency-governor-record-actor-breaker-denial!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov actor-breaker-denials-b)))

(def (fabric-residency-governor-record-zero-gpu-bypass!
       (gov default-fabric-residency-governor)) => :void
  (%bump-box! (.@ gov zero-gpu-bypasses-b)))

(def (fabric-residency-governor-telemetry (gov default-fabric-residency-governor))
  (let-values (((adm? madm? plvl) (fabric-residency-state)))
    (let* ((pol  (.@ gov policy))
           (mode (fabric-residency-select-mode/fast pol #f #f adm? madm? plvl)))
      (hash ("policy"                     (symbol->string (.@ pol implementation-name)))
            ("live_mode"                  (symbol->string mode))
            ("live_mode_rank"             (fabric-residency-mode-rank mode))
            ("admit_gpu"                  adm?)
            ("mem_admit"                  madm?)
            ("pressure_level"             plvl)
            ("rollback_pin_suppressions"  (%read-box (.@ gov rb-pin-suppressions-b)))
            ("rollback_replay_denials"    (%read-box (.@ gov rb-replay-denials-b)))
            ("subblock_suppressions"      (%read-box (.@ gov sb-suppressions-b)))
            ("moe_prefetch_suppressions"  (%read-box (.@ gov moe-prefetch-suppr-b)))
            ("worker_throttles"           (%read-box (.@ gov worker-throttles-b)))
            ("cone_suppressions"          (%read-box (.@ gov cone-suppressions-b)))
            ("actor_serializations"       (%read-box (.@ gov actor-serializations-b)))
            ("actor_breaker_denials"      (%read-box (.@ gov actor-breaker-denials-b)))
            ("zero_gpu_bypasses"          (%read-box (.@ gov zero-gpu-bypasses-b)))))))

(def (fabric-residency-governor-reset! (gov default-fabric-residency-governor)) => :void
  (%zero-box! (.@ gov rb-pin-suppressions-b))
  (%zero-box! (.@ gov rb-replay-denials-b))
  (%zero-box! (.@ gov sb-suppressions-b))
  (%zero-box! (.@ gov moe-prefetch-suppr-b))
  (%zero-box! (.@ gov worker-throttles-b))
  (%zero-box! (.@ gov cone-suppressions-b))
  (%zero-box! (.@ gov actor-serializations-b))
  (%zero-box! (.@ gov actor-breaker-denials-b))
  (%zero-box! (.@ gov zero-gpu-bypasses-b))
  (void))

;; Register residency admission/throttling policy into lower `runtime/concurrency`
;; actor executor so `runtime/concurrency` stays strictly below `runtime/residency`.
(actor-exec-register-residency-policy!
  fabric-residency-state
  fabric-residency-effective-workers
  fabric-residency-io-submit-admissible?
  fabric-residency-governor-record-worker-throttle!)
