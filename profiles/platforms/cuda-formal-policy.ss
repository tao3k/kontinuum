;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Direct `LeanPoo.FFI` Formal Policy & Profile Admission Gate for NVIDIA CUDA
;;; (`profiles/platforms/cuda-formal-policy.ss`, 100% Pure Scheme, ZERO C/FFI).
;;;
;;; Canonical profile-plane owner of the 6 CUDA algorithmic laws exported 1:1
;;; via `DomainEquivalenceOracle` (`kont_eq_cuda_*`) AND live `LeanPoo.FFI`
;;; profile certification (`formal-proof-kernel-pending-mask`,
;;; `formal-proof-kernel-close-pending-mask`, `formal-proof-kernel-linearize-inheritance`,
;;; `formal-proof-kernel-attest-digest`) invoked directly on `profiles/platforms/`.

(import (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-abi-version
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask
                 formal-proof-kernel-linearize-inheritance
                 formal-proof-kernel-attest-digest))

(export cuda-profile-multisess-graph-slot
        cuda-profile-paged-kv-addr
        cuda-profile-paged-cow-action
        cuda-profile-dred-epoch-admit?
        cuda-profile-batch-kernel-route
        cuda-profile-multisess-spec-wave-admit?
        cuda-profile-dynamic-batch-admit?
        cuda-profile-stile-tile-route
        (struct-out cuda-profile-formal-cert)
        cuda-profile-certify-policy!
        cuda-profile-certify-with-stile!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-profile-formal-cert
  ((admitted?            : :boolean)
   (abi-version          : :fixnum)
   (pending-mask         : :fixnum)
   (closed-mask          : :fixnum)
   (inheritance-order    : :list)
   (policy-digest        : :string)
   (max-batch            : :fixnum)
   (max-spec-k           : :fixnum)
   (page-size            : :fixnum)
   (csrc-cuda-edits      : :fixnum))
  id: tao3k/kontinuum/profiles/platforms#cuda-profile-formal-cert
  transparent: #t
  final: #t)

;; 1. Exact `CUgraph` slot assignment for multi-session batch `b` (`[4..15]`, else `0` fail-closed).
(def (cuda-profile-multisess-graph-slot (b : :fixnum)) => :fixnum
  (if (and (fx>= b 1) (fx<= b 12)) (fx+ b 3) 0))

;; 2. Exact `block_size = 16` physical `EMMU-KV` token slot address.
(def (cuda-profile-paged-kv-addr (pb : :integer) (pos : :integer)) => :integer
  (+ (* pb 16) (modulo pos 16)))

;; 3. Exact COW write action classifier (`0=in-place`, `1=cow-split`, `2=oom-reject`, `3=invalid`).
(def (cuda-profile-paged-cow-action (rc : :fixnum) (free-pages : :fixnum)) => :fixnum
  (cond
    ((fx= rc 0) 3)
    ((fx= rc 1) 0)
    ((fx>= free-pages 1) 1)
    (else 2)))

;; 4. Fail-closed `DRed` monotonic cross-tenant epoch firewall.
(def (cuda-profile-dred-epoch-admit? (seq-epoch : :fixnum) (pool-epoch : :fixnum)) => :boolean
  (and (fx> seq-epoch 0) (fx= seq-epoch pool-epoch)))

;; 5. Empirically-calibrated CUDA multi-session kernel router (`0=M4`, `1=M4+GrpQ4K`, `2=M8+GrpQ4K`, `3=reject`).
(def (cuda-profile-batch-kernel-route (b : :fixnum)) => :fixnum
  (cond
    ((or (fx<= b 0) (fx> b 12)) 3)
    ((fx<= b 3) 0)
    ((fx= b 4) 1)
    (else 2)))

;; 6. Multi-Session x Speculative Decoding (`B x K`) zero-copy GDN & `CUgraph` wave admission law.
(def (cuda-profile-multisess-spec-wave-admit? (b : :fixnum) (k : :fixnum)
                                              (max-tokens : :fixnum) (max-gdn-slots : :fixnum)) => :boolean
  (and (fx>= b 1) (fx>= k 1)
       (<= (* b k) max-tokens)
       (<= (* b k) max-gdn-slots)))

;; 6b. Dynamic graph-slot continuous batching admission (`B = 1..16` across `slots 4..14` LRU + `slot 15` spec).
(def (cuda-profile-dynamic-batch-admit? (b : :fixnum) (max-b : :fixnum := 16)) => :boolean
  (and (fx>= b 1) (fx<= b max-b) (fx<= max-b 16)))

;; 6c. `s-tile-lang +cuda` SSOT tile & L2 MoE down-grouping profile router (ZERO SKU hardcoding).
(def (cuda-profile-stile-tile-route (m-rows : :fixnum) (nslots : :fixnum) (exp-down-bytes : :fixnum)
                                    (physics stl-cuda.CudaHopperPhysics.))
  (cons (stl-cuda.cuda-select-multisess-q80-tile m-rows physics)
        (stl-cuda.cuda-select-moe-down-grouping nslots exp-down-bytes physics)))

;; 7. Live `LeanPoo.FFI` Profile Certification (`require-formal-proof?` native runtime/profile gate).
;;    Verifies POO platform hierarchy linearization (`C3`/`C4`), computes selective `1/5`
;;    obligation invalidation (`pending-mask` -> `close-pending-mask`), and attests policy digest.
(def +cuda-policy-obligations+ (u64vector #b00001 #b00010 #b00100 #b01000 #b10000))
(def +cuda-profile-hierarchy+
  '(("CudaHopperProfile." "CudaAdaProfile.")
    ("CudaAdaProfile."    "CudaPlatformBase.")
    ("CudaPlatformBase.")))

(def (cuda-profile-certify-policy!
       max-batch:        (max-b : :fixnum := 12)
       max-spec-k:       (max-k : :fixnum := 4)
       page-size:        (ps : :fixnum := 16)
       csrc-cuda-edits:  (c-edits : :fixnum := 0)
       touched-mask:     (touched : :fixnum := #b00010)
       require-ffi?:     (req-ffi? : :boolean := #t)
       dynamic-emmu?:    (dyn-emmu? : :boolean := #f))
  => cuda-profile-formal-cert
  (let* ((cap (active-formal-proof-kernel-capability))
         (_   (when (and req-ffi? (not cap))
                (error "cuda-profile-certify-policy!: FormalProofKernelCap not docked")))
         (abi (if cap (formal-proof-kernel-abi-version) 0))
         (full #b11111)
         (pend (if cap
                 (formal-proof-kernel-pending-mask +cuda-policy-obligations+ touched)
                 (fxand full touched)))
         (valid? (and (fx= c-edits 0)
                      (fx= ps 16)
                      (if dyn-emmu?
                        (and (fx>= max-b 1) (fx<= max-b 32)
                             (fx>= max-k 1) (fx<= max-k 8)
                             (cuda-profile-multisess-spec-wave-admit? 8 4 max-b (fx+ max-b 1)))
                        (and (fx>= max-b 1) (fx<= max-b 12)
                             (fx>= max-k 1) (fx<= max-k 4)
                             (fx>= (cuda-profile-multisess-graph-slot max-b) 4)
                             (fx< (cuda-profile-multisess-graph-slot max-b) 16)
                             (not (fx= (cuda-profile-batch-kernel-route max-b) 3))
                             (cuda-profile-multisess-spec-wave-admit? 4 3 12 13)))
                      (fx= (cuda-profile-paged-cow-action 2 1) 1)
                      (cuda-profile-dred-epoch-admit? 1 1)
                      (not (cuda-profile-dred-epoch-admit? 1 2))))
         (disch  (if valid? pend 0))
         (closed (if cap
                   (formal-proof-kernel-close-pending-mask full full pend disch)
                   (if valid? full 0)))
         (lin-res (if cap
                    (formal-proof-kernel-linearize-inheritance "CudaHopperProfile." +cuda-profile-hierarchy+)
                    '(ok "CudaHopperProfile." "CudaAdaProfile." "CudaPlatformBase.")))
         (lin     (if (and (pair? lin-res) (eq? (car lin-res) 'ok)) (cdr lin-res) '()))
         (lin-ok? (equal? lin '("CudaHopperProfile." "CudaAdaProfile." "CudaPlatformBase.")))
         (payload (string-append "cuda-profile-v1:b=" (number->string max-b)
                                 ":k=" (number->string max-k)
                                 ":ps=" (number->string ps)
                                 ":ce=" (number->string c-edits)))
         (dig    (if cap (formal-proof-kernel-attest-digest payload) "offline-no-cap"))
         (ok?    (and valid? lin-ok? (fx= closed full) (fx> (string-length dig) 0))))
    (make-cuda-profile-formal-cert ok? abi pend closed lin dig max-b max-k ps c-edits)))

;; 8. Combined `LeanPoo.FFI` + `s-tile-lang +cuda` CST Hardware-Physics Firewall Dual Certification.
(def (cuda-profile-certify-with-stile! cst-tree
                                       physics: (physics stl-cuda.CudaHopperPhysics.)
                                       sram-tier: (tier : :symbol := 'high-occ-cta)
                                       max-barriers: (max-barriers #f)
                                       max-batch: (max-b : :fixnum := 12)
                                       max-spec-k: (max-k : :fixnum := 4)
                                       csrc-cuda-edits: (c-edits : :fixnum := 0)
                                       require-ffi?: (req-ffi? : :boolean := #t))
  (let* ((pcert (cuda-profile-certify-policy!
                  max-batch: max-b max-spec-k: max-k csrc-cuda-edits: c-edits require-ffi?: req-ffi?))
         (scert (stl-cuda.certify-cuda-kernel-cst cst-tree
                  physics: physics sram-tier: tier max-barriers: max-barriers))
         (both? (and (cuda-profile-formal-cert-admitted? pcert) (.@ scert admitted?))))
    (values both? pcert scert)))
