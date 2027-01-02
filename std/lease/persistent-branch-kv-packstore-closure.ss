;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/persistent-branch-kv-packstore-closure
;;;
;;; Pure algebraic gates for:
;;;   - `PB-1`: 6-Axis Cryptographic & Topology-Verified Tier-2 Disk `EMKV2`
;;;     Branch Hydration (`model-fp`, `arch-fp`, `cut+fold+tokens`, `epoch`,
;;;     `tenant`, `cert`, `SHA-256`, and `GDN`-complete recurrent payload fence);
;;;   - `PB-2`: 1-CB Dual-Target (`Live + Tier-1`) vs Direct-to-Live (`0 B` Tier-1)
;;;     UMA Budget Degradation & Zero-Leak Reusable Staging Conservation;
;;;   - `PB-3`: Dual-Tier (`GPU + Disk`) `DRed` Blast-Cone Eviction & Monotone
;;;     Zero-Eviction Preservation;
;;;   - `PB-4`: Anchor-Fenced Recurrent Tail Coalescing (`<= 2` prefill calls,
;;;     `0-ULP` exact token conservation, interior `gdn-slot = -1` LCP safety);
;;;   - `PB-5`: Partial-Residency Recurrent Split-MoE `Cold-FPV` Anti-Tax Gate;
;;;   - `PB-6`: Cross-Session Signed Topic-Expert Sediment Co-Hydration Gate.
;;;
;;; Bit-identical to Pure Lean 4
;;; `PersistentBranchKvPackstoreAndRecurrentCoalesceSafety.lean` (`0 sorry`, `0 axiom`)
;;; and `LeanPoo.Quint` `IcsPersistentBranchKvPackstoreSpec.lean`.
;;;
;;; Strictly pure `Std.Lease`: ZERO higher-layer imports, ZERO C/FFI, ZERO I/O.

(import (only-in :clan/poo/object .def))

(export
  (struct-out pb-persistent-branch-key)
  (struct-out pb-recurrent-coalesce-plan)
  pb-disk-hydrate-key-admissible?
  pb-select-hydrate-mount-mode
  pb-gpu-stage-and-tier1-conserved?
  pb-dred-dual-tier-evict-branch?
  pb-recurrent-tail-coalesce-plan
  pb-lcp-boundary-admissible?
  pb-partial-residency-recurrent-cold-fpv-budget
  pb-sediment-hydrate-admissible?
  PersistentBranchKvPackstoreClosure.)

(declare (block) (standard-bindings) (extended-bindings))

