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

(import (for-syntax :tao3k/kontinuum/compiler/abi/spec-tables)
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops fnv64-mix-u32-le)
        (only-in :clan/poo/object .call .def .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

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
        SpecPolicyPresetContract
        SpecPolicyGqaCodeEditProfile.
        SpecPolicyHybridSsmProfile.
        SpecPolicyHybridSsmMoeProfile.
        SpecPolicyTightMemProfile.
        spec-policy-preset-proto->desc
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

(def (%sp->flonum v) => :flonum
  (:- (if (flonum? v) v (exact->inexact v)) :flonum))

(def (%sp-list->conf-caps xs) => :vector
  (let ((n (length xs)))
    (unless (fx= n 9)
      (error "SpeculationProfile json-proto length mismatch" "conf-caps" n 9))
    (list->vector xs)))

(def (%sp-list->f64vector xs (expected-len : :fixnum) (label : :string)) => :f64vector
  (let ((n (length xs)))
    (unless (fx= n expected-len)
      (error "SpeculationProfile json-proto length mismatch" label n expected-len))
    (let ((fv (make-f64vector n 0.0)))
      (let lp ((ys xs) (i 0))
        (if (null? ys)
          fv
          (begin
            (f64vector-set! fv i (%sp->flonum (car ys)))
            (lp (cdr ys) (fx+ i 1))))))))

(def (%sp-self-priors xs) => :f64vector (%sp-list->f64vector xs 13 "self-priors"))
(def (%sp-pool-priors xs) => :f64vector (%sp-list->f64vector xs 13 "pool-priors"))

;; Single-source typed `defstruct` + `ProtoRecord` + lowering (`ADR-0149`, `REQ-JPROTO-38`).
(define-proto-struct
  (spec-policy-desc SpecPolicyPresetContract %spec-policy-preset-proto->desc-raw
   tao3k/kontinuum#spec-policy-desc)
  ((id                       :symbol    ProtoSymbol              'spec-gqa-code-edit)
   (max-w                    :fixnum    ProtoInteger             +spec-alloc-max-w+)
   (max-ngram                :fixnum    ProtoInteger             +spec-alloc-max-ngram+)
   (min-ngram                :fixnum    ProtoInteger             2)
   (hash-probes              :fixnum    ProtoInteger             +spec-alloc-hash-probes+)
   (own-scans                :fixnum    ProtoInteger             +spec-alloc-own-scans+)
   (ssm-stride-low           :fixnum    ProtoInteger             1)
   (ssm-stride-high          :fixnum    ProtoInteger             1)
   (ssm-stride-thresh        :fixnum    ProtoInteger             32)
   (ssm-ring-max-mib         :fixnum    ProtoInteger             512)
   (ssm-ring-write-ms-per-mb :flonum    ProtoReal                0.0   %sp->flonum)
   (ssm-rollback-ms-per-mb   :flonum    ProtoReal                0.0   %sp->flonum)
   (ssm-sync-ms              :flonum    ProtoReal                0.0   %sp->flonum)
   (cohort-gate-pct          :fixnum    ProtoInteger             0)
   (cohort-hi-prob           :flonum    ProtoReal                0.7   %sp->flonum)
   (allow-hetero-hijack?     :boolean   ProtoBool                #t)
   (conf-caps                :vector    (ProtoList ProtoInteger) '()   %sp-list->conf-caps)
   (self-priors              :f64vector (ProtoList ProtoReal)    '()   %sp-self-priors)
   (pool-priors              :f64vector (ProtoList ProtoReal)    '()   %sp-pool-priors)
   (w-candidates             :list      (ProtoList ProtoInteger) '())
   (deep-mlen-thresh         :fixnum    ProtoInteger             8)
   (deep-prior-weight        :flonum    ProtoReal                0.85  %sp->flonum)
   (normal-prior-weight      :flonum    ProtoReal                0.6   %sp->flonum)
   (max-verify-rows          :fixnum    ProtoInteger             +spec-verify-rows-gqa+)
   (fair-share-concurrent?   :boolean   ProtoBool                #t)))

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
  (unless (and (finite? rw) (finite? rb) (finite? ss)
               (finite? chp) (finite? dpw) (finite? npw))
    (error "overlay-spec-policy: non-finite flonum override" rw rb ss chp dpw npw))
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
            ((eq? hh 'false) #f)
            (else (error "overlay-spec-policy: invalid allow-hetero-hijack? override" hh)))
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
            ((eq? fsc 'false) #f)
            (else (error "overlay-spec-policy: invalid fair-share-concurrent? override" fsc))))))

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
        (fxmax 0 (fxmin p.max-w (:- (vector-ref v (fxmin mlen (fx- n 1))) :fixnum)))))))

(def (spec-policy-prior (pol : spec-policy-desc) (mlen : :fixnum) (from-pool : :fixnum)) => :flonum
  (using (p pol :- spec-policy-desc)
    (let* ((fv (if (fx> from-pool 0) p.pool-priors p.self-priors))
           (n  (f64vector-length fv)))
      (if (or (fx<= mlen 0) (fx= n 0))
        0.0
        (f64vector-ref fv (fxmin mlen (fx- n 1)))))))

;;; Canonical non-zero FNV-64 digest matching `csrc/core/spec_policy.c` bit-for-bit.
(def +sp-fnv64-offset+ +fnv64-offset+)
(def +sp-magic+        #x4B53504C) ;; "KSPL"
(def +sp-version+      1)

(def (%sp-fnv64-mix-u32 (h : :integer) (v : :fixnum)) => :integer
  (:- (fnv64-mix-u32-le h v) :integer))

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
    (unless (and (fx>= p.ssm-ring-max-mib 0) (fx>= ssm-slot-bytes 0))
      (error "SpeculationProfile contract violation: negative SSM ring budget or slot bytes"
             p.id p.ssm-ring-max-mib ssm-slot-bytes))
    (unless (and (finite? p.ssm-ring-write-ms-per-mb) (fl>= p.ssm-ring-write-ms-per-mb 0.0)
                 (finite? p.ssm-rollback-ms-per-mb) (fl>= p.ssm-rollback-ms-per-mb 0.0)
                 (finite? p.ssm-sync-ms) (fl>= p.ssm-sync-ms 0.0))
      (error "SpeculationProfile contract violation: invalid SSM latency parameters"
             p.id p.ssm-ring-write-ms-per-mb p.ssm-rollback-ms-per-mb p.ssm-sync-ms))
    (unless (and (fx>= p.cohort-gate-pct 0) (fx<= p.cohort-gate-pct 100)
                 (finite? p.cohort-hi-prob) (fl>= p.cohort-hi-prob 0.0) (fl<= p.cohort-hi-prob 1.0))
      (error "SpeculationProfile contract violation: invalid cohort gate"
             p.id p.cohort-gate-pct p.cohort-hi-prob))
    (unless (and (fx>= p.deep-mlen-thresh 1)
                 (finite? p.deep-prior-weight) (fl>= p.deep-prior-weight 0.0) (fl<= p.deep-prior-weight 1.0)
                 (finite? p.normal-prior-weight) (fl>= p.normal-prior-weight 0.0) (fl<= p.normal-prior-weight 1.0))
      (error "SpeculationProfile contract violation: invalid prior weights or deep-mlen-thresh"
             p.id p.deep-mlen-thresh p.deep-prior-weight p.normal-prior-weight))
    (unless (and (vector? p.conf-caps) (fx= (vector-length p.conf-caps) 9))
      (error "SpeculationProfile contract violation: conf-caps must have length 9" p.id))
    (let lp-c ((i 0))
      (when (fx< i 9)
        (let ((v (vector-ref p.conf-caps i)))
          (unless (and (fixnum? v) (fx>= v 0) (fx<= v +spec-alloc-max-w+))
            (error "SpeculationProfile contract violation: conf-cap entry out of range" p.id i v)))
        (lp-c (fx+ i 1))))
    (unless (and (f64vector? p.self-priors) (fx= (f64vector-length p.self-priors) 13)
                 (f64vector? p.pool-priors) (fx= (f64vector-length p.pool-priors) 13))
      (error "SpeculationProfile contract violation: priors tables must have length 13" p.id))
    (let lp-p ((i 0))
      (when (fx< i 13)
        (let ((sp (f64vector-ref p.self-priors i))
              (pp (f64vector-ref p.pool-priors i)))
          (unless (and (finite? sp) (fl>= sp 0.0) (fl<= sp 1.0)
                       (finite? pp) (fl>= pp 0.0) (fl<= pp 1.0))
            (error "SpeculationProfile contract violation: prior entry out of [0,1]" p.id i sp pp)))
        (lp-p (fx+ i 1))))
    (unless (and (fx>= p.max-verify-rows 16) (fx<= p.max-verify-rows 1024))
      (error "SpeculationProfile contract violation: max-verify-rows out of [16..1024]"
             p.id p.max-verify-rows))
    ;; Lean Thm 9 (`adaptive_stride_s_ring_fits_512mb`): enforce SSM ring capacity for ALL strides >= 1.
    ;; Fail closed when `ssm-slot-bytes > 0` and `ssm-ring-max-mib == 0`.
    (when (fx> ssm-slot-bytes 0)
      (when (fx<= p.ssm-ring-max-mib 0)
        (error "SpeculationProfile Lean Thm 9 violation: non-positive ssm-ring-max-mib with active SSM slot"
               p.id p.ssm-ring-max-mib ssm-slot-bytes))
      (let* ((ckpts (spec-policy-ckpts-for-w p p.max-w))
             (need-bytes (* ckpts ssm-slot-bytes))
             (cap-bytes  (* p.ssm-ring-max-mib 1048576)))
        (when (> need-bytes cap-bytes)
          (error "SpeculationProfile Lean Thm 9 violation: sparse SSM ring exceeds ssm-ring-max-mib"
                 p.id p.max-w ckpts need-bytes cap-bytes))))
    #t))

;;; =========================================================================
;;; Canonical 3-Level Delta POO JSON Speculation Profiles (`ADR-0146`, `REQ-JPROTO-29`)
;;; =========================================================================

(def (spec-policy-preset-proto->desc p) => spec-policy-desc
  (let ((d (%spec-policy-preset-proto->desc-raw p)))
    (validate-spec-policy! d)
    d))

;; 3-level delta inheritance: base (25 fields) -> hybrid-ssm (9) -> {moe, tight-mem} (5 each).
(def SpecPolicyGqaCodeEditJson
  (json-proto SpecPolicyPresetContract "./specs/spec-policy-gqa-code-edit.json"))
(def SpecPolicyHybridSsmJson
  (json-proto SpecPolicyPresetContract "./specs/spec-policy-hybrid-ssm.json"))
(def SpecPolicyHybridSsmMoeJson
  (json-proto SpecPolicyPresetContract "./specs/spec-policy-hybrid-ssm-moe.json"))
(def SpecPolicyTightMemJson
  (json-proto SpecPolicyPresetContract "./specs/spec-policy-tight-mem.json"))

(.def (SpecPolicyGqaCodeEditProfile. self [SpecPolicyGqaCodeEditJson])
  .to-desc: (lambda () (spec-policy-preset-proto->desc self))
  .to-json: (lambda () (proto->json-hash SpecPolicyPresetContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (SpecPolicyHybridSsmProfile.    @ [SpecPolicyHybridSsmJson    SpecPolicyGqaCodeEditProfile.]))
(.def (SpecPolicyHybridSsmMoeProfile. @ [SpecPolicyHybridSsmMoeJson SpecPolicyHybridSsmProfile.]))
(.def (SpecPolicyTightMemProfile.     @ [SpecPolicyTightMemJson     SpecPolicyHybridSsmProfile.]))

(def +spec-policy-gqa-code-edit+
  (:- (.call SpecPolicyGqaCodeEditProfile. .to-desc) spec-policy-desc))
(def +spec-policy-hybrid-ssm-27b+
  (:- (.call SpecPolicyHybridSsmProfile. .to-desc) spec-policy-desc))
(def +spec-policy-hybrid-ssm-moe+
  (:- (.call SpecPolicyHybridSsmMoeProfile. .to-desc) spec-policy-desc))
(def +spec-policy-tight-4gb+
  (:- (.call SpecPolicyTightMemProfile. .to-desc) spec-policy-desc))

;;; Structural geometry derivation (ZERO `arch_name` string switches!).
(def (derive-spec-policy-from-geometry (decoupled-ssm? : :boolean)
                                       (ssm-slot-bytes : :fixnum)
                                       (ssm-ring-max-mib : :fixnum)
                                       (max-unified-mb : :fixnum := 0)
                                       (n-routed-experts : :fixnum := 0))
  => spec-policy-desc
  (when (or (fx< ssm-slot-bytes 0) (fx< ssm-ring-max-mib 0)
            (fx< max-unified-mb 0) (fx< n-routed-experts 0))
    (error "derive-spec-policy-from-geometry: negative geometry parameter"
           ssm-slot-bytes ssm-ring-max-mib max-unified-mb n-routed-experts))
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
