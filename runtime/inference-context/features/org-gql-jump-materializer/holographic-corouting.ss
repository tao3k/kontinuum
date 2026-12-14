;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/holographic-corouting
;;;
;;; Constitutional Law 8: Context-Parameter Holographic Co-Routing Algebra
;;; (`OrgContext / ISO GQL <-> EMUU-KV <-> Pure-Scheme LazyLoader <-> Certified Super32`).
;;;
;;; Formal Proofs: `HolographicContextParameterCoRoutingSafety.lean`
;;; (Theorems HC-1..HC-8 & `[RED-NEG-HC-1..5]`) +
;;; `ics_holographic_context_parameter_corouting_spec.qnt`.
;;;
;;; Guarantees:
;;;   1. Strictly `<= 128 B` content-addressed wire-bounded `holographic-corouting-signature`
;;;      (`32 B` header + `<= 32` packed `(layer, expert)` pairs `2 B` each + `<= 8` `u32`
;;;      Super32 anchor words = `<= 128 B`), sealed by FNV-64 integrity digest.
;;;   2. ZERO hardcoded domain dictionaries or fixed context caps: hot-expert affinity
;;;      is distilled purely online from live GPU router observations.
;;;   3. Fail-closed cross-tenant, cross-model, and `DRed`-stale hologram isolation.
;;;   4. Continuous `InformationCertificate.` monotone meet (NEVER weakens caller cert).
;;;   5. Unified UMA headroom conservation (`floor + emmu_kv + hot_experts + prefetch <= usable`),
;;;      floor (`c4_rank == 0`), pin (`pins > 0`), active-region, and cooldown hysteresis protection.
;;;   6. Maxwell's Demon prefetch net-ROI gate (`obs_bytes + wasted_prefetch < avoided_cold_faults`).
;;;   7. Wait-free CAS-COW store (`atomic-box`), ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ fnv64-mix-int-le fnv64-u8vector-range)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string c4-stable-sort)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 ArgmaxInvariantCert.
                 BoundedKlCert.
                 CanonicalQuotientCert.
                 coerce-information-certificate
                 cert-effective-super32-eps-mass))

(export
  +hologram-wire-magic+
  +hologram-wire-header-bytes+
  +hologram-max-expert-coords+
  +hologram-max-anchor-words+
  +hologram-wire-max-bytes+
  (struct-out holographic-corouting-signature)
  (struct-out holographic-corouting-plan)
  (struct-out holographic-signature-store)
  hologram-wire-bytes
  hologram-pack-coord-u16
  hologram-unpack-coord-u16
  hologram-cert-eps-micro
  hologram-cert-meet
  hologram-signature-admissible?
  hologram-maxwell-prefetch-admissible?
  hologram-distill-signature
  hologram-encode-signature-u8
  hologram-decode-signature-u8
  hologram-plan-corouting
  create-holographic-signature-store
  hologram-store-publish!
  hologram-store-lookup-admitted
  hologram-store-dred-invalidate!
  hologram-store-stats
  HolographicCoRouting.)