;; Six-axis cryptographic + topology identity for a persistent Tier-2 `.kslab` branch bundle.
(defstruct pb-persistent-branch-key
  ((model-fp     : :integer)
   (arch-fp      : :integer)
   (cut-digest   : :integer)
   (fold-digest  : :integer)
   (tok-sha256   : :string)
   (corpus-epoch : :fixnum)
   (tenant-tag   : :fixnum)
   (cert-digest  : :fixnum))
  transparent: #t
  final: #t)

;; Execution plan for `PB-4` Anchor-Fenced Recurrent Tail Coalescing.
(defstruct pb-recurrent-coalesce-plan
  ((prefill-calls      : :fixnum)
   (anchor-snap-taken? : :boolean)
   (tip-snap-taken?    : :boolean)
   (interior-gdn-slots : :fixnum)
   (total-secs-covered : :fixnum))
  transparent: #t
  final: #t)

;; `PB-1`: Fail-closed 6-axis + integrity + GDN-completeness disk hydration gate.
(def (pb-disk-hydrate-key-admissible?
       (stored : pb-persistent-branch-key)
       (req : pb-persistent-branch-key)
       (live-epoch : :fixnum)
       (sha256-ok? : :boolean)
       (emkv-plan-ok? : :boolean)
       (has-gdn? : :boolean)
       (n-recur : :fixnum)
       (tok-len : :fixnum)) => :boolean
  (and (= (pb-persistent-branch-key-model-fp stored) (pb-persistent-branch-key-model-fp req))
       (= (pb-persistent-branch-key-arch-fp stored) (pb-persistent-branch-key-arch-fp req))
       (= (pb-persistent-branch-key-cut-digest stored) (pb-persistent-branch-key-cut-digest req))
       (= (pb-persistent-branch-key-fold-digest stored) (pb-persistent-branch-key-fold-digest req))
       (string=? (pb-persistent-branch-key-tok-sha256 stored) (pb-persistent-branch-key-tok-sha256 req))
       (fx= (pb-persistent-branch-key-corpus-epoch stored) live-epoch)
       (fx= (pb-persistent-branch-key-corpus-epoch req) live-epoch)
       (fx= (pb-persistent-branch-key-tenant-tag stored) (pb-persistent-branch-key-tenant-tag req))
       (fx= (pb-persistent-branch-key-cert-digest stored) (pb-persistent-branch-key-cert-digest req))
       sha256-ok?
       emkv-plan-ok?
       (fx> tok-len 0)
       (or (not has-gdn?) (fx> n-recur 0))))

;; `PB-2`: Budget-respecting Dual-Target vs Direct-to-Live 1-CB mount selector.
;; Returns `'reject`, `'dual-target-single-cb`, or `'direct-live-zero-tier1`.
(def (pb-select-hydrate-mount-mode
       (key-ok? : :boolean)
       (bundle-bytes : :integer)
       (tier1-max-bytes : :integer)
       (tier1-max-branches : :fixnum)) => :symbol
  (cond
    ((or (not key-ok?) (<= bundle-bytes 0)) 'reject)
    ((and (<= bundle-bytes tier1-max-bytes) (fx> tier1-max-branches 0)) 'dual-target-single-cb)
    (else 'direct-live-zero-tier1)))

;; `PB-2b`: Exact GPU memory conservation predicate for reusable staging + Tier-1 cache.
(def (pb-gpu-stage-and-tier1-conserved?
       (stage-alloc : :integer) (stage-freed : :integer) (stage-live : :integer)
       (tier1-alloc : :integer) (tier1-freed : :integer) (tier1-live : :integer)) => :boolean
  (and (= (+ stage-live stage-freed) stage-alloc)
       (= (+ tier1-live tier1-freed) tier1-alloc)))

;; `PB-3`: Dual-tier (`GPU + Disk`) `DRed` eviction predicate for one branch.
(def (pb-dred-dual-tier-evict-branch?
       (blast-non-empty? : :boolean)
       (intersects-blast? : :boolean)) => :boolean
  (and blast-non-empty? intersects-blast?))

;; `PB-4`: Compute Anchor-Fenced Recurrent Tail Coalescing plan (`<= 2` prefill calls).
(def (pb-recurrent-tail-coalesce-plan
       (has-gdn? : :boolean)
       (lcp-len : :fixnum)
       (rem-sec-count : :fixnum)) => pb-recurrent-coalesce-plan
  (cond
    ((fx<= rem-sec-count 0)
     (make-pb-recurrent-coalesce-plan 0 #f #f 0 0))
    ((not has-gdn?)
     (make-pb-recurrent-coalesce-plan 1 #f #f (fx- rem-sec-count 1) rem-sec-count))
    ((and (fx= lcp-len 0) (fx>= rem-sec-count 3))
     (make-pb-recurrent-coalesce-plan 2 #t #t (fx- rem-sec-count 2) rem-sec-count))
    ((and (fx> lcp-len 0) (fx>= rem-sec-count 2))
     (make-pb-recurrent-coalesce-plan 1 #f #t (fx- rem-sec-count 1) rem-sec-count))
    (else
     (make-pb-recurrent-coalesce-plan rem-sec-count (fx= lcp-len 0) #t 0 rem-sec-count))))

;; `PB-4c`: Verify `sf-compute-lcp-len require-gdn-slot?: #t` boundary admissibility.
(def (pb-lcp-boundary-admissible?
       (require-gdn? : :boolean)
       (has-valid-gdn-slot? : :boolean)) => :boolean
  (or (not require-gdn?) has-valid-gdn-slot?))

;; `PB-5`: Partial-residency recurrent Split-MoE `Cold-FPV` anti-tax budget gate.
;; Eliminates cold linear speculative batch inflation on partial-residency recurrent Split-MoE
;; (`has-rec? && 0 < env-cap < n-experts`) on unseen queries (`cold-hit-streak == 0`),
;; while leaving warm Trace-JIT, pure-Attention MoE, and dense recurrent models untouched.
(def (pb-partial-residency-recurrent-cold-fpv-budget
       (has-rec? : :boolean)
       (env-cap : :fixnum)
       (n-experts : :fixnum)
       (warm-trace-hit? : :boolean)
       (cold-hit-streak : :fixnum)
       (base-cold-budget : :fixnum)) => :fixnum
  (let ((partial-res? (and (fx> env-cap 0) (fx< env-cap n-experts))))
    (cond
      (warm-trace-hit? base-cold-budget)
      ((and has-rec? partial-res? (fx= cold-hit-streak 0)) 0)
      (else base-cold-budget))))

;; `PB-6`: Fail-closed cross-session topic-expert sediment co-hydration gate.
(def (pb-sediment-hydrate-admissible?
       (stored-model-digest : :integer) (live-model-digest : :integer)
       (stored-tenant-hash : :integer)  (live-tenant-hash : :integer)
       (stored-epoch : :fixnum)         (live-epoch : :fixnum)
       (stored-layers : :fixnum)        (live-layers : :fixnum)
       (stored-experts : :fixnum)       (live-experts : :fixnum)
       (sig-ok? : :boolean)) => :boolean
  (and sig-ok?
       (> stored-model-digest 0)
       (= stored-model-digest live-model-digest)
       (= stored-tenant-hash live-tenant-hash)
       (fx= stored-epoch live-epoch)
       (fx= stored-layers live-layers)
       (fx= stored-experts live-experts)))

(.def PersistentBranchKvPackstoreClosure.
  feature-name:                               'persistent-branch-kv-packstore-and-recurrent-coalesce-closure
  implementation-name:                        'six-axis-disk-hydrate-dual-target-dred-and-anchor-tail-coalesce
  disk-hydrate-key-admissible?:               pb-disk-hydrate-key-admissible?
  select-hydrate-mount-mode:                  pb-select-hydrate-mount-mode
  gpu-stage-and-tier1-conserved?:             pb-gpu-stage-and-tier1-conserved?
  dred-dual-tier-evict-branch?:               pb-dred-dual-tier-evict-branch?
  recurrent-tail-coalesce-plan:               pb-recurrent-tail-coalesce-plan
  lcp-boundary-admissible?:                   pb-lcp-boundary-admissible?
  partial-residency-recurrent-cold-fpv-budget: pb-partial-residency-recurrent-cold-fpv-budget
  sediment-hydrate-admissible?:               pb-sediment-hydrate-admissible?)
