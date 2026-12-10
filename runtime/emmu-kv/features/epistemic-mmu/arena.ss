;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority Epistemic MMU (EMMU) Unified Hybrid State Arena
;;; (`runtime/emmu-kv/features/epistemic-mmu/arena.ss`).

(import :std/interface
        "types.ss"
        "frame.ss"
        "policy.ss"
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/std/algorithms/content-packstore
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-4lane-digest64))

(export (import: "types.ss")
        make-epistemic-mmu-iface
        (struct-out emmu-arena)
        (struct-out emmu-virt-cap)
        (struct-out emmu-read-snap)
        +emmu-phase-free+
        +emmu-phase-plasma+
        +emmu-phase-liquid+
        +emmu-phase-crystalline+
        +emmu-phase-symbolic+
        +emmu-role-spine+
        +emmu-role-scope-hdr+
        +emmu-role-sibling-body+
        +emmu-role-def-use-bridge+
        +emmu-role-tail+
        emmu-arena-create
        emmu-arena-close!
        emmu-arena-planes-disjoint?
        emmu-domain-from-kv-scope
        emmu-split-merkle
        emmu-publish!
        emmu-pcore-read
        emmu-shadow-price
        emmu-pricing-sweep!
        emmu-dred-invalidate!
        emmu-verify-milestone!
        emmu-symbolic-escape!
        emmu-deterministic-recall!
        emmu-cap-suspend
        emmu-cap-resume
        emmu-record-coupled-rollback!
        emmu-quarantined?
        emmu-reset-quarantine!
        emmu-apply-idwr-halt-escape!
        emmu-handle-coupled-rollback-recall!
        emmu-select-eviction-victim!
        (struct-out emmu-strat-summary)
        (struct-out emmu-ghost-hit)
        emmu-plan-gdn-strat
        emmu-ghost-scan-neon
        emmu-ghost-scan-scalar
        (struct-out emmu-cart-stats)
        emmu-crc32c
        emmu-cart-save!
        emmu-cart-restore!)

(def +emmu-phase-free+        0)
(def +emmu-phase-plasma+      1)
(def +emmu-phase-liquid+      2)
(def +emmu-phase-crystalline+ 3)
(def +emmu-phase-symbolic+    4)

(def +emmu-role-spine+          0)
(def +emmu-role-scope-hdr+      1)
(def +emmu-role-sibling-body+   2)
(def +emmu-role-def-use-bridge+ 3)
(def +emmu-role-tail+           4)

