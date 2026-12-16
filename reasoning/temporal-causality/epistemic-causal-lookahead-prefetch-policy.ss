;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
;;;
;;; Constitutional Law 23 — Pure POO/CLOS-MOP Policy for Zero-Copy Streaming
;;; `KONTSLB1` Framing & Causal-Graph (`Org/GQL`) GPU-Zero Asynchronous
;;; Lookahead Tier-2 Prefetching.
;;;
;;; Pure Functional Reasoning Layer (`0` `runtime/*` imports, `0` I/O, `0` Org parser):
;;;   - `ZP-1a` : Bounded auxiliary streaming transfer buffer (`<= 4 MiB`, `O(1)` copy RAM).
;;;   - `ZP-1b` : 64-byte header pre-rejection BEFORE payload allocation (`0 B` on corrupt).
;;;   - `CP-2a` : Causal-Graph (`:AFTER:` / `:DEPENDS_ON:`) lookahead candidate admission
;;;               (non-resident, non-defeated, UMA-bounded, host-prefetch-budget-bounded,
;;;               strictly `speculative_gpu_bytes = 0`).
;;;   - `CP-2b` : GPU-Zero thread isolation & leak-free cancellation / misprediction.
;;;   - `CP-2c` : Commit-time 7-axis cryptographic + freshness promotion gate (anti-stale,
;;;               anti-zombie, cross-model / cross-tenant / `GDN` recurrent fail-closed).
;;;   - `CP-2d` : Foreground NVMe read & SHA-256 elimination (`fg_disk_read_bytes = 0`,
;;;               `fg_sha256_bytes = 0`) on Causal Lookahead Hit.
;;;   - `CP-2e` : Hybrid `GDN + SWA` recurrent completeness & `Super32` prefix conservation.
;;;
;;; Formally verified BEFORE implementation in:
;;;   - Pure Lean 4: `dev/proofs/lean/InferenceContextSystem/StreamingKontslbAndCausalLookaheadPrefetchSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint`: `dev/proofs/lean/QuintProjection/IcsStreamingKontslbCausalLookaheadSpec.lean`

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-prefix-floor-tiered-disk-policy.ss")

(export
  +kslab-hdr-bytes+
  +kslab-stream-chunk-cap+
  (struct-out stream-kslab-header-probe)
  (struct-out stream-kslab-header-decision)
  (struct-out causal-lookahead-candidate-plan)
  (struct-out causal-prefetch-fence-record)
  (struct-out causal-prefetch-promotion-plan)
  streaming-kslab-header-admit
  causal-lookahead-select-candidate
  causal-lookahead-evaluate-promotion
  streaming-kslab-admit-header
  causal-lookahead-pick-candidate
  causal-lookahead-evaluate-promote
  StreamingKontslbCodecPolicy.
  CausalLookaheadPrefetchPolicy.
  causal-lookahead-policy-slot-dependencies)

(def +kslab-hdr-bytes+        64)
(def +kslab-stream-chunk-cap+ 4194304) ;; 4 MiB bounded auxiliary streaming transfer cap

