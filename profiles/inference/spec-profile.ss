;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source POO-lowered AOT Speculation Policy Profile Core
;;; (`profiles/inference/spec-profile.ss`, ADR-0072):
;;;
;;;   1. Compile-time `defsyntax` expands `+spec-limit-specs+` directly from
;;;      `compiler/abi/spec-tables.ss` (matching `kont_spec_limits_gen.h` 1:1).
;;;   2. Immutable `spec-policy-desc` (`final: #t`) + functional delta composer
;;;      `overlay-spec-policy` (compiled AOT lowering helper for POO `SpeculationConfig.` `.mix`).
;;;   3. Fail-closed formal admission (`validate-spec-policy!`, enforcing Lean 4
;;;      Thm 9 `adaptive_stride_s_ring_fits_512mb` & `KONT_SPEC_ALLOC_*` ceilings).
;;;   4. Wire-exact FNV-64 digest & u32 serializer matching `csrc/core/spec_policy.c`.
;;;   5. Zero-alloc hot-path lookup helpers for `mode-selector.ss` & `spec-batch.ss`.

(import (for-syntax :tao3k/kontinuum/compiler/abi/spec-tables))

(defsyntax (define-spec-limits-from-abi stx)
  (syntax-case stx ()
    ((ctx)
     (let* ((specs +spec-limit-specs+)
            (syms  (map (lambda (sp) (string->symbol (cadr sp))) specs))
            (defs  (map (lambda (sp) `(def ,(string->symbol (cadr sp)) ,(caddr sp))) specs)))
       (datum->syntax
        #'ctx
        `(begin
           (export ,@syms)
           ,@defs))))))

(define-spec-limits-from-abi)

(export (struct-out spec-policy-desc)
        overlay-spec-policy
        spec-policy-stride-for-w
        spec-policy-ckpts-for-w
        spec-policy-conf-cap
        spec-policy-prior
        spec-policy-digest-fnv64
        spec-policy->u32vector
        validate-spec-policy!
        +spec-policy-gqa-code-edit+
        +spec-policy-hybrid-ssm-27b+
        +spec-policy-hybrid-ssm-moe+
        +spec-policy-tight-4gb+
        derive-spec-policy-from-geometry)

(defstruct spec-policy-desc
  ((id                       : :symbol)
   (max-w                    : :fixnum)
   (max-ngram                : :fixnum)
   (min-ngram                : :fixnum)
   (hash-probes              : :fixnum)
   (own-scans                : :fixnum)
   (ssm-stride-low           : :fixnum)
   (ssm-stride-high          : :fixnum)
   (ssm-stride-thresh        : :fixnum)
   (ssm-ring-max-mib         : :fixnum)
   (ssm-ring-write-ms-per-mb : :flonum)
   (ssm-rollback-ms-per-mb   : :flonum)
   (ssm-sync-ms              : :flonum)
   (cohort-gate-pct          : :fixnum)   ;; 0 = disabled (GQA), 50 = >=50% hi-conf streams
   (cohort-hi-prob           : :flonum)
   (allow-hetero-hijack?     : :boolean)  ;; #t on GQA, #f on large-slab SSM
   (conf-caps                : :vector)   ;; len 9: index min(mlen, 8) -> max draft cap
   (self-priors              : :f64vector);; len 13: index min(mlen, 12) -> continuation prob
   (pool-priors              : :f64vector);; len 13: index min(mlen, 12) -> pool prob
   (w-candidates             : :list)     ;; collective candidate caps for R >= 2
   (deep-mlen-thresh         : :fixnum)
   (deep-prior-weight        : :flonum)
   (normal-prior-weight      : :flonum)
   (max-verify-rows          : :fixnum)   ;; coalesced verify wave row budget (384 GQA, 128 SSM)
   (fair-share-concurrent?   : :boolean)) ;; #t => fair equal-share allocation before surplus (no starvation)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#spec-policy-desc)

(def (overlay-spec-policy (base : spec-policy-desc)
                          (new-id : :symbol)
                          max-w: (mw : :fixnum := -1)
                          max-ngram: (mxn : :fixnum := -1)
                          min-ngram: (mnn : :fixnum := -1)
                          hash-probes: (hp : :fixnum := -1)
                          own-scans: (os : :fixnum := -1)
                          ssm-stride-low: (sl : :fixnum := -1)
                          ssm-stride-high: (sh : :fixnum := -1)
                          ssm-stride-thresh: (st : :fixnum := -1)
                          ssm-ring-max-mib: (rmb : :fixnum := -1)
                          ssm-ring-write-ms-per-mb: (rw : :flonum := -1.0)
                          ssm-rollback-ms-per-mb: (rb : :flonum := -1.0)
                          ssm-sync-ms: (ss : :flonum := -1.0)
                          cohort-gate-pct: (cg : :fixnum := -1)
                          cohort-hi-prob: (chp : :flonum := -1.0)
                          allow-hetero-hijack?: (hh : :symbol := 'inherit)
                          conf-caps: (cc :? :vector := #f)
                          self-priors: (sp :? :f64vector := #f)
                          pool-priors: (pp :? :f64vector := #f)
                          w-candidates: (wc : :list := '())
                          deep-mlen-thresh: (dmt : :fixnum := -1)
                          deep-prior-weight: (dpw : :flonum := -1.0)
                          normal-prior-weight: (npw : :flonum := -1.0)
                          max-verify-rows: (mvr : :fixnum := -1)
                          fair-share-concurrent?: (fsc : :symbol := 'inherit))
  => spec-policy-desc
  (using (b base :- spec-policy-desc)
    (make-spec-policy-desc
      new-id
      (if (fx>= mw 0) mw b.max-w)
      (if (fx>= mxn 0) mxn b.max-ngram)
      (if (fx>= mnn 0) mnn b.min-ngram)
      (if (fx>= hp 0) hp b.hash-probes)
      (if (fx>= os 0) os b.own-scans)
      (if (fx>= sl 0) sl b.ssm-stride-low)
      (if (fx>= sh 0) sh b.ssm-stride-high)
      (if (fx>= st 0) st b.ssm-stride-thresh)
      (if (fx>= rmb 0) rmb b.ssm-ring-max-mib)
      (if (fl>= rw 0.0) rw b.ssm-ring-write-ms-per-mb)
      (if (fl>= rb 0.0) rb b.ssm-rollback-ms-per-mb)
      (if (fl>= ss 0.0) ss b.ssm-sync-ms)
      (if (fx>= cg 0) cg b.cohort-gate-pct)
      (if (fl>= chp 0.0) chp b.cohort-hi-prob)
      (cond ((eq? hh 'inherit) b.allow-hetero-hijack?)
            ((eq? hh 'true) #t)
            (else #f))
      (or cc b.conf-caps)
      (or sp b.self-priors)
      (or pp b.pool-priors)
      (if (pair? wc) wc b.w-candidates)
      (if (fx>= dmt 0) dmt b.deep-mlen-thresh)
      (if (fl>= dpw 0.0) dpw b.deep-prior-weight)
      (if (fl>= npw 0.0) npw b.normal-prior-weight)
      (if (fx>= mvr 0) mvr b.max-verify-rows)
      (cond ((eq? fsc 'inherit) b.fair-share-concurrent?)
            ((eq? fsc 'true) #t)
            (else #f)))))

;;; Zero-alloc hot-path lookup helpers (compiled flat table reads lowered from POO prototypes).
(def (spec-policy-stride-for-w (pol : spec-policy-desc) (wi : :fixnum)) => :fixnum
  (using (p pol :- spec-policy-desc)
    (if (fx> (fx+ 1 wi) p.ssm-stride-thresh)
      p.ssm-stride-high
      p.ssm-stride-low)))

(def (spec-policy-ckpts-for-w (pol : spec-policy-desc) (wi : :fixnum)) => :fixnum
  (if (fx<= wi 0)
    0
    (let ((st (fxmax 1 (spec-policy-stride-for-w pol wi))))
      (fxquotient (fx+ wi (fx- st 1)) st))))

(def (spec-policy-conf-cap (pol : spec-policy-desc) (mlen : :fixnum)) => :fixnum
  (using (p pol :- spec-policy-desc)
    (let* ((v p.conf-caps)
           (n (vector-length v)))
      (if (or (fx<= mlen 0) (fx= n 0))
        0
        (fxmin p.max-w (:- (vector-ref v (fxmin mlen (fx- n 1))) :fixnum))))))

(def (spec-policy-prior (pol : spec-policy-desc) (mlen : :fixnum) (from-pool : :fixnum)) => :flonum
  (using (p pol :- spec-policy-desc)
    (let* ((fv (if (fx> from-pool 0) p.pool-priors p.self-priors))
           (n  (f64vector-length fv)))
      (if (or (fx<= mlen 0) (fx= n 0))
        0.0
        (f64vector-ref fv (fxmin mlen (fx- n 1)))))))

;;; Canonical non-zero FNV-64 digest matching `csrc/core/spec_policy.c` bit-for-bit.
(def +sp-fnv64-offset+ 14695981039346656037)
(def +sp-fnv64-prime+  1099511628211)
(def +sp-u64-mask+     #xffffffffffffffff)
(def +sp-magic+        #x4B53504C) ;; "KSPL"
(def +sp-version+      1)

(def (%sp-fnv64-mix-u32 (h : :integer) (v : :fixnum)) => :integer
  (let* ((b0 (bitwise-and v #xff))
         (b1 (bitwise-and (fxarithmetic-shift-right v 8) #xff))
         (b2 (bitwise-and (fxarithmetic-shift-right v 16) #xff))
         (b3 (bitwise-and (fxarithmetic-shift-right v 24) #xff))
         (h0 (bitwise-and (* (bitwise-xor h  b0) +sp-fnv64-prime+) +sp-u64-mask+))
         (h1 (bitwise-and (* (bitwise-xor h0 b1) +sp-fnv64-prime+) +sp-u64-mask+))
         (h2 (bitwise-and (* (bitwise-xor h1 b2) +sp-fnv64-prime+) +sp-u64-mask+)))
    (bitwise-and (* (bitwise-xor h2 b3) +sp-fnv64-prime+) +sp-u64-mask+)))

(def (spec-policy-digest-fnv64 (pol : spec-policy-desc)
                               (ssm-ring-max-rows : :fixnum)
                               (generation : :fixnum))
  => :integer
  (using (p pol :- spec-policy-desc)
    (let* ((h0 (%sp-fnv64-mix-u32 +sp-fnv64-offset+ +sp-magic+))
           (h1 (%sp-fnv64-mix-u32 h0 +sp-version+))
           (h2 (%sp-fnv64-mix-u32 h1 p.max-w))
           (h3 (%sp-fnv64-mix-u32 h2 p.max-ngram))
           (h4 (%sp-fnv64-mix-u32 h3 p.min-ngram))
           (h5 (%sp-fnv64-mix-u32 h4 p.hash-probes))
           (h6 (%sp-fnv64-mix-u32 h5 p.own-scans))
           (h7 (%sp-fnv64-mix-u32 h6 p.ssm-stride-low))
           (h8 (%sp-fnv64-mix-u32 h7 p.ssm-stride-high))
           (h9 (%sp-fnv64-mix-u32 h8 p.ssm-stride-thresh))
           (ha (%sp-fnv64-mix-u32 h9 ssm-ring-max-rows))
           (hb (%sp-fnv64-mix-u32 ha generation)))
      (if (= hb 0) 1 hb))))

(def (spec-policy->u32vector (pol : spec-policy-desc)
                             (ssm-ring-max-rows : :fixnum)
                             (generation : :fixnum))
  => :u32vector
  (using (p pol :- spec-policy-desc)
    (let ((v (make-u32vector 10 0)))
      (u32vector-set! v 0 p.max-w)
      (u32vector-set! v 1 p.max-ngram)
      (u32vector-set! v 2 p.min-ngram)
      (u32vector-set! v 3 p.hash-probes)
      (u32vector-set! v 4 p.own-scans)
      (u32vector-set! v 5 p.ssm-stride-low)
      (u32vector-set! v 6 p.ssm-stride-high)
      (u32vector-set! v 7 p.ssm-stride-thresh)
      (u32vector-set! v 8 ssm-ring-max-rows)
      (u32vector-set! v 9 generation)
      v)))

;;; Fail-closed formal admission validator (Lean Thm 9 + Quint Spec #13 + ABI ceilings).
(def (validate-spec-policy! (pol : spec-policy-desc)
                            (ssm-slot-bytes : :fixnum := 0))
  => :boolean
  (using (p pol :- spec-policy-desc)
    (unless (and (fx>= p.max-w 1) (fx<= p.max-w +spec-alloc-max-w+))
      (error "SpeculationProfile contract violation: max-w out of ABI range"
             p.id p.max-w +spec-alloc-max-w+))
    (unless (and (fx>= p.min-ngram 2) (fx<= p.min-ngram p.max-ngram)
                 (fx<= p.max-ngram +spec-alloc-max-ngram+))
      (error "SpeculationProfile contract violation: ngram bounds invalid"
             p.id p.min-ngram p.max-ngram +spec-alloc-max-ngram+))
    (unless (and (fx>= p.hash-probes 1) (fx<= p.hash-probes +spec-alloc-hash-probes+))
      (error "SpeculationProfile contract violation: hash-probes out of range"
             p.id p.hash-probes +spec-alloc-hash-probes+))
    (unless (and (fx>= p.own-scans 1) (fx<= p.own-scans +spec-alloc-own-scans+))
      (error "SpeculationProfile contract violation: own-scans out of range"
             p.id p.own-scans +spec-alloc-own-scans+))
    (unless (and (fx>= p.ssm-stride-low 1) (fx>= p.ssm-stride-high p.ssm-stride-low)
                 (fx>= p.ssm-stride-thresh 1))
      (error "SpeculationProfile contract violation: invalid SSM stride schedule"
             p.id p.ssm-stride-low p.ssm-stride-high p.ssm-stride-thresh))
    (unless (and (fx>= p.cohort-gate-pct 0) (fx<= p.cohort-gate-pct 100)
                 (fl>= p.cohort-hi-prob 0.0) (fl<= p.cohort-hi-prob 1.0))
      (error "SpeculationProfile contract violation: invalid cohort gate"
             p.id p.cohort-gate-pct p.cohort-hi-prob))
    (unless (and (fx>= p.max-verify-rows 16) (fx<= p.max-verify-rows 1024))
      (error "SpeculationProfile contract violation: max-verify-rows out of [16..1024]"
             p.id p.max-verify-rows))
    ;; Lean Thm 9 (`adaptive_stride_s_ring_fits_512mb`): enforce SSM ring capacity for ALL strides >= 1.
    (when (and (fx> ssm-slot-bytes 0) (fx> p.ssm-ring-max-mib 0))
      (let* ((ckpts (spec-policy-ckpts-for-w p p.max-w))
             (need-bytes (* ckpts ssm-slot-bytes))
             (cap-bytes  (* p.ssm-ring-max-mib 1048576)))
        (when (> need-bytes cap-bytes)
          (error "SpeculationProfile Lean Thm 9 violation: sparse SSM ring exceeds ssm-ring-max-mib"
                 p.id p.max-w ckpts need-bytes cap-bytes))))
    #t))

;;; =========================================================================
;;; Canonical Composable Speculation Profiles (Zero Hardcoded Model Switches)
;;; =========================================================================

(def +default-conf-caps+   '#(0 0 4 8 16 24 32 32 63))
(def +default-self-priors+ (f64vector 0.0 0.0 0.26 0.45 0.72 0.86 0.92 0.92 0.965 0.965 0.965 0.965 0.985))
(def +default-pool-priors+ (f64vector 0.0 0.0 0.55 0.74 0.85 0.92 0.94 0.94 0.965 0.965 0.965 0.965 0.985))
(def +default-w-cands+     '(2 4 6 10 15 24 32 48 63))

;; Base Pure GQA / MLA Profile (zero SSM rollback overhead, full W<=63 CopySpec!).
(def +spec-policy-gqa-code-edit+
  (make-spec-policy-desc
    'spec-gqa-code-edit
    +spec-alloc-max-w+ +spec-alloc-max-ngram+ 2
    +spec-alloc-hash-probes+ +spec-alloc-own-scans+
    1 1 32 512
    0.0 0.0 0.0
    0 0.70 #t
    +default-conf-caps+ +default-self-priors+ +default-pool-priors+
    +default-w-cands+ 8 0.85 0.60
    +spec-verify-rows-gqa+ #t))

;; Composed Large-Slab Decoupled Hybrid-SSM Profile (Adaptive Stride 4/8 + Cohort Gate).
(def +spec-policy-hybrid-ssm-27b+
  (overlay-spec-policy
    +spec-policy-gqa-code-edit+
    'spec-hybrid-ssm-27b
    ssm-stride-low: 4
    ssm-stride-high: 8
    ssm-stride-thresh: 32
    ssm-ring-max-mib: 512
    ssm-ring-write-ms-per-mb: 0.024
    ssm-rollback-ms-per-mb: 0.080
    ssm-sync-ms: 10.0
    cohort-gate-pct: 50
    cohort-hi-prob: 0.70
    allow-hetero-hijack?: 'false
    max-verify-rows: +spec-verify-rows-ssm+))

;; Composed Hybrid-SSM + Sparse MoE Profile (ADR-0073 C1: Qwen4-35B-A3B 256E + PLE,
;; bounds W* <= 6 per unique-expert DRAM break-even & PLE prefetch queue cap).
(def +spec-policy-hybrid-ssm-moe+
  (overlay-spec-policy
    +spec-policy-hybrid-ssm-27b+
    'spec-hybrid-ssm-moe
    max-w: 6
    ssm-ring-max-mib: 256
    w-candidates: '(2 4 6)
    max-verify-rows: 64))

;; Composed Tight-Memory 4.5 GB Hybrid-SSM Profile (caps W<=15 & ring<=256 MiB).
(def +spec-policy-tight-4gb+
  (overlay-spec-policy
    +spec-policy-hybrid-ssm-27b+
    'spec-tight-4gb
    max-w: 15
    ssm-ring-max-mib: 256
    w-candidates: '(2 4 6 10 15)
    max-verify-rows: 64))

;;; Structural geometry derivation (ZERO `arch_name` string switches!).
(def (derive-spec-policy-from-geometry (decoupled-ssm? : :boolean)
                                       (ssm-slot-bytes : :fixnum)
                                       (ssm-ring-max-mib : :fixnum)
                                       (max-unified-mb : :fixnum := 0)
                                       (n-routed-experts : :fixnum := 0))
  => spec-policy-desc
  (let* ((large-ssm? (and decoupled-ssm? (fx>= ssm-slot-bytes 1048576)))
         (ssm-moe?   (and decoupled-ssm? (fx>= n-routed-experts 64)))
         (base (cond
                (ssm-moe? +spec-policy-hybrid-ssm-moe+)
                ((not large-ssm?) +spec-policy-gqa-code-edit+)
                ((and (fx> max-unified-mb 0) (fx<= max-unified-mb 5120))
                 +spec-policy-tight-4gb+)
                (else +spec-policy-hybrid-ssm-27b+)))
         (ring-mb (fxmax 64 ssm-ring-max-mib))
         (pol (if (or large-ssm? ssm-moe?)
                (overlay-spec-policy base (spec-policy-desc-id base) ssm-ring-max-mib: ring-mb)
                base)))
    (validate-spec-policy! pol (if (or large-ssm? ssm-moe?) ssm-slot-bytes 0))
    pol))