(defstruct emmu-arena (ptr capacity) final: #t)
(defstruct emmu-virt-cap (slot-idx epoch-gen domain-tag) transparent: #t final: #t)
(defstruct emmu-read-snap (h-spine epoch-gen domain-tag token-len max-rho-q16) transparent: #t final: #t)

(def (emmu-arena-create (capacity : :fixnum))
  (let ((p (emmu-arena-create-native capacity)))
    (unless p (error "emmu-arena-create failed" capacity))
    (make-emmu-arena p capacity)))

(def (emmu-arena-close! (a : emmu-arena))
  (let ((p (emmu-arena-ptr a)))
    (when p
      (emmu-arena-free-native! p)
      (emmu-arena-ptr-set! a #f))))

(def (emmu-arena-planes-disjoint? (a : emmu-arena)) => :boolean
  (let ((p (emmu-arena-ptr a)))
    (and p (= 1 (emmu-planes-disjoint-native p)))))

;; External Weaver HTTP wire boundary (`kv_scope` per design-record) maps cleanly to
;; a non-zero internal 32-bit `emmu_domain_tag` without leaking `kv` internally.
(def (emmu-domain-from-kv-scope (kv-scope : :string)) => :fixnum
  (let* ((bytes (string->bytes kv-scope))
         (d64   (crc32c-4lane-digest64 bytes (u8vector-length bytes)))
         (tag32 (bitwise-and d64 #x7FFFFFFF)))
    (if (= tag32 0) 1 tag32)))

;; FIPS 180-4 SHA-256 Split-Merkle Envelope:
;; Returns `(values h-spine-u8v h-dirty-u8v)` (each 32 bytes).
(def (emmu-split-merkle (domain-tag : :fixnum)
                        (spine-sig : :string)
                        (body-text : :string)
                        (children-dirty : :list))
  (let* ((sig-b  (string->bytes spine-sig))
         (body-b (string->bytes body-text))
         (nch    (length children-dirty))
         (ch-buf (make-u8vector (* nch 32) 0))
         (out-sp (make-u8vector 32 0))
         (out-dr (make-u8vector 32 0)))
    (let loop ((xs children-dirty) (idx 0))
      (when (pair? xs)
        (let ((d (car xs)))
          (unless (and (u8vector? d) (= (u8vector-length d) 32))
            (error "emmu-split-merkle: child dirty digest must be 32-byte u8vector" idx))
          (subu8vector-move! d 0 32 ch-buf (* idx 32))
          (loop (cdr xs) (+ idx 1)))))
    (let ((ok (emmu-split-merkle-pure!
               domain-tag sig-b (u8vector-length sig-b)
               body-b (u8vector-length body-b)
               ch-buf nch out-sp out-dr)))
      (unless (= ok 1) (error "emmu-split-merkle failed"))
      (values out-sp out-dr))))

(def (emmu-publish! (a : emmu-arena) (slot-idx : :fixnum)
                    h-spine ghost-sig
                    (domain-tag : :fixnum) (token-len : :fixnum)
                    (max-rho-q16 : :fixnum) (segment-role : :fixnum)
                    (phys-slab-id : :fixnum) (scope-gdn-ckpt-id : :fixnum)) => :fixnum
  (let ((gh (or ghost-sig (make-u8vector 16 0))))
    (emmu-publish-native! (emmu-arena-ptr a) slot-idx h-spine gh
                          domain-tag token-len max-rho-q16 segment-role
                          phys-slab-id scope-gdn-ckpt-id)))

;; P-core wait-free Seqlock read (100% Plane A; ZERO Plane B cache-line touches).
(def (emmu-pcore-read (a : emmu-arena) (slot-idx : :fixnum)
                      (req-domain-tag : :fixnum) (max-retries : :fixnum := 8))
  (let ((out-sp (make-u8vector 32 0))
        (out-m4 (make-u32vector 4 0)))
    (if (= 1 (emmu-pcore-read-native (emmu-arena-ptr a) slot-idx req-domain-tag
                                     max-retries out-sp out-m4))
      (emmu-read-snap out-sp
                      (u32vector-ref out-m4 0)
                      (u32vector-ref out-m4 1)
                      (u32vector-ref out-m4 2)
                      (u32vector-ref out-m4 3))
      #f)))

(def (emmu-shadow-price (prefill-flops-k : :fixnum) (verified-work-us : :fixnum)
                        (bytes : :fixnum) (graph-decay-sum : :flonum)
                        (gamma : :flonum := 10.0)) => :flonum
  (emmu-shadow-price-pure prefill-flops-k verified-work-us bytes graph-decay-sum gamma))

(def (emmu-pricing-sweep! (a : emmu-arena) (slot-idx : :fixnum)
                          (prefill-flops-k : :fixnum) (verified-work-us : :fixnum)
                          (bytes : :fixnum) (graph-decay-sum : :flonum)
                          (gamma : :flonum := 10.0)) => :boolean
  (= 1 (emmu-pricing-sweep-native! (emmu-arena-ptr a) slot-idx prefill-flops-k
                                   verified-work-us bytes graph-decay-sum gamma)))

(def (emmu-dred-invalidate! (a : emmu-arena) (slot-idx : :fixnum) (dred-epoch : :fixnum)) => :boolean
  (= 1 (emmu-dred-invalidate-native! (emmu-arena-ptr a) slot-idx dred-epoch)))

(def (emmu-verify-milestone! (a : emmu-arena) (slot-idx : :fixnum)) => :boolean
  (= 1 (emmu-verify-milestone-native! (emmu-arena-ptr a) slot-idx)))

(def (emmu-symbolic-escape! (a : emmu-arena) (slot-idx : :fixnum)
                            (idwr-halt-confirmed? : :boolean)
                            (nvme-block-id : :fixnum)) => :boolean
  (= 1 (emmu-symbolic-escape-native! (emmu-arena-ptr a) slot-idx
                                     (if idwr-halt-confirmed? 1 0) nvme-block-id)))

(def (emmu-deterministic-recall! (a : emmu-arena) (slot-idx : :fixnum)
                                 expected-h-spine (restored-slab-id : :fixnum)) => :boolean
  (= 1 (emmu-deterministic-recall-native! (emmu-arena-ptr a) slot-idx
                                          expected-h-spine restored-slab-id)))

(def (emmu-cap-suspend (a : emmu-arena) (slot-idx : :fixnum))
  (let ((out3 (make-u32vector 3 0)))
    (if (= 1 (emmu-cap-suspend-native (emmu-arena-ptr a) slot-idx out3))
      (emmu-virt-cap (u32vector-ref out3 0)
                     (u32vector-ref out3 1)
                     (u32vector-ref out3 2))
      #f)))

;; Returns current phase fixnum (>= 0) on valid ABA/tenant match, or #f fail-closed.
(def (emmu-cap-resume (a : emmu-arena) (cap : emmu-virt-cap))
  (let ((ph (emmu-cap-resume-native (emmu-arena-ptr a)
                                    (emmu-virt-cap-slot-idx cap)
                                    (emmu-virt-cap-epoch-gen cap)
                                    (emmu-virt-cap-domain-tag cap))))
    (if (>= ph 0) ph #f)))

(def (emmu-record-coupled-rollback! (a : emmu-arena)) => :boolean
  (= 1 (emmu-firewall-rollback-native! (emmu-arena-ptr a))))

(def (emmu-quarantined? (a : emmu-arena)) => :boolean
  (= 1 (emmu-firewall-quarantined-native (emmu-arena-ptr a))))

(def (emmu-reset-quarantine! (a : emmu-arena)) => :boolean
  (= 1 (emmu-firewall-reset-native! (emmu-arena-ptr a))))

;; --- Closed-Loop IDWR <-> EMMU Governor (contract & contract) ---
;; Strictly unilaterally degradable: when `idwr-halt-fired?` is #f (IDWR off),
;; returns #f and leaves the exact deterministic Tier-1 state untouched.
(def (emmu-apply-idwr-halt-escape! (a : emmu-arena) (slot-idx : :fixnum)
                                   (idwr-halt-fired? : :boolean)
                                   (zero-lattice-gain? : :boolean)
                                   (externally-verified? : :boolean)
                                   (nvme-block-id : :fixnum)) => :boolean
  (cond
   ((emmu-quarantined? a) #f)
   ((not (and idwr-halt-fired? zero-lattice-gain? externally-verified?)) #f)
   (else
    (and (emmu-verify-milestone! a slot-idx)
         (emmu-symbolic-escape! a slot-idx #t nvme-block-id)))))

;; Coupled-feedback safety handler: if a post-escape validation rollback occurs,
;; trip the monotonic circuit breaker (latches quarantine at >= 2 rollbacks) and
;; deterministically recall the slot by `H_spine` onto the exact baseline.
(def (emmu-handle-coupled-rollback-recall! (a : emmu-arena) (slot-idx : :fixnum)
                                           expected-h-spine
                                           (restored-slab-id : :fixnum))
  (let ((now-quarantined? (emmu-record-coupled-rollback! a))
        (recalled?        (emmu-deterministic-recall! a slot-idx expected-h-spine restored-slab-id)))
    (values now-quarantined? recalled?)))

;; Verification-Work Shadow Pricing Eviction Selector:
;; Each candidate is `(list slot-idx prefill-flops-k verified-work-us bytes decay-sum)`.
;; Updates Plane B asynchronously (0 Plane A touches) and returns `(values victim-slot min-price)`.
(def (emmu-select-eviction-victim! (a : emmu-arena) (candidates : :list)
                                   (gamma : :flonum := 10.0))
  (when (null? candidates)
    (error "emmu-select-eviction-victim!: empty candidate list"))
  (let loop ((xs candidates) (best-slot -1) (best-price +inf.0))
    (if (null? xs)
      (values best-slot best-price)
      (let* ((c      (car xs))
             (slot   (list-ref c 0))
             (flops  (list-ref c 1))
             (work   (list-ref c 2))
             (bytes  (list-ref c 3))
             (decay  (list-ref c 4))
             (price  (emmu-shadow-price flops work bytes decay gamma)))
        (emmu-pricing-sweep! a slot flops work bytes decay gamma)
        (if (< price best-price)
          (loop (cdr xs) slot price)
          (loop (cdr xs) best-slot best-price))))))

;; --- EMMU Head-Stratified CoW GDN Plan & ARM64 NEON Ghost Scanner (contract..7) ---

(defstruct emmu-strat-summary
  ((n-heads : :fixnum)
   (n-cow-parent : :fixnum)
   (n-fast-elided : :fixnum)
   (n-fast-q4 : :fixnum)
   (n-mid-q8 : :fixnum)
   (n-slow-fp16 : :fixnum)
   (raw-fp16-bytes : :fixnum)
   (compressed-bytes : :fixnum)
   (tiers : :u8vector))
  transparent: #t
  final: #t)

(defstruct emmu-ghost-hit
  ((found? : :boolean)
   (slot-idx : :fixnum)
   (hamming : :fixnum)
   (epoch-gen : :fixnum)
   (scanned-slots : :fixnum))
  transparent: #t
  final: #t)

(def (emmu-plan-gdn-strat (rhos-u32 : :u32vector) (deltas-u32 : :u32vector)
                          (chunk-len : :fixnum) (parent-immutable? : :boolean))
  (let* ((nh (u32vector-length rhos-u32))
         (tiers (make-u8vector nh 0))
         (sum8  (make-u64vector 8 0))
         (ok    (emmu-plan-gdn-strat-pure! rhos-u32 deltas-u32 nh chunk-len
                                            (if parent-immutable? 1 0) tiers sum8)))
    (unless (= ok 1) (error "emmu-plan-gdn-strat failed" nh))
    (make-emmu-strat-summary
     (u64vector-ref sum8 0) (u64vector-ref sum8 1) (u64vector-ref sum8 2)
     (u64vector-ref sum8 3) (u64vector-ref sum8 4) (u64vector-ref sum8 5)
     (u64vector-ref sum8 6) (u64vector-ref sum8 7) tiers)))

(def (%decode-ghost-hit (out5 : :u32vector))
  (make-emmu-ghost-hit (= 1 (u32vector-ref out5 0))
                       (u32vector-ref out5 1)
                       (u32vector-ref out5 2)
                       (u32vector-ref out5 3)
                       (u32vector-ref out5 4)))

(def (emmu-ghost-scan-neon (a : emmu-arena) (query-sig : :u8vector)
                           (req-domain-tag : :fixnum) (max-hamming : :fixnum := 32))
  (let ((out5 (make-u32vector 5 0)))
    (unless (= 1 (emmu-ghost-scan-native (emmu-arena-ptr a) query-sig
                                         req-domain-tag max-hamming out5))
      (error "emmu-ghost-scan-neon failed" req-domain-tag max-hamming))
    (%decode-ghost-hit out5)))

(def (emmu-ghost-scan-scalar (a : emmu-arena) (query-sig : :u8vector)
                             (req-domain-tag : :fixnum) (max-hamming : :fixnum := 32))
  (let ((out5 (make-u32vector 5 0)))
    (unless (= 1 (emmu-ghost-scan-native (emmu-arena-ptr a) query-sig
                                         req-domain-tag max-hamming out5))
      (error "emmu-ghost-scan-scalar failed" req-domain-tag max-hamming))
    (%decode-ghost-hit out5)))

;; --- EMMU Tier-3 Zero-Copy mmap Epistemic Cartridge (contract..9) ---

(defstruct emmu-cart-stats
  ((file-bytes     : :fixnum)
   (payload-bytes  : :fixnum)
   (n-heads        : :fixnum)
   (cow-head-count : :fixnum)
   (conv1d-elems   : :fixnum)
   (payload-crc32c : :fixnum))
  transparent: #t
  final: #t)

(def (%u64->cart-stats (v : :u64vector))
  (make-emmu-cart-stats
   (u64vector-ref v 0) (u64vector-ref v 1) (u64vector-ref v 2)
   (u64vector-ref v 3) (u64vector-ref v 4) (u64vector-ref v 5)))

(def (emmu-crc32c (buf : :u8vector)) => :fixnum
  (crc32c-u8vector buf (u8vector-length buf)))

(def (emmu-cart-save! (path : :string) (domain : :fixnum) (h-spine : :u8vector)
                      (parent-h-spine : :u8vector) (ghost-sig : :u8vector)
                      (head-tiers : :u8vector) (heads-f32 : :f32vector)
                      (n-heads : :fixnum) (head-elems : :fixnum)
                      (conv1d-seam : :f32vector))
  (let ((out6 (make-u64vector 6 0)))
    (and (= 1 (cartridge-save-atomic!
               path domain h-spine parent-h-spine ghost-sig head-tiers heads-f32
               n-heads head-elems conv1d-seam (f32vector-length conv1d-seam) out6))
         (%u64->cart-stats out6))))

(def (emmu-cart-restore! (path : :string) (req-domain : :fixnum) (req-h-spine : :u8vector)
                         (req-parent-h-spine : :u8vector) (parent-heads-f32 : :f32vector)
                         (out-heads-f32 : :f32vector) (n-heads : :fixnum) (head-elems : :fixnum)
                         (out-conv1d-seam : :f32vector))
  (let ((out6 (make-u64vector 6 0)))
    (and (= 1 (cartridge-restore!
               path req-domain req-h-spine req-parent-h-spine parent-heads-f32
               out-heads-f32 n-heads head-elems out-conv1d-seam (f32vector-length out-conv1d-seam) out6))
         (%u64->cart-stats out6))))

(defstruct epistemic-mmu-adapter () final: #t)

(defmethod {arena-create epistemic-mmu-adapter}
  (lambda (_self capacity) (emmu-arena-create capacity)))

(defmethod {arena-close! epistemic-mmu-adapter}
  (lambda (_self a) (emmu-arena-close! a)))

(defmethod {arena-planes-disjoint? epistemic-mmu-adapter}
  (lambda (_self a) (emmu-arena-planes-disjoint? a)))

(defmethod {domain-from-kv-scope epistemic-mmu-adapter}
  (lambda (_self kv-scope) (emmu-domain-from-kv-scope kv-scope)))

(defmethod {split-merkle epistemic-mmu-adapter}
  (lambda (_self domain-tag spine-bytes body-bytes prev-h-spine)
    (emmu-split-merkle domain-tag spine-bytes body-bytes prev-h-spine)))

(defmethod {shadow-price epistemic-mmu-adapter}
  (lambda (_self prefill-flops-k verified-work-us bytes graph-decay-sum)
    (emmu-shadow-price prefill-flops-k verified-work-us bytes graph-decay-sum)))

(defmethod {crc32c epistemic-mmu-adapter}
  (lambda (_self buf) (emmu-crc32c buf)))

(defmethod {super32-create epistemic-mmu-adapter}
  (lambda (_self capacity-blocks head-dim) (emmu-super32-create capacity-blocks head-dim)))

(defmethod {super32-close! epistemic-mmu-adapter}
  (lambda (_self s) (emmu-super32-close! s)))

(defmethod {frame-valid? epistemic-mmu-adapter}
  (lambda (_self f) (emmu-frame-valid? f)))

(defmethod {frame->sexp epistemic-mmu-adapter}
  (lambda (_self f) (emmu-frame->sexp f)))

(defmethod {sexp->frame epistemic-mmu-adapter}
  (lambda (_self sexp) (sexp->emmu-frame sexp)))

(defmethod {resolve-policy-proto epistemic-mmu-adapter}
  (lambda (_self prof) (emmu-resolve-policy-proto prof)))

(defmethod {project-model-policy epistemic-mmu-adapter}
  (lambda (_self prof policy-override) (emmu-project-model-policy prof policy-override)))

(def (make-epistemic-mmu-iface)
  (EpistemicMmuIface (make-epistemic-mmu-adapter)))
