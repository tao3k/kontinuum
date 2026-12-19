;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Agnostic Pure Immutable KernelProfile Core
;;; (`profiles/inference/kernel-profile.ss`):
;;;   Zero mutable registries, zero imperative loaders (POO-lowered AOT descriptor core).
;;;   Defines `staged-kernel-spec`, `kernel-profile-desc`, and functional delta
;;;   composition (`overlay-kernel-profile`), mirroring POO `(.def (... @ [KernelProfile.]))`
;;;   inheritance for AOT Actor-Fanout `kontinuum-serve`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-string)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops fnv64-mix-u32-le)
        "./profile-records.ss")

(export (struct-out staged-kernel-spec)
        (struct-out kernel-profile-desc)
        +kernel-profile-backends+
        +staged-kernel-dim-roles+
        staged-kernel-spec-valid?
        kernel-profile-desc-valid?
        kernel-profile-audit-0ulp-admissible?
        validate-kernel-profile!
        overlay-kernel-profile
        kernel-profile-digest-fnv64
        +kernel-profile-portable-cpu+)

(def +kernel-profile-backends+ '(apple-metal cuda portable-cpu))
(def +staged-kernel-dim-roles+ '(hidden head n-heads))

(def (%kp-non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(defstruct staged-kernel-spec
  ((op-key      : :symbol)   ;; synthesizer key in `server/kernel-staging.ss`
   (dim-role    : :symbol)   ;; 'hidden | 'head | 'n-heads
   (dim-align   : :fixnum)   ;; required divisibility of resolved dim (>= 1)
   (min-dim     : :fixnum)   ;; minimum resolved dim (>= 1)
   (bm          : :fixnum)   ;; batch tile width (1 | 4 | 8)
   (promotable? : :boolean)  ;; #t => subprocess 0-ULP qualification + atomic PSO swap
   (audit-0ulp? : :boolean)) ;; #t => certified strict Audit0ULP
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-kernel-spec)

(defstruct kernel-profile-desc
  ((id                  : :symbol)
   (backend             : :symbol)   ;; 'apple-metal | 'cuda | 'portable-cpu
   (silicon-target      : :symbol)   ;; 'apple8-m2pro | 'apple9-m3m4 | 'cuda-sm89 | 'cuda-sm90 | 'cpu-simd
   (state-kind          : :fixnum)   ;; -1=any | 0=paged-kv | 1=mla-latent | 2=ssm-snapshot
   (weight-dtype        : :symbol)   ;; 'any | 'ptq1_0 | 'q2t | 'q4_0 | 'fp8_e4m3 | 'mxfp4
   (dispatch-rules      : :list)     ;; list of `kernel-dispatch-rule`
   (staged-specs        : :list)     ;; list of `staged-kernel-spec`
   (require-audit-0ulp? : :boolean)
   (max-sram-bytes      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#kernel-profile-desc)

(def (staged-kernel-spec-valid? s) => :boolean
  (if (and (staged-kernel-spec? s)
           (let ((ok (staged-kernel-spec-op-key s))
                 (dr (staged-kernel-spec-dim-role s))
                 (da (staged-kernel-spec-dim-align s))
                 (md (staged-kernel-spec-min-dim s))
                 (bm (staged-kernel-spec-bm s))
                 (pr (staged-kernel-spec-promotable? s))
                 (au (staged-kernel-spec-audit-0ulp? s)))
             (and (%kp-non-empty-symbol? ok)
                  (memq dr +staged-kernel-dim-roles+)
                  (fixnum? da) (fx>= da 1)
                  (fixnum? md) (fx>= md 1)
                  (fixnum? bm) (fx>= bm 1) (fx<= bm 1024)
                  (boolean? pr)
                  (boolean? au))))
    #t
    #f))

(def (kernel-profile-desc-valid? kp) => :boolean
  (if (and (kernel-profile-desc? kp)
           (let ((id (kernel-profile-desc-id kp))
                 (bk (kernel-profile-desc-backend kp))
                 (tg (kernel-profile-desc-silicon-target kp))
                 (sk (kernel-profile-desc-state-kind kp))
                 (wd (kernel-profile-desc-weight-dtype kp))
                 (rs (kernel-profile-desc-dispatch-rules kp))
                 (ss (kernel-profile-desc-staged-specs kp))
                 (a0 (kernel-profile-desc-require-audit-0ulp? kp))
                 (sr (kernel-profile-desc-max-sram-bytes kp)))
             (and (%kp-non-empty-symbol? id)
                  (memq bk +kernel-profile-backends+)
                  (%kp-non-empty-symbol? tg)
                  (fixnum? sk) (fx>= sk -1) (fx<= sk 2)
                  (%kp-non-empty-symbol? wd)
                  (list? rs) (andmap kernel-dispatch-rule-valid? rs)
                  (list? ss) (andmap staged-kernel-spec-valid? ss)
                  (boolean? a0)
                  (fixnum? sr) (fx> sr 0))))
    #t
    #f))

(def (kernel-profile-audit-0ulp-admissible? kp) => :boolean
  (if (not (kernel-profile-desc-valid? kp))
    #f
    (if (not (kernel-profile-desc-require-audit-0ulp? kp))
      #t
      (if (andmap staged-kernel-spec-audit-0ulp? (kernel-profile-desc-staged-specs kp))
        #t
        #f))))

(def (validate-kernel-profile! kp) => :boolean
  (unless (kernel-profile-desc-valid? kp)
    (error "KernelProfile contract violation: invalid kernel-profile-desc" kp))
  #t)

;;; Pure functional delta overlay (compiled AOT lowering helper for POO `@` / `.mix` extension).
(def (overlay-kernel-profile (base : kernel-profile-desc)
                             (new-id : :symbol)
                             backend: (bk : :symbol := 'inherit)
                             silicon-target: (tgt : :symbol := 'inherit)
                             state-kind: (sk : :fixnum := -2)
                             weight-dtype: (wd : :symbol := 'inherit)
                             extra-rules: (extra-rules : :list := '())
                             replace-rules: (rep-rules : :list := '())
                             extra-specs: (extra-specs : :list := '())
                             replace-specs: (rep-specs : :list := '())
                             require-audit-0ulp?: (req-0ulp? : :boolean := #f)
                             max-sram-bytes: (sram : :fixnum := 0))
  => kernel-profile-desc
  (validate-kernel-profile! base)
  (unless (%kp-non-empty-symbol? new-id)
    (error "overlay-kernel-profile: new-id must be non-empty symbol" new-id))
  (unless (or (eq? bk 'inherit) (memq bk +kernel-profile-backends+))
    (error "overlay-kernel-profile: unsupported backend" bk))
  (unless (or (eq? tgt 'inherit) (%kp-non-empty-symbol? tgt))
    (error "overlay-kernel-profile: silicon-target must be non-empty symbol" tgt))
  (unless (or (fx= sk -2) (and (fx>= sk -1) (fx<= sk 2)))
    (error "overlay-kernel-profile: state-kind out of [-1, 2]" sk))
  (unless (or (eq? wd 'inherit) (%kp-non-empty-symbol? wd))
    (error "overlay-kernel-profile: weight-dtype must be non-empty symbol" wd))
  (unless (fx>= sram 0)
    (error "overlay-kernel-profile: max-sram-bytes must be non-negative" sram))
  (unless (and (list? extra-rules) (andmap kernel-dispatch-rule-valid? extra-rules)
               (list? rep-rules) (andmap kernel-dispatch-rule-valid? rep-rules))
    (error "overlay-kernel-profile: invalid dispatch rules"))
  (unless (and (list? extra-specs) (andmap staged-kernel-spec-valid? extra-specs)
               (list? rep-specs) (andmap staged-kernel-spec-valid? rep-specs))
    (error "overlay-kernel-profile: invalid staged kernel specs"))
  (using (b base :- kernel-profile-desc)
    (let ((out (make-kernel-profile-desc
                 new-id
                 (if (eq? bk 'inherit) b.backend bk)
                 (if (eq? tgt 'inherit) b.silicon-target tgt)
                 (if (fx= sk -2) b.state-kind sk)
                 (if (eq? wd 'inherit) b.weight-dtype wd)
                 (if (pair? rep-rules) rep-rules (append extra-rules b.dispatch-rules))
                 (if (pair? rep-specs) rep-specs (append b.staged-specs extra-specs))
                 (or b.require-audit-0ulp? req-0ulp?)
                 (if (fx> sram 0) sram b.max-sram-bytes))))
      (validate-kernel-profile! out)
      out)))

(def (%kp-fnv64-mix-u32 (h : :integer) (v : :fixnum)) => :integer
  (:- (fnv64-mix-u32-le h v) :integer))

(def (%kp-fnv64-mix-sym (h : :integer) (sym : :symbol)) => :integer
  (let ((s (symbol->string sym)))
    (:- (fnv64-mix-u32-le (fnv64-mix-string h s) (string-length s)) :integer)))

(def (kernel-profile-digest-fnv64 (kp : kernel-profile-desc)) => :integer
  (validate-kernel-profile! kp)
  (using (k kp :- kernel-profile-desc)
    (let* ((h0 (kernel-dispatch-table-digest-fnv64
                 k.dispatch-rules k.max-sram-bytes k.require-audit-0ulp?))
           (h1 (%kp-fnv64-mix-sym h0 k.id))
           (h2 (%kp-fnv64-mix-sym h1 k.silicon-target))
           (h3 (%kp-fnv64-mix-u32 h2 (fxmax 0 (fx+ k.state-kind 1)))))
      (let lp ((xs k.staged-specs) (h h3))
        (if (null? xs)
          (if (= h 0) 1 h)
          (using (s (car xs) :- staged-kernel-spec)
            (let* ((a0 (%kp-fnv64-mix-sym h  s.op-key))
                   (a1 (%kp-fnv64-mix-sym a0 s.dim-role))
                   (a2 (%kp-fnv64-mix-u32 a1 s.bm))
                   (a3 (%kp-fnv64-mix-u32 a2 (if s.promotable? 1 0))))
              (lp (cdr xs) a3))))))))

;;; Neutral portable CPU base profile (zero platform assumptions).
(def +kernel-profile-portable-cpu+
  (make-kernel-profile-desc
    'portable-cpu 'portable-cpu 'cpu-simd -1 'any
    +portable-cpu-rules+ '() #t 32768))
