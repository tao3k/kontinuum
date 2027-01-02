;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy
;;;
;;; Constitutional Law 29 — Cross-Turn Global Longest-Prefix Discovery (`K..1`),
;;; GPU-Zero Async Cold-Reload Lookahead Pipelining, & Scan-Resistant
;;; Frequency-Protected Bounded Host-RAM Tiering Pure Policy
;;; (`CrossTurnPrefixReloadPolicy.`).
;;;
;;; Formally verified in:
;;;   - `CrossTurnLongestPrefixAsyncReloadAndScanResistantTieringSafety.lean`
;;;     (`CT-1a..1d`, `[RED-NEG-CT-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsCrossTurnPrefixAsyncReloadTieringSpec.lean`
;;;     (`41/41`, `94/94` Lean, `96` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-multi-stratum-composition-policy.ss"
        "epistemic-topology-kv-tiered-eviction-policy.ss")

(export
  +cross-turn-default-protected-reuse-threshold+
  +cross-turn-default-max-inflight-reload-bytes+
  (struct-out cross-turn-prefix-probe)
  (struct-out cross-turn-prefix-resolution)
  (struct-out async-cold-reload-fence-spec)
  (struct-out async-cold-reload-verdict)
  (struct-out scan-resistant-eviction-candidate)
  (struct-out scan-resistant-eviction-plan)
  CrossTurnPrefixReloadPolicy.
  cross-turn-enumerate-descending-prefixes
  cross-turn-select-longest-prefix
  async-cold-reload-evaluate-fence
  scan-resistant-classify-tier
  scan-resistant-plan-eviction
  cross-turn-prefix-reload-slot-dependencies)

(def +cross-turn-default-protected-reuse-threshold+ 2)
(def +cross-turn-default-max-inflight-reload-bytes+ 536870912) ;; 512 MiB host staging cap

;; ============================================================================
;; 1. Declarative Value Records (`CT-1a..1d`)
;; ============================================================================

(defstruct cross-turn-prefix-probe
  ((tenant-id       : :string)
   (cone-id         : :string)
   (prefix-ids      : :list)
   (prefix-len      : :fixnum)
   (in-host-ram?    : :boolean)
   (async-ready?    : :boolean)
   (on-disk-commit? : :boolean)
   (epoch-ok?       : :boolean)
   (dred-clean?     : :boolean)
   (sha256-ok?      : :boolean)
   (host-bytes      : :integer))
  transparent: #t
  final: #t)

(defstruct cross-turn-prefix-resolution
  ((found?        : :boolean)
   (source        : :symbol)   ;; 'host-ram | 'async-reload-ready | 'disk-cold-reload | 'none
   (cone-id       : :t)        ;; string or #f
   (prefix-ids    : :list)
   (prefix-len    : :fixnum)
   (fg-disk-bytes : :integer)
   (reason        : :symbol))
  transparent: #t
  final: #t)

(defstruct async-cold-reload-fence-spec
  ((tenant-id             : :string)
   (cone-id               : :string)
   (ordered-ids           : :list)
   (expected-epoch        : :fixnum)
   (expected-tokens-sha256 : :string)
   (host-bytes            : :integer))
  transparent: #t
  final: #t)

(defstruct async-cold-reload-verdict
  ((commit-allowed? : :boolean)
   (reason          : :symbol))
  transparent: #t
  final: #t)

(defstruct scan-resistant-eviction-candidate
  ((tenant-id       : :string)
   (cone-id         : :string)
   (host-bytes      : :integer)
   (last-access-seq : :fixnum)
   (reuse-count     : :fixnum)
   (non-leaf-parent? : :boolean)
   (disk-committed? : :boolean))
  transparent: #t
  final: #t)

(defstruct scan-resistant-eviction-plan
  ((admitted?             : :boolean)
   (needs-spill-flush?    : :boolean)
   (victim-cone-ids       : :list)
   (probationary-evicted  : :fixnum)
   (protected-evicted     : :fixnum)
   (reclaimed-bytes       : :integer)
   (next-tenant-host-bytes : :integer)
   (reason                : :symbol))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototype (`CrossTurnPrefixReloadPolicy. @ TopologyKvTieredEvictionPolicy.`)
;; ============================================================================

(.def (CrossTurnPrefixReloadPolicy. @ TopologyKvTieredEvictionPolicy.)
  policy-id:                         'constitutional-law-cross-turn-prefix-async-reload-tiering
  enable-cross-turn-longest-prefix?: #t
  enable-gpu-zero-async-reload?:     #t
  enable-scan-resistant-tiering?:    #t
  protected-reuse-threshold:         +cross-turn-default-protected-reuse-threshold+
  max-inflight-reload-host-bytes:    +cross-turn-default-max-inflight-reload-bytes+
  forbid-reload-gpu-handles?:        #t
  forbid-suboptimal-intra-override?: #t
  require-double-checked-reload-fence?: #t)

;; ============================================================================
;; 3. Pure Internal Helpers (Total, Deterministic, Zero I/O)
;; ============================================================================

(def (%take-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%any-id-defeated? (ids : :list) (defeated-ids : :list)) => :boolean
  (let lp ((r ids))
    (cond
      ((null? r) #f)
      ((member (car r) defeated-ids) #t)
      (else (lp (cdr r))))))

(def (%probe-fence-valid? (req-tenant : :string) (pr : cross-turn-prefix-probe)) => :boolean
  (and (string=? (cross-turn-prefix-probe-tenant-id pr) req-tenant)
       (cross-turn-prefix-probe-epoch-ok? pr)
       (cross-turn-prefix-probe-dred-clean? pr)
       (cross-turn-prefix-probe-sha256-ok? pr)))

(def (%insert-cand-by-seq (c : scan-resistant-eviction-candidate) (sorted : :list)) => :list
  (if (null? sorted)
    (list c)
    (let* ((h (:- (car sorted) scan-resistant-eviction-candidate))
           (s1 (scan-resistant-eviction-candidate-last-access-seq c))
           (s2 (scan-resistant-eviction-candidate-last-access-seq h)))
      (if (or (fx< s1 s2)
              (and (fx= s1 s2)
                   (string<? (scan-resistant-eviction-candidate-cone-id c)
                             (scan-resistant-eviction-candidate-cone-id h))))
        (cons c sorted)
        (cons h (%insert-cand-by-seq c (cdr sorted)))))))

(def (%sort-cands-by-seq (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r) (%insert-cand-by-seq (:- (car r) scan-resistant-eviction-candidate) acc)))))

;; ============================================================================
;; 4. CLOS-MOP Generics & Methods (`CT-1a..1d`)
;; ============================================================================

(.defgeneric cross-turn-enumerate-descending-prefixes (policy ordered-ids))
(.defgeneric cross-turn-select-longest-prefix (policy req-tenant probes))
(.defgeneric async-cold-reload-evaluate-fence
  (policy fence req-tenant live-epoch live-defeated-ids actual-tsha gpu-handles-held spec-gpu-bytes))
(.defgeneric scan-resistant-classify-tier (policy candidate))
(.defgeneric scan-resistant-plan-eviction
  (policy req-tenant admit-cone-id admit-bytes max-cap all-candidates))

;; `CT-1a`: Generate exact descending prefix list `[(e1..eK), (e1..eK-1), ..., (e1)]`.
(.defmethod (cross-turn-enumerate-descending-prefixes
              (p (prototype CrossTurnPrefixReloadPolicy.))
              ordered-ids)
  (let ((k (length ordered-ids)))
    (let lp ((len k) (acc '()))
      (if (fx<= len 0)
        (reverse acc)
        (let ((pids (%take-n ordered-ids len)))
          (lp (fx- len 1)
              (cons (cons (multi-stratum-cone-id-for-ids p pids) pids) acc)))))))

;; `CT-1a`: Select the strictly longest valid prefix across Host-RAM / async-ready
;; (`fg-disk-bytes = 0`), falling back to longest valid disk-committed prefix ONLY
;; if no hot/async-ready prefix of equal or greater length exists!
(.defmethod (cross-turn-select-longest-prefix
              (p (prototype CrossTurnPrefixReloadPolicy.))
              req-tenant probes)
  (let* ((en? (.@ p enable-cross-turn-longest-prefix?))
         (best-hot  #f)
         (best-disk #f))
    (when en?
      (for-each
        (lambda (raw-pr)
          (let ((pr (:- raw-pr cross-turn-prefix-probe)))
            (when (%probe-fence-valid? req-tenant pr)
              (cond
                ((or (cross-turn-prefix-probe-in-host-ram? pr)
                     (cross-turn-prefix-probe-async-ready? pr))
                 (when (or (not best-hot)
                           (fx> (cross-turn-prefix-probe-prefix-len pr)
                                (cross-turn-prefix-probe-prefix-len best-hot))
                           (and (fx= (cross-turn-prefix-probe-prefix-len pr)
                                     (cross-turn-prefix-probe-prefix-len best-hot))
                                (cross-turn-prefix-probe-in-host-ram? pr)
                                (not (cross-turn-prefix-probe-in-host-ram? best-hot))))
                   (set! best-hot pr)))
                ((cross-turn-prefix-probe-on-disk-commit? pr)
                 (when (or (not best-disk)
                           (fx> (cross-turn-prefix-probe-prefix-len pr)
                                (cross-turn-prefix-probe-prefix-len best-disk)))
                   (set! best-disk pr)))))))
        probes))
    (cond
      ((and best-hot
            (or (not best-disk)
                (fx>= (cross-turn-prefix-probe-prefix-len best-hot)
                      (cross-turn-prefix-probe-prefix-len best-disk))))
       (let ((src (if (cross-turn-prefix-probe-in-host-ram? best-hot)
                    'host-ram
                    'async-reload-ready)))
         (make-cross-turn-prefix-resolution
           #t src
           (cross-turn-prefix-probe-cone-id best-hot)
           (cross-turn-prefix-probe-prefix-ids best-hot)
           (cross-turn-prefix-probe-prefix-len best-hot)
           0
           (if (eq? src 'host-ram)
             'ok-cross-turn-host-ram-hit
             'ok-cross-turn-async-reload-hit))))
      (best-disk
       (make-cross-turn-prefix-resolution
         #t 'disk-cold-reload
         (cross-turn-prefix-probe-cone-id best-disk)
         (cross-turn-prefix-probe-prefix-ids best-disk)
         (cross-turn-prefix-probe-prefix-len best-disk)
         (cross-turn-prefix-probe-host-bytes best-disk)
         'ok-cross-turn-disk-cold-prefix))
      (else
       (make-cross-turn-prefix-resolution #f 'none #f '() 0 0 'miss-no-valid-prefix)))))

;; `CT-1b`: Strict double-checked commit gate for GPU-zero async cold reload!
(.defmethod (async-cold-reload-evaluate-fence
              (p (prototype CrossTurnPrefixReloadPolicy.))
              fence req-tenant live-epoch live-defeated-ids
              actual-tsha gpu-handles-held spec-gpu-bytes)
  (let* ((f     (:- fence async-cold-reload-fence-spec))
         (ftid  (async-cold-reload-fence-spec-tenant-id f))
         (fep   (async-cold-reload-fence-spec-expected-epoch f))
         (foids (async-cold-reload-fence-spec-ordered-ids f))
         (fsha  (async-cold-reload-fence-spec-expected-tokens-sha256 f))
         (max-i (.@ p max-inflight-reload-host-bytes)))
    (cond
      ((and (.@ p forbid-reload-gpu-handles?)
            (or (fx> gpu-handles-held 0) (> spec-gpu-bytes 0)))
       (make-async-cold-reload-verdict #f 'reject-reload-gpu-handle-held))
      ((not (string=? ftid req-tenant))
       (make-async-cold-reload-verdict #f 'reject-cross-tenant-reload-bleed))
      ((and (.@ p enforce-cold-reload-epoch-fence?)
            (not (fx= fep live-epoch)))
       (make-async-cold-reload-verdict #f 'reject-stale-epoch-async-reload))
      ((and (.@ p enforce-cold-reload-dred-fence?)
            (%any-id-defeated? foids live-defeated-ids))
       (make-async-cold-reload-verdict #f 'reject-dred-defeated-async-reload))
      ((not (and (string? actual-tsha) (string=? fsha actual-tsha)))
       (make-async-cold-reload-verdict #f 'reject-sha256-mismatch-async-reload))
      ((> (async-cold-reload-fence-spec-host-bytes f) max-i)
       (make-async-cold-reload-verdict #f 'reject-inflight-reload-cap-exceeded))
      (else
       (make-async-cold-reload-verdict #t 'allow-gpu-zero-async-reload-commit)))))

;; `CT-1c`: Classify Host-RAM entry as `'protected` vs `'probationary`.
(.defmethod (scan-resistant-classify-tier
              (p (prototype CrossTurnPrefixReloadPolicy.))
              candidate)
  (let* ((c   (:- candidate scan-resistant-eviction-candidate))
         (thr (.@ p protected-reuse-threshold)))
    (if (or (fx>= (scan-resistant-eviction-candidate-reuse-count c) thr)
            (scan-resistant-eviction-candidate-non-leaf-parent? c))
      'protected
      'probationary)))

;; `CT-1c..1d`: Scan-resistant 2-tier spill-before-evict planner (strictly per-tenant!).
(.defmethod (scan-resistant-plan-eviction
              (p (prototype CrossTurnPrefixReloadPolicy.))
              req-tenant admit-cone-id admit-bytes max-cap all-candidates)
  (let* ((eff-cap (if (> max-cap 0) max-cap (.@ p max-host-radix-bytes-per-tenant)))
         (cur-b   0)
         (rep-b   0)
         (prob-ok '())
         (prot-ok '())
         (uncom-b 0))
    (for-each
      (lambda (raw-c)
        (let ((c (:- raw-c scan-resistant-eviction-candidate)))
          (when (string=? (scan-resistant-eviction-candidate-tenant-id c) req-tenant)
            (let ((hb (scan-resistant-eviction-candidate-host-bytes c)))
              (set! cur-b (+ cur-b hb))
              (if (string=? (scan-resistant-eviction-candidate-cone-id c) admit-cone-id)
                (set! rep-b (+ rep-b hb))
                (if (scan-resistant-eviction-candidate-disk-committed? c)
                  (if (eq? (scan-resistant-classify-tier p c) 'probationary)
                    (set! prob-ok (cons c prob-ok))
                    (set! prot-ok (cons c prot-ok)))
                  (set! uncom-b (+ uncom-b hb))))))))
      all-candidates)
    (let* ((net-cur (- cur-b rep-b))
           (needed  (+ net-cur admit-bytes)))
      (cond
        ((> admit-bytes eff-cap)
         (make-scan-resistant-eviction-plan #f #f '() 0 0 0 cur-b 'reject-entry-exceeds-tenant-cap))
        ((<= needed eff-cap)
         (make-scan-resistant-eviction-plan #t #f '() 0 0 0 needed 'admit-within-cap-no-evict))
        (else
         (let* ((deficit (- needed eff-cap))
                (queue   (if (.@ p enable-scan-resistant-tiering?)
                           (append (%sort-cands-by-seq prob-ok)
                                   (%sort-cands-by-seq prot-ok))
                           (%sort-cands-by-seq (append prob-ok prot-ok)))))
           (let lp ((rem queue) (freed 0) (vics '()) (n-prob 0) (n-prot 0))
             (cond
               ((>= freed deficit)
                (make-scan-resistant-eviction-plan
                  #t #f (reverse vics) n-prob n-prot freed
                  (+ (- net-cur freed) admit-bytes)
                  (if (fx= n-prot 0)
                    'admit-scan-resistant-probationary-evict
                    'admit-scan-resistant-mixed-evict)))
               ((null? rem)
                (make-scan-resistant-eviction-plan
                  #f (> uncom-b 0) '() 0 0 0 cur-b
                  (if (> uncom-b 0)
                    'defer-spill-before-evict-uncommitted
                    'reject-insufficient-evictable-headroom)))
               (else
                (let* ((c    (:- (car rem) scan-resistant-eviction-candidate))
                       (tier (scan-resistant-classify-tier p c)))
                  (lp (cdr rem)
                      (+ freed (scan-resistant-eviction-candidate-host-bytes c))
                      (cons (scan-resistant-eviction-candidate-cone-id c) vics)
                      (if (eq? tier 'probationary) (fx+ n-prob 1) n-prob)
                      (if (eq? tier 'protected)    (fx+ n-prot 1) n-prot))))))))))))

;; MOP dependency introspection for Constitutional Law 29 policy slots.
(def (cross-turn-prefix-reload-slot-dependencies
       (policy : :t := CrossTurnPrefixReloadPolicy.)) => :list
  (let-values (((_res deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-id)
                          (.@ policy enable-cross-turn-longest-prefix?)
                          (.@ policy enable-gpu-zero-async-reload?)
                          (.@ policy enable-scan-resistant-tiering?)
                          (.@ policy protected-reuse-threshold)
                          (.@ policy max-inflight-reload-host-bytes)
                          (.@ policy forbid-reload-gpu-handles?)
                          (.@ policy forbid-suboptimal-intra-override?)
                          (.@ policy require-double-checked-reload-fence?))))))
    deps))
