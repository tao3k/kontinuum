;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Open Composable Residency Mesh & Plane-2 <-> Plane-3 Boundary
;;; Contract (`runtime/residency/composable-residency-mesh.ss`, REQ-EMMU-25).
;;;
;;; Strict Hexagonal Plane Separation:
;;;   - Plane 2 (THIS MODULE — pure Gerbil-POO `:clan/poo/object`, ZERO direct
;;;     `csrc/ffi-*` imports!):
;;;       Owns open-world `N >= 1` composable residency strata (`StratumSpecProto.`,
;;;       `ComposedStrataMesh.`), dynamic hot/cold classification policy,
;;;       bidirectional Plane-2 <-> Plane-3 boundary contract validation
;;;       (`ResidencyBoundaryContract.`), and composable orchestration stages.
;;;   - Plane 3 (C11 / ARM64 NEON / Metal in `csrc/`):
;;;       Injected exclusively through `ActuatorPortProto.` (inversion of
;;;       control), guaranteeing zero Plane-3 -> Scheme callbacks, zero
;;;       hardcoded model names, and zero closed 2-tier/3-tier cardinality locks.

(import (only-in :clan/poo/object .def .o .@ .call .mix))

(export +plane-2-scheme-policy+
        +plane-3-native-actuator+
        +residency-contract-version+
        +residency-max-open-strata+
        +stratum-native-zero-copy+
        +stratum-compact-q2+
        +stratum-native-iq4-xs+
        +stratum-native-q4-k+
        StratumSpecProto.
        NativeZeroCopyStratum.
        CompactQ2Stratum.
        Iq4xsZeroCopyStratum.
        Q4kZeroCopyStratum.
        ComposedStrataMesh.
        ResidencyBoundaryContract.
        ActuatorPortProto.
        ComposableResidencyDriverProto.
        compose-strata-mesh
        mesh-register-stratum
        mesh-strata-count
        mesh-classify-expert
        compute-pressure-adaptive-stratum-bps
        mesh-classify-expert-under-pressure
        mesh-stratum-gpu-dtype
        make-plane2-residency-cmd
        validate-plane2-command!
        make-composable-residency-driver
        make-composed-residency-stage
        make-ephemeral-promotion-stage
        make-vpt-migration-stage
        vpt-migration-admitted-with-hysteresis
        make-pressure-adaptive-vpt-migration-stage
        ResidencyHealthGuardProto.
        make-entropy-rss-guard-stage)

(def +plane-2-scheme-policy+      2)
(def +plane-3-native-actuator+    3)
(def +residency-contract-version+ 1)
(def +residency-max-open-strata+  16)
(def +stratum-native-zero-copy+   0)
(def +stratum-compact-q2+         1)
(def +stratum-native-iq4-xs+      2)
(def +stratum-native-q4-k+        3)

;;; =========================================================================
;;; 1. Open Composable Strata Prototypes (`N >= 1`, Zero Closed Cardinality)
;;; =========================================================================

(def StratumSpecProto.
  (.o (:: @ [])
      name: 'unnamed-stratum
      stratum-id: 0
      gpu-dtype-code: 0 ;; Open on-chip GPU dtype (`0 = Q4_0`, `1 = Q2_0_EMMU`, extensible)
      bits-per-weight-x100: 450
      zero-copy-direct?: #t
      min-hit-ratio-bps: 0
      c4-evict-priority: 10
      .admits?:
        (lambda (hit-ratio-bps is-pinned-hot?)
          (or is-pinned-hot?
              (>= hit-ratio-bps min-hit-ratio-bps)))))

(.def (NativeZeroCopyStratum. @ StratumSpecProto.)
  name: 'native-zero-copy
  stratum-id: +stratum-native-zero-copy+
  bits-per-weight-x100: 450
  zero-copy-direct?: #t
  min-hit-ratio-bps: 2000
  c4-evict-priority: 10)

(.def (CompactQ2Stratum. @ StratumSpecProto.)
  name: 'compact-q2-emmu
  stratum-id: +stratum-compact-q2+
  gpu-dtype-code: 1 ;; Direct on-chip Q2_0_EMMU decode (1.80x smaller, 0 CPU copy)
  bits-per-weight-x100: 250
  zero-copy-direct?: #t
  min-hit-ratio-bps: 0
  c4-evict-priority: 40
  .admits?:
    (lambda (hit-ratio-bps is-pinned-hot?)
      ;; Formal invariant (Lean 4 Thm 2): pinned hot slots are NEVER downgraded!
      (and (not is-pinned-hot?)
           (>= hit-ratio-bps min-hit-ratio-bps))))

