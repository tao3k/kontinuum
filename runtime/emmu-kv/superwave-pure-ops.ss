;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0162: Zero-FFI Pure-Scheme Super-Wave Planners, Exact 0-ULP Radix Merkle
;;; Compactor, Zero-Copy `subf32vector-move!` Gather/Scatter, EMMU Merkle Seal,
;;; Speculative Tree Prefix Verifier, and Shadow Pricing (`runtime/emmu-kv/superwave-pure-ops.ss`).
;;;
;;; Replaces 13 pure-logic C FFI bindings across `csrc/ffi-superwave.ss` (9),
;;; `csrc/ffi-platform.ss` (3), and `csrc/ffi-emmu.ss` (1). ZERO C FFI imports!

(import :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +fnv64-prime+ +u64-mask+ fnv64-mix-u8)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export superwave-unify-caps-pure
        tdp-ram-admit-pure
        tdp-select-qos-tier-pure
        superwave-plan-valid-pure
        async-cb-overlap-valid-pure
        emmu-merkle-compact-sw-pure!
        emmu-sw-gather-f32-pure!
        emmu-sw-scatter-f32-pure!
        emmu-batched-tree-ext-caps-pure
        emmu-merkle-lcp-blocks-pure
        emmu-merkle-seal-wave-pure!
        emmu-spec-tree-verify-prefix-pure!
        emmu-shadow-price-pure
        emmu-split-merkle-pure!
        emmu-classify-gdn-head-pure
        emmu-tier-bytes-128x128-pure
        emmu-plan-gdn-strat-pure!
        superwave-pure-ops-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time pre-interned domain separator bytevectors & O(1) GDN tier-bytes LUT.
(def +emmu-spine-domain-bytes+ (string->bytes "kont-emmu-spine-v1"))
(def +emmu-dirty-domain-bytes+ (string->bytes "kont-emmu-dirty-v1"))
(def +emmu-tier-bytes-lut+     (u32vector 0 0 9216 17408 32768))

;; ============================================================================
;; 1. 64-Bit FNV-1a Exact Helpers (Bit-Identical to C11 `uint64_t`)
;; ============================================================================

