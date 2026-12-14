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

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/residency/pressure-vpt-policy
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file))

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
        CompactLowbitStratum.
        ImportanceQuantZeroCopyStratum.
        BlockQuantZeroCopyStratum.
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
        vpt-migration-admitted-with-hysteresis
        make-pressure-adaptive-vpt-migration-stage
        mesh-stratum-gpu-dtype
        make-plane2-residency-cmd
        validate-plane2-command!
        make-composable-residency-driver
        make-composed-residency-stage
        make-ephemeral-promotion-stage
        make-vpt-migration-stage
        ResidencyHealthGuardProto.
        make-entropy-rss-guard-stage
        WaveAffinityPackerProto.
        make-speculative-wave-packing-stage
        DynamicTopKPolicyProto.
        make-adaptive-topk-policy-stage
        Super32AttnPolicyProto.
        make-super32-unified-layer-stage)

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

(.def (CompactLowbitStratum. @ StratumSpecProto.)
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
(.def (ImportanceQuantZeroCopyStratum. @ StratumSpecProto.)
  name: 'native-iq4-xs-zero-copy
  stratum-id: +stratum-native-iq4-xs+
  gpu-dtype-code: 2 ;; Native GGML IQ4_XS (136 B / 256 weights = 4.25 bpw)
  bits-per-weight-x100: 425
  zero-copy-direct?: #t
  min-hit-ratio-bps: 1000
  c4-evict-priority: 15)

(.def (BlockQuantZeroCopyStratum. @ StratumSpecProto.)
  name: 'native-q4-k-zero-copy
  stratum-id: +stratum-native-q4-k+
  gpu-dtype-code: 3 ;; Native GGML Q4_K (144 B / 256 weights = 4.50 bpw)
  bits-per-weight-x100: 450
  zero-copy-direct?: #t
  min-hit-ratio-bps: 1000
  c4-evict-priority: 15)

(def ComposedStrataMesh.
  (.o (:: @ [])
      strata: (list NativeZeroCopyStratum. CompactLowbitStratum.)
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
                          lookahead-depth: (la-depth 2)
                          ring-capacity: (ring-cap 64))
  (when (or (not (list? strata-list)) (null? strata-list))
    (error "compose-strata-mesh: strata-list must be non-empty" strata-list))
  (when (> (length strata-list) +residency-max-open-strata+)
    (error "compose-strata-mesh: exceeds max open strata" (length strata-list)))
  (.mix (.o strata: strata-list
            lookahead-depth: la-depth
            ring-capacity: ring-cap)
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
      ((fx= nlen 0) #t)
      ((fx> nlen hlen) #f)
      (else
       (let ((lim (fx- hlen nlen))
             (c0  (string-ref needle 0)))
         (let lp ((i 0))
           (cond
             ((fx> i lim) #f)
             ((and (char=? (string-ref haystack i) c0)
                   (let chk ((j 1))
                     (cond
                       ((fx>= j nlen) #t)
                       ((char=? (string-ref haystack (fx+ i j)) (string-ref needle j))
                        (chk (fx+ j 1)))
                       (else #f))))
              #t)
             (else (lp (fx+ i 1))))))))))

(def ResidencyBoundaryContract.
  (.o (:: @ [])
      version: +residency-contract-version+
      .validate-command!:
        (lambda (cmd) (validate-plane2-command! cmd))
      .assert-plane3-file-purity!:
        (lambda (file-path)
          ;; Static guard ensuring Plane-3 native sources stay free of Scheme callbacks,
          ;; hardcoded model names, and env-var policy leaks.
          (let* ((text (host-storage-call-with-input-file file-path (lambda (p) (read-line p #f))))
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

;;; =========================================================================
;;; 5. Plane-2 Starvation-Free Affinity Wave Packer (`REQ-EMMU-43`)
;;; =========================================================================

(def (bitmask-popcount x)
  (let lp ((v x) (c 0))
    (if (<= v 0)
      c
      (lp (bitwise-and v (- v 1)) (+ c 1)))))

(def WaveAffinityPackerProto.
  (.o (:: @ [])
      max-batch-tokens: 64
      max-union-bits: 16
      max-defer-epochs: 4
      .can-admit?:
        (lambda (cur-tokens cur-mask req-tokens wait-epochs req-mask)
          (cond
            ((or (<= req-tokens 0) (> (+ cur-tokens req-tokens) max-batch-tokens)) #f)
            ((>= wait-epochs max-defer-epochs) #t) ;; Starvation-free override!
            ((= cur-tokens 0) #t)                  ;; Anchor progress guarantee!
            (else (<= (bitmask-popcount (bitwise-ior cur-mask req-mask)) max-union-bits))))
      .pack-wave:
        (lambda (pending-reqs)
          ;; Each req is `(list req-id token-count wait-epochs sketch-mask)`.
          (let* ((starving (filter (lambda (r) (>= (caddr r) max-defer-epochs)) pending-reqs))
                 (fresh    (filter (lambda (r) (<  (caddr r) max-defer-epochs)) pending-reqs)))
            ;; Pass 1: admit starving requests first
            (let lp1 ((xs starving) (sel '()) (tok 0) (umask 0) (forced 0))
              (if (pair? xs)
                (let* ((r (car xs)) (rt (cadr r)) (rw (caddr r)) (rm (cadddr r)))
                  (if (.call @ .can-admit? tok umask rt rw rm)
                    (lp1 (cdr xs) (cons r sel) (+ tok rt) (bitwise-ior umask rm) (+ forced 1))
                    (lp1 (cdr xs) sel tok umask forced)))
                ;; Pass 2: greedily coalesce cohesive fresh requests maximizing overlap
                (let lp2 ((rem fresh) (sel sel) (tok tok) (umask umask))
                  (let* ((admissible
                          (filter (lambda (r)
                                    (.call @ .can-admit? tok umask (cadr r) (caddr r) (cadddr r)))
                                  rem)))
                    (if (null? admissible)
                      (hash ("selected_reqs"     (reverse sel))
                            ("selected_count"    (length sel))
                            ("total_tokens"      tok)
                            ("union_sketch_mask" umask)
                            ("union_bits"        (bitmask-popcount umask))
                            ("forced_fair_count" forced))
                      (let* ((score (lambda (r)
                                      (if (= tok 0)
                                        (caddr r)
                                        (bitmask-popcount (bitwise-and umask (cadddr r))))))
                             (best  (let best-lp ((as (cdr admissible)) (b (car admissible)) (bs (score (car admissible))))
                                      (if (null? as)
                                        b
                                        (let ((cs (score (car as))))
                                          (if (> cs bs)
                                            (best-lp (cdr as) (car as) cs)
                                            (best-lp (cdr as) b bs))))))
                             (next-rem (filter (lambda (r) (not (eq? r best))) rem)))
                        (lp2 next-rem
                             (cons best sel)
                             (+ tok (cadr best))
                             (bitwise-ior umask (cadddr best)))))))))))))

(def (make-pressure-adaptive-vpt-migration-stage mesh-obj port-obj candidates-fn
                                                 vpt-ref: (vpt-handle #f)
                                                 epoch-fn: (epoch-fn #f)
                                                 base-stratum-bps: (base-bps 2000)
                                                 promo-hyst-bps: (promo-hyst 500)
                                                 migrate-cooldown-runs: (migrate-cd 2)
                                                 max-cooldown-entries: (max-cd-cap 4096)
                                                 trigger-every: (every-n 1)
                                                 stage-name: (st-name 'pressure-vpt-migration))
  (build-pressure-adaptive-vpt-migration-stage
    make-plane2-residency-cmd
    (lambda (cmd) (.call ResidencyBoundaryContract. .validate-command! cmd))
    mesh-obj port-obj candidates-fn
    vpt-ref: vpt-handle epoch-fn: epoch-fn base-stratum-bps: base-bps
    promo-hyst-bps: promo-hyst migrate-cooldown-runs: migrate-cd
    max-cooldown-entries: max-cd-cap trigger-every: every-n stage-name: st-name))

(def (make-speculative-wave-packing-stage mesh-obj
                                          packer-proto: (packer WaveAffinityPackerProto.)
                                          trigger-every: (every-n 1))
  (.o name: 'speculative-wave-affinity-packer-stage
      trigger-every: every-n
      strata-mesh: mesh-obj
      wave-packer: packer
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .pack!:
        (lambda (pending-reqs)
          (let ((plan (.call packer .pack-wave pending-reqs))
                (cmd  (make-plane2-residency-cmd mesh-obj +stratum-native-zero-copy+ 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (hash-put! plan "contract_verified" #t)
            plan))))

;;; =========================================================================
;;; 6. Plane-2 Mass-Preserving Dynamic Top-K Policy (`REQ-EMMU-45`)
;;; =========================================================================

(def DynamicTopKPolicyProto.
  (.o (:: @ [])
      k-min: 4
      k-max: 8
      mass-threshold-bps: 9000
      .policy-ok?:
        (lambda ()
          (and (>= k-max 1) (<= k-max 16)
               (>= k-min 1) (<= k-min k-max)
               (>= mass-threshold-bps 5000) (<= mass-threshold-bps 10000)))
      .select-k-eff:
        (lambda (sorted-weights-bps)
          ;; `sorted-weights-bps` is descending list of integer bps summing to 10000.
          (unless (.call @ .policy-ok?)
            (error "Invalid DynamicTopKPolicyProto bounds"))
          (if (or (= mass-threshold-bps 10000) (= k-min k-max))
            (hash ("k_eff" k-max)
                  ("retained_mass_bps" 10000)
                  ("pruned_count" 0))
            (let lp ((ws sorted-weights-bps) (idx 1) (cum 0))
              (if (null? ws)
                (hash ("k_eff" k-max)
                      ("retained_mass_bps" cum)
                      ("pruned_count" 0))
                (let ((ncum (+ cum (car ws))))
                  (if (and (>= idx k-min) (>= ncum mass-threshold-bps))
                    (hash ("k_eff" idx)
                          ("retained_mass_bps" ncum)
                          ("pruned_count" (- k-max idx)))
                    (lp (cdr ws) (+ idx 1) ncum)))))))))

(def (make-adaptive-topk-policy-stage mesh-obj
                                      policy-proto: (pol DynamicTopKPolicyProto.)
                                      trigger-every: (every-n 1))
  (.o name: 'adaptive-dynamic-topk-policy-stage
      trigger-every: every-n
      strata-mesh: mesh-obj
      dynk-policy: pol
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .decide!:
        (lambda (sorted-weights-bps)
          (let ((dec (.call pol .select-k-eff sorted-weights-bps))
                (cmd (make-plane2-residency-cmd mesh-obj +stratum-native-zero-copy+ 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (hash-put! dec "contract_verified" #t)
            dec))))

;;; =========================================================================
;;; 7. Plane-2 GPU Super32 Flash-Attention & Unified Layer Policy (`REQ-EMMU-46..47`)
;;; =========================================================================

(def Super32AttnPolicyProto.
  (.o (:: @ [])
      block-tokens: 32
      sink-blocks: 2
      local-blocks: 2
      max-blocks: 2048
      fp16-xnorm-direct?: #t
      .eligible?:
        (lambda (block-domain wave-domain seq-ver)
          (and (> wave-domain 0)
               (= block-domain wave-domain)
               (= (bitwise-and seq-ver 3) 0)))
      .admit-block?:
        (lambda (block-domain wave-domain seq-ver blk-idx n-blocks interval-ub threshold)
          ;; Fail-closed: Weaver tenant + 2-bit Seqlock BEFORE sink/local pinning!
          (and (.call @ .eligible? block-domain wave-domain seq-ver)
               (> n-blocks 0) (< blk-idx n-blocks) (<= n-blocks max-blocks)
               (or (< blk-idx sink-blocks)
                   (>= (+ blk-idx local-blocks) n-blocks)
                   (>= interval-ub threshold))))
      .plan-ok?:
        (lambda (batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
          (and (> batch-tokens 0) (<= batch-tokens 512)
               (> n-q-heads 0) (> n-kv-heads 0) (<= n-kv-heads n-q-heads)
               (= (modulo n-q-heads n-kv-heads) 0)
               (> n-blocks 0) (<= n-blocks max-blocks)
               (or (= head-dim 64) (= head-dim 128) (= head-dim 256))
               (> wave-domain 0)))))

(def (make-super32-unified-layer-stage mesh-obj
                                       attn-policy: (apol Super32AttnPolicyProto.)
                                       trigger-every: (every-n 1))
  (.o name: 'gpu-super32-unified-layer-stage
      trigger-every: every-n
      strata-mesh: mesh-obj
      attn-policy: apol
      .should-fire?:
        (lambda (ctx event-seq)
          (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .verify-and-bind!:
        (lambda (batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
          (unless (.call apol .plan-ok? batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
            (error "Invalid Super32 GPU Attention plan bounds"))
          (let ((cmd (make-plane2-residency-cmd mesh-obj +stratum-native-zero-copy+ 2)))
            (.call ResidencyBoundaryContract. .validate-command! cmd)
            (hash ("super32_plan_ok" #t)
                  ("fp16_xnorm_direct" (.@ apol fp16-xnorm-direct?))
                  ("single_cb_host_syncs" 0)
                  ("contract_verified" #t))))))