;; Native 256-weight super-block zero-copy strata (`REQ-EMMU-32`):
(.def (Iq4xsZeroCopyStratum. @ StratumSpecProto.)
  name: 'native-iq4-xs-zero-copy
  stratum-id: +stratum-native-iq4-xs+
  gpu-dtype-code: 2 ;; Native GGML IQ4_XS (136 B / 256 weights = 4.25 bpw)
  bits-per-weight-x100: 425
  zero-copy-direct?: #t
  min-hit-ratio-bps: 1000
  c4-evict-priority: 15)

(.def (Q4kZeroCopyStratum. @ StratumSpecProto.)
  name: 'native-q4-k-zero-copy
  stratum-id: +stratum-native-q4-k+
  gpu-dtype-code: 3 ;; Native GGML Q4_K (144 B / 256 weights = 4.50 bpw)
  bits-per-weight-x100: 450
  zero-copy-direct?: #t
  min-hit-ratio-bps: 1000
  c4-evict-priority: 15)

(def ComposedStrataMesh.
  (.o (:: @ [])
      strata: (list NativeZeroCopyStratum. CompactQ2Stratum.)
      lookahead-depth: 2
      ring-capacity: 64
      async-worker-enabled?: #t
      .strata-count:
        (lambda () (length strata))
      .classify-expert:
        (lambda (hit-ratio-bps is-pinned-hot?)
          (when (null? strata)
            (error "ComposedStrataMesh requires at least 1 stratum"))
          (if is-pinned-hot?
            +stratum-native-zero-copy+
            (let lp ((xs strata))
              (cond
                ((null? xs) (.@ (car strata) stratum-id))
                ((.call (car xs) .admits? hit-ratio-bps is-pinned-hot?)
                 (.@ (car xs) stratum-id))
                (else (lp (cdr xs)))))))))

(def (compose-strata-mesh strata-list
                          lookahead-depth: (depth 2)
                          ring-capacity: (rcap 64))
  (when (or (not (list? strata-list)) (null? strata-list))
    (error "compose-strata-mesh: strata-list must be non-empty" strata-list))
  (when (> (length strata-list) +residency-max-open-strata+)
    (error "compose-strata-mesh: exceeds max open strata" (length strata-list)))
  (.mix (.o strata: strata-list
            lookahead-depth: depth
            ring-capacity: rcap)
        ComposedStrataMesh.))

(def (mesh-register-stratum mesh stratum-proto)
  (let* ((cur (.@ mesh strata))
         (nxt (append cur (list stratum-proto))))
    (when (> (length nxt) +residency-max-open-strata+)
      (error "mesh-register-stratum: exceeds open strata ceiling" (length nxt)))
    (.mix (.o strata: nxt) mesh)))

(def (mesh-strata-count mesh)
  (.call mesh .strata-count))

(def (mesh-classify-expert mesh hit-ratio-bps is-pinned-hot?)
  (.call mesh .classify-expert hit-ratio-bps is-pinned-hot?))