(def (fnv64-mix-u32-raw h v)
  (let* ((h1 (fnv64-mix-u8 h  (bitwise-and v #xFF)))
         (h2 (fnv64-mix-u8 h1 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h3 (fnv64-mix-u8 h2 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (fnv64-mix-u8 h3 (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (fnv64-mix-u32-nz h v)
  (let ((r (fnv64-mix-u32-raw h v)))
    (if (= r 0) 1 r)))

(def (fnv64-mix-u64-raw h v)
  (let ((h1 (fnv64-mix-u32-raw h (bitwise-and v #xFFFFFFFF))))
    (fnv64-mix-u32-raw h1 (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF))))

(def (fnv64-mix-u64-nz h v)
  (let ((r (fnv64-mix-u64-raw h v)))
    (if (= r 0) 1 r)))

;; ============================================================================
;; 2. Whole-Layer Super-Wave Planners & Contracts (`ffi-superwave.ss`)
;; ============================================================================

(def +u32-max+ #xFFFFFFFF)

(def (%sw-u64? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u64-mask+)))

(def (%sw-u32? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u32-max+)))

(def (%sw-finite-fl? x) => :boolean
  (and (flonum? x) (flfinite? x)))

;; Bit 0: merkle-compact-0ulp, Bit 1: attn3-head-role-split,
;; Bit 2: tdp-ecore-paced, Bit 3: metal-2bank-bridge (macOS/Apple Silicon)
(def (superwave-unify-caps-pure) => :fixnum
  15)

(def (tdp-ram-admit-pure model-bytes live-avail-bytes min-headroom-bytes os-pressure-level) => :fixnum
  (if (or (not (%sw-u64? model-bytes)) (not (%sw-u64? live-avail-bytes))
          (not (%sw-u64? min-headroom-bytes)) (not (%sw-u32? os-pressure-level))
          (>= os-pressure-level 2)
          (<= model-bytes 0)
          (<= min-headroom-bytes 0)
          (>= min-headroom-bytes live-avail-bytes))
    0
    (if (<= model-bytes (- live-avail-bytes min-headroom-bytes)) 1 0)))

(def (tdp-select-qos-tier-pure cpu-e-core-us gpu-ffn-us reserve-p-cores-for-os) => :fixnum
  (cond
    ((not (and (%sw-u64? cpu-e-core-us) (%sw-u64? gpu-ffn-us) (exact-integer? reserve-p-cores-for-os))) 1)
    ((= gpu-ffn-us 0) 1)
    ((and (not (= reserve-p-cores-for-os 0)) (<= cpu-e-core-us gpu-ffn-us)) 0)
    ((<= cpu-e-core-us (+ gpu-ffn-us (arithmetic-shift gpu-ffn-us -1))) 1)
    (else 2)))

(def (pow2-u32? v) => :boolean
  (and (%sw-u32? v) (> v 0) (= (bitwise-and v (- v 1)) 0)))

(def (superwave-plan-valid-pure batch-tokens n-experts top-k hidden-dim ffn-dim group-cap) => :fixnum
  (cond
    ((not (and (%sw-u32? batch-tokens) (%sw-u32? n-experts) (%sw-u32? top-k)
               (%sw-u32? hidden-dim) (%sw-u32? ffn-dim) (%sw-u32? group-cap))) 0)
    ((or (<= batch-tokens 0) (> batch-tokens 1024)) 0)
    ((or (<= n-experts 0) (> n-experts 512)) 0)
    ((or (<= top-k 0) (> top-k 16) (> top-k n-experts)) 0)
    ((or (< group-cap 16) (> group-cap 256) (not (pow2-u32? group-cap))) 0)
    (else
     (let* ((pairs (* batch-tokens top-k))
            (worst-groups (+ n-experts (quotient pairs group-cap))))
       (if (and (<= pairs 8192)
                (<= worst-groups 640)
                (>= hidden-dim 256) (= (bitwise-and hidden-dim 31) 0)
                (>= ffn-dim 256) (= (bitwise-and ffn-dim 31) 0))
         1
         0)))))

(def (async-cb-overlap-valid-pure submit-epoch await-epoch n-slots) => :fixnum
  (cond
    ((not (and (%sw-u64? submit-epoch) (%sw-u64? await-epoch) (%sw-u32? n-slots))) 0)
    ((or (< n-slots 2) (> n-slots 8) (not (pow2-u32? n-slots))) 0)
    ((< submit-epoch await-epoch) 0)
    ((>= (- submit-epoch await-epoch) n-slots) 0)
    ((and (> submit-epoch await-epoch)
          (= (bitwise-and submit-epoch (- n-slots 1))
             (bitwise-and await-epoch (- n-slots 1))))
     0)
    (else 1)))

;; ============================================================================
;; 3. Exact 0-ULP Radix Merkle Super-Wave Compactor & `subf32vector-move!`
;; ============================================================================

(def (emmu-merkle-compact-sw-pure! (tok-ids : :u32vector)
                                   (req-domains : :u32vector)
                                   (policy-hashes64 : :u64vector)
                                   (n-reqs : :fixnum)
                                   (seq-len : :fixnum)
                                   (out-gather : :u32vector)
                                   (out-scatter : :u32vector)
                                   (out-hashes : :u64vector)
                                   (out-stats2 : :u32vector)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx> n-reqs 1024) (fx<= seq-len 0) (fx> seq-len 1024))
    0
    (let ((b-log (fx* n-reqs seq-len)))
      (if (or (fx> b-log 1024)
              (fx< (u32vector-length tok-ids) b-log)
              (fx< (u32vector-length req-domains) n-reqs)
              (fx< (u64vector-length policy-hashes64) n-reqs)
              (fx< (u32vector-length out-gather) b-log)
              (fx< (u32vector-length out-scatter) b-log)
              (fx< (u64vector-length out-hashes) b-log)
              (fx< (u32vector-length out-stats2) 2))
        0
      ;; Fail-closed check: zero domain or zero policy rejected
      (let check ((r 0 :- :fixnum))
        (cond
          ((fx< r n-reqs)
           (if (or (fx= (u32vector-ref req-domains r) 0)
                   (= (u64vector-ref policy-hashes64 r) 0))
             0
             (check (fx+ r 1))))
          (else
           ;; Pre-sized Gambit hash table keyed by (vector h1 pol dom p) -> list of unique-idx
           ;; (avoids mid-wave rehashing and handles hash collisions with exact prefix equality).
           (let ((buckets (make-hash-table size: (fx* b-log 2)))
                 (uniq    0))
             (let rlp ((r 0 :- :fixnum))
               (if (fx>= r n-reqs)
                 (begin
                   (u32vector-set! out-stats2 0 uniq)
                   (u32vector-set! out-stats2 1 (fx- b-log uniq))
                   1)
                 (let* ((dom      (u32vector-ref req-domains r))
                        (pol      (u64vector-ref policy-hashes64 r))
                        (h0       (fnv64-mix-u64-nz (fnv64-mix-u32-nz +fnv64-offset+ dom) pol))
                        (row-base (fx* r seq-len)))
                   (let plp ((p 0 :- :fixnum) (h h0))
                     (if (fx>= p seq-len)
                       (rlp (fx+ r 1))
                       (let* ((lidx  (fx+ row-base p))
                              (tok   (u32vector-ref tok-ids lidx))
                              (h1    (fnv64-mix-u32-nz (fnv64-mix-u32-nz h p) tok))
                              (key   (vector h1 pol dom p))
                              (cands (hash-ref buckets key '()))
                              (hit   (let find-eq ((xs cands))
                                       (cond
                                         ((null? xs) #f)
                                         (else
                                          (let* ((u         (car xs))
                                                 (cand-base (fx- (u32vector-ref out-gather u) p)))
                                            (if (let eq-lp ((k 0 :- :fixnum))
                                                  (cond ((fx> k p) #t)
                                                        ((fx= (u32vector-ref tok-ids (fx+ cand-base k))
                                                              (u32vector-ref tok-ids (fx+ row-base k)))
                                                         (eq-lp (fx+ k 1)))
                                                        (else #f)))
                                              u
                                              (find-eq (cdr xs)))))))))
                         (if hit
                           (begin
                             (u32vector-set! out-scatter lidx hit)
                             (plp (fx+ p 1) h1))
                           (begin
                             (u32vector-set! out-gather uniq lidx)
                             (u64vector-set! out-hashes uniq h1)
                             (u32vector-set! out-scatter lidx uniq)
                             (hash-put! buckets key (cons uniq cands))
                             (set! uniq (fx+ uniq 1))
                             (plp (fx+ p 1) h1)))))))))))))))))

(def (emmu-sw-gather-f32-pure! (x-logical : :f32vector)
                               (gather-idx : :u32vector)
                               (b-logical : :fixnum)
                               (b-unique : :fixnum)
                               (hidden-dim : :fixnum)
                               (x-unique : :f32vector)) => :fixnum
  (if (or (fx<= b-logical 0) (fx<= b-unique 0) (fx> b-unique b-logical) (fx<= hidden-dim 0)
          (fx< (f32vector-length x-logical) (fx* b-logical hidden-dim))
          (fx< (u32vector-length gather-idx) b-unique)
          (fx< (f32vector-length x-unique) (fx* b-unique hidden-dim)))
    0
    (let lp ((u 0 :- :fixnum))
      (if (fx>= u b-unique)
        1
        (let ((src (u32vector-ref gather-idx u)))
          (if (fx>= src b-logical)
            0
            (let ((soff (fx* src hidden-dim))
                  (doff (fx* u hidden-dim)))
              (subf32vector-move! x-logical soff (fx+ soff hidden-dim) x-unique doff)
              (lp (fx+ u 1)))))))))

(def (emmu-sw-scatter-f32-pure! (y-unique : :f32vector)
                                (scatter-map : :u32vector)
                                (b-logical : :fixnum)
                                (b-unique : :fixnum)
                                (hidden-dim : :fixnum)
                                (y-logical : :f32vector)) => :fixnum
  (if (or (fx<= b-logical 0) (fx<= b-unique 0) (fx> b-unique b-logical) (fx<= hidden-dim 0)
          (fx< (f32vector-length y-unique) (fx* b-unique hidden-dim))
          (fx< (u32vector-length scatter-map) b-logical)
          (fx< (f32vector-length y-logical) (fx* b-logical hidden-dim)))
    0
    (let lp ((l 0 :- :fixnum))
      (if (fx>= l b-logical)
        1
        (let ((u (u32vector-ref scatter-map l)))
          (if (fx>= u b-unique)
            0
            (let ((soff (fx* u hidden-dim))
                  (doff (fx* l hidden-dim)))
              (subf32vector-move! y-unique soff (fx+ soff hidden-dim) y-logical doff)
              (lp (fx+ l 1)))))))))

;; ============================================================================
;; 4. EMMU Batched-Tree Caps, Merkle Wave Seal, Spec Tree Prefix Verify & Pricing
;; ============================================================================

(def (emmu-batched-tree-ext-caps-pure) => :fixnum
  3)

(def (emmu-merkle-block-hash-pure parent-hash weaver-domain layer-kind
                                  (tok-ids : :u32vector) (toff : :fixnum) (blk-tokens : :fixnum))
  (if (or (fx= weaver-domain 0) (fx<= blk-tokens 0))
    0
    (let* ((h0 (fnv64-mix-u64-raw +fnv64-offset+ parent-hash))
           (h1 (fnv64-mix-u32-raw h0 weaver-domain))
           (h2 (fnv64-mix-u32-raw h1 layer-kind)))
      (let lp ((t 0 :- :fixnum) (h h2))
        (if (fx>= t blk-tokens)
          (if (= h 0) 1 h)
          (lp (fx+ t 1) (fnv64-mix-u32-raw h (u32vector-ref tok-ids (fx+ toff t)))))))))

(def (emmu-merkle-lcp-blocks-pure (hashes : :u64vector) (doms : :u32vector)
                                  (B : :fixnum) (n-blocks : :fixnum)) => :fixnum
  (if (or (fx<= B 0) (fx<= n-blocks 0)
          (fx< (u32vector-length doms) B)
          (fx< (u64vector-length hashes) (fx* B n-blocks)))
    0
    (let ((dom0 (u32vector-ref doms 0)))
      (if (or (fx= dom0 0)
              (let dlp ((b 1 :- :fixnum))
                (cond ((fx>= b B) #f)
                      ((not (fx= (u32vector-ref doms b) dom0)) #t)
                      (else (dlp (fx+ b 1))))))
        0
        (let lp ((blk 0 :- :fixnum))
          (if (fx>= blk n-blocks)
            n-blocks
            (let ((h0 (u64vector-ref hashes blk)))
              (if (= h0 0)
                blk
                (if (let blp ((b 1 :- :fixnum))
                      (cond ((fx>= b B) #t)
                            ((= (u64vector-ref hashes (fx+ (fx* b n-blocks) blk)) h0)
                             (blp (fx+ b 1)))
                            (else #f)))
                  (lp (fx+ blk 1))
                  blk)))))))))

(def (emmu-merkle-seal-wave-pure! (tok-ids : :u32vector) (branch-domains : :u32vector)
                                  (B : :fixnum) (n-blocks : :fixnum)
                                  (blk-tokens : :fixnum) (layer-kind : :fixnum)
                                  (out-hashes : :u64vector) (out-lcp1 : :u32vector)) => :fixnum
  (if (or (fx<= B 0) (fx> B 64)
          (fx<= n-blocks 0) (fx> n-blocks 1024)
          (fx<= blk-tokens 0) (fx> blk-tokens 4096)
          (fx< layer-kind 0)
          (fx< (u32vector-length branch-domains) B)
          (fx< (u32vector-length out-lcp1) 1))
    0
    (let ((n-hb (fx* B n-blocks)))
      (if (or (fx< (u64vector-length out-hashes) n-hb)
              (fx< (u32vector-length tok-ids) (fx* n-hb blk-tokens)))
        0
        (let blp ((b 0 :- :fixnum) (row-idx 0 :- :fixnum) (row-toff 0 :- :fixnum))
          (if (fx>= b B)
            (begin
              (u32vector-set! out-lcp1 0 (emmu-merkle-lcp-blocks-pure out-hashes branch-domains B n-blocks))
              1)
            (let ((dom (u32vector-ref branch-domains b)))
              (if (fx= dom 0)
                0
                (let klp ((blk 0 :- :fixnum) (idx row-idx :- :fixnum) (toff row-toff :- :fixnum)
                          (parent +fnv64-offset+))
                  (if (fx>= blk n-blocks)
                    (blp (fx+ b 1) idx toff)
                    (let ((h (emmu-merkle-block-hash-pure parent dom layer-kind tok-ids toff blk-tokens)))
                      (u64vector-set! out-hashes idx h)
                      (klp (fx+ blk 1) (fx+ idx 1) (fx+ toff blk-tokens) h))))))))))))

(def (emmu-spec-tree-verify-prefix-pure! (parent : :u32vector)
                                         (ancestor-mask : :u16vector)
                                         (draft-tok : :u32vector)
                                         (target-tok : :u32vector)
                                         (K : :fixnum)
                                         (weaver-domain : :fixnum)
                                         (expected-domain : :fixnum)
                                         (out-path : :u32vector)
                                         (out-res2 : :u32vector)) => :fixnum
  (if (or (fx<= K 0) (fx> K 16)
          (fx= weaver-domain 0) (not (fx= weaver-domain expected-domain))
          (fx< (u32vector-length parent) K)
          (fx< (u16vector-length ancestor-mask) K)
          (fx< (u32vector-length draft-tok) K)
          (fx< (u32vector-length target-tok) K)
          (fx< (u32vector-length out-path) K)
          (fx< (u32vector-length out-res2) 2)
          (not (fx= (u32vector-ref parent 0) 0))
          (not (fx= (u16vector-ref ancestor-mask 0) 1)))
    0
    ;; Validate causal DAG & exact ancestor closure
    (let vlp ((i 1 :- :fixnum))
      (cond
        ((fx< i K)
         (let ((p (u32vector-ref parent i)))
           (if (or (fx>= p i)
                   (not (fx= (u16vector-ref ancestor-mask i)
                             (fxior (u16vector-ref ancestor-mask p)
                                    (fxarithmetic-shift-left 1 i)))))
             0
             (vlp (fx+ i 1)))))
        (else
         ;; Unboxed 16-bit fixnum valid-mask (K <= 16) eliminates heap u8vector allocation.
         (let ((depth (make-u32vector K 0)))
           (u32vector-set! depth 0 1)
           (let dlp ((i 1 :- :fixnum) (valid-mask 1 :- :fixnum)
                     (best-node 0 :- :fixnum) (best-depth 1 :- :fixnum))
             (if (fx>= i K)
               (begin
                 (let rlp ((d best-depth :- :fixnum) (cur best-node :- :fixnum))
                   (when (fx> d 0)
                     (u32vector-set! out-path (fx- d 1) cur)
                     (when (not (fx= cur 0))
                       (rlp (fx- d 1) (u32vector-ref parent cur)))))
                 (u32vector-set! out-res2 0 best-depth)
                 (u32vector-set! out-res2 1 (u32vector-ref target-tok best-node))
                 1)
               (let ((p (u32vector-ref parent i)))
                 (if (and (fxbit-set? p valid-mask)
                          (fx= (u32vector-ref target-tok p) (u32vector-ref draft-tok i)))
                   (let ((di (fx+ (u32vector-ref depth p) 1))
                         (vm (fxior valid-mask (fxarithmetic-shift-left 1 i))))
                     (u32vector-set! depth i di)
                     (if (fx> di best-depth)
                       (dlp (fx+ i 1) vm i di)
                       (dlp (fx+ i 1) vm best-node best-depth)))
                   (dlp (fx+ i 1) valid-mask best-node best-depth)))))))))))

(def (emmu-shadow-price-pure flops-k work-us bytes decay gamma) => :flonum
  (if (not (and (%sw-u64? flops-k) (%sw-u64? work-us) (%sw-u64? bytes)
                (%sw-finite-fl? decay) (%sw-finite-fl? gamma)))
    0.0
    (let* ((denom (if (> bytes 0) (exact->inexact bytes) 1.0))
           (d     (if (fl> decay 0.0) decay 0.0))
           (g     (if (fl> gamma 0.0) gamma 0.0))
           (num   (fl+ (exact->inexact flops-k) (fl* g (exact->inexact work-us))))
           (res   (fl* (fl/ num denom) d)))
      (if (flfinite? res) res 0.0))))

;; ============================================================================
;; 5. Native `:std/crypto/digest` + `:std/vector/u8vector` Split-Merkle & GDN Strat
;; ============================================================================

(def (emmu-split-merkle-pure! domain-tag
                              (sig-u8 : :u8vector) (slen : :fixnum)
                              (body-u8 : :u8vector) (blen : :fixnum)
                              (ch-u8 : :u8vector) (nch : :fixnum)
                              (out-sp : :u8vector) (out-dr : :u8vector)) => :fixnum
  (if (or (not (%sw-u32? domain-tag))
          (fx< slen 0) (fx> slen (u8vector-length sig-u8))
          (fx< blen 0) (fx> blen (u8vector-length body-u8))
          (fx< nch 0) (fx> (fx* nch 32) (u8vector-length ch-u8))
          (fx< (u8vector-length out-sp) 32)
          (fx< (u8vector-length out-dr) 32))
    0
    (let* ((sig-slice  (if (fx= slen (u8vector-length sig-u8)) sig-u8 (subu8vector sig-u8 0 slen)))
           (sig-hash   (host-crypto-sha256 sig-slice))
           (spine-buf  (make-u8vector 54 0)))
      (subu8vector-move! +emmu-spine-domain-bytes+ 0 18 spine-buf 0)
      (u8vector-u32-set! spine-buf 18 domain-tag big)
      (subu8vector-move! sig-hash 0 32 spine-buf 22)
      (let* ((h-spine    (host-crypto-sha256 spine-buf))
             (body-slice (if (fx= blen (u8vector-length body-u8)) body-u8 (subu8vector body-u8 0 blen)))
             (body-hash  (host-crypto-sha256 body-slice))
             (child-acc  (make-u8vector 32 0))
             (step       (make-u8vector 64 0)))
        (subu8vector-move! h-spine 0 32 out-sp 0)
        (let lp ((i 0 :- :fixnum) (off 0 :- :fixnum) (acc child-acc))
          (if (fx>= i nch)
            (let ((dirty-buf (make-u8vector 114 0)))
              (subu8vector-move! +emmu-dirty-domain-bytes+ 0 18 dirty-buf 0)
              (subu8vector-move! h-spine   0 32 dirty-buf 18)
              (subu8vector-move! body-hash 0 32 dirty-buf 50)
              (subu8vector-move! acc       0 32 dirty-buf 82)
              (let ((h-dirty (host-crypto-sha256 dirty-buf)))
                (subu8vector-move! h-dirty 0 32 out-dr 0)
                1))
            (let ((next-off (fx+ off 32)))
              (subu8vector-move! acc 0 32 step 0)
              (subu8vector-move! ch-u8 off next-off step 32)
              (lp (fx+ i 1) next-off (host-crypto-sha256 step)))))))))

(def (emmu-classify-gdn-head-pure rho-milli delta-milli chunk-len parent-immutable) => :fixnum
  (cond
    ((and (not (= parent-immutable 0)) (<= delta-milli 5)) 0)
    ((>= rho-milli 50) 4)
    ((and (<= rho-milli 10) (>= chunk-len 256)) 1)
    ((<= rho-milli 10) 2)
    (else 3)))

(def (emmu-tier-bytes-128x128-pure (tier : :fixnum)) => :fixnum
  (if (and (fx>= tier 0) (fx<= tier 4))
    (:- (u32vector-ref +emmu-tier-bytes-lut+ tier) :fixnum)
    32768))

(def (superwave-pure-ops-sealed?) => :boolean
  (and (fx= (u8vector-length +emmu-spine-domain-bytes+) 18)
       (fx= (u8vector-length +emmu-dirty-domain-bytes+) 18)
       (fx= (u32vector-length +emmu-tier-bytes-lut+) 5)
       (fx= (superwave-unify-caps-pure) 15)
       (fx= (emmu-batched-tree-ext-caps-pure) 3)))

(def (emmu-plan-gdn-strat-pure! (rv : :u32vector) (dv : :u32vector)
                                (nh : :fixnum) (cl : :fixnum) (pi : :fixnum)
                                (ot : :u8vector) (os8 : :u64vector)) => :fixnum
  (if (or (fx<= nh 0) (fx< cl 0)
          (fx> nh (u32vector-length rv))
          (fx> nh (u32vector-length dv))
          (fx> nh (u8vector-length ot))
          (fx< (u64vector-length os8) 8))
    0
    (let lp ((h 0 :- :fixnum)
             (n-cow 0 :- :fixnum) (n-elide 0 :- :fixnum) (n-q4 0 :- :fixnum)
             (n-q8 0 :- :fixnum) (n-fp16 0 :- :fixnum) (cbytes 0))
      (if (fx>= h nh)
        (begin
          (u64vector-set! os8 0 nh)
          (u64vector-set! os8 1 n-cow)
          (u64vector-set! os8 2 n-elide)
          (u64vector-set! os8 3 n-q4)
          (u64vector-set! os8 4 n-q8)
          (u64vector-set! os8 5 n-fp16)
          (u64vector-set! os8 6 (* nh 32768))
          (u64vector-set! os8 7 cbytes)
          1)
        (let* ((t  (emmu-classify-gdn-head-pure (u32vector-ref rv h) (u32vector-ref dv h) cl pi))
               (cb (+ cbytes (emmu-tier-bytes-128x128-pure t))))
          (u8vector-set! ot h t)
          (case t
            ((0)  (lp (fx+ h 1) (fx+ n-cow 1) n-elide n-q4 n-q8 n-fp16 cb))
            ((1)  (lp (fx+ h 1) n-cow (fx+ n-elide 1) n-q4 n-q8 n-fp16 cb))
            ((2)  (lp (fx+ h 1) n-cow n-elide (fx+ n-q4 1) n-q8 n-fp16 cb))
            ((3)  (lp (fx+ h 1) n-cow n-elide n-q4 (fx+ n-q8 1) n-fp16 cb))
            (else (lp (fx+ h 1) n-cow n-elide n-q4 n-q8 (fx+ n-fp16 1) cb))))))))
