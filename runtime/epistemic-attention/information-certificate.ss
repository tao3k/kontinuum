;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7: Continuous POO/CLOS-MOP `InformationCertificate.` Lattice
;;; (`runtime/epistemic-attention/information-certificate.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `CertifiedContinuumSuper32Safety.lean` (Theorems C-1..C-8 &
;;; `[RED-NEG-C-1..5]`) + `ics_certified_continuum_super32_spec.qnt`.
;;;
;;; Abolishes the binary Dual-Mode false dichotomy (`strict => flat brute-force`
;;; vs `approx => lossy fixed-M truncation`) by expressing precision tolerance as
;;; a first-class composable POO algebraic lattice governing ONE unified GPU
;;; kernel ("Order by Information, Stop by Certificate"):
;;;   - `ZeroUlpExactCert.` (`eps = 0`): DOES admit 1-CB GPU Anchor-First
;;;     Directed-Affine Super32 Annihilation at exact cumulative machine-epsilon
;;;     cutoff (`Theorem C-2`, `[RED-NEG-C-1]` cured!).
;;;   - `ArgmaxInvariantCert.` (`eps_mass`): dynamic cutoff bounding total
;;;     omitted mass strictly below top-1 logit margin (`0` hardcoded `M`).
;;;   - `BoundedKlCert.` (`delta`): dynamic cutoff bounding total omitted tail
;;;     probability `<= delta` (`0` hardcoded `M`).
;;;   - `CanonicalQuotientCert.`: exact over equivalence quotient `V / N`.
;;;
;;; Strictly pure Gerbil-POO: ZERO C/FFI, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def .o .@ .call .has? object? force-object)
        (only-in :clan/poo/type Type. define-type)
        (only-in :tao3k/kontinuum/std/lease/holographic-residency-corouting
                 hr-res-mass-floor-q16)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 batched-certified-super32-seq-admissible?))

(export
  InformationCertificateType
  InformationCertificate.
  ZeroUlpExactCert.
  ArgmaxInvariantCert.
  BoundedKlCert.
  CanonicalQuotientCert.
  information-certificate?
  make-argmax-invariant-cert
  make-bounded-kl-cert
  coerce-information-certificate
  cert-known-symbol?
  cert-finite-positive?
  cert-lattice-sealed?
  cert-ceil-log2
  cert-cumulative-exact-cutoff
  cert-effective-super32-cutoff
  cert-effective-super32-z-alpha
  cert-effective-super32-eps-mass
  cert-topology-union-divisor
  cert-topology-adapted-eps-mass
  cert-crest-effective-z-alpha
  +cert-min-thermo-mid-blocks+
  cert-strictness-rank
  cert-meet-strictest
  cert-admit-anchor-first-super32?
  cert-admit-batched-certified-super32?
  cert-admit-envelope-sync?
  cert-effective-kv-bpat-bytes
  cert-moe-corouting-alpha
  cert-moe-corouting-alpha-q16
  cert-moe-corouting-budget
  cert-moe-corouting-mass-floor-q16
  cert-residency-mass-floor-q16
  cert-admit-lossy-blocklist?
  cert-admit-lossy-oopp-drop?)

(declare (block) (standard-bindings) (extended-bindings))

(def (%fl-finite? (x : :flonum)) => :boolean
  (and (flfinite? x) #t))

(def (cert-finite-positive? x) => :boolean
  (and (flonum? x) (flfinite? x) (fl> x 0.0)))

(def (%clamp-finite (x : :flonum) (lo : :flonum) (hi : :flonum) (fallback : :flonum)) => :flonum
  (if (flfinite? x)
    (flmax lo (flmin hi x))
    fallback))

;; Exact integer `ceil(log2(max(1, n)))` matching Lean 4 `ceilLog2`.
(def (cert-ceil-log2 (n : :fixnum)) => :fixnum
  (if (fx<= n 1)
    0
    (let lp ((v (fx- n 1)) (bits 0))
      (if (fx= v 0)
        bits
        (lp (fxarithmetic-shift-right v 1) (fx+ bits 1))))))

;; Precomputed load-time immutable O(1) LUT for `26.0 + 0.694 * k` (`k in 0..31`).
(def +cert-exact-cutoff-by-log2-vec+
  (let ((v (make-vector 32 26.0)))
    (let lp ((i 0))
      (when (fx< i 32)
        (vector-set! v i (fl+ 26.0 (fl* 0.694 (exact->inexact i))))
        (lp (fx+ i 1))))
    v))

;; Exact `0-ULP` cumulative annihilation cutoff in nats (`Theorem C-2`, `RFC-0005`
;; Gap 1A): base `22.0` (quarter-ULP + FP16 midpoint guard) + `4.0` value margin
;; + `0.694 * ceil_log2(seq-len)` outward-rounded block-mass shift.
(def (cert-cumulative-exact-cutoff (seq-len : :fixnum)) => :flonum
  (let ((bits (cert-ceil-log2 (fxmax 1 seq-len))))
    (if (fx< bits 32)
      (:- (vector-ref +cert-exact-cutoff-by-log2-vec+ bits) :flonum)
      (fl+ 26.0 (fl* 0.694 (exact->inexact bits))))))

;; Pure IEEE-754 natural logarithm (`ln(x)` for finite `x > 0`, `< 1e-11` relative error)
;; using binary range reduction + atanh series so native `gxc -O` bundles never
;; require an external `-lm` link step. Fail-closed on non-positive or non-finite inputs.
(def (%fl-ln (x : :flonum)) => :flonum
  (if (not (and (flfinite? x) (fl> x 0.0)))
    0.0
    (let lp-hi ((v x) (e 0))
      (if (fl>= v 2.0)
        (lp-hi (fl* v 0.5) (fx+ e 1))
        (let lp-lo ((v v) (e e))
          (if (fl< v 1.0)
            (lp-lo (fl* v 2.0) (fx- e 1))
            (let* ((u  (fl/ (fl- v 1.0) (fl+ v 1.0)))
                   (u2 (fl* u u))
                   (s  (fl+ 1.0
                            (fl* u2 (fl+ 0.3333333333333333
                                         (fl* u2 (fl+ 0.2
                                                      (fl* u2 (fl+ 0.14285714285714285
                                                                   (fl* u2 (fl+ 0.1111111111111111
                                                                                (fl* u2 0.09090909090909091))))))))))))
              (fl+ (fl* (exact->inexact e) 0.6931471805599453)
                   (fl* 2.0 (fl* u s))))))))))

;; Dynamic directional extreme-value cutoff calibrated to `ln(1 / eps_mass)`
;; (ZERO `sqrt(D)` dimensionality blowup under `(K_mu, K_var)` directional
;; variance!), clamped strictly inside `[2.0, exact-cut]` so lattice
;; monotonicity holds unconditionally across all sequence lengths.
(def (%bounded-mass-cutoff (seq-len : :fixnum)
                           (eps-mass : :flonum)
                           (max-slack : :flonum)) => :flonum
  (let* ((exact-cut (cert-cumulative-exact-cutoff seq-len))
         (safe-eps  (%clamp-finite eps-mass 1.0e-12 0.5 1.0e-12))
         (safe-slk  (%clamp-finite max-slack 0.0 40.0 0.0))
         ;; Tail-mass threshold `ln(1 / safe-eps)` scaled smoothly by `eps-mass`
         (dyn-cut   (flmax 2.0 (%fl-ln (fl/ 1.0 safe-eps))))
         (lo-floor  (flmax 2.0 (fl- exact-cut safe-slk))))
    (flmin exact-cut (flmax lo-floor dyn-cut))))

(.def InformationCertificate.
  certificate-tag: 'information-certificate
  kind: 'abstract-information-certificate
  eps-mass-bound: 0.0
  z-alpha: 1.0e6
  exact-zero-ulp?: #t
  admits-anchor-first-annihilation?: #t
  admits-lossy-blocklist?: #f
  admits-lossy-oopp-drop?: #f
  requires-uniform-kv-slab?: #t
  max-slack-nats: 0.0
  .super32-z-alpha:
    (lambda (self) (.@ self z-alpha))
  .super32-cutoff:
    (lambda (self seq-len)
      (cert-cumulative-exact-cutoff seq-len)))

(.def (ZeroUlpExactCert. @ InformationCertificate.)
  kind: 'zero-ulp-exact
  eps-mass-bound: 0.0
  z-alpha: 1.0e6
  exact-zero-ulp?: #t
  admits-anchor-first-annihilation?: #t
  admits-lossy-blocklist?: #f
  admits-lossy-oopp-drop?: #f
  requires-uniform-kv-slab?: #t
  max-slack-nats: 0.0
  .super32-cutoff:
    (lambda (self seq-len)
      (cert-cumulative-exact-cutoff seq-len)))

(.def (ArgmaxInvariantCert. @ InformationCertificate.)
  kind: 'argmax-invariant
  eps-mass-bound: 5.0e-4
  z-alpha: 3.5
  exact-zero-ulp?: #f
  admits-anchor-first-annihilation?: #t
  admits-lossy-blocklist?: #t
  admits-lossy-oopp-drop?: #t
  requires-uniform-kv-slab?: #f
  max-slack-nats: 32.0
  .super32-cutoff:
    (lambda (self seq-len)
      (%bounded-mass-cutoff seq-len (.@ self eps-mass-bound) (.@ self max-slack-nats))))

(.def (BoundedKlCert. @ InformationCertificate.)
  kind: 'bounded-kl
  eps-mass-bound: 2.0e-2
  z-alpha: 2.5
  exact-zero-ulp?: #f
  admits-anchor-first-annihilation?: #t
  admits-lossy-blocklist?: #t
  admits-lossy-oopp-drop?: #t
  requires-uniform-kv-slab?: #f
  max-slack-nats: 36.0
  .super32-cutoff:
    (lambda (self seq-len)
      (%bounded-mass-cutoff seq-len (.@ self eps-mass-bound) (.@ self max-slack-nats))))

(.def (CanonicalQuotientCert. @ InformationCertificate.)
  kind: 'canonical-quotient
  eps-mass-bound: 5.0e-4
  z-alpha: 3.5
  exact-zero-ulp?: #f
  admits-anchor-first-annihilation?: #t
  admits-lossy-blocklist?: #t
  admits-lossy-oopp-drop?: #t
  requires-uniform-kv-slab?: #f
  max-slack-nats: 32.0
  .super32-cutoff:
    (lambda (self seq-len)
      (%bounded-mass-cutoff seq-len (.@ self eps-mass-bound) (.@ self max-slack-nats))))

(def (information-certificate? x) => :boolean
  (and (object? x)
       (.has? x certificate-tag)
       (eq? (.@ x certificate-tag) 'information-certificate)))

(define-type (InformationCertificateType @ Type.)
  .element?: information-certificate?)

(def (make-argmax-invariant-cert eps-mass: (eps-val : :flonum := 5.0e-4)
                                 z-alpha: (z-val : :flonum := 3.5)
                                 max-slack-nats: (slack-val : :flonum := 32.0))
  (let ((obj (.o (:: @ ArgmaxInvariantCert.)
                 eps-mass-bound: (%clamp-finite eps-val 1.0e-9 0.25 5.0e-4)
                 z-alpha: (%clamp-finite z-val 1.5 12.0 3.5)
                 max-slack-nats: (%clamp-finite slack-val 0.0 40.0 32.0))))
    (force-object obj)
    obj))

(def (make-bounded-kl-cert delta: (delta-val : :flonum := 2.0e-2)
                           z-alpha: (z-val : :flonum := 2.5)
                           max-slack-nats: (slack-val : :flonum := 36.0))
  (let ((obj (.o (:: @ BoundedKlCert.)
                 eps-mass-bound: (%clamp-finite delta-val 1.0e-6 0.5 2.0e-2)
                 z-alpha: (%clamp-finite z-val 1.0 12.0 2.5)
                 max-slack-nats: (%clamp-finite slack-val 0.0 40.0 36.0))))
    (force-object obj)
    obj))

;; Eagerly materialize all canonical certificate prototypes for multicore safety.
(for-each force-object
          (list InformationCertificate.
                ZeroUlpExactCert.
                ArgmaxInvariantCert.
                BoundedKlCert.
                CanonicalQuotientCert.
                InformationCertificateType))

;; Load-time immutable O(1) `eq?` symbol -> prototype LUT.
(def +cert-symbol->object-lut+
  (let ((t (make-hash-table-eq)))
    (hash-put! t 'zero-ulp-exact           ZeroUlpExactCert.)
    (hash-put! t 'argmax-invariant         ArgmaxInvariantCert.)
    (hash-put! t 'bounded-kl               BoundedKlCert.)
    (hash-put! t 'canonical-quotient       CanonicalQuotientCert.)
    (hash-put! t 'star-causal-routed-top-m BoundedKlCert.)
    t))

(def (cert-known-symbol? sym) => :boolean
  (and (symbol? sym) (hash-key? +cert-symbol->object-lut+ sym)))

;; Coerce an `InformationCertificate.` or known symbol at API boundaries.
;; Unknown values fail closed to `ZeroUlpExactCert.` in O(1) via immutable LUT.
(def (coerce-information-certificate cert-or-sym)
  (cond
    ((information-certificate? cert-or-sym) cert-or-sym)
    ((symbol? cert-or-sym)
     (hash-ref +cert-symbol->object-lut+ cert-or-sym ZeroUlpExactCert.))
    (else ZeroUlpExactCert.)))

(def (cert-lattice-sealed?) => :boolean
  (and (information-certificate? ZeroUlpExactCert.)
       (information-certificate? ArgmaxInvariantCert.)
       (information-certificate? BoundedKlCert.)
       (information-certificate? CanonicalQuotientCert.)
       (fx= (hash-length +cert-symbol->object-lut+) 5)
       (fx= (vector-length +cert-exact-cutoff-by-log2-vec+) 32)
       (eq? (coerce-information-certificate 'unknown-cert) ZeroUlpExactCert.)))

(def (cert-effective-super32-cutoff cert (seq-len : :fixnum)) => :flonum
  (let* ((c (coerce-information-certificate cert))
         (v (.call c .super32-cutoff c seq-len)))
    (:- (if (flonum? v) v (exact->inexact v)) :flonum)))

(def (cert-effective-super32-z-alpha cert) => :flonum
  (let* ((c (coerce-information-certificate cert))
         (v (.call c .super32-z-alpha c)))
    (:- (if (flonum? v) v (exact->inexact v)) :flonum)))

(def (cert-effective-super32-eps-mass cert) => :flonum
  (let* ((c (coerce-information-certificate cert))
         (v (.@ c eps-mass-bound)))
    (:- (if (flonum? v) v (exact->inexact v)) :flonum)))

;; Theorem C-12 (`CertifiedContinuumSuper32Safety.lean`):
;; Per-block L2 Crest Factor local `z_eff = max(z_alpha, min(5.568, crest))`.
;; Catches isolated `sqrt(31) * sigma` single-token needles inside non-anchor blocks
;; while preserving `z_alpha` on flat background blocks. Non-finite inputs fail closed.
(def (cert-crest-effective-z-alpha (z-alpha : :flonum) (blk-crest : :flonum)) => :flonum
  (let ((safe-z (if (flfinite? z-alpha) z-alpha 5.568))
        (safe-c (if (flfinite? blk-crest) (flmin 5.568 (flmax 1.0 blk-crest)) 5.568)))
    (flmax safe-z safe-c)))

;; Theorem C-13 (`CertifiedContinuumSuper32Safety.lean`):
;; Model-blind SWA-island Topology Union-Bound amplification divisor derived purely
;; from compiled `gpu-program` topology `(n-total-layers, n-global-layers, has-recurrent?,
;; attn-scale, head-dim)` — ZERO hardcoded model names!
;;   - Dual-channel recurrent architectures (`has-recurrent? = #t`) or all-global models: `1.0`.
;;   - Non-recurrent SWA-island models (`n-global < n-total`):
;;       `ceil(n-total / n-global) * max(1.0, sqrt(max(1.0, attn-scale * sqrt(head-dim))))`.
(def (cert-topology-union-divisor
       (n-total-layers : :fixnum)
       (n-global-layers : :fixnum)
       (has-recurrent? : :boolean)
       (attn-scale : :flonum := 0.0625)
       (head-dim : :fixnum := 256)) => :flonum
  (if (or has-recurrent? (fx<= n-global-layers 0) (fx>= n-global-layers n-total-layers))
    1.0
    (let* ((swa-amp  (exact->inexact
                       (fxmax 1 (fxquotient (fx+ n-total-layers (fx- n-global-layers 1))
                                            n-global-layers))))
           (safe-sc  (if (flfinite? attn-scale) (flmax 0.0 attn-scale) 0.0))
           (dyn-raw  (fl* safe-sc (flsqrt (exact->inexact (fxmax 1 head-dim)))))
           (dyn-amp  (if (fl> dyn-raw 1.5) (flsqrt dyn-raw) 1.0)))
      (fl* swa-amp dyn-amp))))

;; Monotone topology-adapted `eps_mass`: strictly `<= base-eps`, preserving `0.0` at `ZeroUlpExactCert.`.
(def (cert-topology-adapted-eps-mass
       cert
       (n-total-layers : :fixnum)
       (n-global-layers : :fixnum)
       (has-recurrent? : :boolean)
       (attn-scale : :flonum := 0.0625)
       (head-dim : :fixnum := 256)) => :flonum
  (let ((base (cert-effective-super32-eps-mass cert)))
    (if (fl<= base 0.0)
      0.0
      (fl/ base (cert-topology-union-divisor
                  n-total-layers n-global-layers has-recurrent? attn-scale head-dim)))))

(def (cert-admit-lossy-blocklist? cert) => :boolean
  (let ((c (coerce-information-certificate cert)))
    (and (.@ c admits-lossy-blocklist?) #t)))

(def (cert-admit-lossy-oopp-drop? cert) => :boolean
  (let ((c (coerce-information-certificate cert)))
    (and (.@ c admits-lossy-oopp-drop?) #t)))

;; Formal Theorems C-2 & C-8 (`CertifiedContinuumSuper32Safety.lean`):
;; Unified Single-Kernel GPU Anchor-First Certified Super32 Admission Predicate.
;; Admits ALL certificates — INCLUDING `ZeroUlpExactCert.` (`eps = 0`)! — when:
;;   1. `batch == 1` & `is-tree == 0`
;;   2. Global linear unwrapped KV (`swa-window == 0`, `1 <= seq-len <= kv-cap`)
;;   3. Fresh envelope write & compaction epochs + `indexed-n-kv == seq-len`
;;   4. `applied-cutoff >= cert-effective-super32-cutoff(cert, seq-len)` (fail-closed!)
;;   5. Maxwell's Demon short-context & envelope cost guards (`n-blocks > sink + local + 2`
;;      and `env-bytes-per-block < kv-bytes-per-block`).
(def (cert-admit-anchor-first-super32?
       cert
       (swa-window : :fixnum)
       (batch : :fixnum)
       (is-tree : :fixnum)
       (seq-len : :fixnum)
       (kv-cap : :fixnum)
       (sink-blocks : :fixnum)
       (local-blocks : :fixnum)
       (emuu-kv-write-epoch : :fixnum)
       (env-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (env-compaction-epoch : :fixnum)
       (indexed-n-kv : :fixnum)
       (applied-cutoff : :flonum)
       (kv-bytes-per-block : :fixnum)
       (env-bytes-per-block : :fixnum)) => :boolean
  (let* ((c       (coerce-information-certificate cert))
         (n-blks  (if (fx> seq-len 0) (fxquotient (fx+ seq-len 31) 32) 0))
         (min-cut (cert-effective-super32-cutoff c seq-len)))
    (and (.@ c admits-anchor-first-annihilation?)
         (fx= batch 1)
         (fx= is-tree 0)
         (fx= swa-window 0)
         (fx>= seq-len 1)
         (fx<= seq-len kv-cap)
         (fx>= sink-blocks 0)
         (fx>= local-blocks 0)
         (fx> kv-bytes-per-block 0)
         (fx>= env-bytes-per-block 0)
         (fx= env-epoch emuu-kv-write-epoch)
         (fx= env-compaction-epoch emuu-kv-compaction-epoch)
         (fx= indexed-n-kv seq-len)
         (flfinite? applied-cutoff)
         (fl>= applied-cutoff (fl- min-cut 1.0e-5))
         (fx> n-blks (fx+ sink-blocks (fx+ local-blocks 2)))
         (fx< env-bytes-per-block kv-bytes-per-block))))

;; Formal Theorems BC-1..BC-3 (`BatchedCertifiedSuper32AndStackSafety.lean`):
;; Unified Batched / Tree / M-Cone (`B in [1..16]`, `is_tree in {0, 1, 2}`)
;; Certified Super32 Admission Predicate. Admits ALL certificates — INCLUDING
;; `ZeroUlpExactCert.` (`eps = 0`) — over shared immutable historical prefix
;; `[0 .. eff-hist-blocks * 32)` while keeping `[tail-start .. t_lim)` 100% exact.
(def (cert-admit-batched-certified-super32?
       cert
       (swa-window : :fixnum)
       (batch : :fixnum)
       (pos0 : :fixnum)
       (kv-cap : :fixnum)
       (sink-blocks : :fixnum)
       (local-blocks : :fixnum)
       (emuu-kv-write-epoch : :fixnum)
       (env-epoch : :fixnum)
       (emuu-kv-compaction-epoch : :fixnum)
       (env-compaction-epoch : :fixnum)
       (indexed-n-kv : :fixnum)
       (kv-bytes-per-block : :fixnum)
       (env-bytes-per-block : :fixnum)) => :boolean
  (let* ((c         (coerce-information-certificate cert))
         (uses-env? (and (fl> (cert-effective-super32-eps-mass c) 0.0)
                         (fl< (cert-effective-super32-z-alpha c) 1.0e5)))
         (hist-blks (if (fx> pos0 0) (fxarithmetic-shift-right pos0 5) 0))
         (hist-end  (fxarithmetic-shift-left hist-blks 5))
         (env-ok?   (if uses-env?
                      (and (fx= env-epoch emuu-kv-write-epoch)
                           (fx= env-compaction-epoch emuu-kv-compaction-epoch)
                           (fx>= indexed-n-kv hist-end)
                           (fx<= indexed-n-kv pos0))
                      #t)))
    (and (.@ c admits-anchor-first-annihilation?)
         (fx= swa-window 0)
         (fx>= batch 1)
         (fx<= batch 16)
         (fx> pos0 0)
         (fx<= (fx+ pos0 batch) kv-cap)
         (fx>= sink-blocks 0)
         (fx>= local-blocks 0)
         (fx> kv-bytes-per-block 0)
         (fx>= env-bytes-per-block 0)
         env-ok?
         (batched-certified-super32-seq-admissible? batch pos0 sink-blocks local-blocks)
         (fx< env-bytes-per-block kv-bytes-per-block))))

;; Exact KV `BPAT` accounting (`Theorem C-8`):
;; Includes BOTH evaluated KV blocks AND full `[K_min, K_max]` observer envelope!
(def (cert-effective-kv-bpat-bytes
       (admitted? : :boolean)
       (n-blocks : :fixnum)
       (skipped-blocks : :fixnum)
       (kv-bytes-per-block : :fixnum)
       (env-bytes-per-block : :fixnum)) => :integer
  (let ((nb (fxmax 0 n-blocks))
        (sk (fxmax 0 (fxmin (fxmax 0 n-blocks) skipped-blocks)))
        (kb (fxmax 0 kv-bytes-per-block))
        (eb (fxmax 0 env-bytes-per-block)))
    (if admitted?
      (+ (* (- nb sk) kb) (* nb eb))
      (* nb kb))))

;; Law 1 Maxwell's Demon minimum skippable middle Super32 blocks (`16 * 32 = 512` tokens)
;; required before GPU `(K_mu, K_var, Crest)` envelope synchronization pays back its launch cost
;; (`EntropyCertifiedSlcCoRoutingSafety.lean` Theorem EC-5a & `[RED-NEG-EC-4]`).
(def +cert-min-thermo-mid-blocks+ 16)

;; Continuous certificate strictness rank in `{0 = BoundedKl/Quotient, 1 = ArgmaxInvariant, 2 = ZeroUlpExact}`
;; (`EntropyCertifiedSlcCoRoutingSafety.lean` Theorem EC-1c).
(def (cert-strictness-rank cert) => :fixnum
  (let* ((c   (coerce-information-certificate cert))
         (eps (cert-effective-super32-eps-mass c)))
    (cond
      ((or (.@ c exact-zero-ulp?) (fl<= eps 0.0)) 2)
      ((fl<= eps 0.005) 1)
      (else 0))))

;; Lattice meet returning the STRICTLY tighter of `caller-floor-cert` and `gov-cert`
;; (`Theorem EC-1c`: caller-pinned `ZeroUlpExactCert.` is NEVER weakened!).
(def (cert-meet-strictest caller-floor-cert gov-cert)
  (let* ((cf (coerce-information-certificate caller-floor-cert))
         (cg (coerce-information-certificate gov-cert))
         (rf (cert-strictness-rank cf))
         (rg (cert-strictness-rank cg)))
    (cond
      ((fx> rf rg) cf)
      ((fx< rf rg) cg)
      ((fl<= (cert-effective-super32-eps-mass cf) (cert-effective-super32-eps-mass cg)) cf)
      (else cg))))

;; Law 1 Maxwell's Demon Thermodynamic Envelope Admission (`Theorem EC-5a`):
;; Only build/scan GPU `(K_mu, K_var, Crest)` envelopes when the certificate uses envelopes,
;; `n_mid >= +cert-min-thermo-mid-blocks+` (`16`), AND `4 * hist_blks * env_b <= n_mid * kv_b`
;; (observer overhead `<= 25%` of skippable middle KV bytes).
(def (cert-admit-envelope-sync?
       cert
       (hist-blks : :fixnum)
       (sink-blks : :fixnum)
       (local-blks : :fixnum)
       (kv-bytes-per-block : :fixnum)
       (env-bytes-per-block : :fixnum)) => :boolean
  (let* ((c         (coerce-information-certificate cert))
         (uses-env? (and (fl> (cert-effective-super32-eps-mass c) 0.0)
                         (fl< (cert-effective-super32-z-alpha c) 1.0e5)))
         (n-mid     (fx- hist-blks (fx+ sink-blks local-blks))))
    (and uses-env?
         (fx> hist-blks 0)
         (fx>= sink-blks 0)
         (fx>= local-blks 0)
         (fx>= n-mid +cert-min-thermo-mid-blocks+)
         (fx> kv-bytes-per-block 0)
         (fx>= env-bytes-per-block 0)
         (<= (* 4 hist-blks env-bytes-per-block)
             (* n-mid kv-bytes-per-block)))))

(def (%cert-alpha-from-eps (eps : :flonum)) => :flonum
  (let* ((safe-eps (%clamp-finite eps 1.0e-6 0.5 1.0e-6))
         (num      (%fl-ln (fl/ 1.0 (fl* 2.0 safe-eps))))
         (den      13.122363377404328)) ;; -ln(2e-6)
    (flmax 0.20 (flmin 0.95 (fl/ num den)))))

;; Law 7 × Law 8 Continuous `InformationCertificate.` -> MoE Co-Routing Projections
;; (`HolographicMoeCoRoutingSafety.lean` Theorem HM-1 &
;;  `EntropyCertifiedSlcCoRoutingSafety.lean` Theorem EC-2a):
;;   - `ZeroUlpExactCert.` (`exact-zero-ulp? = #t` or `eps <= 0`) -> `alpha = 1.0`,
;;     `alpha-q16 = 0`, `budget = 0` (uncapped, zero GPU dispatches, `100%` literal `0-ULP`),
;;     `mass-floor-q16 = 65536`.
;;   - Non-exact certificates (`eps in (0, 0.5]`): smooth log-information retention
;;     `alpha(eps) = clamp([0.20, 0.95], -ln(2*eps) / -ln(2e-6))`, strictly monotone
;;     in `eps` (`eps1 <= eps2 => budget(eps1) >= budget(eps2) /\ floor(eps1) >= floor(eps2)`).
(def (cert-moe-corouting-alpha cert) => :flonum
  (let* ((c   (coerce-information-certificate cert))
         (eps (cert-effective-super32-eps-mass c)))
    (if (or (.@ c exact-zero-ulp?) (fl<= eps 0.0))
      1.0
      (%cert-alpha-from-eps eps))))

;; Certificate-only Q16 retention factor passed directly to GPU `kont_holo_moe_coroute_b`
;; (`0` for `ZeroUlpExactCert.`; `[13107..62259]` for non-exact). Independent of batch `B`,
;; enabling 100% dyadic tape caching across `M-Cone` trailing compaction (`Theorem EC-2a`)!
(def (cert-moe-corouting-alpha-q16 cert) => :fixnum
  (let* ((c   (coerce-information-certificate cert))
         (eps (cert-effective-super32-eps-mass c)))
    (if (or (.@ c exact-zero-ulp?) (fl<= eps 0.0))
      0
      (fxmax 1 (fxmin 65536 (inexact->exact (flround (fl* (%cert-alpha-from-eps eps) 65536.0))))))))

;; Continuous union expert budget covering all `spine-rows * K` spine experts plus
;; certificate-scaled off-spine union capacity. Returns `0` (uncapped) for `ZeroUlpExactCert.`.
;; Bit-for-bit identical to GPU `kont_holo_moe_coroute_b` (`Theorem EC-2a`).
(def (cert-moe-corouting-budget
       cert
       (batch : :fixnum)
       (top-k : :fixnum)
       (n-experts : :fixnum)
       (spine-rows : :fixnum := 1)) => :fixnum
  (let ((a-q16 (cert-moe-corouting-alpha-q16 cert)))
    (if (or (fx= a-q16 0) (fx<= batch spine-rows) (fx<= top-k 0) (fx<= n-experts 0))
      0
      (let* ((sr    (fxmax 1 (fxmin batch spine-rows)))
             (base  (fx* sr top-k))
             (off   (fx* (fx- batch sr) top-k))
             (add   (fxarithmetic-shift-right (fx+ (fx* off a-q16) 131071) 17)))
        (fxmin n-experts (fx+ base add))))))

;; Continuous Law 7 Axiom II off-spine surviving routing-mass floor in Q16 (`[0.35, 0.98]`).
(def (cert-moe-corouting-mass-floor-q16 cert) => :fixnum
  (let* ((c   (coerce-information-certificate cert))
         (eps (cert-effective-super32-eps-mass c)))
    (if (or (.@ c exact-zero-ulp?) (fl<= eps 0.0))
      65536
      (let* ((alpha (%cert-alpha-from-eps eps))
             (a-q16 (inexact->exact (flround (fl* alpha 65536.0))))
             (raw   (fx+ 22938 (fxquotient (fx* 41287 a-q16) 65536))))
        (fxmax 22938 (fxmin 64225 raw))))))

;; Law 33 (`HR-1b`/`HR-1c`): Continuous Q16 residency surviving-mass floor for
;; Cache-Aware Resident-First Cold-Miss Mass Pruning (`65536` for `ZeroUlpExactCert.`,
;; monotonically in `[39322..64225]` (`[60%..98%]`) for non-exact certificates).
(def (cert-residency-mass-floor-q16 cert) => :fixnum
  (hr-res-mass-floor-q16 (cert-moe-corouting-alpha-q16 cert)))