;; Pure-integer pressure-adaptive stratum admission threshold in basis points (`0..10000`,
;; Phase 54, `ContextualMarkovFederatedBounds.lean` Theorem 17 / Milestone #100):
;;   - Under normal pressure (`0`) & healthy headroom (`>= 50%`), returns exact `base-bps`.
;;   - Under WARN pressure (`1`) or tight headroom (`< 50%`), monotonically tightens threshold
;;     so borderline warm experts gracefully migrate on-chip to compact strata (e.g. Q2 1.80x)
;;     BEFORE triggering NVMe evictions.
;;   - Under CRIT pressure (`>= 2`), tightens to `10000` while NEVER downgrading pinned hot experts!
(def (compute-pressure-adaptive-stratum-bps base-bps host-pressure headroom-ratio-x100)
  (let* ((base (max 0 (min 10000 base-bps)))
         (hr   (max 0 (min 100 headroom-ratio-x100))))
    (if (>= host-pressure 2)
      10000
      (let* ((headroom-pen (if (< hr 50) (* (- 50 hr) 60) 0))
             (warn-pen     (if (= host-pressure 1) 2000 0))
             (raw          (+ base headroom-pen warn-pen)))
        (if (< raw 10000) raw 10000)))))

;; Open N-stratum pressure-aware classification (ZERO closed tier cardinality):
;;   - Pinned hot experts (`is-pinned-hot? = #t`) ALWAYS remain in `+stratum-native-zero-copy+`.
;;   - Every stratum with `min-hit-ratio-bps > 0` tightens via `compute-pressure-adaptive-stratum-bps`;
;;     fallback compact strata (`min-hit-ratio-bps == 0`, e.g. `CompactQ2Stratum.`) catch demotions.
(def (mesh-classify-expert-under-pressure mesh hit-ratio-bps is-pinned-hot?
                                          host-pressure headroom-ratio-x100)
  (let ((ss (.@ mesh strata)))
    (when (null? ss)
      (error "mesh-classify-expert-under-pressure: mesh requires at least 1 stratum"))
    (if is-pinned-hot?
      +stratum-native-zero-copy+
      (let lp ((xs ss))
        (if (null? xs)
          (.@ (car ss) stratum-id)
          (let* ((s     (car xs))
                 (mbps  (.@ s min-hit-ratio-bps))
                 (eff   (if (> mbps 0)
                          (compute-pressure-adaptive-stratum-bps
                            mbps host-pressure headroom-ratio-x100)
                          0)))
            (if (and (>= hit-ratio-bps eff)
                     (.call s .admits? hit-ratio-bps is-pinned-hot?))
              (.@ s stratum-id)
              (lp (cdr xs)))))))))

;; Resolve open on-chip GPU quantization dtype code declared by a stratum
;; (`0 = Q4_0`, `1 = Q2_0_EMMU`, extensible for future Plane-2 strata).
(def (mesh-stratum-gpu-dtype mesh target-stratum-id)
  (let lp ((ss (.@ mesh strata)))
    (cond
      ((null? ss) 0)
      ((= (.@ (car ss) stratum-id) target-stratum-id)
       (.@ (car ss) gpu-dtype-code))
      (else (lp (cdr ss))))))

;;; =========================================================================
;;; 2. Fail-Closed Plane-2 <-> Plane-3 Boundary Contract (`REQ-EMMU-25`)
;;; =========================================================================

(def (make-plane2-residency-cmd mesh target-stratum-id cooldown-epochs)
  (hash ("contract_version"      +residency-contract-version+)
        ("plane_origin"          +plane-2-scheme-policy+)
        ("open_strata_count"     (mesh-strata-count mesh))
        ("target_stratum_id"     target-stratum-id)
        ("zero_hotpath_callback" 1)
        ("lookahead_depth"       (.@ mesh lookahead-depth))
        ("cooldown_epochs"       cooldown-epochs)))

(def (validate-plane2-command! cmd)
  (unless (hash-table? cmd)
    (error "ResidencyBoundaryContract violation: command must be hash-table" cmd))
  (let ((ver   (hash-get cmd "contract_version"))
        (orig  (hash-get cmd "plane_origin"))
        (scnt  (hash-get cmd "open_strata_count"))
        (sid   (hash-get cmd "target_stratum_id"))
        (zcb   (hash-get cmd "zero_hotpath_callback"))
        (depth (hash-get cmd "lookahead_depth")))
    (unless (and (fixnum? ver) (= ver +residency-contract-version+))
      (error "ResidencyBoundaryContract violation: bad contract_version" ver))
    (unless (and (fixnum? orig) (= orig +plane-2-scheme-policy+))
      (error "ResidencyBoundaryContract violation: command must originate from Plane-2" orig))
    (unless (and (fixnum? scnt) (>= scnt 1) (<= scnt +residency-max-open-strata+))
      (error "ResidencyBoundaryContract violation: open_strata_count out of bounds" scnt))
    (unless (and (fixnum? sid) (>= sid 0) (< sid scnt))
      (error "ResidencyBoundaryContract violation: target_stratum_id out of bounds" sid scnt))
    (unless (and (fixnum? zcb) (= zcb 1))
      (error "ResidencyBoundaryContract violation: Plane-3 hotpath Scheme callbacks forbidden" zcb))
    (unless (and (fixnum? depth) (>= depth 0) (<= depth 16))
      (error "ResidencyBoundaryContract violation: invalid lookahead_depth" depth))
    #t))

(def (string-has-substring? haystack needle)
  (let ((hlen (string-length haystack))
        (nlen (string-length needle)))
    (cond
      ((= nlen 0) #t)
      ((> nlen hlen) #f)
      (else
       (let lp ((i 0))
         (cond
           ((> (+ i nlen) hlen) #f)
           ((string=? (substring haystack i (+ i nlen)) needle) #t)
           (else (lp (+ i 1)))))))))

(def ResidencyBoundaryContract.
  (.o (:: @ [])
      version: +residency-contract-version+
      .validate-command!:
        (lambda (cmd) (validate-plane2-command! cmd))
      .assert-plane3-file-purity!:
        (lambda (file-path)
          ;; Static guard ensuring Plane-3 native sources stay free of Scheme callbacks,
          ;; hardcoded model names, and env-var policy leaks.
          (let* ((text (call-with-input-file file-path (lambda (p) (read-line p #f))))
                 (lc   (if (string? text) (string-downcase text) "")))
            (for-each
              (lambda (forbidden)
                (when (string-has-substring? lc forbidden)
                  (error "Plane-3 purity contract violation" file-path forbidden)))
              '("___scmobj" "gambit.h" "getenv(" "qwen" "gemma" "llama" "deepseek"))
            #t))))

;;; =========================================================================
;;; 3. Inversion-of-Control Actuator Port & Composable Driver / Stage
;;; =========================================================================

(def ActuatorPortProto.
  (.o (:: @ [])
      ;; Plane-3 native bindings injected by wiring layer (`ffi-engine`):
      materialize-fn: #f
      attach-fn: #f
      prefetch-sketch-fn: #f
      drain-async-fn: #f
      stat-field-fn: #f
      ;; Plane-3 GPU Expert Virtual Page Table bindings (`REQ-EMMU-28..29`):
      vpt-register-stratum-fn: #f
      vpt-stage-pte-fn: #f
      vpt-publish-bank-fn: #f
      vpt-retire-stratum-fn: #f
      ;; Plane-3 Hardware VM Telemetry & Cold-Page Reclamation (`REQ-EMMU-39`):
      vm-probe-fn: #f
      reclaim-cold-fn: #f))

(def ComposableResidencyDriverProto.
  (.o (:: @ [])
      strata-mesh: ComposedStrataMesh.
      boundary-contract: ResidencyBoundaryContract.
      actuator-port: ActuatorPortProto.
      model-ref: #f
      cooldown-epochs: 2
      .materialize-kexb1!:
        (lambda (bundle-path)
          (let* ((fn  (.@ actuator-port materialize-fn))
                 (cmd (make-plane2-residency-cmd strata-mesh
                                                 +stratum-native-zero-copy+
                                                 cooldown-epochs)))
            (.call boundary-contract .validate-command! cmd)
            (unless (and model-ref (procedure? fn))
              (error "ComposableResidencyDriverProto: missing model-ref or materialize-fn"))
            (= (fn model-ref bundle-path) 0)))
      .attach-kexb1!:
        (lambda (bundle-path)
          (let* ((fn  (.@ actuator-port attach-fn))
                 (cmd (make-plane2-residency-cmd strata-mesh
                                                 +stratum-native-zero-copy+
                                                 cooldown-epochs)))
            (.call boundary-contract .validate-command! cmd)
            (unless (and model-ref (procedure? fn))
              (error "ComposableResidencyDriverProto: missing model-ref or attach-fn"))
            (= (fn model-ref bundle-path
                   (.@ strata-mesh ring-capacity)
                   (if (.@ strata-mesh async-worker-enabled?) 1 0)
                   (.@ strata-mesh lookahead-depth))
               0)))
      .prefetch-sketch-lookahead!:
        (lambda (next-layer moe-routing-sketch max-experts)
          (let ((fn (.@ actuator-port prefetch-sketch-fn)))
            (if (and model-ref (procedure? fn))
              (fn model-ref next-layer moe-routing-sketch max-experts)
              0)))
      .drain-async-prefetch!:
        (lambda ()
          (let ((fn (.@ actuator-port drain-async-fn)))
            (if (and model-ref (procedure? fn)) (= (fn model-ref) 0) #t)))
      .bundle-telemetry:
        (lambda ()
          (let ((fn (.@ actuator-port stat-field-fn)))
            (if (and model-ref (procedure? fn))
              (hash ("bundle_zero_copy_hits"         (fn model-ref 36))
                    ("bundle_async_lookahead_issued" (fn model-ref 37))
                    ("bundle_exact_reclaims"         (fn model-ref 38))
                    ("bundle_saved_heap_bytes"       (fn model-ref 39)))
              (hash))))))

(def (make-composable-residency-driver model port-obj
                                       strata-mesh: (mesh-obj ComposedStrataMesh.)
                                       cooldown-epochs: (cd-epochs 2))
  (.mix (.o model-ref: model
            actuator-port: port-obj
            strata-mesh: mesh-obj
            cooldown-epochs: cd-epochs)
        ComposableResidencyDriverProto.))

(def (make-composed-residency-stage mesh-obj
                                    trigger-every: (every-n 4))
  (.o name: 'composed-residency-mesh-stage
      trigger-every: every-n
      should-fire?: #f
      strata-mesh: mesh-obj
      boundary-contract: ResidencyBoundaryContract.
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .run!:
        (lambda (ctx event-seq)
          (let ((cmd (make-plane2-residency-cmd mesh-obj +stratum-native-zero-copy+ 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (hash ("stage"             'composed-residency-mesh-stage)
                  ("event_seq"         event-seq)
                  ("open_strata_count" (mesh-strata-count mesh-obj))
                  ("lookahead_depth"   (.@ mesh-obj lookahead-depth))
                  ("contract_verified" #t))))))

;; Plane-2 Adaptive Promotion Stage (`REQ-EMMU-26`):
;; Reads heating-up compact-stratum candidates surfaced by Plane-3 Ephemeral Arena
;; via IoC `candidates-fn` and decides which experts deserve promotion to
;; `+stratum-native-zero-copy+` under the open `ComposedStrataMesh.` policy.
(def (make-ephemeral-promotion-stage mesh-obj
                                     min-burst-hits: (min-hits 4)
                                     trigger-every: (every-n 8))
  (.o name: 'ephemeral-promotion-stage
      trigger-every: every-n
      min-burst-hits: min-hits
      strata-mesh: mesh-obj
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .decide-promotions:
        (lambda (candidates)
          ;; Each candidate is `(list layer expert burst-hits)`; returns promoted `(layer . expert)` pairs.
          (let ((cmd (make-plane2-residency-cmd mesh-obj +stratum-native-zero-copy+ 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (let lp ((cs candidates) (acc '()))
              (if (null? cs)
                (reverse acc)
                (let* ((c (car cs))
                       (l (car c))
                       (e (cadr c))
                       (h (caddr c)))
                  (if (>= h min-hits)
                    (lp (cdr cs) (cons (cons l e) acc))
                    (lp (cdr cs) acc)))))))))

;; Plane-2 Open-Strata GPU VPT Migration Stage (`REQ-EMMU-28..29`):
;; Orchestrates live O(1) cross-strata PTE staging, QSBR-fenced bank flip, and
;; optional drained-stratum retirement solely through `ActuatorPortProto.` (IoC).
(def (make-vpt-migration-stage mesh-obj port-obj
                               vpt-ref: (vpt-handle #f)
                               target-stratum-id: (dst-sid +stratum-native-zero-copy+)
                               trigger-every: (every-n 4))
  (.o name: 'gpu-vpt-migration-stage
      trigger-every: every-n
      strata-mesh: mesh-obj
      actuator-port: port-obj
      vpt-ref: vpt-handle
      target-stratum-id: dst-sid
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .migrate-batch!:
        (lambda (migrations gpu-safe-epoch)
          ;; Each migration entry is `(list layer expert pte-desc)`.
          (let ((cmd (make-plane2-residency-cmd mesh-obj dst-sid 2))
                (stage-fn (.@ port-obj vpt-stage-pte-fn))
                (pub-fn   (.@ port-obj vpt-publish-bank-fn)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (let lp ((ms migrations) (staged 0))
              (if (null? ms)
                (let ((active-bank
                        (if (and (> staged 0) (procedure? pub-fn))
                          (pub-fn vpt-handle cmd gpu-safe-epoch)
                          0)))
                  (hash ("staged_ptes" staged)
                        ("active_bank" active-bank)
                        ("target_stratum_id" dst-sid)
                        ("contract_verified" #t)))
                (let* ((m (car ms))
                       (l (car m))
                       (e (cadr m))
                       (pte (caddr m))
                       (ok (if (procedure? stage-fn)
                             (= (stage-fn vpt-handle cmd l e pte gpu-safe-epoch) 0)
                             #t)))
                  (lp (cdr ms) (if ok (+ staged 1) staged)))))))))

;; Internal open-strata precedence index helper (`0` = highest-precision/hottest
;; stratum in `mesh-obj.strata`, larger = more compact). Zero hardcoded stratum count.
(def (%mesh-stratum-rank ss sid)
  (let lp ((xs ss) (idx 0))
    (cond
     ((null? xs) idx)
     ((= (.@ (car xs) stratum-id) sid) idx)
     (else (lp (cdr xs) (+ idx 1))))))

;; Pure Plane-2 Asymmetric Hysteresis & Cooldown VPT Migration Policy (Phase 56,
;; `AdaptiveStrataVptAndWeightedWaterfill.lean` Theorems 4–6 / #106–#108):
;;   - Returns `(values admit? dst-sid reason)` where `reason` is one of:
;;     `'noop`, `'pinned-restore`, `'demote`, `'promote`, `'cooldown-block`,
;;     `'hysteresis-block`.
;;   - Emergency demotion under host pressure (`host-pressure >= 1`) fires with
;;     ZERO hysteresis delay and bypasses cooldown so memory reclaim never stalls.
;;   - Pinned hot experts (`pinned? = #t`) ALWAYS target Native Q4 (`0`) and are
;;     NEVER demoted.
;;   - Promotions to strictly hotter strata (`rank < cur-rank`) require BOTH
;;     `elapsed-runs >= cooldown-runs` AND `hit-bps >= min(10000, req + promo-hyst-bps)`.
(def (vpt-migration-admitted-with-hysteresis mesh-obj hit-bps pinned? cur-sid
                                             eff-primary base-bps host-pressure
                                             promo-hyst-bps elapsed-runs cooldown-runs)
  (let* ((ss       (.@ mesh-obj strata))
         (cl-base  (max 0 (min 10000 base-bps)))
         (cl-eff   (max 0 (min 10000 eff-primary)))
         (hyst     (max 0 promo-hyst-bps))
         (cd       (max 0 cooldown-runs))
         (shift    (max 0 (- cl-eff cl-base)))
         (cur-rank (%mesh-stratum-rank ss cur-sid))
         (eval-strata
           (lambda (extra-hyst-for-hotter?)
             (if pinned?
               +stratum-native-zero-copy+
               (let lp ((xs ss) (idx 0))
                 (if (null? xs)
                   (.@ (car ss) stratum-id)
                   (let* ((s    (car xs))
                          (mbps (.@ s min-hit-ratio-bps))
                          (base-req (cond
                                     ((<= mbps 0) 0)
                                     ((>= host-pressure 2) 10000)
                                     (else (min 10000 (+ mbps shift)))))
                          (req  (if (and extra-hyst-for-hotter?
                                         (< idx cur-rank)
                                         (> mbps 0))
                                  (min 10000 (+ base-req hyst))
                                  base-req)))
                     (if (and (>= hit-bps req)
                              (.call s .admits? hit-bps pinned?))
                       (.@ s stratum-id)
                       (lp (cdr xs) (+ idx 1)))))))))
         (raw-dst  (eval-strata #f))
         (raw-rank (%mesh-stratum-rank ss raw-dst)))
    (cond
     ((= raw-dst cur-sid)
      (values #f cur-sid 'noop))
     (pinned?
      (values #t +stratum-native-zero-copy+ 'pinned-restore))
     ((> raw-rank cur-rank)
      ;; Demotion to a more compact stratum: zero hysteresis; emergency pressure bypasses cooldown.
      (if (or (>= host-pressure 1) (>= elapsed-runs cd))
        (values #t raw-dst 'demote)
        (values #f cur-sid 'cooldown-block)))
     (else
      ;; Promotion to a hotter/higher-precision stratum: enforce cooldown + asymmetric hysteresis.
      (if (< elapsed-runs cd)
        (values #f cur-sid 'cooldown-block)
        (let* ((hyst-dst  (eval-strata #t))
               (hyst-rank (%mesh-stratum-rank ss hyst-dst)))
          (if (< hyst-rank cur-rank)
            (values #t hyst-dst 'promote)
            (values #f cur-sid 'hysteresis-block))))))))

;; Plane-2 Pressure-Adaptive GPU VPT Migration Cadence Stage (Phases 55–56,
;; `AdaptiveStrataVptAndWeightedWaterfill.lean` Theorems 2 & 4–6 / #104, #106–#108):
;;   - Conforms directly to `CadenceOrchestratorProto.` (`name:`, `trigger-every:`,
;;     `.should-fire?`, `.on-fire!`, `.snapshot`, `.shutdown!`) AND exposes
;;     `.update-pressure!` for live coupling with `make-emmu-expert-vm-budget-actuator`.
;;   - Pure Plane-2 IoC (`ActuatorPortProto.`, ZERO direct `csrc/ffi-*` imports):
;;     enforces asymmetric promotion hysteresis (`promo-hyst-bps`) + bounded `O(1)`
;;     per-`(layer, expert)` cooldown (`migrate-cooldown-runs`, `max-cooldown-entries`)
;;     while keeping emergency WARN/CRIT demotions zero-latency and pinned experts safe.
(def (make-pressure-adaptive-vpt-migration-stage mesh-obj port-obj candidates-fn
                                                 vpt-ref: (vpt-handle #f)
                                                 epoch-fn: (epoch-fn #f)
                                                 base-stratum-bps: (base-bps 2000)
                                                 promo-hyst-bps: (promo-hyst 500)
                                                 migrate-cooldown-runs: (migrate-cd 2)
                                                 max-cooldown-entries: (max-cd-cap 4096)
                                                 trigger-every: (every-n 1)
                                                 stage-name: (st-name 'pressure-vpt-migration))
  (let ((thresh-b    (box (max 0 (min 10000 base-bps))))
        (pressure-b  (box 0))
        (migs-b      (box 0))
        (demotes-b   (box 0))
        (promotes-b  (box 0))
        (pinprot-b   (box 0))
        (hyst-blk-b  (box 0))
        (cd-blk-b    (box 0))
        (bank-b      (box 0))
        (runs-b      (box 0))
        (last-mig-ht (make-hash-table))
        (eff-cd-cap  (max 16 max-cd-cap))
        (eff-cd      (max 0 migrate-cd))
        (eff-hyst    (max 0 promo-hyst)))
    (let ((record-mig!
            (lambda (key run-seq)
              (when (and (not (hash-key? last-mig-ht key))
                         (>= (hash-length last-mig-ht) eff-cd-cap))
                ;; Bounded O(1) memory closure: sweep expired cooldown entries first,
                ;; then evict oldest entry if still at cap.
                (for-each
                  (lambda (k)
                    (let ((lr (hash-get last-mig-ht k)))
                      (when (and (integer? lr) (>= (- run-seq lr) eff-cd))
                        (hash-remove! last-mig-ht k))))
                  (hash-keys last-mig-ht))
                (when (>= (hash-length last-mig-ht) eff-cd-cap)
                  (let lp ((ks (hash-keys last-mig-ht)) (old-k #f) (old-r #f))
                    (if (null? ks)
                      (when old-k (hash-remove! last-mig-ht old-k))
                      (let* ((k (car ks))
                             (r (or (hash-get last-mig-ht k) 0)))
                        (if (or (not old-r) (< r old-r))
                          (lp (cdr ks) k r)
                          (lp (cdr ks) old-k old-r)))))))
              (hash-put! last-mig-ht key run-seq))))
      (.o name: st-name
          trigger-every: every-n
          should-fire?: #f
          strata-mesh: mesh-obj
          actuator-port: port-obj
          .should-fire?:
            (lambda (_ctx event-seq)
              (and (> every-n 0) (= (modulo event-seq every-n) 0)))
          .update-pressure!:
            (lambda (abps host-pressure)
              (set-box! thresh-b (max 0 (min 10000 abps)))
              (set-box! pressure-b host-pressure)
              (void))
          .on-fire!:
            (lambda (_ctx)
              (let ((run-seq (+ (unbox runs-b) 1)))
                (set-box! runs-b run-seq)
                (let ((cands    (if (procedure? candidates-fn) (candidates-fn) '()))
                      (gpu-ep   (if (procedure? epoch-fn) (epoch-fn) 1))
                      (stage-fn (.@ port-obj vpt-stage-pte-fn))
                      (pub-fn   (.@ port-obj vpt-publish-bank-fn))
                      (eff-th   (unbox thresh-b))
                      (pr       (unbox pressure-b))
                      (staged   0)
                      (last-dst +stratum-native-zero-copy+))
                  (for-each
                    (lambda (c)
                      ;; Candidate tuple: `(list layer expert hit-bps pinned? pte-desc cur-sid [on-apply!])`
                      (let* ((layer   (list-ref c 0))
                             (expert  (list-ref c 1))
                             (hit-bps (list-ref c 2))
                             (pinned? (and (list-ref c 3) #t))
                             (pte     (list-ref c 4))
                             (cur-sid (list-ref c 5))
                             (cb!     (and (>= (length c) 7) (list-ref c 6)))
                             (key     (cons layer expert))
                             (last-r  (hash-get last-mig-ht key))
                             (elapsed (if (integer? last-r)
                                        (max 0 (- run-seq last-r))
                                        (+ eff-cd 1))))
                        (when (and pinned? (> pr 0))
                          (set-box! pinprot-b (+ (unbox pinprot-b) 1)))
                        (let-values (((admit? dst-sid reason)
                                      (vpt-migration-admitted-with-hysteresis
                                        mesh-obj hit-bps pinned? cur-sid
                                        eff-th base-bps pr eff-hyst elapsed eff-cd)))
                          (cond
                           ((eq? reason 'hysteresis-block)
                            (set-box! hyst-blk-b (+ (unbox hyst-blk-b) 1)))
                           ((eq? reason 'cooldown-block)
                            (set-box! cd-blk-b (+ (unbox cd-blk-b) 1)))
                           (admit?
                            (let ((cmd (make-plane2-residency-cmd mesh-obj dst-sid 2)))
                              (.call ResidencyBoundaryContract. .validate-command! cmd)
                              (let ((ok (if (procedure? stage-fn)
                                          (= (stage-fn vpt-handle cmd layer expert pte gpu-ep) 0)
                                          #t)))
                                (when ok
                                  (record-mig! key run-seq)
                                  (set! staged (+ staged 1))
                                  (set! last-dst dst-sid)
                                  (set-box! migs-b (+ (unbox migs-b) 1))
                                  (if (eq? reason 'demote)
                                    (set-box! demotes-b (+ (unbox demotes-b) 1))
                                    (set-box! promotes-b (+ (unbox promotes-b) 1)))
                                  (when (procedure? cb!) (cb! dst-sid))))))))))
                    cands)
                  (when (and (> staged 0) (procedure? pub-fn))
                    (let* ((cmd (make-plane2-residency-cmd mesh-obj last-dst 2))
                           (bk  (pub-fn vpt-handle cmd gpu-ep)))
                      (when (integer? bk) (set-box! bank-b bk))))
                  staged)))
          .snapshot:
            (lambda ()
              (hash ("stage"                      (symbol->string st-name))
                    ("runs_total"                 (unbox runs-b))
                    ("last_threshold_bps"         (unbox thresh-b))
                    ("last_pressure"              (unbox pressure-b))
                    ("promo_hyst_bps"             eff-hyst)
                    ("migrate_cooldown_runs"      eff-cd)
                    ("tracked_cooldown_entries"   (hash-length last-mig-ht))
                    ("migrations_total"           (unbox migs-b))
                    ("demotions_to_compact_total" (unbox demotes-b))
                    ("promotions_to_hot_total"    (unbox promotes-b))
                    ("pinned_protected_total"     (unbox pinprot-b))
                    ("hysteresis_blocks_total"    (unbox hyst-blk-b))
                    ("cooldown_blocks_total"      (unbox cd-blk-b))
                    ("active_bank"                (unbox bank-b))))
          .shutdown!:
            (lambda () (void))))))

;;; =========================================================================
;;; 4. Plane-2 Active-RSS Watermark, Wired-Stratum & Entropy Guard (REQ-EMMU-39)
;;; =========================================================================

(def ResidencyHealthGuardProto.
  (.o (:: @ [])
      host-ram-bytes: (* 32 1024 1024 1024)
      gpu-working-set-bytes: (* 25559 1024 1024)
      rss-watermark-bps: 8000
      wired-ceiling-bps: 8000
      scatter-ratio-bps: 4000
      pagein-trip-pages: 16384
      majflt-trip-count: 64
      .wired-ceiling-bytes:
        (lambda () (quotient (* gpu-working-set-bytes wired-ceiling-bps) 10000))
      .rss-ceiling-bytes:
        (lambda () (quotient (* host-ram-bytes rss-watermark-bps) 10000))
      .evaluate-wave:
        (lambda (unique-experts total-experts est-wave-bytes self-wired peer-wired
                 active-rss delta-pageins delta-majflt)
          (let* ((wired-ceil (.call @ .wired-ceiling-bytes))
                 (rss-ceil   (.call @ .rss-ceiling-bytes))
                 (comb-wired (+ self-wired peer-wired))
                 (proj-rss   (+ active-rss est-wave-bytes))
                 (scatter-bps (if (> total-experts 0)
                                (min 10000 (quotient (* unique-experts 10000) total-experts))
                                0))
                 (high-scatter? (>= scatter-bps scatter-ratio-bps))
                 (rss-breach?   (> proj-rss rss-ceil))
                 (wired-breach? (> comb-wired wired-ceil))
                 (fault-storm?  (or (>= delta-pageins pagein-trip-pages)
                                    (>= delta-majflt majflt-trip-count)))
                 (trip?         (or wired-breach? fault-storm?))
                 (demote-q2?    (or high-scatter? rss-breach? wired-breach?))
                 (reclaim?      (or rss-breach? wired-breach? fault-storm?))
                 (split-batch?  fault-storm?))
            (hash ("scatter_bps"          scatter-bps)
                  ("combined_wired_bytes" comb-wired)
                  ("wired_ceiling_bytes"  wired-ceil)
                  ("rss_ceiling_bytes"    rss-ceil)
                  ("demote_cold_q2"       demote-q2?)
                  ("reclaim_inactive"     reclaim?)
                  ("split_microbatch"     split-batch?)
                  ("trip_circuit_breaker" trip?)
                  ("admit_without_shed"   (not trip?)))))))

(def (make-entropy-rss-guard-stage mesh-obj port-obj
                                   guard-proto: (guard ResidencyHealthGuardProto.)
                                   trigger-every: (every-n 1))
  (.o name: 'entropy-rss-residency-guard-stage
      trigger-every: every-n
      strata-mesh: mesh-obj
      actuator-port: port-obj
      health-guard: guard
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .enforce!:
        (lambda (unique-experts total-experts est-wave-bytes self-wired peer-wired
                 active-rss delta-pageins delta-majflt)
          (let* ((decision (.call health-guard .evaluate-wave
                                  unique-experts total-experts est-wave-bytes
                                  self-wired peer-wired active-rss
                                  delta-pageins delta-majflt))
                 (dst-sid  (if (hash-get decision "demote_cold_q2")
                             +stratum-compact-q2+
                             +stratum-native-zero-copy+))
                 (cmd      (make-plane2-residency-cmd mesh-obj dst-sid 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (when (and (hash-get decision "reclaim_inactive")
                       (procedure? (.@ port-obj reclaim-cold-fn)))
              ((.@ port-obj reclaim-cold-fn)))
            (hash-put! decision "target_stratum_id" dst-sid)
            (hash-put! decision "contract_verified" #t)
            decision))))