(defstruct stream-kslab-header-probe
  ((regular-file?  : :boolean)
   (magic-ok?      : :boolean)
   (version        : :fixnum)
   (file-bytes     : :integer)
   (declared-len   : :integer)
   (max-slab-bytes : :integer))
  transparent: #t
  final: #t)

(defstruct stream-kslab-header-decision
  ((admit?      : :boolean)
   (reason      : :symbol)
   (alloc-bytes : :integer)
   (chunk-bytes : :fixnum))
  transparent: #t
  final: #t)

(defstruct causal-lookahead-candidate-plan
  ((launch?               : :boolean)
   (reason                : :symbol)
   (candidate-entity-id   : :string)
   (est-slab-bytes        : :integer)
   (speculative-gpu-bytes : :integer))
  transparent: #t
  final: #t)

(defstruct causal-prefetch-fence-record
  ((slot-gen              : :fixnum)
   (model-digest          : :string)
   (arch-fp               : :fixnum)
   (kv-dtype              : :string)
   (tenant-id             : :string)
   (graph-epoch           : :fixnum)
   (entity-id             : :string)
   (tokens-sha256         : :string)
   (sha256-verified?      : :boolean)
   (emkv-header-valid?    : :boolean)
   (recur-buf-count       : :fixnum)
   (host-bytes            : :integer)
   (speculative-gpu-bytes : :integer))
  transparent: #t
  final: #t)

(defstruct causal-prefetch-promotion-plan
  ((decision              : :symbol) ;; 'promote-zero-fg-io | 'reject-stale-or-defeated | 'discard-mispredicted | 'no-prefetch-available
   (reason                : :symbol)
   (fg-disk-read-bytes    : :integer)
   (fg-sha256-bytes       : :integer)
   (speculative-gpu-bytes : :integer))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Streaming `KONTSLB1` Header Pre-Validation (`ZP-1a`, `ZP-1b`, `[RED-NEG-CL-7]`)
;; ============================================================================

(def (streaming-kslab-header-admit
       (probe : stream-kslab-header-probe)
       chunk-cap: (chunk-cap : :fixnum := +kslab-stream-chunk-cap+))
  => stream-kslab-header-decision
  (using (p probe :- stream-kslab-header-probe)
    (let ((eff-chunk (fxmax 4096 (fxmin +kslab-stream-chunk-cap+ (fxmax 1 chunk-cap)))))
      (cond
        ((not p.regular-file?)
         (make-stream-kslab-header-decision #f 'non-regular-or-symlink-rejected 0 eff-chunk))
        ((not p.magic-ok?)
         (make-stream-kslab-header-decision #f 'kontslb-magic-mismatch 0 eff-chunk))
        ((not (fx= p.version 1))
         (make-stream-kslab-header-decision #f 'kontslb-version-mismatch 0 eff-chunk))
        ((< p.file-bytes +kslab-hdr-bytes+)
         (make-stream-kslab-header-decision #f 'kontslb-truncated-header 0 eff-chunk))
        ((< p.declared-len 0)
         (make-stream-kslab-header-decision #f 'kontslb-negative-payload-len 0 eff-chunk))
        ((not (= p.file-bytes (+ +kslab-hdr-bytes+ p.declared-len)))
         (make-stream-kslab-header-decision #f 'kontslb-file-size-mismatch 0 eff-chunk))
        ((> p.declared-len p.max-slab-bytes)
         (make-stream-kslab-header-decision #f 'kontslb-exceeds-max-slab-bytes 0 eff-chunk))
        (else
         (make-stream-kslab-header-decision
           #t 'kontslb-stream-header-admitted p.declared-len
           (min eff-chunk (max 1 p.declared-len))))))))

;; ============================================================================
;; 2. Causal-Graph (`Org/GQL` `:AFTER:`) Lookahead Selection (`CP-2a`, `[RED-NEG-CL-1..2]`)
;; ============================================================================

(def (%str-member? (s : :string) (xs : :list)) => :boolean
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((and (string? (car cur)) (string=? (:- (car cur) :string) s)) #t)
      (else (lp (cdr cur))))))

(def (%assoc-size (eid : :string) (size-alist : :list)) => :integer
  (let lp ((cur size-alist))
    (cond
      ((null? cur) 0)
      ((and (pair? (car cur)) (string? (caar cur)) (string=? (:- (caar cur) :string) eid))
       (:- (cdar cur) :integer))
      (else (lp (cdr cur))))))

;; Deterministically selects the first admissible causal successor `(current -> dst)`
;; from `Org/GQL` `:AFTER:` / `:DEPENDS_ON:` edges (preserving causal precedence order),
;; rejecting:
;;   - already Tier-1 UMA resident entities (zero redundant NVMe I/O),
;;   - `DefeatClosure` (`DRed`) defeated entities (`[RED-NEG-CL-1]`),
;;   - oversized entities exceeding `max-uma-bytes` or `max-prefetch-host-bytes` (`[RED-NEG-CL-2]`),
;; while strictly guaranteeing `speculative-gpu-bytes = 0` (`CP-2b`)!
(def (causal-lookahead-select-candidate
       (current-entity-id        : :string)
       (causal-edges             : :list)   ;; list of `(src-id . dst-id)`
       (resident-ids             : :list)   ;; list of entity-id strings in Tier-1 UMA
       (defeated-ids             : :list)   ;; list of `DefeatClosure` defeated entity-id strings
       (entity-size-alist        : :list)   ;; alist of `(entity-id . est-slab-bytes)`
       (max-uma-bytes            : :integer)
       (max-prefetch-host-bytes  : :integer)
       (active-prefetch-bytes    : :integer))
  => causal-lookahead-candidate-plan
  (let ((outgoing
          (let lp ((xs causal-edges) (acc '()))
            (cond
              ((null? xs) (reverse acc))
              ((and (pair? (car xs))
                    (string? (caar xs))
                    (string? (cdar xs))
                    (string=? (:- (caar xs) :string) current-entity-id))
               (lp (cdr xs) (cons (:- (cdar xs) :string) acc)))
              (else (lp (cdr xs) acc))))))
    (if (null? outgoing)
      (make-causal-lookahead-candidate-plan #f 'no-causal-outgoing-edge "" 0 0)
      (let lp ((cands outgoing) (saw-defeated? #f) (saw-resident? #f) (saw-oversized? #f))
        (if (null? cands)
          (make-causal-lookahead-candidate-plan
            #f
            (cond
              (saw-defeated?  'causal-successor-defeated-rejected)
              (saw-oversized? 'causal-successor-exceeds-budget-rejected)
              (saw-resident?  'causal-successor-already-tier1-resident)
              (else           'no-admissible-causal-successor))
            "" 0 0)
          (let* ((cid (:- (car cands) :string))
                 (est (%assoc-size cid entity-size-alist)))
            (cond
              ((string=? cid current-entity-id)
               (lp (cdr cands) saw-defeated? saw-resident? saw-oversized?))
              ((%str-member? cid defeated-ids)
               (lp (cdr cands) #t saw-resident? saw-oversized?))
              ((%str-member? cid resident-ids)
               (lp (cdr cands) saw-defeated? #t saw-oversized?))
              ((or (<= est 0)
                   (> est max-uma-bytes)
                   (> (+ active-prefetch-bytes est) max-prefetch-host-bytes))
               (lp (cdr cands) saw-defeated? saw-resident? #t))
              (else
               (make-causal-lookahead-candidate-plan
                 #t 'causal-lookahead-candidate-admitted cid est 0)))))))))

;; ============================================================================
;; 3. Commit-Time 7-Axis Freshness Promotion Gate (`CP-2b..2e`, `[RED-NEG-CL-3..6]`)
;; ============================================================================

(def (causal-lookahead-evaluate-promotion
       (slot-stage      : :symbol) ;; 'empty | 'in-flight | 'ready
       fence-opt                   ;; #f or `causal-prefetch-fence-record`
       (live-gen        : :fixnum)
       (live-q          : tier-disk-live-query)
       (entity-defeated? : :boolean))
  => causal-prefetch-promotion-plan
  (cond
    ((or (eq? slot-stage 'empty) (not (causal-prefetch-fence-record? fence-opt)))
     (make-causal-prefetch-promotion-plan
       'no-prefetch-available 'prefetch-slot-empty 0 0 0))
    (else
     (using ((f (:- fence-opt causal-prefetch-fence-record) :- causal-prefetch-fence-record)
             (q live-q :- tier-disk-live-query))
       (cond
         ((not (fx= f.speculative-gpu-bytes 0))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-gpu-zero-invariant-violated 0 0 0))
         ((not (fx= f.slot-gen live-gen))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-generation-stale 0 0 0))
         ((not (string=? f.entity-id q.entity-id))
          (make-causal-prefetch-promotion-plan
            'discard-mispredicted 'causal-lookahead-mispredicted 0 0 0))
         ((eq? slot-stage 'in-flight)
          (make-causal-prefetch-promotion-plan
            'no-prefetch-available 'prefetch-still-in-flight 0 0 0))
         (entity-defeated?
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-entity-defeated-inflight 0 0 0))
         ((not f.sha256-verified?)
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-sha256-unverified 0 0 0))
         ((not f.emkv-header-valid?)
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-emkv2-header-invalid 0 0 0))
         ((not (string=? f.model-digest q.model-digest))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-model-digest-mismatch 0 0 0))
         ((not (fx= f.arch-fp q.arch-fp))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-arch-fp-mismatch 0 0 0))
         ((not (string=? f.kv-dtype q.kv-dtype))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-kv-dtype-mismatch 0 0 0))
         ((not (string=? f.tenant-id q.tenant-id))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-tenant-mismatch 0 0 0))
         ((not (fx= f.graph-epoch q.graph-epoch))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-graph-epoch-stale 0 0 0))
         ((not (string=? f.tokens-sha256 q.tokens-sha256))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-tokens-sha256-mismatch 0 0 0))
         ((not (fx= f.recur-buf-count q.expected-recur-bufs))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-recur-buf-count-mismatch 0 0 0))
         ((and q.has-gdn? (fx<= f.recur-buf-count 0))
          (make-causal-prefetch-promotion-plan
            'reject-stale-or-defeated 'prefetch-gdn-missing-recurrent-state 0 0 0))
         (else
          ;; Verified `Ready` causal prefetch matches all 7 axes + freshness!
          ;; Foreground NVMe read = 0 B, foreground SHA-256 = 0 B, speculative GPU = 0 B!
          (make-causal-prefetch-promotion-plan
            'promote-zero-fg-io 'causal-lookahead-hit-zero-fg-io 0 0 0)))))))

;; ============================================================================
;; 4. Pure POO / CLOS-MOP Prototypes & Slot Dependency Traceability
;; ============================================================================

(.def StreamingKontslbCodecPolicy.
  feature-name:                'constitutional-law-streaming-kontslb-codec-policy
  header-bytes:                +kslab-hdr-bytes+
  stream-chunk-cap-bytes:      +kslab-stream-chunk-cap+
  prereject-before-alloc?:     #t
  zero-intermediate-slab-copy?: #t
  .admit-header:               streaming-kslab-header-admit)

(.def (CausalLookaheadPrefetchPolicy. @ [ThreeTierDiskSlabPolicy.])
  feature-name:                  'constitutional-law-causal-lookahead-prefetch-policy
  streaming-codec-policy:        StreamingKontslbCodecPolicy.
  gpu-zero-speculative-prefetch?: #t
  defeat-fenced-lookahead?:      #t
  commit-time-seven-axis-recheck?: #t
  max-in-flight-prefetch-slots:  1
  .select-candidate:             causal-lookahead-select-candidate
  .evaluate-promotion:           causal-lookahead-evaluate-promotion)

(.defgeneric streaming-kslab-admit-header (policy probe))
(without-observation
  (lambda ()
    (.defmethod (streaming-kslab-admit-header (policy (prototype StreamingKontslbCodecPolicy.)) probe)
      (let ((cap (.@ policy stream-chunk-cap-bytes)))
        (streaming-kslab-header-admit probe chunk-cap: cap)))))

(.defgeneric causal-lookahead-pick-candidate
  (policy cur-id edges res-ids def-ids size-alist max-uma max-host act-host))
(without-observation
  (lambda ()
    (.defmethod (causal-lookahead-pick-candidate
                  (policy (prototype CausalLookaheadPrefetchPolicy.))
                  cur-id edges res-ids def-ids size-alist max-uma max-host act-host)
      (let ((sel-fn (.@ policy .select-candidate)))
        (sel-fn cur-id edges res-ids def-ids size-alist max-uma max-host act-host)))))

(.defgeneric causal-lookahead-evaluate-promote (policy stage fence-opt live-gen live-q defeated?))
(without-observation
  (lambda ()
    (.defmethod (causal-lookahead-evaluate-promote
                  (policy (prototype CausalLookaheadPrefetchPolicy.))
                  stage fence-opt live-gen live-q defeated?)
      (let ((ev-fn (.@ policy .evaluate-promotion)))
        (ev-fn stage fence-opt live-gen live-q defeated?)))))

(def (causal-lookahead-policy-slot-dependencies)
  (let-values (((_res obs)
                (trace-slot-dependencies
                  (lambda ()
                    (let* ((sp   (.@ CausalLookaheadPrefetchPolicy. streaming-codec-policy))
                           (cap  (.@ sp stream-chunk-cap-bytes))
                           (gz?  (.@ CausalLookaheadPrefetchPolicy. gpu-zero-speculative-prefetch?))
                           (df?  (.@ CausalLookaheadPrefetchPolicy. defeat-fenced-lookahead?))
                           (rc?  (.@ CausalLookaheadPrefetchPolicy. commit-time-seven-axis-recheck?)))
                      (list cap gz? df? rc?))))))
    obs))