(def +hologram-wire-magic+        #x484F4C4F) ; "HOLO"
(def +hologram-wire-header-bytes+ 32)
(def +hologram-max-expert-coords+ 32)
(def +hologram-max-anchor-words+  8)
(def +hologram-wire-max-bytes+    128)

;; Fixed `<= 128 B` content-addressed Context-Parameter Holographic Signature.
;; `hot-expert-coords` is a list of `(layer . expert)` pairs (`len <= 32`).
;; `super32-anchor-blocks` is a sorted unique list of Super32 block IDs.
(defstruct holographic-corouting-signature
  ((section-id            : :string)
   (tenant-domain-tag     : :fixnum)
   (model-fingerprint     : :integer)
   (anchor-digest         : :string)
   (content-digest        : :string)
   (raw-content-digest    : :string)
   (dred-invalidated?     : :boolean)
   (hot-expert-coords     : :list)
   (super32-anchor-blocks : :list)
   (cert-eps-micro        : :fixnum)
   (observation-count     : :fixnum)
   (epoch                 : :fixnum)
   (wire-bytes            : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-corouting-signature)

;; Deterministic whole-architecture Co-Routing Plan emitted on OrgContext / ISO GQL wake-up.
(defstruct holographic-corouting-plan
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (admitted-section-ids       : :list)
   (prefetch-experts           : :list)    ;; C4-ordered `(layer . expert)` to promote in LazyLoader
   (pin-experts                : :list)    ;; active-wave experts to pin (capped by UMA headroom)
   (demote-candidates          : :list)    ;; hysteresis/floor/pin-safe eviction candidates
   (super32-anchor-blocks      : :list)    ;; unified OrgContext anchor blocks for CertifiedSuper32
   (effective-certificate      : :t)       ;; monotone meet of caller InformationCertificate.
   (observer-wire-bytes        : :fixnum)
   (estimated-prefetch-bytes   : :integer)
   (fail-closed-fallback-exact? : :boolean)
   (tenant-rejects             : :fixnum)
   (dred-rejects               : :fixnum)
   (model-rejects              : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-corouting-plan)

;; Wait-free CAS-COW directory of `holographic-corouting-signature`s.
;; State vector: `(vector sigs-list epoch publishes hits tenant-rejs dred-rejs model-rejs dred-invals)`
(defstruct holographic-signature-store
  ((state-box : :t))
  final: #t
  id: tao3k/kontinuum#holographic-signature-store)

;; --- 1. Bounded Wire Layout & Coordinate Packing (Theorem HC-4) ---

(def (hologram-wire-bytes (n-coords : :fixnum) (n-anchor-words : :fixnum)) => :fixnum
  (fx+ +hologram-wire-header-bytes+
       (fx+ (fx* (fxmax 0 n-coords) 2)
            (fx* (fxmax 0 n-anchor-words) 4))))

;; Pack `(layer, expert)` into 16 bits: 7-bit layer (`0..127`) | 9-bit expert (`0..511`).
(def (hologram-pack-coord-u16 (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (bitwise-ior (arithmetic-shift (bitwise-and layer #x7F) 9)
               (bitwise-and expert #x1FF)))

(def (hologram-unpack-coord-u16 (word : :fixnum))
  (cons (bitwise-and (arithmetic-shift word -9) #x7F)
        (bitwise-and word #x1FF)))

(def (%put-u16-le! (dst : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! dst off (bitwise-and v #xFF))
  (u8vector-set! dst (fx+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (void))

(def (%put-u32-le! (dst : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (do ((k 0 (fx+ k 1))) ((fx>= k 4))
    (u8vector-set! dst (fx+ off k) (bitwise-and (arithmetic-shift v (fx* -8 k)) #xFF)))
  (void))

(def (%put-u64-le! (dst : :u8vector) (off : :fixnum) (v : :integer)) => :void
  (do ((k 0 (fx+ k 1))) ((fx>= k 8))
    (u8vector-set! dst (fx+ off k) (bitwise-and (arithmetic-shift v (fx* -8 k)) #xFF)))
  (void))

;; Compress arbitrary Super32 anchor block indices into `<= 8` `u32` words
;; (`256` bits covering `[0..255]`, or direct u32 block list capped at 8).
(def (%pack-anchor-words (blocks : :list)) => :list
  (let ((words (make-u32vector +hologram-max-anchor-words+ 0))
        (used-w 0))
    (for-each
      (lambda (b)
        (when (and (fixnum? b) (fx>= b 0) (fx< b (fx* +hologram-max-anchor-words+ 32)))
          (let ((wi (fxarithmetic-shift-right b 5))
                (bi (fxand b 31)))
            (u32vector-set! words wi (bitwise-ior (u32vector-ref words wi) (arithmetic-shift 1 bi)))
            (set! used-w (fxmax used-w (fx+ wi 1))))))
      blocks)
    (let lp ((i 0) (acc '()))
      (if (fx>= i used-w)
        (reverse acc)
        (lp (fx+ i 1) (cons (u32vector-ref words i) acc))))))

(def (%unpack-anchor-words (words : :list)) => :list
  (let lp ((xs words) (wi 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((w (car xs)))
        (let blp ((bi 0) (a2 acc))
          (if (fx>= bi 32)
            (lp (cdr xs) (fx+ wi 1) a2)
            (blp (fx+ bi 1)
                 (if (not (= (bitwise-and w (arithmetic-shift 1 bi)) 0))
                   (cons (fx+ (fx* wi 32) bi) a2)
                   a2))))))))

;; --- 2. Continuous `InformationCertificate.` Monotone Meet (Theorem HC-4a/4b) ---

(def (hologram-cert-eps-micro cert-or-sym) => :fixnum
  (let* ((c   (coerce-information-certificate cert-or-sym))
         (eps (cert-effective-super32-eps-mass c)))
    (if (fl<= eps 0.0)
      0
      (fxmax 1 (inexact->exact (flround (fl* eps 1000000.0)))))))

;; Monotone meet: NEVER weakens caller's precision certificate (`eff_eps <= caller_eps`).
(def (hologram-cert-meet caller-cert (hologram-eps-micro : :fixnum))
  (let* ((cc    (coerce-information-certificate caller-cert))
         (c-eps (hologram-cert-eps-micro cc)))
    (cond
      ((fx<= c-eps 0) ZeroUlpExactCert.)
      ((fx<= hologram-eps-micro 0) ZeroUlpExactCert.)
      ((fx<= c-eps hologram-eps-micro) cc)
      ((fx<= hologram-eps-micro 500) ArgmaxInvariantCert.)
      (else cc))))

;; --- 3. Fail-Closed Admission & Maxwell's Demon Gate (Theorems HC-3 & HC-7) ---

(def (hologram-signature-admissible?
       (req-tenant-tag : :fixnum)
       (req-model-fp : :integer)
       (req-content-digest : :string)
       (sig : holographic-corouting-signature))
  (using (s sig :- holographic-corouting-signature)
    (cond
      ((not (fx= s.tenant-domain-tag req-tenant-tag))
       (values #f 'tenant-mismatch))
      ((not (= s.model-fingerprint req-model-fp))
       (values #f 'model-fingerprint-mismatch))
      ((or s.dred-invalidated? (not (string=? s.content-digest req-content-digest)))
       (values #f 'dred-stale-or-digest-mismatch))
      ((fx> s.wire-bytes +hologram-wire-max-bytes+)
       (values #f 'wire-budget-exceeded))
      (else
       (values #t 'admitted)))))

(def (hologram-maxwell-prefetch-admissible?
       (obs-meta-bytes : :integer)
       (wasted-prefetch-count : :fixnum)
       (prefetch-overhead-bytes : :integer)
       (expected-warm-hits : :fixnum)
       (cold-fault-cost-bytes : :integer)) => :boolean
  (and (fx> expected-warm-hits 0)
       (> cold-fault-cost-bytes 0)
       (< (+ (max 0 obs-meta-bytes)
             (* (fxmax 0 wasted-prefetch-count) (max 0 prefetch-overhead-bytes)))
          (* expected-warm-hits cold-fault-cost-bytes))))

;; --- 4. Pure Online Distillation & `<= 128 B` Wire Codec ---

(def (%dedup-sorted-fixnums (xs : :list)) => :list
  (let ((sorted (c4-stable-sort (filter fixnum? xs) fx<)))
    (let lp ((cur sorted) (prev #f) (acc '()))
      (cond
        ((null? cur) (reverse acc))
        ((and prev (fx= (car cur) prev)) (lp (cdr cur) prev acc))
        (else (lp (cdr cur) (car cur) (cons (car cur) acc)))))))

;; Distill a `<= 128 B` Holographic Co-Routing Signature purely from live GPU
;; `(layer . expert)` activation observations and `OrgContext` Super32 anchor blocks.
;; Strictly ZERO hardcoded domain tables!
(def (hologram-distill-signature
       (section-id : :string)
       (tenant-domain-tag : :fixnum)
       (model-fingerprint : :integer)
       (anchor-digest : :string)
       (content-digest : :string)
       (raw-content-digest : :string)
       (observed-coords : :list)
       (super32-anchor-blocks : :list)
       (caller-cert : :t := ZeroUlpExactCert.)
       (epoch : :fixnum := 1)
       max-coords: (max-coords : :fixnum := +hologram-max-expert-coords+))
  => holographic-corouting-signature
  (let* ((cap   (fxmax 0 (fxmin +hologram-max-expert-coords+ max-coords)))
         (freq  (make-hash-table))
         (total 0))
    (for-each
      (lambda (c)
        (when (and (pair? c) (fixnum? (car c)) (fixnum? (cdr c))
                   (fx>= (car c) 0) (fx< (car c) 128)
                   (fx>= (cdr c) 0) (fx< (cdr c) 512))
          (let ((k (hologram-pack-coord-u16 (car c) (cdr c))))
            (hash-put! freq k (fx+ (or (hash-get freq k) 0) 1))
            (set! total (fx+ total 1)))))
      observed-coords)
    (let* ((pairs '())
           (_     (hash-for-each (lambda (k cnt) (set! pairs (cons (cons k cnt) pairs))) freq))
           ;; Deterministic descending frequency, ascending packed coordinate tie-break (`0-ULP`)
           (ranked (c4-stable-sort
                     pairs
                     (lambda (a b)
                       (or (fx> (cdr a) (cdr b))
                           (and (fx= (cdr a) (cdr b)) (fx< (car a) (car b)))))))
           (top-coords
            (let lp ((xs ranked) (n 0) (acc '()))
              (if (or (null? xs) (fx>= n cap))
                (reverse acc)
                (lp (cdr xs) (fx+ n 1) (cons (hologram-unpack-coord-u16 (caar xs)) acc)))))
           (anc-blks  (%dedup-sorted-fixnums super32-anchor-blocks))
           (anc-words (%pack-anchor-words anc-blks))
           (wbytes    (hologram-wire-bytes (length top-coords) (length anc-words))))
      (make-holographic-corouting-signature
        section-id tenant-domain-tag model-fingerprint
        anchor-digest content-digest raw-content-digest
        #f top-coords anc-blks
        (hologram-cert-eps-micro caller-cert)
        total epoch wbytes))))

;; Serialize signature to a deterministic `<= 128 B` FNV-64-sealed `u8vector`.
;; Layout (32 B header):
;;   [0..3]   magic "HOLO"
;;   [4..7]   tenant-domain-tag (u32)
;;   [8..15]  model-fingerprint (u64)
;;   [16..23] FNV-64(anchor-digest | content-digest)
;;   [24..25] cert-eps-micro (u16, clamped)
;;   [26]     n-coords (u8 <= 32)
;;   [27]     n-anchor-words (u8 <= 8)
;;   [28..31] FNV-32 integrity checksum over payload [0..27] ++ body
;;   [32..]   n-coords * u16 + n-anchor-words * u32
(def (hologram-encode-signature-u8 (sig : holographic-corouting-signature)) => :u8vector
  (using (s sig :- holographic-corouting-signature)
    (let* ((coords (let lp ((xs s.hot-expert-coords) (n 0) (acc '()))
                     (if (or (null? xs) (fx>= n +hologram-max-expert-coords+))
                       (reverse acc)
                       (lp (cdr xs) (fx+ n 1) (cons (car xs) acc)))))
           (awords (%pack-anchor-words s.super32-anchor-blocks))
           (nc     (length coords))
           (nw     (length awords))
           (total  (hologram-wire-bytes nc nw))
           (buf    (make-u8vector total 0))
           (dig64  (c4-fnv1a-64-string (string-append s.anchor-digest "|" s.content-digest))))
      (%put-u32-le! buf 0  +hologram-wire-magic+)
      (%put-u32-le! buf 4  s.tenant-domain-tag)
      (%put-u64-le! buf 8  s.model-fingerprint)
      (%put-u64-le! buf 16 dig64)
      (%put-u16-le! buf 24 (fxmin 65535 (fxmax 0 s.cert-eps-micro)))
      (u8vector-set! buf 26 nc)
      (u8vector-set! buf 27 nw)
      (let lp ((xs coords) (off 32))
        (unless (null? xs)
          (%put-u16-le! buf off (hologram-pack-coord-u16 (caar xs) (cdar xs)))
          (lp (cdr xs) (fx+ off 2))))
      (let lp ((xs awords) (off (fx+ 32 (fx* nc 2))))
        (unless (null? xs)
          (%put-u32-le! buf off (car xs))
          (lp (cdr xs) (fx+ off 4))))
      ;; Seal checksum over bytes [0..27] and [32..total)
      (let* ((h1 (fnv64-u8vector-range buf 0 28))
             (h2 (if (fx> total 32)
                   (fnv64-mix-int-le h1 (fnv64-u8vector-range buf 32 total))
                   h1)))
        (%put-u32-le! buf 28 (bitwise-and h2 #xFFFFFFFF)))
      buf)))

;; Fail-closed decoder verifying magic, length `<= 128 B`, and FNV-32 integrity checksum.
(def (hologram-decode-signature-u8
       (buf : :u8vector)
       (section-id : :string)
       (anchor-digest : :string)
       (content-digest : :string))
  (let ((len (u8vector-length buf)))
    (if (or (fx< len +hologram-wire-header-bytes+) (fx> len +hologram-wire-max-bytes+))
      #f
      (let* ((magic (u8-ref-u32-le buf 0))
             (t-tag (u8-ref-u32-le buf 4))
             (mfp   (u8-ref-u64-le buf 8))
             (dig64 (u8-ref-u64-le buf 16))
             (ceps  (u8-ref-u16-le buf 24))
             (nc    (u8vector-ref buf 26))
             (nw    (u8vector-ref buf 27))
             (csum  (u8-ref-u32-le buf 28))
             (want  (hologram-wire-bytes nc nw))
             (exp-d (c4-fnv1a-64-string (string-append anchor-digest "|" content-digest))))
        (if (or (not (= magic +hologram-wire-magic+))
                (fx> nc +hologram-max-expert-coords+)
                (fx> nw +hologram-max-anchor-words+)
                (not (fx= len want))
                (not (= dig64 exp-d)))
          #f
          (let* ((h1 (fnv64-u8vector-range buf 0 28))
                 (h2 (if (fx> len 32)
                       (fnv64-mix-int-le h1 (fnv64-u8vector-range buf 32 len))
                       h1)))
            (if (not (= csum (bitwise-and h2 #xFFFFFFFF)))
              #f
              (let ((coords
                     (let lp ((i 0) (acc '()))
                       (if (fx>= i nc)
                         (reverse acc)
                         (lp (fx+ i 1)
                             (cons (hologram-unpack-coord-u16 (u8-ref-u16-le buf (fx+ 32 (fx* i 2))))
                                   acc)))))
                    (awords
                     (let ((base (fx+ 32 (fx* nc 2))))
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i nw)
                           (reverse acc)
                           (lp (fx+ i 1)
                               (cons (u8-ref-u32-le buf (fx+ base (fx* i 4))) acc)))))))
                (make-holographic-corouting-signature
                  section-id (:- t-tag :fixnum) mfp anchor-digest content-digest content-digest
                  #f coords (%unpack-anchor-words awords) (:- ceps :fixnum) 1 1 len)))))))))

;; --- 5. Unified UMA-Conserving Co-Routing Planner (Theorems HC-5, HC-6, HC-8) ---

;; `resident-slots` is an optional list of `(layer expert c4-rank pins loaded-epoch)` describing
;; currently hot dynamic LazyLoader slots for hysteresis-safe demotion planning.
(def (hologram-plan-corouting
       (req-tenant-tag : :fixnum)
       (req-model-fp : :integer)
       (section-digest-alist : :list) ;; list of `(section-id . content-digest)`
       (candidate-sigs : :list)
       (caller-cert : :t)
       (usable-uma-bytes : :integer)
       (floor-bytes : :integer)
       (emmu-kv-bytes : :integer)
       (current-hot-expert-bytes : :integer)
       (per-expert-bytes : :integer)
       resident-slots: (resident-slots : :list := '())
       cur-epoch: (cur-epoch : :fixnum := 1)
       cooldown-epochs: (cooldown-epochs : :fixnum := 2))
  => holographic-corouting-plan
  (let* ((eff-cert    (coerce-information-certificate caller-cert))
         (admitted    '())
         (raw-coords  '())
         (raw-anchors '())
         (wire-tot    0)
         (trejs       0)
         (drejs       0)
         (mrejs       0))
    (for-each
      (lambda (sig)
        (when (holographic-corouting-signature? sig)
          (using (s sig :- holographic-corouting-signature)
            (let ((want-pair (assoc s.section-id section-digest-alist)))
              (when want-pair
                (let-values (((ok? why)
                              (hologram-signature-admissible?
                                req-tenant-tag req-model-fp (cdr want-pair) sig)))
                  (if ok?
                    (begin
                      (set! admitted (cons s.section-id admitted))
                      (set! raw-coords (append raw-coords s.hot-expert-coords))
                      (set! raw-anchors (append raw-anchors s.super32-anchor-blocks))
                      (set! wire-tot (fx+ wire-tot s.wire-bytes))
                      (set! eff-cert (hologram-cert-meet eff-cert s.cert-eps-micro)))
                    (case why
                      ((tenant-mismatch) (set! trejs (fx+ trejs 1)))
                      ((model-fingerprint-mismatch) (set! mrejs (fx+ mrejs 1)))
                      (else (set! drejs (fx+ drejs 1)))))))))))
      candidate-sigs)
    (if (null? admitted)
      (make-holographic-corouting-plan
        #f 'no-admitted-hologram '() '() '() '() '() eff-cert
        0 0 #t trejs drejs mrejs)
      (let* ((seen (make-hash-table))
             (uniq-coords '())
             (_ (for-each
                  (lambda (c)
                    (let ((k (hologram-pack-coord-u16 (car c) (cdr c))))
                      (unless (hash-key? seen k)
                        (hash-put! seen k #t)
                        (set! uniq-coords (cons c uniq-coords)))))
                  raw-coords))
             (active-coords (reverse uniq-coords))
             (res-ht (make-hash-table))
             (_ (for-each
                  (lambda (rs)
                    (hash-put! res-ht (hologram-pack-coord-u16 (car rs) (cadr rs)) #t))
                  resident-slots))
             ;; Cold experts needed by the awakened context that aren't already hot
             (cold-needed
              (filter (lambda (c) (not (hash-key? res-ht (hologram-pack-coord-u16 (car c) (cdr c)))))
                      active-coords))
             ;; Unified UMA budget conservation (`Theorem HC-5`)
             (used-now   (+ floor-bytes emmu-kv-bytes current-hot-expert-bytes))
             (free-bytes (max 0 (- usable-uma-bytes used-now)))
             (max-slots  (if (> per-expert-bytes 0) (quotient free-bytes per-expert-bytes) 0))
             (prefetch
              (let lp ((xs cold-needed) (n 0) (acc '()))
                (if (or (null? xs) (>= n max-slots))
                  (reverse acc)
                  (lp (cdr xs) (fx+ n 1) (cons (car xs) acc)))))
             (pref-bytes (* (length prefetch) (max 0 per-expert-bytes)))
             ;; Active-wave pin set = already-resident active coords + admitted prefetches
             (pin-set
              (append (filter (lambda (c) (hash-key? res-ht (hologram-pack-coord-u16 (car c) (cdr c))))
                              active-coords)
                      prefetch))
             ;; Hysteresis / Floor / Pin-safe demotion candidates (`Theorem HC-6`)
             (demotes
              (let ((cands '()))
                (for-each
                  (lambda (rs)
                    (let ((l    (list-ref rs 0))
                          (e    (list-ref rs 1))
                          (rank (list-ref rs 2))
                          (pins (list-ref rs 3))
                          (lep  (list-ref rs 4)))
                      (when (and (fx> rank 0)
                                 (fx= pins 0)
                                 (not (hash-key? seen (hologram-pack-coord-u16 l e)))
                                 (fx>= cur-epoch (fx+ lep cooldown-epochs)))
                        (set! cands (cons (list rank lep l e) cands)))))
                  resident-slots)
                ;; Evict highest C4 rank first, oldest loaded epoch first
                (map (lambda (x) (cons (list-ref x 2) (list-ref x 3)))
                     (c4-stable-sort
                       cands
                       (lambda (a b)
                         (or (fx> (car a) (car b))
                             (and (fx= (car a) (car b)) (fx< (cadr a) (cadr b)))))))))
             (anchors (%dedup-sorted-fixnums raw-anchors)))
        (make-holographic-corouting-plan
          #t 'admitted (reverse admitted) prefetch pin-set demotes anchors
          eff-cert wire-tot pref-bytes #t trejs drejs mrejs)))))

;; --- 6. Wait-Free CAS-COW Holographic Signature Store ---

(def (%cas-update! (box :~ atomic-box?) (fn : :procedure))
  (let lp ()
    (let* ((old (atomic-box-ref box (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (create-holographic-signature-store) => holographic-signature-store
  (make-holographic-signature-store
    (make-atomic-box (vector '() 1 0 0 0 0 0 0))))

(def (hologram-store-publish!
       (store : holographic-signature-store)
       (sig : holographic-corouting-signature)) => :boolean
  (using (s sig :- holographic-corouting-signature)
    (if (fx> s.wire-bytes +hologram-wire-max-bytes+)
      #f
      (begin
        (%cas-update!
          (holographic-signature-store-state-box store)
          (lambda (st)
            (let* ((old-sigs (vector-ref st 0))
                   (ep       (fx+ (vector-ref st 1) 1))
                   (filtered
                    (filter
                      (lambda (x)
                        (using (ex x :- holographic-corouting-signature)
                          (not (and (fx= ex.tenant-domain-tag s.tenant-domain-tag)
                                    (= ex.model-fingerprint s.model-fingerprint)
                                    (string=? ex.section-id s.section-id)))))
                      old-sigs)))
              (vector (cons sig filtered) ep
                      (fx+ (vector-ref st 2) 1)
                      (vector-ref st 3) (vector-ref st 4)
                      (vector-ref st 5) (vector-ref st 6) (vector-ref st 7)))))
        #t))))

(def (hologram-store-lookup-admitted
       (store : holographic-signature-store)
       (req-tenant-tag : :fixnum)
       (req-model-fp : :integer)
       (section-id : :string)
       (req-content-digest : :string))
  (let* ((st   (atomic-box-ref (holographic-signature-store-state-box store) (memory-order acquire)))
         (sigs (vector-ref st 0))
         (hit  #f) (tr 0) (dr 0) (mr 0))
    (for-each
      (lambda (sig)
        (when (and (not hit) (string=? (holographic-corouting-signature-section-id sig) section-id))
          (let-values (((ok? why)
                        (hologram-signature-admissible?
                          req-tenant-tag req-model-fp req-content-digest sig)))
            (if ok?
              (set! hit sig)
              (case why
                ((tenant-mismatch) (set! tr (fx+ tr 1)))
                ((model-fingerprint-mismatch) (set! mr (fx+ mr 1)))
                (else (set! dr (fx+ dr 1))))))))
      sigs)
    (when (or hit (fx> tr 0) (fx> dr 0) (fx> mr 0))
      (%cas-update!
        (holographic-signature-store-state-box store)
        (lambda (cur)
          (vector (vector-ref cur 0) (vector-ref cur 1) (vector-ref cur 2)
                  (fx+ (vector-ref cur 3) (if hit 1 0))
                  (fx+ (vector-ref cur 4) tr)
                  (fx+ (vector-ref cur 5) dr)
                  (fx+ (vector-ref cur 6) mr)
                  (vector-ref cur 7)))))
    (values hit tr dr mr)))

;; Exact `O(blast_radius)` `DRed` invalidation mirroring `EMUU-KV` raw CST edits (`[RED-NEG-HC-5]`).
(def (hologram-store-dred-invalidate!
       (store : holographic-signature-store)
       (tenant-domain-tag : :fixnum)
       (blast-section-ids : :list)) => :fixnum
  (let ((inval-count 0))
    (%cas-update!
      (holographic-signature-store-state-box store)
      (lambda (st)
        (let* ((cnt 0)
               (nxt (map (lambda (sig)
                          (using (s sig :- holographic-corouting-signature)
                            (if (and (fx= s.tenant-domain-tag tenant-domain-tag)
                                     (not s.dred-invalidated?)
                                     (member s.section-id blast-section-ids))
                              (begin
                                (set! cnt (fx+ cnt 1))
                                (make-holographic-corouting-signature
                                  s.section-id s.tenant-domain-tag s.model-fingerprint
                                  s.anchor-digest s.content-digest s.raw-content-digest
                                  #t s.hot-expert-coords s.super32-anchor-blocks
                                  s.cert-eps-micro s.observation-count s.epoch s.wire-bytes))
                              sig)))
                        (vector-ref st 0))))
          (set! inval-count cnt)
          (vector nxt (fx+ (vector-ref st 1) 1)
                  (vector-ref st 2) (vector-ref st 3) (vector-ref st 4)
                  (vector-ref st 5) (vector-ref st 6) (fx+ (vector-ref st 7) cnt)))))
    inval-count))

(def (hologram-store-stats (store : holographic-signature-store)) => :list
  (let ((st (atomic-box-ref (holographic-signature-store-state-box store) (memory-order acquire))))
    `((live-signatures    . ,(length (vector-ref st 0)))
      (epoch              . ,(vector-ref st 1))
      (publishes          . ,(vector-ref st 2))
      (admitted-hits      . ,(vector-ref st 3))
      (tenant-rejects     . ,(vector-ref st 4))
      (dred-rejects       . ,(vector-ref st 5))
      (model-rejects      . ,(vector-ref st 6))
      (dred-invalidations . ,(vector-ref st 7)))))

(.def (HolographicCoRouting. self [])
  role:                    'context-parameter-holographic-corouting-algebra
  max-wire-bytes:          +hologram-wire-max-bytes+
  zero-hardcoded-domains?: #t
  zero-ulp-target-sanctity?: #t
  wire-bytes:              hologram-wire-bytes
  cert-meet:               hologram-cert-meet
  admissible?:             hologram-signature-admissible?
  maxwell-admissible?:     hologram-maxwell-prefetch-admissible?
  distill:                 hologram-distill-signature
  encode-u8:               hologram-encode-signature-u8
  decode-u8:               hologram-decode-signature-u8
  plan:                    hologram-plan-corouting
  create-store:            create-holographic-signature-store
  publish!:                hologram-store-publish!
  lookup-admitted:         hologram-store-lookup-admitted
  dred-invalidate!:        hologram-store-dred-invalidate!
  store-stats:             hologram-store-stats)
